// v98: برنامهٔ سررسید هر فاکتور (یکجا / مرحله‌ای) و نشستن پرداخت‌های واقعی روی آن.
// سررسید فقط برنامهٔ زمانی است (تیک «پرداخت شد» ندارد). پرداخت واقعی = شناسنامه (مستقیم/صراف/چک)، حرکت صراف روی فاکتور،
// یا ردیف پرداخت‌شدهٔ روش قدیم؛ این‌ها به ترتیب تاریخ روی قدیمی‌ترین سررسید باز همان فاکتور می‌نشینند (ردیف قدیمی اول روی سررسید خودش).
// فاکتوری که برنامهٔ تازه ندارد ولی ردیف روش قدیم دارد، برنامه‌اش از همان ردیف‌ها ساخته می‌شود (انتقال؛ با اولین ذخیره ثبت می‌شود).
import 'dart:convert';

import 'package:crypto/crypto.dart' show md5;
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import 'db.dart';
import 'entity_store.dart';
import 'ledger.dart' show DueItem, partyKey;
import 'settle_calc.dart';
import 'utils.dart' show faNum, jalaliDate;
import 'xch_calc.dart' show XchMove, xchPartyKey;
import 'settle_data.dart';

const String kSchedEntity = 'doc_schedules';

/// شناسهٔ ثابت برنامهٔ هر فاکتور — همان pb_stl_sched_uid سرور (دو دستگاه آفلاین ⇒ یک رکورد، نه دو برنامه).
String schedUid(String docType, int docId) {
  final String h = md5.convert(utf8.encode('pb-sched:${docType == 'sale' ? 's' : 'p'}:$docId')).toString();
  final String v = (8 | (int.parse(h[16], radix: 16) & 3)).toRadixString(16);
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-$v${h.substring(17, 20)}-${h.substring(20, 32)}';
}

/// اطلاعات چک یک سررسید
class SchedCheque {
  final String no, bank, sayad, owner;
  const SchedCheque({required this.no, this.bank = '', this.sayad = '', this.owner = ''});
  factory SchedCheque.fromJson(Map<dynamic, dynamic> m) => SchedCheque(
      no: '${m['no'] ?? ''}', bank: '${m['bank'] ?? ''}', sayad: '${m['sayad'] ?? ''}', owner: '${m['owner'] ?? ''}');
  Map<String, dynamic> toJson() => <String, dynamic>{'no': no, 'bank': bank, 'sayad': sayad, 'owner': owner};
}

/// یک سررسید: تاریخ و مبلغ (به ارز فاکتور؛ ریالی = ریال)، و اگر چک است اطلاعات چک
class SchedItem {
  final String id;
  final String date; // YYYY-MM-DD
  final double amount;
  final SchedCheque? cheque;
  final String? legacy; // «جدول:شناسه» ردیف روش قدیم (انتقال‌یافته)
  final String? note;
  const SchedItem({required this.id, required this.date, required this.amount, this.cheque, this.legacy, this.note});
  factory SchedItem.fromJson(Map<dynamic, dynamic> m) => SchedItem(
        id: '${m['id'] ?? ''}',
        date: '${m['date'] ?? ''}',
        amount: m['amount'] is num ? (m['amount'] as num).toDouble() : (double.tryParse('${m['amount'] ?? ''}') ?? 0),
        cheque: m['cheque'] is Map ? SchedCheque.fromJson(m['cheque'] as Map) : null,
        legacy: (m['legacy'] ?? '') == '' ? null : '${m['legacy']}',
        note: (m['note'] ?? '') == '' ? null : '${m['note']}',
      );
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'date': date,
        'amount': amount,
        if (cheque != null) 'cheque': cheque!.toJson(),
        if (legacy != null) 'legacy': legacy,
        if (note != null && note!.isNotEmpty) 'note': note,
      };
}

/// برنامهٔ سررسید یک فاکتور
class DocSchedule {
  final String docType; // purchase | sale
  final int docId;
  final String kind; // lump | staged
  final List<SchedItem> items;
  final String? note;
  final bool fromLegacy; // از ردیف‌های روش قدیم ساخته شده و هنوز ذخیره نشده
  const DocSchedule({required this.docType, required this.docId, required this.kind, required this.items, this.note, this.fromLegacy = false});
  String get key => stlDocKey(docType, docId);
  String get uid => schedUid(docType, docId);
  bool get isPurchase => docType == 'purchase';
  factory DocSchedule.fromRow(Map<String, dynamic> r) {
    Object? raw = r['items'];
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        raw = null;
      }
    }
    return DocSchedule(
      docType: '${r['doc_type']}',
      docId: (r['doc_id'] as num?)?.toInt() ?? int.tryParse('${r['doc_id']}') ?? 0,
      kind: r['kind'] == 'lump' ? 'lump' : 'staged',
      items: <SchedItem>[if (raw is List) for (final Object? x in raw) if (x is Map) SchedItem.fromJson(x)]
        ..sort((SchedItem a, SchedItem b) => a.date != b.date ? a.date.compareTo(b.date) : a.id.compareTo(b.id)),
      note: r['note'] as String?,
    );
  }
}

/// یک پرداخت واقعی روی یک فاکتور (به ارز فاکتور، ده‌هزارم واحد)
class SchedPay {
  final String date;
  final int q4;
  final String source; // stl | xch | legacy
  final String title; // «پرداخت از طریق صراف …»، «شناسنامهٔ پ-…»، «پرداخت روش قدیم»
  final String? exchanger;
  final String? holder; // صاحب حساب مقصد (فهرست صراف)
  final String? account;
  final String? party; // طرف‌حساب اصلی (وقتی حساب به نام دیگری است)
  final String? refUid; // شناسنامه / حرکت صراف
  final String? legacy; // جدول:شناسه
  const SchedPay({required this.date, required this.q4, required this.source, required this.title,
      this.exchanger, this.holder, this.account, this.party, this.refUid, this.legacy});
}

/// بخشی از یک پرداخت که روی یک سررسید نشسته است
class SchedPiece {
  final SchedPay pay;
  final int q4;
  const SchedPiece(this.pay, this.q4);
}

class SchedItemState {
  final SchedItem item;
  final int amount4;
  final List<SchedPiece> pieces = <SchedPiece>[];
  SchedItemState(this.item) : amount4 = stlQ4(item.amount);
  int get paid4 => pieces.fold<int>(0, (int s, SchedPiece p) => s + p.q4);
  int get open4 => amount4 - paid4 < 0 ? 0 : amount4 - paid4;
}

class DocSchedState {
  final DocSchedule schedule;
  final StlDoc doc;
  final List<SchedItemState> items;
  final List<SchedPiece> unscheduled; // پرداختِ بیش از جمع سررسیدها (یا فاکتور بدون برنامه)
  const DocSchedState(this.schedule, this.doc, this.items, this.unscheduled);
  int get scheduled4 => items.fold<int>(0, (int s, SchedItemState i) => s + i.amount4);
  int get open4 => items.fold<int>(0, (int s, SchedItemState i) => s + i.open4);
}

/// خالص: نشاندن پرداخت‌ها روی سررسیدها. ردیف قدیمیِ پرداخت‌شده اول روی سررسید انتقال‌یافتهٔ خودش؛ بقیه به ترتیب تاریخ پرداخت
/// روی قدیمی‌ترین سررسید باز (اگر پرداختی دو سررسید را بپوشاند روی هر دو ثبت می‌شود).
(List<SchedItemState>, List<SchedPiece>) schedAttach(List<SchedItem> items, List<SchedPay> pays) {
  final List<SchedItemState> st = <SchedItemState>[for (final SchedItem i in items) SchedItemState(i)]
    ..sort((SchedItemState a, SchedItemState b) =>
        a.item.date != b.item.date ? a.item.date.compareTo(b.item.date) : a.item.id.compareTo(b.item.id));
  final List<SchedPiece> over = <SchedPiece>[];
  final List<(SchedPay, int)> rest = <(SchedPay, int)>[];
  for (final SchedPay p in pays) {
    int left = p.q4;
    if (p.legacy != null) {
      for (final SchedItemState s in st) {
        if (s.item.legacy == p.legacy && s.open4 > 0) {
          final int t = left < s.open4 ? left : s.open4;
          s.pieces.add(SchedPiece(p, t));
          left -= t;
          break;
        }
      }
    }
    if (left > 0) rest.add((p, left));
  }
  rest.sort(((SchedPay, int) a, (SchedPay, int) b) => a.$1.date.compareTo(b.$1.date));
  for (final (SchedPay p, int q) in rest) {
    int left = q;
    for (final SchedItemState s in st) {
      if (left <= 0) break;
      final int open = s.open4;
      if (open <= 0) continue;
      final int t = left < open ? left : open;
      s.pieces.add(SchedPiece(p, t));
      left -= t;
    }
    if (left > 0) over.add(SchedPiece(p, left));
  }
  return (st, over);
}

/// ردیف‌های روش قدیم هر فاکتور (همهٔ ردیف‌ها، پرداخت‌شده یا نه) با مبلغ به ارز فاکتور
class LegacyRow {
  final String table;
  final int id;
  final String date;
  final int q4;
  final bool paid;
  final String? chequeNo, bank;
  const LegacyRow(this.table, this.id, this.date, this.q4, this.paid, this.chequeNo, this.bank);
  String get ref => '$table:$id';
}

double _n(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

bool _legacyCounts(String table, String? type, String? staged) {
  if (type == 'mixed') return true;
  if (table.endsWith('lump_tx')) return type == 'lump';
  if (type != 'staged') return false;
  return table.endsWith('credit_inst') ? staged == 'credit' : staged == 'cheque';
}

/// key (p<id>/s<id>) ⇒ ردیف‌های روش قدیم؛ و نوع پرداخت سربرگ (lump ⇒ یکجا)
Future<(Map<String, List<LegacyRow>>, Map<String, String>)> loadLegacyRows(Map<String, StlDoc> docs, {DatabaseExecutor? db}) async {
  final DatabaseExecutor d = db ?? await AppDb.I.db;
  final int mult = stlRialPerStored;
  final Map<String, List<LegacyRow>> out = <String, List<LegacyRow>>{};
  final Map<String, String> types = <String, String>{};
  const List<(String, String, String, String, String, String)> src = <(String, String, String, String, String, String)>[
    ('lump_tx', 'payments', 'payment_id', 'purchase_id', 'pay_type', 'purchase'),
    ('credit_inst', 'payments', 'payment_id', 'purchase_id', 'pay_type', 'purchase'),
    ('cheque_inst', 'payments', 'payment_id', 'purchase_id', 'pay_type', 'purchase'),
    ('receipt_lump_tx', 'receipts', 'receipt_id', 'sale_id', 'recv_type', 'sale'),
    ('receipt_credit_inst', 'receipts', 'receipt_id', 'sale_id', 'recv_type', 'sale'),
    ('receipt_cheque_inst', 'receipts', 'receipt_id', 'sale_id', 'recv_type', 'sale'),
  ];
  for (final (String tx, String h, String fk, String docCol, String typeCol, String t) in src) {
    final bool lump = tx.endsWith('lump_tx');
    final bool cheque = tx.endsWith('cheque_inst');
    final String dateCol = lump ? 'x.date' : 'x.due_date';
    final String chq = cheque ? 'x.cheque_no AS cno, x.bank_name AS bank' : 'NULL AS cno, NULL AS bank';
    List<Map<String, Object?>> rows;
    try {
      rows = await d.rawQuery('SELECT x.id AS id, h.$docCol AS doc, h.$typeCol AS tp, h.staged_type AS st, x.amount AS amount, $dateCol AS dt, '
          'x.paid AS paid, x.ccy AS ccy, x.ccy_amount AS ca, x.doc_ccy_amount AS dca, $chq FROM $tx x JOIN $h h ON h.id = x.$fk');
    } catch (_) {
      try {
        rows = await d.rawQuery('SELECT x.id AS id, h.$docCol AS doc, h.$typeCol AS tp, h.staged_type AS st, x.amount AS amount, $dateCol AS dt, '
            'x.paid AS paid, x.ccy AS ccy, x.ccy_amount AS ca, $chq FROM $tx x JOIN $h h ON h.id = x.$fk');
      } catch (_) {
        continue;
      }
    }
    for (final Map<String, Object?> r in rows) {
      final String k = stlDocKey(t, (r['doc'] as num?)?.toInt() ?? 0);
      final StlDoc? doc = docs[k];
      if (doc == null || !_legacyCounts(tx, r['tp'] as String?, r['st'] as String?)) continue;
      types[k] = '${r['tp'] ?? ''}';
      final String lc = '${r['ccy'] ?? 'IRR'}'.toUpperCase();
      final int q4;
      if (doc.ccy == 'IRR') {
        q4 = stlQ4(_n(r['amount']) * mult);
      } else if (lc == doc.ccy && r['ca'] != null) {
        q4 = stlQ4(_n(r['ca']));
      } else if (_n(r['dca']) > 0) {
        q4 = stlQ4(_n(r['dca']));
      } else {
        q4 = stlQ4(_n(r['amount']) * mult / doc.rate);
      }
      final String dt = '${r['dt'] ?? ''}';
      (out[k] ??= <LegacyRow>[]).add(LegacyRow(tx, (r['id'] as num).toInt(), dt.length >= 10 ? dt.substring(0, 10) : dt, q4,
          ((r['paid'] as num?) ?? 0) == 1, r['cno'] as String?, r['bank'] as String?));
    }
  }
  return (out, types);
}

/// برنامهٔ ساخته‌شده از ردیف‌های روش قدیم (همهٔ ردیف‌ها، تا پرداخت‌شده‌ها روی سررسید خودشان بنشینند)
DocSchedule scheduleFromLegacy(StlDoc doc, List<LegacyRow> rows, String? payType) => DocSchedule(
      docType: doc.t,
      docId: doc.id,
      kind: payType == 'lump' && rows.length <= 1 ? 'lump' : 'staged',
      fromLegacy: true,
      items: <SchedItem>[
        for (final LegacyRow r in rows)
          SchedItem(
            id: 'lg-${r.table.replaceAll('_', '-')}-${r.id}',
            date: r.date,
            amount: r.q4 / kQ,
            legacy: r.ref,
            cheque: (r.chequeNo ?? '').isEmpty ? null : SchedCheque(no: r.chequeNo!, bank: r.bank ?? ''),
          ),
      ]..sort((SchedItem a, SchedItem b) => a.date.compareTo(b.date)),
    );

/// همهٔ برنامه‌های ذخیره‌شده (key ⇒ برنامه)
Future<Map<String, DocSchedule>> loadSavedSchedules() async {
  final Map<String, DocSchedule> out = <String, DocSchedule>{};
  try {
    if (!await EntityStore.I.isVisible(kSchedEntity)) return out;
    for (final Map<String, dynamic> r in await EntityStore.I.list(kSchedEntity)) {
      final DocSchedule s = DocSchedule.fromRow(r);
      if (s.docId > 0) out[s.key] = s;
    }
  } catch (_) {/* سرور هنوز این بخش را ندارد */}
  return out;
}

/// پرداخت‌های واقعی هر فاکتور با جزئیات (شناسنامه‌ها، حرکت‌های صراف روی فاکتور، ردیف‌های پرداخت‌شدهٔ روش قدیم)
Map<String, List<SchedPay>> schedPayments(StlState st, Map<String, List<LegacyRow>> legacy, Map<String, Map<String, dynamic>> batchLines) {
  final Map<String, List<SchedPay>> out = <String, List<SchedPay>>{};
  final Map<String, Settlement> byUid = <String, Settlement>{for (final Settlement s in st.stls) s.uid: s};
  SchedPay fromStl(Settlement? s, String uid, String lid, int q4, String date) {
    StlLeg? leg;
    for (final StlLeg l in s?.legs ?? const <StlLeg>[]) {
      if (l.lid == lid) leg = l;
    }
    leg ??= (s?.legs.isNotEmpty ?? false) ? s!.legs.first : null;
    final Map<String, dynamic>? line = s?.batchLineUid == null ? null : batchLines[s!.batchLineUid!];
    final String? ex = leg?.isXch == true ? leg!.exchanger : null;
    final String how = leg == null
        ? 'شناسنامه'
        : (leg.isXch ? 'از طریق صراف «${leg.exchanger}»' : (leg.isCheque ? 'چک ${leg.cheque?['no'] ?? ''}' : 'مستقیم'));
    return SchedPay(
      date: date.isEmpty ? (s?.date ?? '') : date,
      q4: q4,
      source: 'stl',
      title: '${s == null ? 'شناسنامه' : s.label} — $how',
      exchanger: ex,
      holder: line?['holder'] as String?,
      account: line?['account'] as String?,
      party: s?.party,
      refUid: uid,
    );
  }

  st.match.docs.forEach((String k, StlDocRes d) {
    final StlDoc? doc = st.docs[k];
    if (doc == null || doc.isLoan) return;
    for (final StlBy b in d.by) {
      (out[k] ??= <SchedPay>[]).add(fromStl(byUid[b.uid], b.uid, b.lid, b.q4, b.date));
    }
    for (final StlCons c in d.cons) {
      final Settlement? s = byUid[c.uid];
      (out[k] ??= <SchedPay>[]).add(fromStl(s, c.uid, '', c.q4, s?.date ?? doc.date));
    }
  });
  for (final XchMove m in st.xmoves) {
    if (!m.isSettle || m.docId == null) continue;
    final String k = stlDocKey(m.docType == 'sale' ? 'sale' : 'purchase', m.docId!);
    if (st.docs[k] == null) continue;
    (out[k] ??= <SchedPay>[]).add(SchedPay(
      date: m.date,
      q4: stlQ4(m.amountCcy),
      source: 'xch',
      title: m.kind == 'cust_paid' ? 'مشتری به صراف «${m.exchanger}» پرداخت کرد' : 'صراف «${m.exchanger}» به فروشنده پرداخت کرد',
      exchanger: m.exchanger,
      party: m.party,
      refUid: m.uid,
    ));
  }
  legacy.forEach((String k, List<LegacyRow> rows) {
    for (final LegacyRow r in rows) {
      if (!r.paid) continue;
      (out[k] ??= <SchedPay>[]).add(SchedPay(
        date: r.date,
        q4: r.q4,
        source: 'legacy',
        title: r.table.endsWith('cheque_inst') ? 'چک ${r.chequeNo ?? ''} (روش قدیم)' : 'پرداخت ثبت‌شده به روش قدیم',
        legacy: r.ref,
      ));
    }
  });
  return out;
}

/// ردیف‌های همهٔ فهرست‌های صراف (line_uid ⇒ ردیف)
Future<Map<String, Map<String, dynamic>>> loadBatchLines() async {
  final Map<String, Map<String, dynamic>> out = <String, Map<String, dynamic>>{};
  try {
    if (!await EntityStore.I.isVisible('payment_batches')) return out;
    for (final Map<String, dynamic> b in await EntityStore.I.list('payment_batches')) {
      Object? raw = b['lines'];
      if (raw is String) raw = jsonDecode(raw);
      if (raw is! List) continue;
      for (final Object? l in raw) {
        if (l is Map) out['${l['line_uid']}'] = <String, dynamic>{...l.cast<String, dynamic>(), '_agent': b['agent'], '_batch': b['uid']};
      }
    }
  } catch (_) {}
  return out;
}

/// وضعیت سررسید همهٔ فاکتورهای دارای برنامه (ذخیره‌شده یا انتقال‌یافته از روش قدیم)
Future<Map<String, DocSchedState>> loadSchedStates({StlState? state}) async {
  final StlState st = state ?? await loadStlState();
  final Map<String, DocSchedule> saved = await loadSavedSchedules();
  final (Map<String, List<LegacyRow>> legacy, Map<String, String> types) = await loadLegacyRows(st.docs);
  final Map<String, List<SchedPay>> pays = schedPayments(st, legacy, await loadBatchLines());
  final Map<String, DocSchedState> out = <String, DocSchedState>{};
  final Set<String> keys = <String>{...saved.keys, ...legacy.keys};
  for (final String k in keys) {
    final StlDoc? doc = st.docs[k];
    if (doc == null) continue;
    final DocSchedule s = saved[k] ?? scheduleFromLegacy(doc, legacy[k]!, types[k]);
    final (List<SchedItemState> items, List<SchedPiece> over) = schedAttach(s.items, pays[k] ?? const <SchedPay>[]);
    out[k] = DocSchedState(s, doc, items, over);
  }
  return out;
}

/// وضعیت سررسید یک فاکتور (برنامهٔ خالی اگر هیچ برنامه/ردیف قدیمی نباشد)
Future<DocSchedState?> loadSchedState(String docType, int docId) async {
  final StlState st = await loadStlState();
  final String k = stlDocKey(docType, docId);
  final StlDoc? doc = st.docs[k];
  if (doc == null) return null;
  final Map<String, DocSchedState> all = await loadSchedStates(state: st);
  if (all[k] != null) return all[k];
  final DocSchedule empty = DocSchedule(docType: docType, docId: docId, kind: 'lump', items: const <SchedItem>[]);
  final (Map<String, List<LegacyRow>> legacy, _) = await loadLegacyRows(<String, StlDoc>{k: doc});
  final (List<SchedItemState> items, List<SchedPiece> over) =
      schedAttach(const <SchedItem>[], schedPayments(st, legacy, await loadBatchLines())[k] ?? const <SchedPay>[]);
  return DocSchedState(empty, doc, items, over);
}

/// شناسهٔ عددی ثابت یک سررسید (برای اعلان و کلید فهرست)
int schedItemNum(String docKey, String itemId) {
  final List<int> b = md5.convert(utf8.encode('$docKey:$itemId')).bytes;
  return ((b[0] << 23) | (b[1] << 15) | (b[2] << 7) | (b[3] >> 1)) & 0x3fffffff;
}

/// سررسیدهای باز همهٔ فاکتورها برای صفحهٔ سررسید، یادآور و خانه (مبلغ = ماندهٔ باز به واحد ذخیره؛ ارزی ⇒ معادل ریالی با نرخ فاکتور)
Future<List<DueItem>> loadScheduleDues({Map<String, DocSchedState>? states}) async {
  final Map<String, DocSchedState> all = states ?? await loadSchedStates();
  final int mult = stlRialPerStored;
  final List<DueItem> out = <DueItem>[];
  final Map<String, String> goods = await loadDocGoods(all.keys); // v99
  for (final DocSchedState s in all.values) {
    final StlDoc d = s.doc;
    for (final SchedItemState i in s.items) {
      if (i.open4 <= 0) continue;
      final double openCcy = i.open4 / kQ;
      final double stored = d.ccy == 'IRR' ? openCcy / mult : openCcy * d.rate / mult;
      if (stored < 0.5 && d.ccy == 'IRR') continue;
      final DateTime? dt = DateTime.tryParse(i.item.date);
      if (dt == null) continue;
      out.add(DueItem(
        table: kSchedEntity,
        id: schedItemNum(s.schedule.key, i.item.id),
        receivable: d.t == 'sale',
        kind: i.item.cheque != null ? 'چک' : (s.schedule.kind == 'lump' ? 'یکجا' : 'قسط'),
        party: partyKey(d.party),
        label: d.label,
        ref: i.item.cheque?.no,
        bank: i.item.cheque?.bank,
        amount: stored,
        date: dt,
        paid: false,
        docType: d.t,
        docId: d.id,
        ccy: d.ccy,
        ccyAmount: d.ccy == 'IRR' ? null : openCcy,
        fxRate: d.ccy == 'IRR' ? null : d.rate,
        batchReduced: i.paid4 > 0,
        originalAmount: d.ccy == 'IRR' ? i.amount4 / kQ / mult : i.amount4 / kQ,
        itemId: i.item.id,
        goods: goods[s.schedule.key],
      ));
    }
  }
  return out;
}

/// v99: یک سررسید باز طرف‌حساب برای ترتیب نشستن پرداخت (بخش بدون سررسید فاکتور هم یک ردیف است)
class DueSlot {
  final StlDoc doc;
  final String date; // تاریخ سررسید؛ فاکتور بدون برنامه ⇒ تاریخ فاکتور
  final String? itemId; // null ⇒ بخش بدون سررسید
  final int open4;
  const DueSlot(this.doc, this.date, this.itemId, this.open4);
  String get docKey => doc.key;
}

/// v99: سررسیدهای باز فاکتورهای یک طرف‌حساب (همان ارز و جهت، فاکتورهای تا تاریخ پرداخت). سقف هر فاکتور = ماندهٔ واقعی آن.
List<DueSlot> partyDueSlots(StlState st, Map<String, DocSchedState> sched,
    {required String party, required String ccy, required String dir, required String date}) {
  final String side = dir == 'recv' ? 'sale' : 'purchase';
  final String pk = xchPartyKey(party);
  final List<DueSlot> out = <DueSlot>[];
  for (final StlDoc d in st.docs.values) {
    if (d.isLoan || d.t != side || d.ccy != ccy || xchPartyKey(d.party) != pk || d.date.compareTo(date) > 0) continue;
    int open = st.match.docs[d.key]?.open4 ?? 0;
    if (open <= 0) continue;
    final DocSchedState? s = sched[d.key];
    final List<SchedItemState> items = s?.items ?? const <SchedItemState>[];
    for (final SchedItemState i in items) {
      if (open <= 0) break;
      if (i.open4 <= 0) continue;
      final int t = i.open4 < open ? i.open4 : open;
      out.add(DueSlot(d, i.item.date, i.item.id, t));
      open -= t;
    }
    if (open > 0) out.add(DueSlot(d, items.isEmpty ? d.date : items.last.item.date, null, open));
  }
  return out;
}

/// v99: نتیجهٔ ترتیب: سهم هر فاکتور (به ترتیب نشستن) یا چند سررسید هم‌تاریخِ پستهٔ هم‌تاریخ که حسابدار باید یکی را انتخاب کند
class DueAlloc {
  final List<(String, int)> alloc; // (کلید فاکتور، سهم)
  final List<DueSlot>? tie; // سررسیدهای هم‌رتبه (فاکتورهای مختلف) که پرداخت همه‌شان را نمی‌پوشاند
  const DueAlloc(this.alloc, this.tie);
}

/// v99: نشاندن پرداخت روی نزدیک‌ترین سررسید باز: ترتیب تاریخ سررسید، سپس تاریخ خرید/فروش پسته (قدیمی‌تر اول).
/// اگر چند فاکتور با تاریخ سررسید و تاریخ پستهٔ یکسان باشند و پرداخت همه را نپوشاند ⇒ tie (انتخاب حسابدار).
/// [first] = کلید فاکتورهایی که حسابدار به ترتیب جلو انداخته است. باقی‌مانده بیش از سررسیدها علی‌الحساب می‌ماند.
DueAlloc dueAllocate(List<DueSlot> slots, int amt4, {List<String> first = const <String>[]}) {
  int rank(DueSlot s) {
    final int i = first.indexOf(s.docKey);
    return i < 0 ? first.length : i;
  }

  final List<DueSlot> c = <DueSlot>[...slots]..sort((DueSlot a, DueSlot b) {
      int x = a.date.compareTo(b.date);
      if (x != 0) return x;
      x = a.doc.date.compareTo(b.doc.date);
      if (x != 0) return x;
      x = rank(a).compareTo(rank(b));
      if (x != 0) return x;
      x = a.doc.id.compareTo(b.doc.id);
      if (x != 0) return x;
      return slots.indexOf(a).compareTo(slots.indexOf(b));
    });
  final Map<String, int> per = <String, int>{};
  int left = amt4;
  int g = 0;
  while (g < c.length && left > 0) {
    int e = g;
    while (e < c.length && c[e].date == c[g].date && c[e].doc.date == c[g].doc.date) {
      e++;
    }
    final List<DueSlot> grp = c.sublist(g, e);
    int i = 0;
    while (i < grp.length && left > 0 && first.contains(grp[i].docKey)) {
      final int t = left < grp[i].open4 ? left : grp[i].open4;
      per[grp[i].docKey] = (per[grp[i].docKey] ?? 0) + t;
      left -= t;
      i++;
    }
    final List<DueSlot> rest = grp.sublist(i);
    final int restSum = rest.fold<int>(0, (int s, DueSlot x) => s + x.open4);
    if (left > 0 && left < restSum && rest.map((DueSlot x) => x.docKey).toSet().length > 1) {
      return DueAlloc(<(String, int)>[for (final MapEntry<String, int> m in per.entries) (m.key, m.value)], rest);
    }
    for (final DueSlot s in rest) {
      if (left <= 0) break;
      final int t = left < s.open4 ? left : s.open4;
      per[s.docKey] = (per[s.docKey] ?? 0) + t;
      left -= t;
    }
    g = e;
  }
  return DueAlloc(<(String, int)>[for (final MapEntry<String, int> m in per.entries) (m.key, m.value)], null);
}

/// v99: شرح پستهٔ هر فاکتور (کلید p<id>/s<id> ⇒ «پسته اکبری • کد ۱۲ • ۵۰۰ کیلو • خرید ۱۴۰۵/۰۹/۰۱»). بدون قیمت.
Future<Map<String, String>> loadDocGoods(Iterable<String> keys, {DatabaseExecutor? db}) async {
  final Map<String, String> out = <String, String>{};
  final Set<int> pIds = <int>{}, sIds = <int>{};
  for (final String k in keys) {
    final int? id = k.length > 1 ? int.tryParse(k.substring(1)) : null;
    if (id == null) continue;
    if (k.startsWith('p')) pIds.add(id);
    if (k.startsWith('s')) sIds.add(id);
  }
  if (pIds.isEmpty && sIds.isEmpty) return out;
  final DatabaseExecutor d = db ?? await AppDb.I.db;
  String kg(Object? v) => '${faNum(_n(v), dec: 1)} کیلو';
  String jd(Object? v) {
    try {
      return jalaliDate('${v ?? ''}');
    } catch (_) {
      return '${v ?? ''}';
    }
  }
  if (pIds.isNotEmpty) {
    try {
      for (final Map<String, Object?> r in await d.rawQuery(
          'SELECT id, code, type_name, net_weight, date FROM purchases WHERE id IN (${pIds.join(',')})')) {
        final String code = '${r['code'] ?? ''}';
        out['p${r['id']}'] = <String>[
          'پسته ${r['type_name'] ?? ''}'.trim(),
          if (code.isNotEmpty) 'کد $code',
          kg(r['net_weight']),
          'خرید ${jd(r['date'])}',
        ].join(' • ');
      }
    } catch (_) {}
  }
  if (sIds.isNotEmpty) {
    try {
      final Map<int, List<String>> types = <int, List<String>>{};
      for (final Map<String, Object?> r in await d.rawQuery(
          'SELECT si.sale_id AS sid, p.type_name AS tn, p.code AS code, SUM(si.weight) AS w FROM sale_items si '
          'LEFT JOIN purchases p ON p.id = si.purchase_id WHERE si.sale_id IN (${sIds.join(',')}) '
          'GROUP BY si.sale_id, si.purchase_id ORDER BY si.sale_id, si.purchase_id')) {
        final String code = '${r['code'] ?? ''}';
        (types[(r['sid'] as num).toInt()] ??= <String>[])
            .add('${r['tn'] ?? 'پسته'}${code.isEmpty ? '' : ' (کد $code)'} ${kg(r['w'])}');
      }
      for (final Map<String, Object?> r
          in await d.rawQuery('SELECT id, net_weight, date FROM sales WHERE id IN (${sIds.join(',')})')) {
        final int id = (r['id'] as num).toInt();
        out['s$id'] = <String>[
          if ((types[id] ?? const <String>[]).isNotEmpty) 'پسته ${types[id]!.join('، ')}' else kg(r['net_weight']),
          'فروش ${jd(r['date'])}',
        ].join(' • ');
      }
    } catch (_) {}
  }
  return out;
}

/// ذخیرهٔ برنامه (همیشه با شناسهٔ ثابت فاکتور؛ برنامهٔ خالی = بدون سررسید، رکورد حذف نمی‌شود)
Future<void> saveSchedule(DocSchedule s) async {
  await EntityStore.I.save(
      kSchedEntity,
      <String, dynamic>{
        'doc_type': s.docType,
        'doc_id': s.docId,
        'kind': s.kind,
        'items': <Map<String, dynamic>>[for (final SchedItem i in s.items) i.toJson()],
        'note': s.note,
      },
      uid: s.uid);
}
