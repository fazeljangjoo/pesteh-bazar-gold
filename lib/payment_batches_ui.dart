// v98: فهرست پرداخت صراف — لیستی از «نام صاحب حساب، شماره حساب/شبا، مبلغ» که برای صراف فرستاده می‌شود.
// هر ردیف به طرف‌حسابی وصل است که پول از حسابش کم می‌شود (ممکن است صاحب حساب کس دیگری باشد).
// صدور فهرست هیچ اثر مالی ندارد. پس از واریز صراف، حسابدار هر ردیف را کامل یا جزئی «تأیید» می‌کند (= شناسنامهٔ پرداخت از طریق صراف،
// v99: روی نزدیک‌ترین سررسید باز طرف‌حساب؛ هم‌تاریخ ⇒ پستهٔ قدیمی‌تر؛ باز هم برابر ⇒ انتخاب حسابدار). ماندهٔ پرداخت‌نشده با «برگشت مانده» بسته می‌شود: همان نرخ ⇒ بی‌اثر؛
// نرخ دیگر ⇒ حرکت صراف xch_adjust (سود/زیان ارزی روی حساب صراف). بعد می‌توان همان مبلغ را با نرخ جدید در ردیف/فهرست تازه گذاشت.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'guide.dart'; // v127: راهنما

import 'db.dart';
import 'entity_store.dart';
import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'fx_local.dart';
import 'ledger.dart' show loadParties, PartyAccount, partyKey;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'payment_batch_help.dart' show paymentBatchHelpButton; // v113: راهنما
import 'perms.dart';
import 'doc_schedule.dart' show DueAlloc, DueSlot, dueAllocate, loadDocGoods, loadSchedStates, partyDueSlots;
import 'settle_calc.dart' show StlState, kQ, stlQ4, stlFmt4;
import 'settle_data.dart' show loadStlState, saveSettlement, stlRialPerStored;
import 'utils.dart' show ThousandsInputFormatter, jalaliDateFromDt, parseNum, faCcy, faNum;
import 'widgets.dart' show confirm, dateField, infoRow, snack;

const String _kEntity = 'payment_batches';

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _jd(Object? iso) {
  final DateTime? d = DateTime.tryParse('${iso ?? ''}');
  return d == null ? '' : jalaliDateFromDt(d);
}

/// مبلغ با ارز (ریال ⇒ به واحد نمایش)
String batchAmount(String ccy, num v) => ccy == 'IRR' ? Fmt.money(v, from: 'rial') : faCcy(ccy, v, dec: 2);

/// ورودی مبلغ (ریال ⇒ کاربر به واحد نمایش می‌نویسد؛ خروجی ریال)
double? _inAmount(String ccy, String text) {
  if (ccy == 'IRR') {
    final int? s = Fmt.parseMoney(text);
    return s == null ? null : (s * stlRialPerStored).toDouble();
  }
  return parseNum(text);
}

String _outAmount(String ccy, double v) =>
    ccy == 'IRR' ? Fmt.number(Fmt.toDisplay(v / stlRialPerStored)) : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString());

bool get _canPay => StaffPerms.I.can('payments.save');

List<Map<String, dynamic>> _lines(Object? raw) {
  Object? v = raw;
  if (v is String) {
    try {
      v = jsonDecode(v);
    } catch (_) {
      v = null;
    }
  }
  return <Map<String, dynamic>>[if (v is List) for (final Object? x in v) if (x is Map) Map<String, dynamic>.from(x)];
}

/// فاصلهٔ ویرایشی (برای پیشنهاد نزدیک‌ترین نام‌ها)
int _lev(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  List<int> prev = List<int>.generate(b.length + 1, (int i) => i);
  for (int i = 1; i <= a.length; i++) {
    final List<int> cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (int j = 1; j <= b.length; j++) {
      final int c = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      cur[j] = <int>[prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + c].reduce((int x, int y) => x < y ? x : y);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// نزدیک‌ترین نام‌های طرف‌حساب به متن تایپ‌شده (برابر، شروع، شامل، سپس کمترین غلط املایی)
List<String> nearestNames(String query, List<String> names, {int max = 8}) {
  final String q = partyKey(query);
  if (q.isEmpty) return const <String>[];
  final List<(int, String)> scored = <(int, String)>[];
  for (final String n in names) {
    final String k = partyKey(n);
    if (k.isEmpty) continue;
    int s;
    if (k == q) {
      s = 0;
    } else if (k.startsWith(q)) {
      s = 1;
    } else if (k.contains(q)) {
      s = 2;
    } else {
      int best = _lev(q, k);
      for (final String w in k.split(' ')) {
        final int d = _lev(q, w);
        if (d < best) best = d;
      }
      final int limit = q.length <= 4 ? 1 : (q.length <= 8 ? 2 : 3);
      if (best > limit) continue;
      s = 3 + best;
    }
    scored.add((s, n));
  }
  scored.sort(((int, String) a, (int, String) b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.length.compareTo(b.$2.length));
  return <String>[for (final (int, String) x in scored.take(max)) x.$2];
}

/// ردیف فهرست با اجرای آن (تأییدهای ثبت‌شده)
class BatchLine {
  final Map<String, dynamic> raw;
  final int executed4; // جمع سهم بدهیِ تأییدشده (ده‌هزارم ارز بدهی)
  BatchLine(this.raw, this.executed4);
  String get uid => '${raw['line_uid']}';
  String get party => '${raw['party'] ?? ''}';
  String get holder => '${raw['holder'] ?? ''}';
  String get account => '${raw['account'] ?? ''}';
  String get payCcy => '${raw['pay_ccy'] ?? 'IRR'}';
  String get fundCcy => '${raw['fund_ccy'] ?? 'IRR'}';
  String get debtCcy => '${raw['debt_ccy'] ?? 'IRR'}';
  double get payAmount => _d(raw['pay_amount']);
  double get rate => fundCcy == 'IRR' ? 1 : _d(raw['rate']);
  double get debtAmount => _d(raw['debt_amount']);
  bool get closed => raw['closed'] == true;
  double get closeRate => _d(raw['close_rate']);
  int get debt4 => stlQ4(debtAmount);
  double get frac => debt4 <= 0 ? 0 : (executed4 / debt4).clamp(0, 1).toDouble();
  double get paidPay => payAmount * frac; // واریزشده (به ارز واریز)
  double get leftPay => closed ? 0 : (payAmount - paidPay).clamp(0, double.infinity).toDouble();
  double get unpaidPay => (payAmount - paidPay).clamp(0, double.infinity).toDouble(); // حتی بعد از بستن
  bool get done => executed4 >= debt4 - 50;
  String get status => done ? 'کامل' : (closed ? 'مانده برگشت شد' : (executed4 > 0 ? 'جزئی' : 'در انتظار'));
  double fundOf(double pay) => payCcy == fundCcy ? pay : pay / rate;
}

/// تأییدهای ثبت‌شده (line_uid ⇒ ده‌هزارم بدهی) از شناسنامه‌های محلی (حتی همگام‌نشده)
Future<Map<String, int>> _executedByLine() async {
  final Map<String, int> out = <String, int>{};
  try {
    for (final Map<String, dynamic> s in await EntityStore.I.list('settlements')) {
      final String? lu = s['batch_line_uid'] as String?;
      if (lu == null || lu.isEmpty) continue;
      out[lu] = (out[lu] ?? 0) + stlQ4(_d(s['amount_ccy']));
    }
  } catch (_) {}
  return out;
}

class PaymentBatchesScreen extends StatefulWidget {
  /// v113: از صفحهٔ یک صراف ⇒ فقط فهرست‌های همان صراف، و فهرست تازه با نام او
  final String? exchanger;
  const PaymentBatchesScreen({super.key, this.exchanger});
  @override
  State<PaymentBatchesScreen> createState() => _PaymentBatchesScreenState();
}

class _PaymentBatchesScreenState extends State<PaymentBatchesScreen> {
  bool _loading = true;
  bool _visible = true;
  String? _error;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  Map<String, int> _exec = <String, int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final bool visible = await EntityStore.I.isVisible(_kEntity);
      final List<Map<String, dynamic>> rows = visible ? await EntityStore.I.list(_kEntity) : <Map<String, dynamic>>[];
      if (widget.exchanger != null) {
        rows.retainWhere((Map<String, dynamic> b) => partyKey('${b['agent'] ?? ''}') == partyKey(widget.exchanger!)); // v113
      }
      final Map<String, int> exec = await _executedByLine();
      if (!mounted) return;
      setState(() {
        _visible = visible;
        _rows = rows;
        _exec = exec;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() {
          _loading = false;
          _error = '$e';
        });
    }
  }

  Future<void> _open(Map<String, dynamic>? b) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => b == null ? PaymentBatchEditScreen(initialAgent: widget.exchanger) : PaymentBatchDetailScreen(batchUid: '${b['uid']}')));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.exchanger == null ? 'فهرست پرداخت صراف' : 'فهرست پرداخت — ${widget.exchanger}'),
          actions: <Widget>[paymentBatchHelpButton(context), const GuideButton('payment_batches')]),
      floatingActionButton: _visible && _canPay
          ? FloatingActionButton.extended(onPressed: () => _open(null), icon: const Icon(Icons.add), label: const Text('فهرست تازه'))
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('خطا: $_error'))
              : !_visible
                  ? const Center(
                      child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('فهرست پرداخت صراف هنوز روی سرور فعال نشده است؛ پس از به‌روزرسانی سرور و همگام‌سازی در دسترس است.'),
                    ))
                  : _rows.isEmpty
                      ? const Center(child: Text('هنوز فهرستی ساخته نشده است'))
                      : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: <Widget>[
                          for (final Map<String, dynamic> b in _rows) _tile(b),
                        ]),
    );
  }

  Widget _tile(Map<String, dynamic> b) {
    final List<BatchLine> ls = <BatchLine>[for (final Map<String, dynamic> l in _lines(b['lines'])) BatchLine(l, _exec['${l['line_uid']}'] ?? 0)];
    final int done = ls.where((BatchLine l) => l.done || l.closed).length;
    final Map<String, double> tot = <String, double>{};
    for (final BatchLine l in ls) {
      tot[l.payCcy] = (tot[l.payCcy] ?? 0) + l.payAmount;
    }
    final String state = switch ('${b['state']}') { 'sent' => 'ارسال‌شده', 'cancelled' => 'لغو‌شده', _ => 'پیش‌نویس' };
    return Card(
      child: ListTile(
        title: Text('${(b['title'] ?? '') == '' ? 'فهرست' : b['title']} — ${_jd(b['date'])}'),
        subtitle: Text('${b['agent_kind'] == 'xch' ? 'صراف «${b['agent']}»' : 'پرداخت خودمان'} • $state • ${faNum(ls.length)} ردیف، ${faNum(done)} بسته‌شده\n'
            '${tot.entries.map((MapEntry<String, double> e) => batchAmount(e.key, e.value)).join(' + ')}'),
        isThreeLine: true,
        onTap: () => _open(b),
      ),
    );
  }
}

/// ساخت / ویرایش فهرست (ردیف‌های تأییدشده قفل‌اند و فقط مانده‌شان بسته می‌شود)
class PaymentBatchEditScreen extends StatefulWidget {
  final Map<String, dynamic>? batch;
  final String? initialAgent; // v113: فهرست تازه از صفحهٔ یک صراف
  const PaymentBatchEditScreen({super.key, this.batch, this.initialAgent});
  @override
  State<PaymentBatchEditScreen> createState() => _PaymentBatchEditScreenState();
}

class _PaymentBatchEditScreenState extends State<PaymentBatchEditScreen> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _agent = TextEditingController();
  final TextEditingController _rate = TextEditingController();
  final TextEditingController _note = TextEditingController();
  DateTime _date = DateTime.now();
  String _agentKind = 'xch';
  String _fundCcy = 'IRR';
  List<String> _ccys = <String>['IRR'];
  List<String> _names = <String>[];
  List<String> _exchangers = <String>[];
  List<Map<String, dynamic>> _ls = <Map<String, dynamic>>[];
  Map<String, int> _exec = <String, int>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? b = widget.batch;
    if (b == null && widget.initialAgent != null) _agent.text = widget.initialAgent!; // v113
    if (b != null) {
      _title.text = '${b['title'] ?? ''}';
      _agent.text = '${b['agent'] ?? ''}';
      _note.text = '${b['note'] ?? ''}';
      _date = DateTime.tryParse('${b['date']}') ?? DateTime.now();
      _agentKind = b['agent_kind'] == 'self' ? 'self' : 'xch';
      _ls = _lines(b['lines']);
      if (_ls.isNotEmpty) {
        _fundCcy = '${_ls.first['fund_ccy'] ?? 'IRR'}';
        _rate.text = _fundCcy == 'IRR' ? '' : _outAmount('X', _d(_ls.first['rate']));
      }
    }
    _init();
  }

  Future<void> _init() async {
    final List<Map<String, dynamic>> cur = await FxLocal.loadCurrencies().catchError((Object _) => <Map<String, dynamic>>[]);
    final List<PartyAccount> parties = await loadParties();
    final List<String> names = await AppDb.I.partyNames().catchError((Object _) => <String>[]);
    final Map<String, int> exec = await _executedByLine();
    if (!mounted) return;
    setState(() {
      _ccys = <String>{
        'IRR',
        for (final Map<String, dynamic> c in cur)
          if (c['is_base'] != true && c['active'] == true && '${c['code']}'.isNotEmpty) '${c['code']}',
        _fundCcy,
      }.toList();
      _names = <String>{...names, for (final PartyAccount a in parties) if (a.key.isNotEmpty) a.key}.toList();
      _exchangers = <String>[for (final PartyAccount a in parties) if (a.isExchanger && a.key.isNotEmpty) a.key];
      _exec = exec;
    });
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_title, _agent, _rate, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _locked(Map<String, dynamic> l) => (_exec['${l['line_uid']}'] ?? 0) > 0;

  Future<void> _editLine([int? i]) async {
    if (i != null && _locked(_ls[i])) {
      snack(context, 'این ردیف پرداخت تأییدشده دارد و تغییر نمی‌کند؛ مانده را از صفحهٔ فهرست ببندید.');
      return;
    }
    final double listRate = _fundCcy == 'IRR' ? 1 : (parseNum(_rate.text) ?? 0);
    final Map<String, dynamic>? res = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute<Map<String, dynamic>>(
            builder: (_) => _LineEditScreen(
                line: i == null ? null : _ls[i], names: _names, ccys: _ccys, fundCcy: _fundCcy, listRate: listRate)));
    if (res == null || !mounted) return;
    setState(() {
      if (i == null) {
        _ls.add(res);
      } else {
        _ls[i] = res;
      }
    });
  }

  Future<void> _save() async {
    final String agent = _agent.text.trim();
    if (_agentKind == 'xch' && agent.isEmpty) {
      snack(context, 'نام صراف را وارد کنید');
      return;
    }
    if (_ls.isEmpty) {
      snack(context, 'حداقل یک ردیف لازم است');
      return;
    }
    for (final Map<String, dynamic> l in _ls) {
      if (_agentKind == 'xch' && partyKey('${l['party']}') == partyKey(agent)) {
        snack(context, 'صراف و طرف‌حساب ردیف «${l['holder']}» یکی‌اند');
        return;
      }
    }
    setState(() => _saving = true);
    try {
      await EntityStore.I.save(
          _kEntity,
          <String, dynamic>{
            'title': _title.text.trim(),
            'date': _iso(_date),
            'dir': 'pay',
            'agent_kind': _agentKind,
            'agent': _agentKind == 'xch' ? agent : null,
            'state': widget.batch?['state'] ?? 'draft',
            'lines': _ls,
            'note': _note.text.trim(),
          },
          uid: widget.batch?['uid'] as String?);
      if (!mounted) return;
      snack(context, 'فهرست در دستگاه ذخیره شد و برای سرور فرستاده می‌شود');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) snack(context, 'ذخیره ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, double> tot = <String, double>{};
    for (final Map<String, dynamic> l in _ls) {
      tot['${l['pay_ccy']}'] = (tot['${l['pay_ccy']}'] ?? 0) + _d(l['pay_amount']);
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.batch == null ? 'فهرست پرداخت تازه' : 'ویرایش فهرست'), actions: <Widget>[paymentBatchHelpButton(context), const GuideButton('payment_batches')]),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _editLine(), icon: const Icon(Icons.add), label: const Text('ردیف')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: <Widget>[
        TextField(controller: _title, decoration: const InputDecoration(labelText: 'عنوان (اختیاری)', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        dateField(context, 'تاریخ', _date, (DateTime d) => setState(() => _date = d)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const <ButtonSegment<String>>[
            ButtonSegment<String>(value: 'xch', label: Text('از طریق صراف')),
            ButtonSegment<String>(value: 'self', label: Text('پرداخت خودمان')),
          ],
          selected: <String>{_agentKind},
          showSelectedIcon: false,
          onSelectionChanged: _exec.isNotEmpty && widget.batch != null && _ls.any(_locked)
              ? null
              : (Set<String> s) => setState(() => _agentKind = s.first),
        ),
        const SizedBox(height: 8),
        if (_agentKind == 'xch')
          Autocomplete<String>(
            initialValue: TextEditingValue(text: _agent.text),
            optionsBuilder: (TextEditingValue v) => nearestNames(v.text, _exchangers.isEmpty ? _names : _exchangers),
            onSelected: (String v) => _agent.text = v,
            fieldViewBuilder: (BuildContext c, TextEditingController t, FocusNode f, VoidCallback s) {
              t.addListener(() => _agent.text = t.text);
              return TextField(controller: t, focusNode: f, decoration: const InputDecoration(labelText: 'صراف', border: OutlineInputBorder()));
            },
          ),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: _fundCcy,
              decoration: const InputDecoration(labelText: 'ارز تأمین (نزد صراف)', border: OutlineInputBorder()),
              items: <DropdownMenuItem<String>>[for (final String c in _ccys) DropdownMenuItem<String>(value: c, child: Text(c))],
              onChanged: (String? v) => setState(() => _fundCcy = v ?? 'IRR'),
            ),
          ),
          const SizedBox(width: 8),
          if (_fundCcy != 'IRR')
            Expanded(
              child: TextField(
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
                decoration: InputDecoration(labelText: 'نرخ پیش‌فرض (ریال هر $_fundCcy)', border: const OutlineInputBorder()),
              ),
            ),
        ]),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Text('نرخ هر ردیف جداگانه قابل تغییر است. صدور فهرست اثر مالی ندارد؛ فقط پرداخت تأییدشده از حساب طرف‌حساب و صراف کم می‌شود.',
              style: TextStyle(fontSize: 12)),
        ),
        for (int i = 0; i < _ls.length; i++)
          Card(
            child: ListTile(
              title: Text('${_ls[i]['holder']} — ${batchAmount('${_ls[i]['pay_ccy']}', _d(_ls[i]['pay_amount']))}'),
              subtitle: Text('${_ls[i]['account']}\nاز حساب «${_ls[i]['party']}»'
                  '${'${_ls[i]['fund_ccy']}' == 'IRR' ? '' : ' • نرخ ${faNum(_d(_ls[i]['rate']))}'}${_locked(_ls[i]) ? ' • تأییدشده (قفل)' : ''}'),
              isThreeLine: true,
              onTap: () => _editLine(i),
              trailing: _locked(_ls[i])
                  ? const Icon(Icons.lock_outline, size: 18)
                  : IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _ls.removeAt(i))),
            ),
          ),
        if (tot.isNotEmpty) infoRow('جمع فهرست', tot.entries.map((MapEntry<String, double> e) => batchAmount(e.key, e.value)).join(' + ')),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'توضیح', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: const Text('ذخیرهٔ فهرست'),
        ),
      ]),
    );
  }
}

/// فرم یک ردیف: طرف‌حساب (با پیشنهاد نزدیک‌ترین نام)، صاحب حساب، شماره حساب/شبا، مبلغ، نرخ، و سهم کسر از بدهی
class _LineEditScreen extends StatefulWidget {
  final Map<String, dynamic>? line;
  final List<String> names, ccys;
  final String fundCcy;
  final double listRate;
  const _LineEditScreen({this.line, required this.names, required this.ccys, required this.fundCcy, required this.listRate});
  @override
  State<_LineEditScreen> createState() => _LineEditScreenState();
}

class _LineEditScreenState extends State<_LineEditScreen> {
  final TextEditingController _party = TextEditingController();
  final TextEditingController _holder = TextEditingController();
  final TextEditingController _account = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _rate = TextEditingController();
  final TextEditingController _debt = TextEditingController();
  final TextEditingController _note = TextEditingController();
  String _payCcy = 'IRR';
  String _debtCcy = 'IRR';

  String get _fund => widget.fundCcy;

  @override
  void initState() {
    super.initState();
    final Map<String, dynamic>? l = widget.line;
    _party.text = '${l?['party'] ?? ''}';
    _holder.text = '${l?['holder'] ?? ''}';
    _account.text = '${l?['account'] ?? ''}';
    _payCcy = '${l?['pay_ccy'] ?? 'IRR'}';
    if (_payCcy != 'IRR' && _payCcy != _fund) _payCcy = 'IRR';
    _debtCcy = '${l?['debt_ccy'] ?? 'IRR'}';
    _amount.text = l == null ? '' : _outAmount(_payCcy, _d(l['pay_amount']));
    final double r = l == null ? widget.listRate : _d(l['rate']);
    _rate.text = _fund == 'IRR' || r <= 0 ? '' : _outAmount('X', r);
    _debt.text = l == null ? '' : _outAmount(_debtCcy, _d(l['debt_amount']));
    _note.text = '${l?['note'] ?? ''}';
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_party, _holder, _account, _amount, _rate, _debt, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  double get _rateV => _fund == 'IRR' ? 1 : (parseNum(_rate.text) ?? 0);

  /// سهم بدهی خودکار وقتی ارز بدهی ریال یا همان ارز تأمین است
  double? get _autoDebt {
    final double? pay = _inAmount(_payCcy, _amount.text);
    if (pay == null || pay <= 0 || _rateV <= 0) return null;
    final double fund = _payCcy == _fund ? pay : pay / _rateV;
    if (_debtCcy == _fund) return fund;
    if (_debtCcy == 'IRR') return fund * _rateV;
    return null;
  }

  void _ok() {
    final String party = _party.text.trim();
    final String holder = _holder.text.trim();
    final String account = _account.text.trim();
    final double? pay = _inAmount(_payCcy, _amount.text);
    if (party.isEmpty) return snack(context, 'طرف‌حسابی که از حسابش کم می‌شود را انتخاب کنید');
    if (holder.isEmpty) return snack(context, 'نام و نام خانوادگی صاحب حساب را وارد کنید');
    if (account.isEmpty) return snack(context, 'شماره حساب یا شبا را وارد کنید');
    if (pay == null || pay <= 0) return snack(context, 'مبلغ واریز را وارد کنید');
    if (_fund != 'IRR' && _rateV <= 0) return snack(context, 'نرخ ریالی $_fund را وارد کنید');
    final double? debt = _autoDebt ?? _inAmount(_debtCcy, _debt.text);
    if (debt == null || debt <= 0) return snack(context, 'سهم کسر از بدهی ($_debtCcy) را وارد کنید');
    Navigator.pop(context, <String, dynamic>{
      'line_uid': widget.line?['line_uid'] ?? EntityStore.newUid(),
      'party': party,
      'holder': holder,
      'account': account,
      'pay_ccy': _payCcy,
      'pay_amount': double.parse(pay.toStringAsFixed(4)),
      'fund_ccy': _fund,
      'rate': _fund == 'IRR' ? 1 : _rateV,
      'debt_ccy': _debtCcy,
      'debt_amount': double.parse(debt.toStringAsFixed(4)),
      'note': _note.text.trim(),
      if (widget.line?['closed'] == true) ...<String, dynamic>{
        'closed': true,
        'close_date': widget.line!['close_date'],
        'close_rate': widget.line!['close_rate'],
        'close_move': widget.line!['close_move'],
      },
    });
  }

  @override
  Widget build(BuildContext context) {
    final double? auto = _autoDebt;
    return Scaffold(
      appBar: AppBar(title: Text(widget.line == null ? 'ردیف تازه' : 'ویرایش ردیف'), actions: <Widget>[paymentBatchHelpButton(context), const GuideButton('payment_batches')]),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        Autocomplete<String>(
          initialValue: TextEditingValue(text: _party.text),
          optionsBuilder: (TextEditingValue v) => nearestNames(v.text, widget.names),
          onSelected: (String v) => setState(() => _party.text = v),
          fieldViewBuilder: (BuildContext c, TextEditingController t, FocusNode f, VoidCallback s) {
            t.addListener(() => _party.text = t.text);
            return TextField(
                controller: t,
                focusNode: f,
                decoration: const InputDecoration(
                    labelText: 'طرف‌حسابی که از حسابش کم می‌شود',
                    helperText: 'بنویسید؛ نزدیک‌ترین نام‌ها پیشنهاد می‌شود. در خروجی صراف نمی‌آید.',
                    border: OutlineInputBorder()));
          },
        ),
        const SizedBox(height: 12),
        TextField(controller: _holder, decoration: const InputDecoration(labelText: 'نام و نام خانوادگی صاحب حساب', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: _account,
            keyboardType: TextInputType.text,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'شماره حساب / شبا / کارت', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        Row(children: <Widget>[
          Expanded(
            flex: 2,
            child: TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'مبلغ واریز (${_payCcy == 'IRR' ? Fmt.unitLabel() : _payCcy})', border: const OutlineInputBorder()),
            ),
          ),
          if (_fund != 'IRR') ...<Widget>[
            const SizedBox(width: 8),
            DropdownButton<String>(
              value: _payCcy,
              items: <DropdownMenuItem<String>>[
                for (final String c in <String>['IRR', _fund]) DropdownMenuItem<String>(value: c, child: Text(c == 'IRR' ? 'ریالی' : c)),
              ],
              onChanged: (String? v) => setState(() => _payCcy = v ?? 'IRR'),
            ),
          ],
        ]),
        if (_fund != 'IRR') ...<Widget>[
          const SizedBox(height: 12),
          TextField(
            controller: _rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: 'نرخ این ردیف (ریال هر $_fund)', border: const OutlineInputBorder()),
          ),
        ],
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: widget.ccys.contains(_debtCcy) ? _debtCcy : 'IRR',
          decoration: const InputDecoration(labelText: 'ارز بدهی طرف‌حساب (ارز فاکتورهایش)', border: OutlineInputBorder()),
          items: <DropdownMenuItem<String>>[for (final String c in widget.ccys) DropdownMenuItem<String>(value: c, child: Text(c == 'IRR' ? 'ریال' : c))],
          onChanged: (String? v) => setState(() => _debtCcy = v ?? 'IRR'),
        ),
        const SizedBox(height: 12),
        if (auto != null)
          infoRow('کسر از بدهی طرف‌حساب', batchAmount(_debtCcy, auto))
        else
          TextField(
            controller: _debt,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
            decoration: InputDecoration(labelText: 'سهم کسر از بدهی ($_debtCcy، توافقی)', border: const OutlineInputBorder()),
          ),
        const SizedBox(height: 12),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'توضیح', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton(onPressed: _ok, child: const Text('تأیید ردیف')),
      ]),
    );
  }
}

/// جزئیات فهرست: وضعیت هر ردیف، تأیید پرداخت (کامل/جزئی)، برگشت مانده، خروجی صراف و گزارش کامل
class PaymentBatchDetailScreen extends StatefulWidget {
  final String batchUid;
  const PaymentBatchDetailScreen({super.key, required this.batchUid});
  @override
  State<PaymentBatchDetailScreen> createState() => _PaymentBatchDetailScreenState();
}

class _PaymentBatchDetailScreenState extends State<PaymentBatchDetailScreen> {
  Map<String, dynamic>? _b;
  List<BatchLine> _ls = <BatchLine>[];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      Map<String, dynamic>? b;
      for (final Map<String, dynamic> r in await EntityStore.I.list(_kEntity)) {
        if (r['uid'] == widget.batchUid) b = r;
      }
      final Map<String, int> exec = await _executedByLine();
      if (!mounted) return;
      setState(() {
        _b = b;
        _ls = b == null ? <BatchLine>[] : <BatchLine>[for (final Map<String, dynamic> l in _lines(b['lines'])) BatchLine(l, exec['${l['line_uid']}'] ?? 0)];
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        snack(context, 'خطا: $e');
      }
    }
  }

  bool get _isXch => _b?['agent_kind'] == 'xch';
  String get _agent => '${_b?['agent'] ?? ''}';
  bool get _hasExec => _ls.any((BatchLine l) => l.executed4 > 0);
  bool get _cancelled => _b?['state'] == 'cancelled';

  Future<void> _saveBatch(Map<String, dynamic> changes) async {
    await EntityStore.I.save(_kEntity, changes, uid: widget.batchUid, patch: true);
  }

  /// تأیید پرداخت یک ردیف: مبلغ واقعاً واریزشده (به ارز واریز) ⇒ شناسنامهٔ پرداخت پیوندخورده (v99: به ترتیب نزدیک‌ترین سررسید، تخصیص دستی به فاکتورها)
  Future<void> _approve(BatchLine l) async {
    final TextEditingController amt = TextEditingController(text: _outAmount(l.payCcy, l.leftPay));
    DateTime date = DateTime.now();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => StatefulBuilder(
        builder: (BuildContext c, StateSetter ss) => AlertDialog(
          title: Text('تأیید پرداخت به ${l.holder}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            infoRow('از حساب', l.party),
            infoRow('ماندهٔ این ردیف', batchAmount(l.payCcy, l.leftPay)),
            dateField(c, 'تاریخ واریز', date, (DateTime d) => ss(() => date = d)),
            const SizedBox(height: 8),
            TextField(
              controller: amt,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
              decoration: InputDecoration(
                  labelText: 'مبلغ واریزشده (${l.payCcy == 'IRR' ? Fmt.unitLabel() : l.payCcy})',
                  helperText: 'اگر فقط بخشی واریز شده، همان مبلغ را بنویسید',
                  border: const OutlineInputBorder()),
            ),
          ]),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('ثبت تأیید')),
          ],
        ),
      ),
    );
    final double? x = ok == true ? _inAmount(l.payCcy, amt.text) : null;
    amt.dispose();
    if (ok != true || !mounted) return;
    if (x == null || x <= 0) return snack(context, 'مبلغ را وارد کنید');
    if (x > l.leftPay * 1.000001 + (l.payCcy == 'IRR' ? 10 : 0.005)) return snack(context, 'مبلغ از ماندهٔ ردیف بیشتر است');
    final bool full = x >= l.leftPay - (l.payCcy == 'IRR' ? 10 : 0.005);
    // سهم بدهی: آخرین تأیید ⇒ دقیقاً باقی‌ماندهٔ سهم (بدون خطای گرد کردن)
    final int share4 = full ? l.debt4 - l.executed4 : stlQ4(l.debtAmount * x / l.payAmount);
    if (share4 <= 0) return snack(context, 'این ردیف قبلاً کامل تأیید شده است');
    final double share = share4 / kQ;
    final double fund = l.debtCcy == l.fundCcy ? share : double.parse(l.fundOf(x).toStringAsFixed(4));
    // v99: نشستن روی نزدیک‌ترین سررسید (تاریخ سررسید، سپس پستهٔ قدیمی‌تر؛ هم‌رتبه ⇒ انتخاب حسابدار)
    final List<(String, int)>? alloc = await _dueOrder(l, share4, _iso(date));
    if (alloc == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await saveSettlement(<String, dynamic>{
        'date': _iso(date),
        'dir': 'pay',
        'party': l.party,
        'ccy': l.debtCcy,
        'amount_ccy': double.parse(stlFmt4(share4)),
        'alloc_mode': 'manual',
        'alloc': <Map<String, dynamic>>[
          for (final (String k, int q) in alloc)
            <String, dynamic>{'t': 'purchase', 'id': int.parse(k.substring(1)), 'amt': double.parse(stlFmt4(q))},
        ],
        'legs': <Map<String, dynamic>>[
          <String, dynamic>{
            'lid': EntityStore.newUid(),
            'k': _isXch ? 'xch' : 'direct',
            if (_isXch) 'exchanger': _agent,
            'settle': double.parse(stlFmt4(share4)),
            'ccy': l.fundCcy,
            'amount': l.fundCcy == l.debtCcy ? share : fund,
            'rate': l.rate,
            'note': 'واریز به ${l.holder} (${l.account})',
          },
        ],
        'batch_uid': widget.batchUid,
        'batch_line_uid': l.uid,
        'note': 'فهرست صراف ${_b?['title'] ?? ''} — ${l.holder}',
      });
      if (_b?['state'] == 'draft') await _saveBatch(<String, dynamic>{'state': 'sent'});
      if (mounted) snack(context, 'پرداخت ${batchAmount(l.payCcy, x)} به ${l.holder} تأیید شد');
      await _load();
    } catch (e) {
      if (mounted) snack(context, 'ثبت ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// v99: سهم هر فاکتور خرید طرف‌حساب به ترتیب نزدیک‌ترین سررسید. چند سررسید هم‌تاریخ با پستهٔ هم‌تاریخ ⇒ حسابدار انتخاب می‌کند.
  /// null = انصراف. باقی‌مانده بیش از سررسیدها علی‌الحساب می‌ماند (مثل قبل).
  Future<List<(String, int)>?> _dueOrder(BatchLine l, int share4, String date) async {
    final StlState st = await loadStlState();
    final List<DueSlot> slots =
        partyDueSlots(st, await loadSchedStates(state: st), party: l.party, ccy: l.debtCcy, dir: 'pay', date: date);
    Map<String, String>? goods;
    final List<String> first = <String>[];
    while (true) {
      final DueAlloc r = dueAllocate(slots, share4, first: first);
      if (r.tie == null) return r.alloc;
      goods ??= await loadDocGoods(slots.map((DueSlot s) => s.docKey));
      if (!mounted) return null;
      final Map<String, int> byDoc = <String, int>{};
      final Map<String, DueSlot> rep = <String, DueSlot>{};
      for (final DueSlot s in r.tie!) {
        byDoc[s.docKey] = (byDoc[s.docKey] ?? 0) + s.open4;
        rep[s.docKey] ??= s;
      }
      final Map<String, String> g = goods;
      final String? pick = await showDialog<String>(
        context: context,
        builder: (BuildContext c) => SimpleDialog(
          title: const Text('کدام سررسید اول پرداخت شود؟'),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                  'این سررسیدها هم‌تاریخ‌اند و پسته‌شان هم در یک روز خریده شده است؛ مبلغ تأیید همه را نمی‌پوشاند.',
                  style: Theme.of(c).textTheme.bodySmall),
            ),
            for (final String k in byDoc.keys)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, k),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${rep[k]!.doc.label} — مانده ${batchAmount(rep[k]!.doc.ccy, byDoc[k]! / kQ)}'),
                  subtitle: Text(<String>[
                    'سررسید ${jalaliDateFromDt(DateTime.tryParse(rep[k]!.date) ?? DateTime.now())}',
                    if ((g[k] ?? '').isNotEmpty) g[k]!,
                  ].join('\n')),
                ),
              ),
          ],
        ),
      );
      if (pick == null) return null;
      first.add(pick);
    }
  }

  /// بستن ماندهٔ پرداخت‌نشده: با همان نرخ ⇒ بی‌اثر؛ نرخ دیگر ⇒ حرکت صراف «برگشت مانده با نرخ جدید» (سود/زیان ارزی)
  Future<void> _close(BatchLine l) async {
    final bool fx = _isXch && l.fundCcy != 'IRR' && l.payCcy == 'IRR';
    final TextEditingController rate = TextEditingController(text: _outAmount('X', l.rate));
    DateTime date = DateTime.now();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => StatefulBuilder(
        builder: (BuildContext c, StateSetter ss) => AlertDialog(
          title: const Text('برگشت ماندهٔ پرداخت‌نشده'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            infoRow('ماندهٔ پرداخت‌نشده', batchAmount(l.payCcy, l.leftPay)),
            if (fx) infoRow('نرخ فهرست', faNum(l.rate)),
            dateField(c, 'تاریخ برگشت', date, (DateTime d) => ss(() => date = d)),
            if (fx) ...<Widget>[
              const SizedBox(height: 8),
              TextField(
                controller: rate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
                decoration: InputDecoration(labelText: 'نرخ برگشت (ریال هر ${l.fundCcy})', border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 6),
              const Text('با همان نرخ فهرست اثری ثبت نمی‌شود. با نرخ دیگر، تفاوت به‌صورت سود/زیان ارزی روی حساب صراف ثبت می‌شود.',
                  style: TextStyle(fontSize: 12)),
            ] else
              const Text('مانده نزد صراف/ما می‌ماند و این ردیف دیگر تأیید نمی‌شود. برای پرداخت دوباره ردیف تازه بسازید.', style: TextStyle(fontSize: 12)),
          ]),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('بستن مانده')),
          ],
        ),
      ),
    );
    final double r2 = fx ? (parseNum(rate.text) ?? 0) : l.rate;
    rate.dispose();
    if (ok != true || !mounted) return;
    if (r2 <= 0) return snack(context, 'نرخ برگشت را وارد کنید');
    setState(() => _busy = true);
    try {
      String moveUid = '';
      if (fx && (r2 - l.rate).abs() > 0.000001) {
        moveUid = EntityStore.newUid();
        await EntityStore.I.save(
            'xch_moves',
            <String, dynamic>{
              'date': _iso(date),
              'kind': 'xch_adjust',
              'exchanger': _agent,
              'ccy': l.fundCcy,
              'amount_ccy': double.parse((l.unpaidPay / l.rate).toStringAsFixed(4)),
              'pay_ccy': 'IRR',
              'pay_amount': double.parse(l.unpaidPay.toStringAsFixed(4)),
              'doc_rate': l.rate,
              'pay_rate': r2,
              'note': 'برگشت ماندهٔ فهرست ${_b?['title'] ?? ''} — ${l.holder}',
            },
            uid: moveUid);
      }
      final List<Map<String, dynamic>> lines = <Map<String, dynamic>>[
        for (final BatchLine x in _ls)
          x.uid == l.uid
              ? <String, dynamic>{...x.raw, 'closed': true, 'close_date': _iso(date), 'close_rate': r2, 'close_move': moveUid}
              : x.raw,
      ];
      await _saveBatch(<String, dynamic>{'lines': lines});
      if (mounted) snack(context, moveUid.isEmpty ? 'ماندهٔ ردیف بسته شد' : 'مانده با نرخ ${faNum(r2)} برگشت خورد و سود/زیان ارزی ثبت شد');
      await _load();
    } catch (e) {
      if (mounted) snack(context, 'ثبت ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// خروجی برای صراف: فقط نام صاحب حساب، شماره حساب/شبا و مبلغ (ردیف‌های باز)
  Future<void> _exportForExchanger(bool excel) async {
    final List<BatchLine> open = <BatchLine>[for (final BatchLine l in _ls) if (l.leftPay > 0) l];
    final List<String> headers = <String>['ردیف', 'نام و نام خانوادگی صاحب حساب', 'شماره حساب / شبا', 'مبلغ'];
    final List<List<String>> rows = <List<String>>[
      for (int i = 0; i < open.length; i++)
        <String>['${i + 1}', open[i].holder, open[i].account, batchAmount(open[i].payCcy, open[i].leftPay)],
    ];
    final Map<String, double> tot = <String, double>{};
    for (final BatchLine l in open) {
      tot[l.payCcy] = (tot[l.payCcy] ?? 0) + l.leftPay;
    }
    await _export(excel, 'لیست واریز${_isXch ? ' — صرافی $_agent' : ''}',
        'تاریخ ${_jd(_b?['date'])} • جمع ${tot.entries.map((MapEntry<String, double> e) => batchAmount(e.key, e.value)).join(' + ')}',
        headers, rows, 'xch_list');
  }

  /// گزارش کامل داخلی: طرف‌حساب، نرخ، تأییدشده، مانده و وضعیت
  Future<void> _exportFull(bool excel) async {
    final List<String> headers = <String>[
      'ردیف', 'صاحب حساب', 'شماره حساب', 'از حساب طرف‌حساب', 'مبلغ', 'نرخ', 'کسر از بدهی', 'واریزشده', 'مانده', 'وضعیت', 'نرخ برگشت'];
    final List<List<String>> rows = <List<String>>[
      for (int i = 0; i < _ls.length; i++)
        <String>[
          '${i + 1}',
          _ls[i].holder,
          _ls[i].account,
          _ls[i].party,
          batchAmount(_ls[i].payCcy, _ls[i].payAmount),
          _ls[i].fundCcy == 'IRR' ? '' : faNum(_ls[i].rate),
          batchAmount(_ls[i].debtCcy, _ls[i].debtAmount),
          batchAmount(_ls[i].payCcy, _ls[i].paidPay),
          batchAmount(_ls[i].payCcy, _ls[i].leftPay),
          _ls[i].status,
          _ls[i].closed && _ls[i].fundCcy != 'IRR' ? faNum(_ls[i].closeRate) : '',
        ],
    ];
    await _export(excel, 'گزارش فهرست ${_b?['title'] ?? ''}', '${_isXch ? 'صراف «$_agent»' : 'پرداخت خودمان'} • ${_jd(_b?['date'])}', headers, rows,
        'payment_batch', summary: _balanceTable());
  }

  /// v120: تراز فهرست به تفکیک ارز: قرار بود واریز شود = تأییدشده + برگشت‌خورده + ماندهٔ باز.
  /// برگشت‌خورده (ماندهٔ ردیف‌های بسته‌شده) با همان ارزی نوشته می‌شود که به حساب صراف برگشته (ارز تأمین ردیف).
  ({String title, List<String> headers, List<List<String>> rows}) _balanceTable() {
    final Map<String, List<double>> g = <String, List<double>>{}; // payCcy|fundCcy ⇒ [قرار, تأیید, برگشت(ارز واریز), برگشت(ارز تأمین), باز]
    for (final BatchLine l in _ls) {
      final List<double> a = g.putIfAbsent('${l.payCcy}|${l.fundCcy}', () => <double>[0, 0, 0, 0, 0]);
      a[0] += l.payAmount;
      a[1] += l.paidPay;
      if (l.closed) {
        a[2] += l.unpaidPay;
        a[3] += l.fundOf(l.unpaidPay);
      }
      a[4] += l.leftPay;
    }
    final String back = _isXch ? 'برگشت به حساب صراف' : 'برگشت‌خورده (بسته‌شده)';
    final List<List<String>> rows = <List<String>>[];
    for (final MapEntry<String, List<double>> e in g.entries) {
      final List<String> k = e.key.split('|');
      final List<double> a = e.value;
      final String pay = k[0], fund = k[1];
      final String backTxt = a[2] <= 0.0001
          ? '—'
          : (pay == fund ? batchAmount(pay, a[2]) : '${batchAmount(fund, a[3])}  (معادل ${batchAmount(pay, a[2])})');
      final bool ok = (a[0] - a[1] - a[2] - a[4]).abs() <= (pay == 'IRR' ? 10 : 0.01);
      rows.add(<String>[
        pay == 'IRR' ? 'ریال' : pay,
        batchAmount(pay, a[0]),
        batchAmount(pay, a[1]),
        backTxt,
        a[2] <= 0.0001 ? '—' : (fund == 'IRR' ? 'ریال' : fund),
        batchAmount(pay, a[4]),
        ok ? 'تراز است' : 'اختلاف ${batchAmount(pay, a[0] - a[1] - a[2] - a[4])}',
      ]);
    }
    return (
      title: 'تراز فهرست (قرار بود واریز شود = تأییدشده + $back + ماندهٔ باز)',
      headers: <String>['ارز واریز', 'قرار بود واریز شود', 'واریزی تأییدشده', back, 'ارز برگشت', 'ماندهٔ باز (در انتظار)', 'تطبیق'],
      rows: rows,
    );
  }

  Future<void> _export(bool excel, String title, String subtitle, List<String> headers, List<List<String>> rows, String prefix,
      {({String title, List<String> headers, List<List<String>> rows})? summary}) async {
    try {
      if (excel) {
        final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
          if (summary != null) (name: 'تراز', rows: <List<String>>[summary.headers, ...summary.rows]), // v120
          (name: 'فهرست', rows: <List<String>>[headers, ...rows]),
        ], filePrefix: prefix);
        if (mounted) await ExcelIo.saveOrShare(context, f);
      } else {
        final File f = await PdfService.buildTableReport(
            title: title,
            subtitle: subtitle,
            headers: headers, // v120: بدون برعکس‌کردن دوباره (rtlTable خودش راست‌به‌چپ می‌چیند)
            rows: rows,
            preTables: <({String title, List<String> headers, List<List<String>> rows})>[if (summary != null) summary], // v120: تراز
            filePrefix: prefix,
            pageNumbers: true);
        if (mounted) await PdfOutput.show(context, f);
      }
    } catch (e) {
      if (mounted) snack(context, 'خروجی ناموفق بود: $e');
    }
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'xpdf':
        return _exportForExchanger(false);
      case 'xxls':
        return _exportForExchanger(true);
      case 'fpdf':
        return _exportFull(false);
      case 'fxls':
        return _exportFull(true);
      case 'edit':
        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PaymentBatchEditScreen(batch: _b)));
        return _load();
      case 'sent':
        await _saveBatch(<String, dynamic>{'state': 'sent'});
        return _load();
      case 'cancel':
        if (!await confirm(context, 'این فهرست لغو شود؟ (فقط فهرستی که پرداخت تأییدشده ندارد لغو می‌شود)')) return;
        await _saveBatch(<String, dynamic>{'state': 'cancelled'});
        return _load();
      case 'delete':
        if (!await confirm(context, 'این فهرست حذف شود؟')) return;
        await EntityStore.I.delete(_kEntity, widget.batchUid);
        if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Scaffold(appBar: AppBar(actions: const <Widget>[GuideButton('payment_batches')]), body: const Center(child: CircularProgressIndicator()));
    if (_b == null) return Scaffold(appBar: AppBar(actions: const <Widget>[GuideButton('payment_batches')]), body: const Center(child: Text('فهرست پیدا نشد')));
    return Scaffold(
      appBar: AppBar(title: Text('${(_b!['title'] ?? '') == '' ? 'فهرست' : _b!['title']} — ${_jd(_b!['date'])}'), actions: <Widget>[
        paymentBatchHelpButton(context), // v113
        PopupMenuButton<String>(
          onSelected: _menu,
          itemBuilder: (_) => <PopupMenuEntry<String>>[
            const PopupMenuItem<String>(value: 'xpdf', child: Text('لیست برای صراف (PDF)')),
            const PopupMenuItem<String>(value: 'xxls', child: Text('لیست برای صراف (Excel)')),
            const PopupMenuItem<String>(value: 'fpdf', child: Text('گزارش کامل (PDF)')),
            const PopupMenuItem<String>(value: 'fxls', child: Text('گزارش کامل (Excel)')),
            if (_canPay && !_cancelled) const PopupMenuItem<String>(value: 'edit', child: Text('ویرایش / افزودن ردیف')),
            if (_canPay && _b!['state'] == 'draft') const PopupMenuItem<String>(value: 'sent', child: Text('ارسال‌شده برای صراف')),
            if (_canPay && !_hasExec && !_cancelled) const PopupMenuItem<String>(value: 'cancel', child: Text('لغو فهرست')),
            if (_canPay && !_hasExec) const PopupMenuItem<String>(value: 'delete', child: Text('حذف فهرست')),
          ],
        ),
        const GuideButton('payment_batches'),
      ]),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: <Widget>[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: <Widget>[
                infoRow('عامل اجرا', _isXch ? 'صراف «$_agent»' : 'پرداخت خودمان'),
                infoRow('وضعیت', switch ('${_b!['state']}') { 'sent' => 'ارسال‌شده', 'cancelled' => 'لغو‌شده', _ => 'پیش‌نویس' }),
                if ((_b!['note'] ?? '') != '') infoRow('توضیح', '${_b!['note']}'),
              ]),
            ),
          ),
          for (final BatchLine l in _ls) _lineCard(l),
        ]),
      ),
    );
  }

  Widget _lineCard(BatchLine l) {
    final Color c = l.done ? Colors.green.shade800 : (l.closed ? Colors.grey.shade700 : (l.executed4 > 0 ? Colors.orange.shade800 : Colors.black87));
    final bool canAct = _canPay && !_cancelled && !l.done && !l.closed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('${l.holder} — ${batchAmount(l.payCcy, l.payAmount)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(l.account, textDirection: TextDirection.ltr),
          Text('از حساب «${l.party}»${l.fundCcy == 'IRR' ? '' : ' • نرخ ${faNum(l.rate)}'} • کسر از بدهی ${batchAmount(l.debtCcy, l.debtAmount)}'),
          Text('واریزشده ${batchAmount(l.payCcy, l.paidPay)} • مانده ${batchAmount(l.payCcy, l.leftPay)} • ${l.status}'
              '${l.closed && l.fundCcy != 'IRR' ? ' (نرخ برگشت ${faNum(l.closeRate)})' : ''}',
              style: TextStyle(color: c, fontWeight: FontWeight.w600)),
          if (canAct)
            Wrap(spacing: 8, children: <Widget>[
              FilledButton.tonal(onPressed: () => _approve(l), child: const Text('تأیید پرداخت')),
              if (l.executed4 > 0 || _b!['state'] == 'sent') OutlinedButton(onPressed: () => _close(l), child: const Text('برگشت مانده')),
            ]),
        ]),
      ),
    );
  }
}
