import 'package:flutter/material.dart';
import 'guide.dart'; // v127: راهنما
import 'fmt.dart' show Fmt;

import 'dart:io';

import 'cheque_ui.dart';
import 'doc_schedule.dart' show loadDocGoods; // v99
import 'doc_schedule_ui.dart' show openDocSchedule; // v98
import 'live_query.dart';
import 'ledger.dart';
import 'notify_service.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'payment_batches_ui.dart';
import 'utils.dart';
import 'widgets.dart';

enum _DueFilter { all, payable, receivable }

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// چند روز تا سررسید (منفی = گذشته)
int daysUntil(DateTime due) =>
    _dayOf(due).difference(_dayOf(DateTime.now())).inDays;

String dueWhen(DateTime due) {
  final n = daysUntil(due);
  if (n == 0) return 'امروز';
  if (n > 0) return '${faNum(n)} روز دیگر';
  return '${faNum(-n)} روز گذشته';
}

/// صفحهٔ سررسیدها: همهٔ چک‌ها، اقساط و پرداخت‌های زمان‌دار — هم پرداختی هم دریافتی
class DuesScreen extends StatefulWidget {
  const DuesScreen({super.key});
  @override
  State<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends State<DuesScreen> {
  _DueFilter _filter = _DueFilter.all;
  Map<String, String> _goods = <String, String>{}; // v99: شرح پستهٔ هر فاکتور

  String? _goodsOf(DueItem i) =>
      i.goods ?? (i.docId == null ? null : _goods['${i.docType == 'sale' ? 's' : 'p'}${i.docId}']);

  /// v99: سررسیدها + شرح پستهٔ فاکتورهایشان
  Future<List<DueItem>> _loadAll() async {
    final List<DueItem> l = await loadDues();
    try {
      _goods = await loadDocGoods(<String>{
        for (final DueItem i in l)
          if (i.docId != null && i.goods == null) '${i.docType == 'sale' ? 's' : 'p'}${i.docId}'
      });
    } catch (_) {}
    return l;
  }

  Future<void> _cancelNotification(DueItem i) async {
    try {
      switch (i.table) {
        case 'credit_inst':
          await NotifyService.I.cancelCreditRow(i.id);
          break;
        case 'cheque_inst':
          await NotifyService.I.cancelChequeRow(i.id);
          break;
        case 'receipt_credit_inst':
          await NotifyService.I.cancelReceiptCreditRow(i.id);
          break;
        case 'receipt_cheque_inst':
          await NotifyService.I.cancelReceiptChequeRow(i.id);
          break;
        case 'loan_dues':
          await NotifyService.I.cancelLoanRow(i.id);
          break;
      }
    } catch (_) {}
  }

  Future<void> _markDone(DueItem i) async {
    final verb = i.receivable ? 'دریافت' : 'پرداخت';
    final who =
        i.party.isEmpty ? '' : ' ${i.receivable ? 'از' : 'به'} ${i.party}';
    final ok = await confirm(context,
        '${i.kind} به مبلغ ${Fmt.money(i.amount)}$who «$verb شد» ثبت شود؟');
    if (!ok) return;
    final done = await saveConfirmed(
        context,
        () => setPaidWithCredit(i.table, i.id, true,
            shownAmount: i.amount), // S36: i.amount = reduced (shown) amount
        successMsg: '$verb با موفقیت ثبت شد');
    if (!done) return;
    await _cancelNotification(i);
  }

  /// v98: چاپ فهرست سررسیدهای باز (راست‌چین)
  Future<void> _print(List<DueItem> list) async {
    final List<String> headers = <String>['تاریخ', 'نوع', 'طرف‌حساب', 'فاکتور', 'پسته', 'چک', 'مبلغ برنامه', 'مانده'];
    final List<List<String>> rows = <List<String>>[
      for (final DueItem i in list)
        <String>[
          jalaliDateFromDt(i.date),
          '${i.receivable ? 'دریافتنی' : 'پرداختنی'} ${i.kind}',
          i.party,
          i.docId == null ? '' : '${i.docType == 'sale' ? 'فروش' : 'خرید'} #${i.docId}',
          _goodsOf(i) ?? '',
          <String>[if ((i.ref ?? '').isNotEmpty) i.ref!, if ((i.bank ?? '').isNotEmpty) i.bank!].join(' '),
          i.originalAmount == null ? '' : (i.ccy == 'IRR' ? Fmt.money(i.originalAmount!) : faCcy(i.ccy, i.originalAmount!, dec: 2)),
          i.ccy != 'IRR' && i.ccyAmount != null ? faCcy(i.ccy, i.ccyAmount!, dec: 2) : Fmt.money(i.amount),
        ],
    ];
    try {
      final File f = await PdfService.buildTableReport(
          title: 'سررسیدهای باز',
          subtitle: jalaliDateFromDt(DateTime.now()),
          headers: headers, // v120: بدون برعکس‌کردن دوباره (rtlTable خودش راست‌به‌چپ می‌چیند)
          rows: rows,
          filePrefix: 'dues',
          pageNumbers: true);
      if (mounted) await PdfOutput.show(context, f);
    } catch (e) {
      if (mounted) snack(context, 'چاپ ناموفق بود: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سررسیدها'), actions: <Widget>[
        IconButton(
          tooltip: 'مدیریت چک',
          icon: const Icon(Icons.receipt_outlined),
          onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                  builder: (_) => const ChequeListScreen())),
        ),
        IconButton(
          tooltip: 'فهرست پرداخت صراف',
          icon: const Icon(Icons.playlist_add_check),
          onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                  builder: (_) => const PaymentBatchesScreen())),
        ),
        const GuideButton('dues'),
      ]),
      body: LiveQuery<List<DueItem>>(
        load: _loadAll,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(child: Text('خطا: ${snap.error}'));
          }
          if (!snap.hasData)
            return const Center(child: CircularProgressIndicator());
          final all = snap.data!;
          final list = all.where((i) {
            if (_filter == _DueFilter.payable) return !i.receivable;
            if (_filter == _DueFilter.receivable) return i.receivable;
            return true;
          }).toList();

          double pay = 0, rec = 0, overdue = 0;
          for (final i in all) {
            if (i.receivable) {
              rec += i.amount;
            } else {
              pay += i.amount;
            }
            if (daysUntil(i.date) < 0) overdue += i.amount;
          }

          final lateList = list.where((i) => daysUntil(i.date) < 0).toList();
          final soon = list.where((i) {
            final n = daysUntil(i.date);
            return n >= 0 && n <= 7;
          }).toList();
          final later = list.where((i) => daysUntil(i.date) > 7).toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    infoRow('جمع پرداختی‌های باقی‌مانده', '${Fmt.money(pay)}'),
                    infoRow('جمع دریافتی‌های باقی‌مانده', '${Fmt.money(rec)}'),
                    if (overdue > 0)
                      infoRow('سررسید گذشته', '${Fmt.money(overdue)}',
                          valueColor: Theme.of(context).colorScheme.error),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<_DueFilter>(
                segments: const <ButtonSegment<_DueFilter>>[
                  ButtonSegment<_DueFilter>(
                      value: _DueFilter.all, label: Text('همه')),
                  ButtonSegment<_DueFilter>(
                      value: _DueFilter.payable, label: Text('پرداختی')),
                  ButtonSegment<_DueFilter>(
                      value: _DueFilter.receivable, label: Text('دریافتی')),
                ],
                selected: <_DueFilter>{_filter},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
              if (list.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    onPressed: () => _print(list),
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const Text('چاپ فهرست سررسیدها'),
                  ),
                ),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('سررسید بازی وجود ندارد')),
                ),
              if (lateList.isNotEmpty) ...[
                sectionTitle(context, 'سررسید گذشته'),
                for (final i in lateList) _tile(context, i),
              ],
              if (soon.isNotEmpty) ...[
                sectionTitle(context, 'تا ۷ روز آینده'),
                for (final i in soon) _tile(context, i),
              ],
              if (later.isNotEmpty) ...[
                sectionTitle(context, 'بعداً'),
                for (final i in later) _tile(context, i),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, DueItem i) {
    final scheme = Theme.of(context).colorScheme;
    final isLate = daysUntil(i.date) < 0;
    final color = i.receivable ? Colors.green.shade800 : Colors.red.shade800;
    final extra = <String>[
      i.kind,
      if (i.docId != null) '${i.docType == 'sale' ? 'فروش' : 'خرید'} #${i.docId}',
      // v98: بخشی از سررسید با پرداخت واقعی پوشش داده شده
      if (i.batchReduced && i.originalAmount != null)
        'از ${i.ccy == 'IRR' ? Fmt.money(i.originalAmount!) : faCcy(i.ccy, i.originalAmount!, dec: 2)}',
      if (i.ccy != 'IRR' && i.ccyAmount != null) faCcy(i.ccy, i.ccyAmount!, dec: 2),
      if ((i.bank ?? '').isNotEmpty) i.bank!,
      if ((i.ref ?? '').isNotEmpty) 'شماره ${i.ref}',
    ].join(' • ');
    return Card(
      key: ValueKey('${i.table}${i.id}'),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              i.receivable ? Colors.green.shade50 : Colors.red.shade50,
          child: Icon(i.receivable ? Icons.south_west : Icons.north_east,
              color: color),
        ),
        title: Text(
            '${i.receivable ? 'دریافت از' : 'پرداخت به'} ${i.party.isEmpty ? 'بدون نام' : i.party}'),
        subtitle: Text(
            '$extra${_goodsOf(i) == null ? '' : '\n${_goodsOf(i)}'}\n${jalaliDateFromDt(i.date)} • ${dueWhen(i.date)}',
            style: TextStyle(color: isLate ? scheme.error : null)),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(Fmt.money(i.amount, label: false),
                style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            Text(Fmt.unitLabel(),
                style: const TextStyle(
                    fontSize:
                        11)), // STAGE11.3: برچسب واحد از تنظیم نمایش (قبلاً ثابت «ریال»)
          ],
        ),
        // v98: سررسید فاکتور «پرداخت شد» ندارد ⇒ صفحهٔ سررسید همان فاکتور (پرداخت‌های نشسته و مانده)؛ قرض مثل قبل
        onTap: i.isSchedule
            ? () => openDocSchedule(context,
                isPurchase: i.docType == 'purchase', docId: i.docId ?? 0)
            : () => _markDone(i),
      ),
    );
  }
}
