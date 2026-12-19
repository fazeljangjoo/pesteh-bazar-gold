import 'dart:io';

import 'package:flutter/material.dart';

import 'charts.dart';
import 'db.dart';
import 'excel_io.dart';
import 'guide.dart'; // v127: راهنما
import 'lot_print.dart' show lotWho;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'processing_ui.dart' show ProcessingStore, kProcPaid, kProcInternal;
import 'utils.dart';
import 'warehouse_ui.dart';
import 'widgets.dart';

/// T01.5 → v101: گزارش انبار = فقط «گردش انبار» (گزارش‌های «موجودی» و «ترکیب» حذف شدند؛ موجودی هر انبار در خود صفحهٔ انبار است).
/// داده از سرور (reports.stock_ledger، بدون تغییر سرور)؛ نام فروشنده / نام لات / خریدار / فراوری‌کننده از جدول‌های محلی.
/// v101: نام‌های دقیق نوع حرکت (همهٔ kindهای واقعی stock_moves سرور)، ستون ورود/خروج جدا، جمع به تفکیک نوع حرکت،
/// فیلتر نوع حرکت و جستجو، خروجی PDF (راست‌به‌چپ) و اکسل (برگهٔ راست‌به‌چپ). بدون هیچ قیمتی.

double _n(Map<String, dynamic>? p, String k) {
  final v = p?[k];
  return v is num ? v.toDouble() : 0;
}

Map<String, dynamic>? _m(Map<String, dynamic>? p, String k) {
  final v = p?[k];
  return v is Map ? Map<String, dynamic>.from(v) : null;
}

List<Map<String, dynamic>> _listOf(Map<String, dynamic>? p, String k) {
  final out = <Map<String, dynamic>>[];
  final raw = p?[k];
  if (raw is List) {
    for (final x in raw) {
      if (x is Map) out.add(Map<String, dynamic>.from(x));
    }
  }
  return out;
}

/// v101: نام فارسی هر نوع حرکت انبار، مطابق kindهای واقعی سرور (stock.php، processing.php، consignment_out.php، stock_count.php).
/// [docType] برای تفکیک «اصلاح» (انبارگردانی / تطبیق سیستمی) و ورود/خروج امانی در فراوری امانی؛ [procDir] جهت سفارش فراوری.
String stockMoveLabel(String kind, {String docType = '', String procDir = ''}) {
  switch (kind) {
    case 'purchase':
      return 'ورود خرید';
    case 'mix_in':
      return 'ورود لات کوت‌ریزی';
    case 'mix_out':
      return 'مصرف در کوت‌ریزی';
    case 'sale':
      return 'خروج فروش';
    case 'adjust':
      return docType == 'count' ? 'اصلاح انبارگردانی' : 'تطبیق مانده (اصلاح سیستمی)';
    case 'transfer_in':
      return 'انتقال بین انبارها — ورود';
    case 'transfer_out':
      return 'انتقال بین انبارها — خروج';
    case 'sep_in':
      return 'ورود محصول جداسازی';
    case 'sep_out':
      return 'مصرف در جداسازی';
    case 'return_out':
      return 'برگشت از خرید (خروج)';
    case 'return_in':
      return 'برگشت از فروش (ورود)';
    case 'consign_in':
      return docType == 'proc' ? 'ورود پستهٔ فراوری امانی (مال دیگران)' : 'ورود امانی دریافتی (مال دیگران)';
    case 'consign_out':
      return docType == 'proc' ? 'تحویل فراوری امانی به صاحب کالا' : 'برگشت امانی دریافتی به صاحب کالا';
    case 'proc_out':
      if (procDir == kProcPaid) return 'ارسال برای برون‌سپاری';
      if (procDir == kProcInternal) return 'ورود به فراوری (کارگاه داخلی)';
      return 'مصرف در فراوری';
    case 'proc_in':
      if (procDir == kProcPaid) return 'دریافت خروجی برون‌سپاری';
      return 'ورود خروجی فراوری';
    case 'crack_out':
      return 'مصرف در خط شکست';
    case 'crack_in':
      return 'ورود خروجی خط شکست';
    case 'consignee_out':
      return 'ارسال امانی به امانت‌گیرنده';
    case 'consignee_in':
      return 'ورود به انبار «نزد امانت‌گیرندگان»';
    case 'consignee_ret_out':
      return 'برگشت از امانت‌گیرنده — خروج از انبار امانت‌گیرندگان';
    case 'consignee_ret_in':
      return 'برگشت امانی ارسالی به انبار';
    default:
      return kind;
  }
}

/// نام‌های محلی برای ردیف‌های گردش: لات (فروشنده / نام لات)، خریدار فروش، طرف برگشت، فراوری‌کننده.
class _Names {
  final Map<int, Map<String, dynamic>> lots;
  final Map<int, String> buyers, sret, pret;
  final Map<int, Map<String, dynamic>> procs;
  const _Names(this.lots, this.buyers, this.sret, this.pret, this.procs);
  static const _Names empty = _Names(<int, Map<String, dynamic>>{}, <int, String>{}, <int, String>{}, <int, String>{}, <int, Map<String, dynamic>>{});

  static Future<_Names> load(List<Map<String, dynamic>> rows) async {
    final Set<int> lotIds = <int>{}, sales = <int>{}, sr = <int>{}, pr = <int>{};
    for (final Map<String, dynamic> r in rows) {
      lotIds.add(_n(r, 'lot_id').toInt());
      final int doc = _n(r, 'doc_id').toInt();
      switch ('${r['doc_type']}') {
        case 'sale':
          sales.add(doc);
        case 'sreturn':
          sr.add(doc);
        case 'preturn':
          pr.add(doc);
      }
    }
    final d = await AppDb.I.db;
    Future<List<Map<String, Object?>>> q(String sql, Set<int> ids) async {
      if (ids.isEmpty) return const <Map<String, Object?>>[];
      final List<Map<String, Object?>> out = <Map<String, Object?>>[];
      final List<int> all = ids.toList();
      for (int i = 0; i < all.length; i += 400) {
        final List<int> part = all.sublist(i, i + 400 > all.length ? all.length : i + 400);
        try {
          out.addAll(await d.rawQuery(sql.replaceFirst('?', List<String>.filled(part.length, '?').join(',')), part));
        } catch (_) {/* جدول در نسخه‌های قدیمی نیست ⇒ بدون نام */}
      }
      return out;
    }

    final Map<int, Map<String, dynamic>> lots = <int, Map<String, dynamic>>{
      for (final Map<String, Object?> r in await q('SELECT id, code, seller, type_name, is_mix FROM purchases WHERE id IN (?)', lotIds))
        (r['id'] as num).toInt(): Map<String, dynamic>.from(r),
    };
    String s(Object? v) => '${v ?? ''}'.trim();
    final Map<int, String> buyers = <int, String>{
      for (final Map<String, Object?> r in await q('SELECT id, buyer FROM sales WHERE id IN (?)', sales)) (r['id'] as num).toInt(): s(r['buyer']),
    };
    final Map<int, String> sret = <int, String>{
      for (final Map<String, Object?> r in await q('SELECT id, party FROM sale_returns WHERE id IN (?)', sr)) (r['id'] as num).toInt(): s(r['party']),
    };
    final Map<int, String> pret = <int, String>{
      for (final Map<String, Object?> r in await q('SELECT id, party FROM purchase_returns WHERE id IN (?)', pr)) (r['id'] as num).toInt(): s(r['party']),
    };
    final Map<int, Map<String, dynamic>> procs = <int, Map<String, dynamic>>{};
    try {
      for (final Map<String, dynamic> o in await ProcessingStore.cachedList()) {
        if (o['id'] is num) procs[(o['id'] as num).toInt()] = o;
      }
    } catch (_) {}
    return _Names(lots, buyers, sret, pret, procs);
  }

  String procDir(Map<String, dynamic> r) => '${r['doc_type']}' == 'proc' ? '${procs[_n(r, 'doc_id').toInt()]?['direction'] ?? ''}' : '';

  /// فروشنده یا نام لات.
  String who(Map<String, dynamic> r) {
    final Map<String, dynamic>? l = lots[_n(r, 'lot_id').toInt()];
    if (l == null) return '${r['type_name'] ?? ''}';
    return lotWho(l);
  }

  /// طرف حساب حرکت: خریدار (فروش)، طرف برگشت، فراوری‌کننده / صاحب کالا؛ خرید ⇒ فروشنده.
  String party(Map<String, dynamic> r) {
    final int doc = _n(r, 'doc_id').toInt();
    switch ('${r['doc_type']}') {
      case 'sale':
        final String b = buyers[doc] ?? '';
        return b.isEmpty ? '' : 'خریدار: $b';
      case 'sreturn':
        final String b = sret[doc] ?? '';
        return b.isEmpty ? '' : 'خریدار: $b';
      case 'preturn':
        final String b = pret[doc] ?? '';
        return b.isEmpty ? '' : 'فروشنده: $b';
      case 'proc':
        final String p = '${procs[doc]?['party'] ?? ''}'.trim();
        if (p.isEmpty) return '';
        return procDir(r) == kProcPaid ? 'فراوری‌کننده: $p' : (procDir(r) == kProcInternal ? '' : 'صاحب کالا: $p');
      case 'purchase':
        final String sl = '${lots[_n(r, 'lot_id').toInt()]?['seller'] ?? ''}'.trim();
        return sl.isEmpty ? '' : 'فروشنده: $sl';
      default:
        return '';
    }
  }
}

class StockReportsScreen extends StatefulWidget {
  const StockReportsScreen({super.key});

  @override
  State<StockReportsScreen> createState() => _StockReportsScreenState();
}

class _StockReportsScreenState extends State<StockReportsScreen> {
  String? _wh;
  String? _ounce;
  String? _type;
  String? _kind; // v101: فیلتر نوع حرکت (سمت برنامه)
  DateTime? _from;
  DateTime? _to;
  String _query = '';
  bool _showRev = false; // v101: ردیف‌های اصلاحیِ ویرایش/حذف سند (خنثی) به‌طور پیش‌فرض پنهان
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _ledger;
  _Names _names = _Names.empty;
  Map<String, String> _whNames = <String, String>{};
  Map<String, String> _ounceNames = <String, String>{};
  List<WhOption> _whOpts = <WhOption>[];
  List<String> _types = <String>[];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final whNames = await StockLookup.warehouseNames();
      final ounces = await StockLookup.ounceCodes();
      final whOpts = await StockLookup.warehouses(includeInactive: true);
      final all = await AppDb.I.inventoryAll();
      final types = <String>{};
      for (final Map<String, dynamic> l in all) {
        final t = (l['type_name'] ?? '').toString();
        if (t.isNotEmpty) types.add(t);
      }
      if (!mounted) return;
      setState(() {
        _whNames = whNames;
        _ounceNames = ounces;
        _whOpts = whOpts;
        _types = types.toList()..sort();
      });
    } catch (_) {
      // فهرست‌ها اختیاری‌اند؛ گزارش بدونشان هم کار می‌کند
    }
    await _reload();
  }

  Map<String, dynamic> _filters() {
    final m = <String, dynamic>{};
    if (_wh != null) m['warehouse_uid'] = _wh;
    if (_ounce != null) m['ounce_uid'] = _ounce;
    if (_type != null) m['type_name'] = _type;
    return m;
  }

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _periodText() {
    final f = _from == null ? 'ابتدا' : jalaliDateFromDt(_from!);
    final t = _to == null ? 'امروز' : jalaliDateFromDt(_to!);
    return 'بازه: $f تا $t';
  }

  String _filterText() => <String>[
        _periodText(),
        'انبار: ${_wh == null ? 'همه' : _whLabel(_wh)}',
        if (_type != null) 'نوع پسته: $_type',
        if (_ounce != null) 'انس: ${_ounceNames[_ounce] ?? _ounce}',
        if (_kind != null) 'نوع حرکت: ${_kindNames()[_kind] ?? _kind}',
        if (_query.trim().isNotEmpty) 'جستجو: ${_query.trim()}',
      ].join('  •  ');

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final ledgerP = <String, dynamic>{..._filters()};
    if (_from != null) ledgerP['from'] = _iso(_from!);
    if (_to != null) ledgerP['to'] = _iso(_to!);
    try {
      final Map<String, dynamic> r = await StockApi.call('reports.stock_ledger', ledgerP);
      final _Names names = await _Names.load(_listOf(r, 'rows'));
      if (!mounted) return;
      setState(() {
        _ledger = r;
        _names = names;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _pick(bool isFrom) async {
    final d = await pickDate(context, initial: isFrom ? (_from ?? _to) : (_to ?? _from));
    if (d == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = d;
      } else {
        _to = d;
      }
    });
    await _reload();
  }

  String _whLabel(String? uid) {
    if (uid == null || uid.isEmpty) return '-';
    return _whNames[uid] ?? 'انبار نامشخص';
  }

  bool _isRev(Map<String, dynamic> r) => r['reversed'] == true || r['is_reversal'] == true;

  String _label(Map<String, dynamic> r) => stockMoveLabel('${r['kind'] ?? ''}', docType: '${r['doc_type'] ?? ''}', procDir: _names.procDir(r));

  /// کلید فیلتر نوع حرکت = برچسب فارسی (چند kind/docType با یک نام یکی می‌شوند).
  Map<String, String> _kindNames() {
    final Map<String, String> m = <String, String>{};
    for (final Map<String, dynamic> r in _listOf(_ledger, 'rows')) {
      final String l = _label(r);
      m[l] = l;
    }
    return m;
  }

  /// ردیف‌های نمایش/چاپ پس از فیلترهای سمت برنامه.
  List<Map<String, dynamic>> _visibleRows() {
    final String q = _query.trim().replaceAll('ي', 'ی').replaceAll('ك', 'ک').toLowerCase();
    return <Map<String, dynamic>>[
      for (final Map<String, dynamic> r in _listOf(_ledger, 'rows'))
        if ((_showRev || !_isRev(r)) &&
            (_kind == null || _label(r) == _kind) &&
            (q.isEmpty || toEnDigits('${r['lot_code'] ?? ''} ${_names.who(r)} ${_names.party(r)} ${r['type_name'] ?? ''}').toLowerCase().contains(toEnDigits(q))))
          r,
    ];
  }

  // ---------------- فیلترها ----------------

  Widget _dropdown(String label, String? value, List<DropdownMenuItem<String?>> items, ValueChanged<String?> onChanged, {double width = 160}) {
    return SizedBox(
      width: width,
      child: DropdownButtonFormField<String?>(
        value: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: items,
        onChanged: onChanged,
      ),
    );
  }

  Widget _filterBar(BuildContext context) {
    final whItems = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(value: null, child: Text('همه')),
      ..._whOpts.map((WhOption o) => DropdownMenuItem<String?>(value: o.uid, child: Text(o.name))),
    ];
    final ounceItems = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(value: null, child: Text('همه')),
      ..._ounceNames.entries.map((MapEntry<String, String> e) => DropdownMenuItem<String?>(value: e.key, child: Text(e.value))),
    ];
    final typeItems = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(value: null, child: Text('همه')),
      ..._types.map((String t) => DropdownMenuItem<String?>(value: t, child: Text(t))),
    ];
    final List<String> kinds = _kindNames().keys.toList()..sort();
    final kindItems = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(value: null, child: Text('همه')),
      ...kinds.map((String k) => DropdownMenuItem<String?>(value: k, child: Text(k, overflow: TextOverflow.ellipsis))),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Wrap(spacing: 8, runSpacing: 6, children: <Widget>[
          _dropdown('انبار', _wh, whItems, (String? v) {
            setState(() => _wh = v);
            _reload();
          }),
          _dropdown('نوع پسته', _type, typeItems, (String? v) {
            setState(() => _type = v);
            _reload();
          }),
          _dropdown('انس', _ounce, ounceItems, (String? v) {
            setState(() => _ounce = v);
            _reload();
          }, width: 120),
          _dropdown('نوع حرکت', kinds.contains(_kind) ? _kind : null, kindItems, (String? v) => setState(() => _kind = v), width: 230),
        ]),
        const SizedBox(height: 6),
        Row(children: <Widget>[
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pick(true),
              icon: const Icon(Icons.date_range_outlined, size: 18),
              label: Text(_from == null ? 'از تاریخ' : jalaliDateFromDt(_from!), overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pick(false),
              icon: const Icon(Icons.date_range_outlined, size: 18),
              label: Text(_to == null ? 'تا تاریخ' : jalaliDateFromDt(_to!), overflow: TextOverflow.ellipsis),
            ),
          ),
          if (_from != null || _to != null)
            IconButton(
              tooltip: 'پاک‌کردن بازهٔ تاریخ',
              icon: const Icon(Icons.clear),
              onPressed: () {
                setState(() {
                  _from = null;
                  _to = null;
                });
                _reload();
              },
            ),
        ]),
        const SizedBox(height: 6),
        TextField(
          decoration: const InputDecoration(
            isDense: true,
            prefixIcon: Icon(Icons.search),
            labelText: 'جستجو: فروشنده، نام لات، خریدار، فراوری‌کننده یا کد لات',
            border: OutlineInputBorder(),
          ),
          onChanged: (String v) => setState(() => _query = v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: _showRev,
          title: const Text('نمایش ردیف‌های اصلاحی (ویرایش یا حذف سند)', style: TextStyle(fontSize: 13)),
          subtitle: const Text('این ردیف‌ها همدیگر را خنثی می‌کنند و در جمع ورود و خروج نیستند', style: TextStyle(fontSize: 11)),
          onChanged: (bool v) => setState(() => _showRev = v),
        ),
      ]),
    );
  }

  // ---------------- گردش ----------------

  Widget _ledgerRow(Map<String, dynamic> r) {
    final kg = _n(r, 'kg');
    final bool rev = _isRev(r);
    final String who = _names.who(r), party = _names.party(r);
    final Color c = rev ? Colors.grey.shade600 : (kg < 0 ? Colors.red.shade700 : Colors.green.shade800);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text('${_label(r)}${rev ? '  •  (اصلاحی)' : ''}', style: TextStyle(fontWeight: FontWeight.w600, color: rev ? Colors.grey.shade600 : null)),
        subtitle: Text(<String>[
          '${jalaliDate((r['date'] ?? '').toString())}  •  کد ${(r['lot_code'] ?? '').toString().isEmpty ? '-' : r['lot_code']}  •  ${_whLabel(r['warehouse_uid']?.toString())}',
          if (who.isNotEmpty) '${(_names.lots[_n(r, 'lot_id').toInt()]?['is_mix'] ?? 0) == 0 ? 'فروشنده' : 'نام لات'}: $who${'${r['type_name'] ?? ''}'.isNotEmpty ? '  •  ${r['type_name']}' : ''}',
          if (party.isNotEmpty) party,
          'مانده پس از حرکت: ${faNum(_n(r, 'balance_kg'))} کیلو',
        ].join('\n')),
        isThreeLine: true,
        trailing: Text('${kg > 0 ? '+' : ''}${faNum(kg)}', style: TextStyle(color: c, fontWeight: FontWeight.w700)),
      ),
    );
  }

  /// جمع ورود/خروج هر نوع حرکت (بدون ردیف‌های اصلاحی).
  List<(String, double, double)> _byKind(List<Map<String, dynamic>> rows) {
    final Map<String, List<double>> m = <String, List<double>>{};
    for (final Map<String, dynamic> r in rows) {
      if (_isRev(r)) continue;
      final double kg = _n(r, 'kg');
      final List<double> v = m.putIfAbsent(_label(r), () => <double>[0, 0]);
      if (kg >= 0) {
        v[0] += kg;
      } else {
        v[1] += -kg;
      }
    }
    return <(String, double, double)>[for (final MapEntry<String, List<double>> e in m.entries) (e.key, e.value[0], e.value[1])]
      ..sort(((String, double, double) a, (String, double, double) b) => (b.$2 + b.$3).compareTo(a.$2 + a.$3));
  }

  Widget _ledgerBody(BuildContext context) {
    final l = _ledger;
    if (l == null) return const Center(child: CircularProgressIndicator());
    final op = _m(l, 'opening');
    final inn = _m(l, 'in');
    final out = _m(l, 'out');
    final cl = _m(l, 'closing');
    final rows = _visibleRows();
    final bool filtered = _kind != null || _query.trim().isNotEmpty;
    final List<(String, double, double)> byKind = _byKind(rows);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        ChartCard(
          title: 'خلاصهٔ گردش (کیلو)',
          subtitle: _periodText(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            infoRow('موجودی ابتدای دوره', faNum(_n(op, 'kg'))),
            infoRow('ورود', '+${faNum(_n(inn, 'kg'))}', valueColor: Colors.green.shade800),
            infoRow('خروج', '-${faNum(_n(out, 'kg'))}', valueColor: Colors.red.shade700),
            infoRow('موجودی پایان دوره', faNum(_n(cl, 'kg'))),
            infoRow('گونی کوچک / بزرگ (پایان دوره)', '${faNum(_n(cl, 'small_sacks'), dec: 0)} / ${faNum(_n(cl, 'large_sacks'), dec: 0)}'),
            if (filtered)
              const Text('جمع‌های بالا برای کل بازه و فیلترهای انبار/نوع/انس است؛ فیلتر نوع حرکت و جستجو فقط فهرست زیر را محدود می‌کند.',
                  style: TextStyle(fontSize: 11.5, color: Colors.black54)),
          ]),
        ),
        if (byKind.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                const Text('به تفکیک نوع حرکت (کیلو)', style: TextStyle(fontWeight: FontWeight.bold)),
                for (final (String k, double i, double o) in byKind)
                  infoRow(k, '${i > 1e-6 ? '+${faNum(i)}' : ''}${i > 1e-6 && o > 1e-6 ? '  /  ' : ''}${o > 1e-6 ? '-${faNum(o)}' : ''}',
                      valueColor: o > i ? Colors.red.shade700 : Colors.green.shade800),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (l['truncated'] == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('فقط ۲۰۰۰ حرکت اول فهرست شده؛ اعداد خلاصه کامل هستند. برای دیدن همه، بازهٔ تاریخ را کوتاه‌تر کنید.',
                style: TextStyle(color: Colors.orange.shade800, fontSize: 12)),
          ),
        if (rows.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('حرکتی در این بازه نیست'))),
        for (final Map<String, dynamic> r in rows) _ledgerRow(r),
      ],
    );
  }

  // ---------------- خروجی‌ها (PDF راست‌به‌چپ و اکسل) ----------------

  static const List<String> _heads = <String>[
    'ردیف', 'تاریخ', 'نوع حرکت', 'کد لات', 'فروشنده / نام لات', 'خریدار / طرف حساب', 'نوع پسته', 'انبار', 'ورود (کیلو)', 'خروج (کیلو)', 'گونی ک/ب', 'مانده (کیلو)',
  ];

  List<List<String>> _table() {
    final List<Map<String, dynamic>> rows = _visibleRows();
    return <List<String>>[
      for (int i = 0; i < rows.length; i++)
        () {
          final Map<String, dynamic> r = rows[i];
          final double kg = _n(r, 'kg');
          return <String>[
            faNum(i + 1, dec: 0),
            jalaliDate((r['date'] ?? '').toString()),
            '${_label(r)}${_isRev(r) ? ' (اصلاحی)' : ''}',
            (r['lot_code'] ?? '-').toString(),
            _names.who(r),
            _names.party(r).replaceFirst(RegExp(r'^[^:]+: '), ''),
            (r['type_name'] ?? '').toString(),
            _whLabel(r['warehouse_uid']?.toString()),
            kg > 0 ? faNum(kg) : '',
            kg < 0 ? faNum(-kg) : '',
            '${faNum(_n(r, 'small_sacks').abs(), dec: 0)}/${faNum(_n(r, 'large_sacks').abs(), dec: 0)}',
            faNum(_n(r, 'balance_kg')),
          ];
        }(),
    ];
  }

  List<List<String>> _summary() {
    final l = _ledger;
    return <List<String>>[
      <String>['موجودی ابتدای دوره (کیلو)', faNum(_n(_m(l, 'opening'), 'kg'))],
      <String>['ورود (کیلو)', faNum(_n(_m(l, 'in'), 'kg'))],
      <String>['خروج (کیلو)', faNum(_n(_m(l, 'out'), 'kg'))],
      <String>['موجودی پایان دوره (کیلو)', faNum(_n(_m(l, 'closing'), 'kg'))],
      for (final (String k, double i, double o) in _byKind(_visibleRows()))
        <String>['$k (کیلو)', '${i > 1e-6 ? 'ورود ${faNum(i)}' : ''}${i > 1e-6 && o > 1e-6 ? ' / ' : ''}${o > 1e-6 ? 'خروج ${faNum(o)}' : ''}'],
    ];
  }

  Future<void> _exportPdf() async {
    try {
      final File file = await PdfService.buildStockReport(
        title: 'گزارش گردش انبار',
        periodLabel: _filterText(),
        summary: _summary(),
        tableRows: <List<String>>[_heads, ..._table()],
        landscape: true,
      );
      if (!mounted) return;
      await PdfOutput.show(context, file);
    } catch (e) {
      if (mounted) snack(context, 'خطا در ساخت PDF: $e');
    }
  }

  Future<void> _exportExcel() async {
    try {
      final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
        (name: 'گردش انبار', rows: <List<String>>[<String>['گزارش گردش انبار'], <String>[_filterText()], <String>[], _heads, ..._table()]),
        (name: 'خلاصه', rows: <List<String>>[<String>['شرح', 'مقدار'], ..._summary()]),
      ], filePrefix: 'stock_ledger');
      if (!mounted) return;
      await ExcelIo.saveOrShare(context, f);
    } catch (e) {
      if (mounted) snack(context, 'خروجی اکسل ناموفق بود: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool ready = !_loading && _ledger != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('گردش انبار'),
        actions: <Widget>[
          IconButton(tooltip: 'خروجی PDF', icon: const Icon(Icons.picture_as_pdf_outlined), onPressed: ready ? _exportPdf : null),
          IconButton(tooltip: 'خروجی اکسل', icon: const Icon(Icons.table_view_outlined), onPressed: ready ? _exportExcel : null),
          IconButton(tooltip: 'بروزرسانی', icon: const Icon(Icons.refresh), onPressed: _loading ? null : () => _reload()),
          const GuideButton('stock_reports'), // v127: راهنما
        ],
      ),
      body: NestedScrollView(
        headerSliverBuilder: (BuildContext c, bool _) => <Widget>[
          SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              _filterBar(context),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Text(_error!, style: TextStyle(color: Colors.red.shade700)),
                ),
            ]),
          ),
        ],
        body: _ledgerBody(context),
      ),
    );
  }
}
