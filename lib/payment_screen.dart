import 'package:flutter/material.dart';
import 'guide.dart'; // v127: راهنما
import 'settle_ui.dart' show showDocTrails; // v93

import 'db.dart';
import 'fx_local.dart';
import 'ledger.dart' show setPaidWithCredit, updateLineWithCredit; // S36: paid toggle with return-credit accounting
import 'fmt.dart' show Fmt, MoneyField;
import 'fx_tx_fields.dart';
import 'notify_service.dart';
import 'pdf_output.dart';
import 'pay_terms_ui.dart';
import 'pdf_service.dart';
import 'utils.dart';
import 'widgets.dart';
import 'treasury_link.dart'; // v91 p5: optional internal account

class PaymentScreen extends StatefulWidget {
  final int purchaseId;
  final String purchaseLabel;
  const PaymentScreen({super.key, required this.purchaseId, required this.purchaseLabel});

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> with EditGuard<PaymentScreen> {
  bool _loading = true;
  late int _purchaseId;
  int? _paymentId;
  String? _payType; // lump | staged
  String? _stagedType; // credit | cheque

  Map<String, dynamic>? _purchase;
  List<Map<String, dynamic>> _lump = [];
  List<Map<String, dynamic>> _credit = [];
  List<Map<String, dynamic>> _cheque = [];

  double get _total {
    final p = _purchase;
    if (p == null) return 0;
    return (p['net_weight'] as num).toDouble() * (p['price'] as num).toDouble();
  }

  double get _settled {
    if (_payType == 'lump') {
      return _lump.where((r) => (r['paid'] as int? ?? 1) == 1).fold<double>(
          0, (s, r) => s + (r['amount'] as num).toDouble());
    } else if (_payType == 'staged' && _stagedType == 'credit') {
      return _credit.where((r) => (r['paid'] as int) == 1).fold<double>(
          0, (s, r) => s + (r['amount'] as num).toDouble());
    } else if (_payType == 'staged' && _stagedType == 'cheque') {
      return _cheque.where((r) => (r['paid'] as int) == 1).fold<double>(
          0, (s, r) => s + (r['amount'] as num).toDouble());
    } else if (_payType == 'mixed') {
      double sum = 0;
      for (final List<Map<String, dynamic>> rows in <List<Map<String, dynamic>>>[_lump, _credit, _cheque]) {
        for (final Map<String, dynamic> r in rows) {
          if ((r['paid'] as int? ?? 1) == 1) sum += (r['amount'] as num).toDouble();
        }
      }
      return sum;
    }
    return 0;
  }

  double get _remaining => _total - _settled;

  /// جمع همهٔ ردیف‌های ثبت‌شده (تسویه‌شده یا نه) به‌جز ردیفی که در حال ویرایش است
  double _othersSum(List<Map<String, dynamic>> rows, int? exceptId) => rows
      .where((r) => exceptId == null || r['id'] != exceptId)
      .fold<double>(0, (s, r) => s + (r['amount'] as num).toDouble());

  @override
  void initState() {
    super.initState();
    _purchaseId = widget.purchaseId;
    AppDb.I.version.addListener(_onDbChanged);
    _load();
  }

  @override
  void dispose() {
    AppDb.I.version.removeListener(_onDbChanged);
    FxTxController.docCcy = null; // v93
    super.dispose();
  }

  // بعد از هر دریافت از سرور شناسه‌ها عوض می‌شوند؛ صفحه باید دوباره خودش را با شناسه‌های جدید بسازد
  void _onDbChanged() {
    if (!mounted || _loading) return;
    _load();
  }

  Future<void> _load() async {
    _purchaseId = await AppDb.I.currentId('pur', _purchaseId);
    _purchase = await AppDb.I.purchaseById(_purchaseId);
    final String dc = '${_purchase?['ccy'] ?? ''}'.toUpperCase(); // v93: ارز فاکتور برای «سهم به ارز فاکتور» ردیف‌های ارز دیگر
    FxTxController.docCcy = dc.isEmpty || dc == 'IRT' || dc == 'IRR' || _purchase?['fx_rate'] == null ? null : dc;
    final pay = await AppDb.I.paymentOf(_purchaseId);
    _paymentId = pay?['id'] as int?;
    _payType = pay?['pay_type'] as String?;
    _stagedType = pay?['staged_type'] as String?;
    _lump = [];
    _credit = [];
    _cheque = [];
    if (_paymentId != null) {
      _lump = await AppDb.I.lumpTxList(_paymentId!);
      _credit = await AppDb.I.creditInstList(_paymentId!);
      _cheque = await AppDb.I.chequeInstList(_paymentId!);
    }
    if (mounted) setState(() => _loading = false);
  }

  String _typeLabel(String t, String? st) => t == 'lump'
      ? 'پرداخت یکجا'
      : t == 'mixed'
          ? 'پرداخت ترکیبی (نقد + قسط + چک)'
          : (st == 'cheque' ? 'پرداخت مرحله‌ای (چک)' : 'پرداخت مرحله‌ای (اعتباری/قسطی)');

  /// انتخاب یا تغییر نوع پرداخت همیشه با تأیید کاربر انجام می‌شود
  Future<void> _requestType(String t, String? st) async {
    if (t == _payType && st == _stagedType) return;
    final String msg = _payType == null
        ? 'نوع «${_typeLabel(t, st)}» انتخاب شود؟'
        : 'با تغییر نوع پرداخت از «${_typeLabel(_payType!, _stagedType)}» به «${_typeLabel(t, st)}»، '
            'همهٔ اطلاعات پرداخت قبلی (تراکنش‌ها، اقساط و چک‌ها) حذف می‌شوند و باید اطلاعات جدید را دوباره وارد کنید. ادامه می‌دهید؟';
    if (!await confirm(context, msg)) return;
    if (_payType != null) {
    for (final r in _credit) {
      await NotifyService.I.cancelCreditRow(r['id'] as int);
    }
    for (final r in _cheque) {
      await NotifyService.I.cancelChequeRow(r['id'] as int);
    }
    }
    await _setType(t, st);
  }

  Future<void> _setType(String payType, String? stagedType) async {
    _purchaseId = await AppDb.I.currentId('pur', _purchaseId);
    int? newId;
    if (!await saveConfirmed(context, () async { newId = await AppDb.I.setPaymentType(_purchaseId, payType, stagedType); },
        successMsg: 'نوع پرداخت ثبت شد')) {
      return;
    }
    _paymentId = newId;
    setState(() {
      _payType = payType;
      _stagedType = stagedType;
    });
    await _load();
  }

  Future<void> _exportPdf() async {
    try {
      final seller = '${_purchase?['seller'] ?? ''}'.trim();
      final file = await PdfService.buildPaymentLedger(
        title: seller.isEmpty ? 'رسید پرداخت' : 'رسید پرداخت — $seller',
        pesteCode: '${_purchase?['code'] ?? ''}',
        totalLabel: 'مبلغ کل خرید',
        total: _total,
        settled: _settled,
        remaining: _remaining,
        payType: _payType,
        stagedType: _stagedType,
        lump: _lump,
        credit: _credit,
        cheque: _cheque,
        directionLabels: const (
          from: 'از حساب',
          fromName: 'واریزکننده',
          to: 'به حساب',
          toName: 'مقصد'
        ),
      );
      await PdfOutput.show(context, file);
    } catch (e) {
      if (mounted) snack(context, 'خطا در ساخت PDF: $e');
    }
  }

  Future<void> _addLump() async {
    if (_lump.length >= kMaxLumpTx) {
      snack(context, 'حداکثر ${faNum(kMaxLumpTx)} تراکنش مجاز است');
      return;
    }
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LumpForm(total: _total, others: _othersSum(_lump, null)),
    );
    if (row == null) return;
    if (!await saveConfirmed(context, () => AppDb.I.addLumpTx(_paymentId!, row), successMsg: 'تراکنش پرداخت با موفقیت ثبت شد')) return;
    await _load();
  }

  Future<void> _editLump(Map<String, dynamic> existing) async {
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LumpForm(existing: existing, total: _total, others: _othersSum(_lump, existing['id'] as int?)),
    );
    if (row == null) return;
    if (!await saveConfirmed(context, () => updateLineWithCredit('lump_tx', existing['id'] as int, row, existing['paid'] == 1, AppDb.I.updateLumpTx), successMsg: 'ویرایش با موفقیت ثبت شد')) return;
    await _load();
  }

  Future<void> _toggleLumpPaid(Map<String, dynamic> row, bool paid) async {
    if (!await saveConfirmed(context, () => setPaidWithCredit('lump_tx', row['id'] as int, paid), successMsg: 'وضعیت تسویه با موفقیت ثبت شد')) return;
    await _load();
  }

  Future<void> _addCredit() async {
    if (_credit.length >= kMaxStagedTx) {
      snack(context, 'حداکثر ${faNum(kMaxStagedTx)} قسط مجاز است');
      return;
    }
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CreditForm(total: _total, others: _othersSum(_credit, null)),
    );
    if (row == null) return;
    int? id;
    if (!await saveConfirmed(context, () async { id = await AppDb.I.addCreditInst(_paymentId!, row); }, successMsg: 'قسط پرداخت با موفقیت ثبت شد')) return;
    if (id != null) {
      await NotifyService.I.scheduleCreditRow({...row, 'id': id});
    }
    await _load();
  }

  Future<void> _editCredit(Map<String, dynamic> existing) async {
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CreditForm(existing: existing, total: _total, others: _othersSum(_credit, existing['id'] as int?)),
    );
    if (row == null) return;
    if (!await saveConfirmed(context, () => updateLineWithCredit('credit_inst', existing['id'] as int, row, existing['paid'] == 1, AppDb.I.updateCreditInst), successMsg: 'ویرایش با موفقیت ثبت شد')) return;
    if (row['paid'] == 1) {
      await NotifyService.I.cancelCreditRow(existing['id'] as int);
    } else {
      await NotifyService.I.scheduleCreditRow({...row, 'id': existing['id']});
    }
    await _load();
  }

  Future<void> _toggleCreditPaid(Map<String, dynamic> row, bool paid) async {
    final updated = Map<String, dynamic>.from(row)..remove('id')..remove('payment_id');
    updated['paid'] = paid ? 1 : 0;
    if (!await saveConfirmed(context, () => setPaidWithCredit('credit_inst', row['id'] as int, paid), successMsg: 'وضعیت تسویه با موفقیت ثبت شد')) return;
    if (paid) {
      await NotifyService.I.cancelCreditRow(row['id'] as int);
    } else {
      await NotifyService.I.scheduleCreditRow({...updated, 'id': row['id']});
    }
    await _load();
  }

  Future<void> _addCheque() async {
    if (_cheque.length >= kMaxStagedTx) {
      snack(context, 'حداکثر ${faNum(kMaxStagedTx)} چک مجاز است');
      return;
    }
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ChequeForm(total: _total, others: _othersSum(_cheque, null)),
    );
    if (row == null) return;
    int? id;
    if (!await saveConfirmed(context, () async { id = await AppDb.I.addChequeInst(_paymentId!, row); }, successMsg: 'چک پرداخت با موفقیت ثبت شد')) return;
    if (id != null) {
      await NotifyService.I.scheduleChequeRow({...row, 'id': id});
    }
    await _load();
  }

  Future<void> _editCheque(Map<String, dynamic> existing) async {
    final row = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ChequeForm(existing: existing, total: _total, others: _othersSum(_cheque, existing['id'] as int?)),
    );
    if (row == null) return;
    if (!await saveConfirmed(context, () => updateLineWithCredit('cheque_inst', existing['id'] as int, row, existing['paid'] == 1, AppDb.I.updateChequeInst), successMsg: 'ویرایش با موفقیت ثبت شد')) return;
    if (row['paid'] == 1) {
      await NotifyService.I.cancelChequeRow(existing['id'] as int);
    } else {
      await NotifyService.I.scheduleChequeRow({...row, 'id': existing['id']});
    }
    await _load();
  }

  Future<void> _toggleChequePaid(Map<String, dynamic> row, bool paid) async {
    final updated = Map<String, dynamic>.from(row)..remove('id')..remove('payment_id');
    updated['paid'] = paid ? 1 : 0;
    if (!await saveConfirmed(context, () => setPaidWithCredit('cheque_inst', row['id'] as int, paid), successMsg: 'وضعیت تسویه با موفقیت ثبت شد')) return;
    if (paid) {
      await NotifyService.I.cancelChequeRow(row['id'] as int);
    } else {
      await NotifyService.I.scheduleChequeRow({...updated, 'id': row['id']});
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('پرداخت — ${widget.purchaseLabel}'),
        actions: [
          if (!_loading) // v93: پرداخت چندمرحله‌ای / از طریق صراف (شناسنامه)
            IconButton(
              onPressed: () => showDocTrails(context, isPurchase: true, docId: _purchaseId),
              icon: const Icon(Icons.currency_exchange),
              tooltip: 'پرداخت از طریق صراف یا چندمرحله‌ای',
            ),
          if (!_loading)
            IconButton(
              onPressed: _exportPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'خروجی PDF',
            ),
          const GuideButton('payment'),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _summaryCard(context),
                const SizedBox(height: 16),
                sectionTitle(context, 'نوع پرداخت'),
                Card(
                  child: Column(children: [
                    RadioListTile<String>(
                      value: 'lump',
                      groupValue: _payType,
                      title: const Text('پرداخت یکجا'),
                      onChanged: (v) => _requestType('lump', null),
                    ),
                    RadioListTile<String>(
                      value: 'staged',
                      groupValue: _payType,
                      title: const Text('پرداخت مرحله‌ای'),
                      onChanged: (v) => _requestType('staged', _stagedType ?? 'credit'),
                    ),
                    RadioListTile<String>(
                      value: 'mixed',
                      groupValue: _payType,
                      title: const Text('ترکیبی (نقد + قسط + چک)'),
                      onChanged: (v) => _requestType('mixed', null),
                    ),
                  ]),
                ),
                if (_payType == 'staged') ...[
                  const SizedBox(height: 8),
                  Card(
                    child: Column(children: [
                      RadioListTile<String>(
                        value: 'credit',
                        groupValue: _stagedType,
                        title: const Text('تسویه اعتباری (قسطی)'),
                        onChanged: (v) => _requestType('staged', 'credit'),
                      ),
                      RadioListTile<String>(
                        value: 'cheque',
                        groupValue: _stagedType,
                        title: const Text('چک'),
                        onChanged: (v) => _requestType('staged', 'cheque'),
                      ),
                    ]),
                  ),
                ],
                const SizedBox(height: 16),
                if (_payType == 'lump') _lumpSection(),
                if (_payType == 'staged' && _stagedType == 'credit') _creditSection(),
                if (_payType == 'staged' && _stagedType == 'cheque') _chequeSection(),
                if (_payType == 'mixed') ...[
                  _lumpSection(),
                  const SizedBox(height: 12),
                  _creditSection(),
                  const SizedBox(height: 12),
                  _chequeSection(),
                  const SizedBox(height: 12),
                  PayTermsPreview(installments: <Map<String, dynamic>>[
                    ..._credit,
                    ..._cheque,
                  ]),
                ],
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _summaryCard(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          infoRow('مبلغ کل خرید', '${Fmt.money(_total)}'),
          infoRow('تسویه شده', '${Fmt.money(_settled)}'),
          infoRow(_remaining >= 0 ? 'باقیمانده' : 'پرداخت اضافی',
              '${Fmt.money(_remaining.abs())}'),
        ]),
      ),
    );
  }

  Widget _lumpSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: sectionTitle(context, 'تراکنش‌های پرداخت یکجا (${faNum(_lump.length)}/${faNum(kMaxLumpTx)})')),
        IconButton(onPressed: _addLump, icon: const Icon(Icons.add_circle_outline)),
      ]),
      if (_lump.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('هنوز تراکنشی ثبت نشده')),
      for (final r in _lump)
        Card(
          child: ListTile(
            onTap: () => _editLump(r),
            leading: Checkbox(
              value: (r['paid'] as int? ?? 1) == 1,
              onChanged: (v) => _toggleLumpPaid(r, v ?? false),
            ),
            title: Text('${Fmt.money(r['amount'] as num)} — ${jalaliDate(r['date'] as String)}'),
            subtitle: Text('از ${r['from_account'] ?? '-'} (${r['payer_name'] ?? '-'})\nبه ${r['to_account'] ?? '-'} (${r['seller_name'] ?? '-'})'
                '${(r['paid'] as int? ?? 1) == 1 ? '\nتسویه شده' : ''}'),
            isThreeLine: true,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirm(context, 'این تراکنش حذف شود؟')) {
                  await saveConfirmed(context, () => AppDb.I.deleteLumpTx(r['id'] as int), successMsg: 'حذف شد');
                  await _load();
                }
              },
            ),
          ),
        ),
    ]);
  }

  Widget _creditSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: sectionTitle(context, 'اقساط اعتباری (${faNum(_credit.length)}/${faNum(kMaxStagedTx)})')),
        IconButton(onPressed: _addCredit, icon: const Icon(Icons.add_circle_outline)),
      ]),
      if (_credit.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('هنوز قسطی ثبت نشده')),
      for (final r in _credit)
        Card(
          child: ListTile(
            onTap: () => _editCredit(r),
            leading: Checkbox(
              value: (r['paid'] as int) == 1,
              onChanged: (v) => _toggleCreditPaid(r, v ?? false),
            ),
            title: Text('${Fmt.money(r['amount'] as num)} — سررسید ${jalaliDate(r['due_date'] as String)}'),
            subtitle: Text('از ${r['from_account'] ?? '-'} (${r['payer_name'] ?? '-'})\nبه ${r['to_account'] ?? '-'} (${r['seller_name'] ?? '-'})'
                '${(r['paid'] as int) == 1 ? '\nپرداخت شده' : ''}'),
            isThreeLine: true,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirm(context, 'این قسط حذف شود؟')) {
                  await NotifyService.I.cancelCreditRow(r['id'] as int);
                  await saveConfirmed(context, () => AppDb.I.deleteCreditInst(r['id'] as int), successMsg: 'حذف شد');
                  await _load();
                }
              },
            ),
          ),
        ),
    ]);
  }

  Widget _chequeSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: sectionTitle(context, 'چک‌ها (${faNum(_cheque.length)}/${faNum(kMaxStagedTx)})')),
        IconButton(onPressed: _addCheque, icon: const Icon(Icons.add_circle_outline)),
      ]),
      if (_cheque.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('هنوز چکی ثبت نشده')),
      for (final r in _cheque)
        Card(
          child: ListTile(
            onTap: () => _editCheque(r),
            leading: Checkbox(
              value: (r['paid'] as int) == 1,
              onChanged: (v) => _toggleChequePaid(r, v ?? false),
            ),
            title: Text('${Fmt.money(r['amount'] as num)} — سررسید ${jalaliDate(r['due_date'] as String)}'),
            subtitle: Text('چک ${r['cheque_no'] ?? '-'} — بانک ${r['bank_name'] ?? '-'}\n'
                'از ${r['from_account'] ?? '-'} (${r['payer_name'] ?? '-'}) به ${r['to_account'] ?? '-'} (${r['seller_name'] ?? '-'})'
                '${(r['paid'] as int) == 1 ? '\nپرداخت شده' : ''}'),
            isThreeLine: true,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirm(context, 'این چک حذف شود؟')) {
                  await NotifyService.I.cancelChequeRow(r['id'] as int);
                  await saveConfirmed(context, () => AppDb.I.deleteChequeInst(r['id'] as int), successMsg: 'حذف شد');
                  await _load();
                }
              },
            ),
          ),
        ),
    ]);
  }
}

// ------------------- فرم تراکنش یکجا -------------------
class _LumpForm extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final double total;
  final double others;
  const _LumpForm({this.existing, this.total = 0, this.others = 0});
  @override
  State<_LumpForm> createState() => _LumpFormState();
}

class _LumpFormState extends State<_LumpForm> {
  final _form = GlobalKey<FormState>();
  late final FxTxController _fx;
  late final TextEditingController _amount;
  late final TextEditingController _fromAccount;
  String? _acct; // v91 p5: uid صندوق/حساب بانکی (اختیاری)
  late final TextEditingController _payerName;
  late final TextEditingController _toAccount;
  late final TextEditingController _sellerName;
  DateTime? _date;
  bool _paid = true;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _amount = TextEditingController();
    if (e != null) MoneyField.setStored(_amount, e['amount'] as num);
    _fx = FxTxController(_amount);
    _fx.load(e).then((_) {
      if (mounted) setState(() {});
    });
    _fromAccount = TextEditingController(text: e?['from_account'] as String? ?? '');
    _acct = e?['account_uid'] as String?; // v91 p5
    _payerName = TextEditingController(text: e?['payer_name'] as String? ?? '');
    _toAccount = TextEditingController(text: e?['to_account'] as String? ?? '');
    _sellerName = TextEditingController(text: e?['seller_name'] as String? ?? '');
    _date = e == null ? DateTime.now() : DateTime.parse(e['date'] as String);
    _paid = e == null ? true : (e['paid'] as int? ?? 1) == 1;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final String? fxErr = _fx.validate();
    if (fxErr != null) {
      snack(context, fxErr);
      return;
    }
    Navigator.pop(context, {
      ..._fx.fields(),
      'amount': MoneyField.stored(_amount) ?? 0,
      'date': (_date ?? DateTime.now()).toIso8601String(),
      'from_account': _fromAccount.text.trim(),
      'account_uid': _acct, // v91 p5
      'payer_name': _payerName.text.trim(),
      'to_account': _toAccount.text.trim(),
      'seller_name': _sellerName.text.trim(),
      'paid': _paid ? 1 : 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 16, right: 16, top: 16),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.existing == null ? 'تراکنش جدید' : 'ویرایش تراکنش',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              FxTxFields(c: _fx, dateIso: fxIsoDate(_date ?? DateTime.now()), onChanged: () => setState(() {})),
              MoneyField(controller: _amount, label: 'مبلغ', required: true),
              OverpayWarning(controller: _amount, total: widget.total, others: widget.others),
              dateField(context, 'تاریخ واریز', _date, (d) => setState(() => _date = d)),
              InternalAccountPicker( // v91 p5: اختیاری
                value: _acct,
                onChanged: (String? u, InternalAccount? a) => setState(() {
                  _acct = u;
                  if (a != null && _fromAccount.text.trim().isEmpty) _fromAccount.text = a.name;
                }),
              ),
              textField(_fromAccount, 'از کدام حساب'),
              textField(_payerName, 'به نام چه کسی (واریزکننده)'),
              textField(_toAccount, 'به کدام حساب فروشنده'),
              textField(_sellerName, 'به نام چه کسی (فروشنده)'),
              SwitchListTile(
                value: _paid,
                onChanged: (v) => setState(() => _paid = v),
                title: const Text('تسویه شده'),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              FilledButton(onPressed: _save, child: const Text('ذخیره')),
              const SizedBox(height: 16),
            ]),
          ),
        ),
      ),
    );
  }
}

// ------------------- فرم قسط اعتباری -------------------
class _CreditForm extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final double total;
  final double others;
  const _CreditForm({this.existing, this.total = 0, this.others = 0});
  @override
  State<_CreditForm> createState() => _CreditFormState();
}

class _CreditFormState extends State<_CreditForm> {
  final _form = GlobalKey<FormState>();
  late final FxTxController _fx;
  late final TextEditingController _amount;
  late final TextEditingController _fromAccount;
  String? _acct; // v91 p5: uid صندوق/حساب بانکی (اختیاری)
  late final TextEditingController _payerName;
  late final TextEditingController _toAccount;
  late final TextEditingController _sellerName;
  DateTime? _due;
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _amount = TextEditingController();
    if (e != null) MoneyField.setStored(_amount, e['amount'] as num);
    _fx = FxTxController(_amount);
    _fx.load(e).then((_) {
      if (mounted) setState(() {});
    });
    _fromAccount = TextEditingController(text: e?['from_account'] as String? ?? '');
    _acct = e?['account_uid'] as String?; // v91 p5
    _payerName = TextEditingController(text: e?['payer_name'] as String? ?? '');
    _toAccount = TextEditingController(text: e?['to_account'] as String? ?? '');
    _sellerName = TextEditingController(text: e?['seller_name'] as String? ?? '');
    _due = e == null ? DateTime.now() : DateTime.parse(e['due_date'] as String);
    _paid = e != null && (e['paid'] as int) == 1;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_due == null) {
      snack(context, 'سررسید را انتخاب کنید');
      return;
    }
    final String? fxErr = _fx.validate();
    if (fxErr != null) {
      snack(context, fxErr);
      return;
    }
    Navigator.pop(context, {
      ..._fx.fields(),
      'amount': MoneyField.stored(_amount) ?? 0,
      'due_date': _due!.toIso8601String(),
      'from_account': _fromAccount.text.trim(),
      'account_uid': _acct, // v91 p5
      'payer_name': _payerName.text.trim(),
      'to_account': _toAccount.text.trim(),
      'seller_name': _sellerName.text.trim(),
      'paid': _paid ? 1 : 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 16, right: 16, top: 16),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.existing == null ? 'قسط جدید' : 'ویرایش قسط', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              FxTxFields(c: _fx, dateIso: fxIsoDate(_due ?? DateTime.now()), onChanged: () => setState(() {})),
              MoneyField(controller: _amount, label: 'مبلغ قسط', required: true),
              OverpayWarning(controller: _amount, total: widget.total, others: widget.others),
              dateField(context, 'تاریخ سررسید', _due, (d) => setState(() => _due = d)),
              InternalAccountPicker( // v91 p5: اختیاری
                value: _acct,
                onChanged: (String? u, InternalAccount? a) => setState(() {
                  _acct = u;
                  if (a != null && _fromAccount.text.trim().isEmpty) _fromAccount.text = a.name;
                }),
              ),
              textField(_fromAccount, 'از کدام حساب'),
              textField(_payerName, 'به نام چه کسی (واریزکننده)'),
              textField(_toAccount, 'به کدام حساب فروشنده'),
              textField(_sellerName, 'به نام چه کسی (فروشنده)'),
              SwitchListTile(
                value: _paid,
                onChanged: (v) => setState(() => _paid = v),
                title: const Text('پرداخت شده'),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              FilledButton(onPressed: _save, child: const Text('ذخیره')),
              const SizedBox(height: 16),
            ]),
          ),
        ),
      ),
    );
  }
}

// ------------------- فرم چک -------------------
class _ChequeForm extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final double total;
  final double others;
  const _ChequeForm({this.existing, this.total = 0, this.others = 0});
  @override
  State<_ChequeForm> createState() => _ChequeFormState();
}

class _ChequeFormState extends State<_ChequeForm> {
  final _form = GlobalKey<FormState>();
  late final FxTxController _fx;
  late final TextEditingController _amount;
  late final TextEditingController _chequeNo;
  late final TextEditingController _sayad = TextEditingController(); // S35.T35.7c: شناسهٔ صیاد
  late final TextEditingController _bankName;
  late final TextEditingController _fromAccount;
  String? _acct; // v91 p5: uid صندوق/حساب بانکی (اختیاری)
  late final TextEditingController _payerName;
  late final TextEditingController _toAccount;
  late final TextEditingController _sellerName;
  DateTime? _due;
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _amount = TextEditingController();
    if (e != null) MoneyField.setStored(_amount, e['amount'] as num);
    _fx = FxTxController(_amount);
    _fx.load(e).then((_) {
      if (mounted) setState(() {});
    });
    _chequeNo = TextEditingController(text: e?['cheque_no'] as String? ?? '');
    _sayad.text = (e?['sayad_id'] as String?) ?? '';
    _bankName = TextEditingController(text: e?['bank_name'] as String? ?? '');
    _fromAccount = TextEditingController(text: e?['from_account'] as String? ?? '');
    _acct = e?['account_uid'] as String?; // v91 p5
    _payerName = TextEditingController(text: e?['payer_name'] as String? ?? '');
    _toAccount = TextEditingController(text: e?['to_account'] as String? ?? '');
    _sellerName = TextEditingController(text: e?['seller_name'] as String? ?? '');
    _due = e == null ? DateTime.now() : DateTime.parse(e['due_date'] as String);
    _paid = e != null && (e['paid'] as int) == 1;
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    if (_due == null) {
      snack(context, 'سررسید را انتخاب کنید');
      return;
    }
    final String? fxErr = _fx.validate();
    if (fxErr != null) {
      snack(context, fxErr);
      return;
    }
    final String sy = sayadDigitsFa(_sayad.text); // S35.T35.7c: format check only (16 digits)
    if (sy.isNotEmpty && !RegExp(r'^\d{16}$').hasMatch(sy)) {
      snack(context, 'شناسهٔ صیاد باید ۱۶ رقم باشد');
      return;
    }
    Navigator.pop(context, {
      ..._fx.fields(),
      'amount': MoneyField.stored(_amount) ?? 0,
      'due_date': _due!.toIso8601String(),
      'cheque_no': _chequeNo.text.trim(),
      'sayad_id': sy.isEmpty ? null : sy,
      'bank_name': _bankName.text.trim(),
      'from_account': _fromAccount.text.trim(),
      'account_uid': _acct, // v91 p5
      'payer_name': _payerName.text.trim(),
      'to_account': _toAccount.text.trim(),
      'seller_name': _sellerName.text.trim(),
      'paid': _paid ? 1 : 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 16, right: 16, top: 16),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.existing == null ? 'چک جدید' : 'ویرایش چک', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              FxTxFields(c: _fx, dateIso: fxIsoDate(_due ?? DateTime.now()), onChanged: () => setState(() {})),
              MoneyField(controller: _amount, label: 'مبلغ چک', required: true),
              OverpayWarning(controller: _amount, total: widget.total, others: widget.others),
              dateField(context, 'تاریخ سررسید چک', _due, (d) => setState(() => _due = d)),
              textField(_chequeNo, 'شماره چک'),
              textField(_sayad, 'شناسهٔ صیاد (۱۶ رقم) — اختیاری'), // S35.T35.7c
              textField(_bankName, 'نام بانک'),
              InternalAccountPicker( // v91 p5: اختیاری
                value: _acct,
                onChanged: (String? u, InternalAccount? a) => setState(() {
                  _acct = u;
                  if (a != null && _fromAccount.text.trim().isEmpty) _fromAccount.text = a.name;
                }),
              ),
              textField(_fromAccount, 'از کدام حساب'),
              textField(_payerName, 'به نام چه کسی (واریزکننده)'),
              textField(_toAccount, 'به کدام حساب فروشنده'),
              textField(_sellerName, 'به نام چه کسی (فروشنده)'),
              SwitchListTile(
                value: _paid,
                onChanged: (v) => setState(() => _paid = v),
                title: const Text('پرداخت شده'),
                contentPadding: EdgeInsets.zero,
              ),
              const SizedBox(height: 8),
              FilledButton(onPressed: _save, child: const Text('ذخیره')),
              const SizedBox(height: 16),
            ]),
          ),
        ),
      ),
    );
  }
}

/// S35.T35.7c: Persian digits → ASCII; spaces and dashes removed (sayad id input).
String sayadDigitsFa(String raw) {
  const String fa = '۰۱۲۳۴۵۶۷۸۹';
  final StringBuffer b = StringBuffer();
  for (final String ch in raw.split('')) {
    final int idx = fa.indexOf(ch);
    b.write(idx >= 0 ? '$idx' : ch);
  }
  return b.toString().replaceAll(RegExp(r'[\s-]'), '');
}
