// v97 — فهرست دستور پرداخت/دریافت؛ فقط settlements اجرای واقعی و اثر حسابداری دارد.
import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'entity_store.dart';
import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'ledger.dart' show DueItem, loadDues;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'settle_calc.dart' show StlDoc, stlDocKey, stlQ4;
import 'settle_data.dart' show loadStlState;
import 'settle_data.dart' show stlRialPerStored;
import 'settle_ui.dart' show openSettlementForm, stlAmount;
import 'utils.dart' show jalaliDateFromDt;
import 'widgets.dart' show confirm, dateField, infoRow, snack, textField;

List<Map<String, dynamic>> _asRows(Object? raw) {
  if (raw is String) {
    try {
      raw = jsonDecode(raw);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }
  if (raw is! List) return <Map<String, dynamic>>[];
  return <Map<String, dynamic>>[
    for (final Object? x in raw)
      if (x is Map) Map<String, dynamic>.from(x)
  ];
}

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _fmtDate(Object? d) => d == null || '$d'.isEmpty
    ? '—'
    : jalaliDateFromDt(DateTime.tryParse('$d') ?? DateTime.now());
String _uid() => EntityStore.newUid();
bool get _canBatch =>
    StaffPerms.I.canAny(const <String>['payments.save', 'receipts.save']);

class PaymentBatchesScreen extends StatefulWidget {
  const PaymentBatchesScreen({super.key});
  @override
  State<PaymentBatchesScreen> createState() => _PaymentBatchesScreenState();
}

class _PaymentBatchesScreenState extends State<PaymentBatchesScreen> {
  bool _loading = true;
  bool _visible = false;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bool visible = await EntityStore.I.isVisible('payment_batches');
    final List<Map<String, dynamic>> rows = visible
        ? (await EntityStore.I.list('payment_batches'))
            .where((Map<String, dynamic> r) => r['deleted'] != true)
            .toList()
        : <Map<String, dynamic>>[];
    if (!mounted) return;
    setState(() {
      _visible = visible;
      _rows = rows;
      _loading = false;
    });
  }

  Future<void> _create() async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
            builder: (_) => const _CreatePaymentBatchScreen()));
    if (mounted) await _load();
  }

  Future<void> _open(Map<String, dynamic> row) async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
            builder: (_) => _PaymentBatchDetailScreen(batch: row)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: const Text('فهرست پرداخت و دریافت'),
            actions: <Widget>[
              IconButton(
                  onPressed: _load,
                  tooltip: 'بازخوانی',
                  icon: const Icon(Icons.refresh))
            ]),
        floatingActionButton: _visible && _canBatch
            ? FloatingActionButton.extended(
                onPressed: _create,
                icon: const Icon(Icons.playlist_add),
                label: const Text('فهرست تازه'))
            : null,
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : !_visible
                ? const Center(
                    child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                            'فهرست دستور پرداخت پس از به‌روزرسانی سرور و همگام‌سازی در دسترس است.',
                            textAlign: TextAlign.center)))
                : _rows.isEmpty
                    ? const Center(
                        child: Text('فهرست پرداخت یا دریافتی ثبت نشده است.'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                            padding: const EdgeInsets.all(12),
                            children: <Widget>[
                              for (final Map<String, dynamic> r in _rows)
                                Card(
                                    child: ListTile(
                                  leading: Icon(
                                      r['dir'] == 'pay'
                                          ? Icons.north_east
                                          : Icons.south_west,
                                      color: r['dir'] == 'pay'
                                          ? Colors.red.shade700
                                          : Colors.green.shade700),
                                  title: Text(
                                      '${r['title'] ?? 'فهرست'} • ${r['agent'] ?? (r['agent_kind'] == 'self' ? 'خودمان' : '')}'),
                                  subtitle: Text(
                                      '${_fmtDate(r['date'])} • ${r['state'] == 'sent' ? 'ارسال‌شده' : r['state'] == 'cancelled' ? 'لغوشده' : 'پیش‌نویس'} • ${_asRows(r['lines']).length} ردیف'),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () => _open(r),
                                )),
                            ])),
      );
}

class _DueDraft {
  final DueItem due;
  final StlDoc doc;
  final TextEditingController amount = TextEditingController();
  final TextEditingController beneficiary = TextEditingController();
  final TextEditingController accountNo = TextEditingController();
  final TextEditingController accountOwner = TextEditingController();
  final TextEditingController bank = TextEditingController();
  bool selected = false;
  _DueDraft(this.due, this.doc, double amount) {
    this.amount.text = amount
        .toStringAsFixed(4)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
  void dispose() {
    amount.dispose();
    beneficiary.dispose();
    accountNo.dispose();
    accountOwner.dispose();
    bank.dispose();
  }
}

class _CreatePaymentBatchScreen extends StatefulWidget {
  const _CreatePaymentBatchScreen();
  @override
  State<_CreatePaymentBatchScreen> createState() =>
      _CreatePaymentBatchScreenState();
}

class _CreatePaymentBatchScreenState extends State<_CreatePaymentBatchScreen> {
  bool _loading = true;
  bool _saving = false;
  String _dir = 'pay';
  String _agentKind = 'xch';
  DateTime _date = DateTime.now();
  final TextEditingController _title = TextEditingController();
  final TextEditingController _agent = TextEditingController();
  final TextEditingController _note = TextEditingController();
  List<_DueDraft> _drafts = <_DueDraft>[];
  final Map<String, int> _openByDoc = <String, int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _agent.dispose();
    _note.dispose();
    for (final _DueDraft d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final List<DueItem> due = await loadDues();
    final state = await loadStlState();
    _openByDoc
      ..clear()
      ..addEntries(state.docs.keys.map((String k) =>
          MapEntry<String, int>(k, state.match.docs[k]?.open4 ?? 0)));
    for (final _DueDraft d in _drafts) {
      d.dispose();
    }
    final List<_DueDraft> next = <_DueDraft>[];
    for (final DueItem i in due) {
      if (i.docType == null ||
          i.docId == null ||
          i.ccy != 'IRR' && i.ccyAmount == null && (i.fxRate ?? 0) <= 0)
        continue;
      final StlDoc? doc = state.docs[stlDocKey(i.docType!, i.docId!)];
      if (doc == null || doc.ccy != i.ccy) continue;
      final int open4 = state.match.docs[doc.key]?.open4 ?? 0;
      if (open4 <= 0) continue;
      final double dueCcy = i.ccy == 'IRR'
          ? i.amount * stlRialPerStored
          : (i.ccyAmount ??
              (i.amount * stlRialPerStored / (i.fxRate ?? doc.rate)));
      final double capped = dueCcy < open4 / 10000 ? dueCcy : open4 / 10000;
      if (capped <= 0) continue;
      next.add(_DueDraft(i, doc, capped));
    }
    if (!mounted) {
      for (final _DueDraft d in next) {
        d.dispose();
      }
      return;
    }
    setState(() {
      _drafts = next;
      _loading = false;
    });
  }

  List<_DueDraft> get _eligible => _drafts
      .where((_DueDraft d) => (d.due.receivable ? 'recv' : 'pay') == _dir)
      .toList()
    ..sort((_DueDraft a, _DueDraft b) => b.due.date.compareTo(a.due.date));

  String? _validate() {
    final List<_DueDraft> chosen =
        _eligible.where((_DueDraft d) => d.selected).toList();
    if (chosen.isEmpty) return 'حداقل یک سررسید را انتخاب کنید';
    if (_agentKind != 'self' && _agent.text.trim().isEmpty)
      return 'نام عامل اجرا را وارد کنید';
    final Map<String, int> sums = <String, int>{};
    for (final _DueDraft d in chosen) {
      final double amount = double.tryParse(d.amount.text.trim()) ?? 0;
      if (amount <= 0) return 'مبلغ هر ردیف باید بیشتر از صفر باشد';
      final String key = d.doc.key;
      sums[key] = (sums[key] ?? 0) + stlQ4(amount);
    }
    for (final MapEntry<String, int> e in sums.entries) {
      final StlDoc doc =
          _drafts.firstWhere((_DueDraft d) => d.doc.key == e.key).doc;
      // guard local UI; authoritative validation repeats on server.
      final int state = _openByDoc[doc.key] ?? 0;
      if (e.value > state)
        return 'جمع ردیف‌های فاکتور ${doc.label} از ماندهٔ باز بیشتر است';
    }
    return null;
  }

  Future<void> _save() async {
    final String? problem = _validate();
    if (problem != null) {
      snack(context, problem);
      return;
    }
    if (!await EntityStore.I.isVisible('payment_batches')) {
      if (mounted)
        snack(context,
            'سرور از فهرست دستور پشتیبانی نمی‌کند؛ ابتدا سرور را به‌روز و همگام‌سازی کنید.');
      return;
    }
    final List<Map<String, dynamic>> lines = <Map<String, dynamic>>[
      for (final _DueDraft d in _eligible.where((_DueDraft d) => d.selected))
        <String, dynamic>{
          'line_uid': _uid(),
          'party': d.doc.party,
          'doc_type': d.doc.t,
          'doc_id': d.doc.id,
          'due_table': d.due.table,
          'due_id': d.due.id,
          'due_date': _iso(d.due.date),
          'ccy': d.doc.ccy,
          'amount_ccy': double.parse(d.amount.text),
          'beneficiary': d.beneficiary.text.trim(),
          'account_no': d.accountNo.text.trim(),
          'account_owner': d.accountOwner.text.trim(),
          'bank': d.bank.text.trim(),
        },
    ];
    setState(() => _saving = true);
    try {
      await EntityStore.I.save('payment_batches', <String, dynamic>{
        'title': _title.text.trim().isEmpty
            ? (_dir == 'pay' ? 'فهرست پرداخت' : 'فهرست دریافت')
            : _title.text.trim(),
        'date': _iso(_date),
        'dir': _dir,
        'agent_kind': _agentKind,
        'agent': _agent.text.trim(),
        'state': 'draft',
        'lines': lines,
        'note': _note.text.trim(),
      });
      if (!mounted) return;
      snack(context,
          'فهرست دستور ذخیره شد؛ هنوز هیچ پرداختی در حساب‌ها ثبت نشده است.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) snack(context, 'ذخیرهٔ فهرست ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return Scaffold(
          appBar: AppBar(title: const Text('فهرست تازه')),
          body: const Center(child: CircularProgressIndicator()));
    final List<_DueDraft> list = _eligible;
    return Scaffold(
      appBar: AppBar(title: const Text('ساخت فهرست دستور')),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        SegmentedButton<String>(
            segments: const <ButtonSegment<String>>[
              ButtonSegment<String>(value: 'pay', label: Text('پرداختی')),
              ButtonSegment<String>(value: 'recv', label: Text('دریافتی')),
            ],
            selected: <String>{
              _dir
            },
            onSelectionChanged: (Set<String> s) =>
                setState(() => _dir = s.first),
            showSelectedIcon: false),
        const SizedBox(height: 10),
        dateField(context, 'تاریخ فهرست', _date,
            (DateTime d) => setState(() => _date = d)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
            value: _agentKind,
            decoration: const InputDecoration(
                labelText: 'چه کسی فهرست را اجرا می‌کند',
                border: OutlineInputBorder()),
            items: const <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(value: 'self', child: Text('خودمان')),
              DropdownMenuItem<String>(value: 'party', child: Text('طرف‌حساب')),
              DropdownMenuItem<String>(value: 'xch', child: Text('صراف')),
            ],
            onChanged: (String? v) => setState(() => _agentKind = v ?? 'self')),
        if (_agentKind != 'self') ...<Widget>[
          const SizedBox(height: 8),
          textField(_agent, _agentKind == 'xch' ? 'نام صراف' : 'نام طرف اجرا')
        ],
        const SizedBox(height: 8),
        textField(_title, 'عنوان فهرست (اختیاری)'),
        const SizedBox(height: 12),
        Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                    'ردیف‌ها بر اساس آخرین سررسید مرتب شده‌اند. دستور فقط فهرست است؛ پس از ثبت اجرای واقعی، مانده با شناسنامهٔ پرداخت/وصول کاهش می‌یابد.',
                    textAlign: TextAlign.center))),
        if (list.isEmpty)
          const Padding(
              padding: EdgeInsets.all(20),
              child: Text('سررسید باز و متصل به فاکتور برای این جهت پیدا نشد.',
                  textAlign: TextAlign.center)),
        for (final _DueDraft d in list) _draftTile(context, d),
        const SizedBox(height: 8),
        textField(_note, 'توضیح فهرست'),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: Text(_saving ? 'در حال ذخیره…' : 'ذخیرهٔ فهرست')),
      ]),
    );
  }

  Widget _draftTile(BuildContext context, _DueDraft d) => Card(
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: d.selected,
                    onChanged: (bool? v) =>
                        setState(() => d.selected = v == true),
                    title: Text('${d.doc.party} • ${d.doc.label}'),
                    subtitle: Text(
                        '${d.due.kind} • سررسید ${_fmtDate(d.due.date)} • ماندهٔ فاکتور ${stlAmount(d.doc.ccy, (_openByDoc[d.doc.key] ?? 0) / 10000)}'),
                    secondary: Text(d.doc.ccy),
                  ),
                  if (d.selected) ...<Widget>[
                    TextField(
                        controller: d.amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                            labelText: 'مبلغ دستور (${d.doc.ccy})',
                            border: const OutlineInputBorder(),
                            isDense: true),
                        onChanged: (_) => setState(() {})),
                    const SizedBox(height: 8),
                    TextField(
                        controller: d.beneficiary,
                        decoration: const InputDecoration(
                            labelText: 'ذی‌نفع (اختیاری)',
                            border: OutlineInputBorder(),
                            isDense: true)),
                    const SizedBox(height: 8),
                    TextField(
                        controller: d.accountNo,
                        decoration: const InputDecoration(
                            labelText: 'شماره حساب مقصد/مبدأ (اختیاری)',
                            border: OutlineInputBorder(),
                            isDense: true)),
                    const SizedBox(height: 8),
                    TextField(
                        controller: d.accountOwner,
                        decoration: const InputDecoration(
                            labelText: 'صاحب حساب (اختیاری)',
                            border: OutlineInputBorder(),
                            isDense: true)),
                    const SizedBox(height: 8),
                    TextField(
                        controller: d.bank,
                        decoration: const InputDecoration(
                            labelText: 'بانک (اختیاری)',
                            border: OutlineInputBorder(),
                            isDense: true)),
                  ],
                ])),
      );
}

class _PaymentBatchDetailScreen extends StatefulWidget {
  const _PaymentBatchDetailScreen({required this.batch});
  final Map<String, dynamic> batch;
  @override
  State<_PaymentBatchDetailScreen> createState() =>
      _PaymentBatchDetailScreenState();
}

class _PaymentBatchDetailScreenState extends State<_PaymentBatchDetailScreen> {
  bool _loading = true;
  bool _busy = false;
  List<Map<String, dynamic>> _lines = <Map<String, dynamic>>[];
  Map<String, double> _executed = <String, double>{};
  Map<String, StlDoc> _docs = <String, StlDoc>{};
  bool get _canSeeAccounts => widget.batch['dir'] == 'pay'
      ? StaffPerms.I.can('payments.save')
      : StaffPerms.I.can('receipts.save');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> lines = _asRows(widget.batch['lines']);
    final List<Map<String, dynamic>> settlements =
        await EntityStore.I.list('settlements');
    final Map<String, double> sums = <String, double>{};
    for (final Map<String, dynamic> s in settlements) {
      if (s['deleted'] == true) continue;
      if (s['batch_uid'] == widget.batch['uid'] &&
          (s['batch_line_uid'] ?? '').toString().isNotEmpty) {
        final String id = '${s['batch_line_uid']}';
        sums[id] = (sums[id] ?? 0) + _d(s['amount_ccy']);
      }
    }
    final state = await loadStlState();
    if (!mounted) return;
    setState(() {
      _lines = lines;
      _executed = sums;
      _docs = state.docs;
      _loading = false;
    });
  }

  Future<void> _execute(Map<String, dynamic> line) async {
    final String key =
        stlDocKey('${line['doc_type']}', (line['doc_id'] as num).toInt());
    final StlDoc? doc = _docs[key];
    if (doc == null) {
      snack(context, 'فاکتور در دسترس نیست؛ همگام‌سازی و مانده را بررسی کنید.');
      return;
    }
    final double left =
        _d(line['amount_ccy']) - (_executed['${line['line_uid']}'] ?? 0);
    final int open4 = (await loadStlState()).match.docs[key]?.open4 ?? 0;
    final int amount4 = stlQ4(left < open4 / 10000 ? left : open4 / 10000);
    if (amount4 <= 0) {
      snack(context, 'ماندهٔ قابل اجرا وجود ندارد');
      return;
    }
    await openSettlementForm(context,
        party: '${line['party']}',
        dir: '${widget.batch['dir']}',
        ccy: '${line['ccy']}',
        doc: doc,
        batchUid: '${widget.batch['uid']}',
        batchLineUid: '${line['line_uid']}',
        batchAmount4: amount4,
        dueTable: '${line['due_table']}',
        dueId: (line['due_id'] as num?)?.toInt());
    if (mounted) await _load();
  }

  Future<void> _setState(String state) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await EntityStore.I.save('payment_batches',
          <String, dynamic>{...widget.batch, 'state': state, 'lines': _lines},
          uid: '${widget.batch['uid']}');
      widget.batch['state'] = state;
      if (mounted)
        snack(
            context,
            state == 'sent'
                ? 'فهرست به‌عنوان ارسال‌شده ثبت شد'
                : 'فهرست لغو شد');
    } catch (e) {
      if (mounted) snack(context, 'ذخیرهٔ وضعیت ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (_executed.values.any((double x) => x > 0)) {
      snack(context, 'فهرستی که اجرای واقعی دارد حذف نمی‌شود.');
      return;
    }
    if (!await confirm(context, 'فهرست حذف شود؟') || !mounted) return;
    try {
      await EntityStore.I.delete('payment_batches', '${widget.batch['uid']}');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) snack(context, 'حذف فهرست ناموفق بود: $e');
    }
  }

  Future<void> _export({required bool excel}) async {
    final bool showAcct = _canSeeAccounts;
    final List<String> headers = <String>[
      'طرف‌حساب اصلی',
      'فاکتور',
      'سررسید',
      'ارز',
      'ذی‌نفع',
      if (showAcct) 'شماره حساب',
      if (showAcct) 'صاحب حساب',
      'مبلغ دستور',
      'اجراشده',
      'مانده',
      'وضعیت'
    ];
    final List<List<String>> rows = <List<String>>[
      for (final Map<String, dynamic> l in _lines)
        <String>[
          '${l['party']}',
          '${l['doc_type'] == 'purchase' ? 'خرید' : 'فروش'} #${l['doc_id']}',
          _fmtDate(l['due_date']),
          '${l['ccy']}',
          '${l['beneficiary'] ?? ''}',
          if (showAcct) '${l['account_no'] ?? ''}',
          if (showAcct) '${l['account_owner'] ?? ''}',
          '${l['amount_ccy']}',
          '${_executed['${l['line_uid']}'] ?? 0}',
          '${(_d(l['amount_ccy']) - (_executed['${l['line_uid']}'] ?? 0)).clamp(0, double.infinity)}',
          _lineStatus(l),
        ],
    ];
    final String title =
        '${widget.batch['title'] ?? 'فهرست'} — ${_fmtDate(widget.batch['date'])}';
    try {
      if (excel) {
        final File f = await ExcelIo.exportSheets(<({
          String name,
          List<List<String>> rows
        })>[
          (name: 'دستور و اجرا', rows: <List<String>>[headers, ...rows]),
        ], filePrefix: 'payment_batch');
        if (mounted) await ExcelIo.saveOrShare(context, f);
      } else {
        final File f = await PdfService.buildTableReport(
            title: title,
            subtitle: 'عامل اجرا: ${widget.batch['agent'] ?? 'خودمان'}',
            headers: headers.reversed.toList(),
            rows: <List<String>>[
              for (final List<String> r in rows) r.reversed.toList()
            ],
            filePrefix: 'payment_batch',
            pageNumbers: true);
        if (mounted) await PdfOutput.show(context, f);
      }
    } catch (e) {
      if (mounted) snack(context, 'خروجی ناموفق بود: $e');
    }
  }

  String _lineStatus(Map<String, dynamic> l) {
    final double used = _executed['${l['line_uid']}'] ?? 0;
    if (used <= 0) return 'در انتظار اجرا';
    return used + 0.00005 >= _d(l['amount_ccy']) ? 'کامل' : 'ناقص';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return Scaffold(
          appBar: AppBar(title: const Text('جزئیات فهرست')),
          body: const Center(child: CircularProgressIndicator()));
    final bool cancelled = widget.batch['state'] == 'cancelled';
    final bool hasExecution = _executed.values.any((double x) => x > 0);
    return Scaffold(
        appBar: AppBar(
            title: Text('${widget.batch['title'] ?? 'فهرست دستور'}'),
            actions: <Widget>[
              IconButton(
                  tooltip: 'PDF',
                  onPressed: () => _export(excel: false),
                  icon: const Icon(Icons.print_outlined)),
              IconButton(
                  tooltip: 'Excel',
                  onPressed: () => _export(excel: true),
                  icon: const Icon(Icons.table_view_outlined)),
              if (!hasExecution && !cancelled)
                IconButton(
                    tooltip: 'حذف فهرست',
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline)),
            ]),
        body: RefreshIndicator(
            onRefresh: _load,
            child:
                ListView(padding: const EdgeInsets.all(12), children: <Widget>[
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(children: <Widget>[
                        infoRow('جهت',
                            widget.batch['dir'] == 'pay' ? 'پرداخت' : 'دریافت'),
                        infoRow('عامل اجرا',
                            '${widget.batch['agent'] ?? 'خودمان'}'),
                        infoRow('تاریخ', _fmtDate(widget.batch['date'])),
                        infoRow(
                            'وضعیت فهرست',
                            cancelled
                                ? 'لغوشده'
                                : widget.batch['state'] == 'sent'
                                    ? 'ارسال‌شده'
                                    : 'پیش‌نویس'),
                        if ((widget.batch['note'] ?? '').toString().isNotEmpty)
                          infoRow('توضیح', '${widget.batch['note']}'),
                      ]))),
              if (widget.batch['state'] == 'draft' && !cancelled)
                FilledButton.tonal(
                    onPressed: _busy ? null : () => _setState('sent'),
                    child: const Text('ثبت ارسال فهرست')),
              if (!hasExecution && !cancelled)
                TextButton(
                    onPressed: _busy ? null : () => _setState('cancelled'),
                    child: const Text('لغو فهرست')),
              for (final Map<String, dynamic> l in _lines)
                _lineCard(l, cancelled),
            ])));
  }

  Widget _lineCard(Map<String, dynamic> l, bool cancelled) {
    final double used = _executed['${l['line_uid']}'] ?? 0;
    final double left = (_d(l['amount_ccy']) - used).clamp(0, double.infinity);
    final String status = _lineStatus(l);
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                      '${l['party']} • ${l['doc_type'] == 'purchase' ? 'خرید' : 'فروش'} #${l['doc_id']}',
                      style: Theme.of(context).textTheme.titleSmall),
                  infoRow('سررسید', _fmtDate(l['due_date'])),
                  infoRow('طرف‌حساب اصلی / ذی‌نفع',
                      '${l['party']} / ${l['beneficiary'] ?? '—'}'),
                  if (_canSeeAccounts &&
                      ((l['account_no'] ?? '').toString().isNotEmpty ||
                          (l['account_owner'] ?? '').toString().isNotEmpty))
                    infoRow('حساب / صاحب حساب',
                        '${l['account_no'] ?? '—'} / ${l['account_owner'] ?? '—'}${(l['bank'] ?? '').toString().isEmpty ? '' : ' • ${l['bank']}'}'),
                  infoRow('دستور',
                      '${Fmt.number(_d(l['amount_ccy']), dec: 4)} ${l['ccy']}'),
                  infoRow('اجراشده', '${Fmt.number(used, dec: 4)} ${l['ccy']}'),
                  infoRow('باقی‌مانده',
                      '${Fmt.number(left, dec: 4)} ${l['ccy']} • $status'),
                  if (!cancelled &&
                      left > 0 &&
                      widget.batch['state'] != 'cancelled')
                    Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton.tonalIcon(
                            onPressed: () => _execute(l),
                            icon: const Icon(Icons.payments_outlined),
                            label: const Text('ثبت اجرای واقعی'))),
                ])));
  }
}
