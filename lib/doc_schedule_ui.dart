// v98: صفحهٔ سررسید یک فاکتور — نوع پرداخت (یکجا / مرحله‌ای)، هر سررسید فقط تاریخ و مبلغ (و اگر چک است اطلاعات چک)،
// و پرداخت‌های واقعی که به ترتیب تاریخ روی قدیمی‌ترین سررسید باز نشسته‌اند (با صراف، صاحب حساب و طرف‌حساب اصلی). قابل چاپ / Excel.
import 'dart:io';

import 'package:flutter/material.dart';
import 'guide.dart';

import 'doc_schedule.dart';
import 'entity_store.dart';
import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'settle_calc.dart' show StlDoc, kQ, stlQ4;
import 'settle_data.dart' show stlRialPerStored;
import 'settle_ui.dart' show stlAmount;
import 'utils.dart' show ThousandsInputFormatter, jalaliDateFromDt, parseNum;
import 'widgets.dart' show confirm, dateField, infoRow, sectionTitle, snack;

String _jd(String iso) {
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? iso : jalaliDateFromDt(d);
}

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// مبلغ به ارز فاکتور از متن ورودی (ریالی: به واحد نمایش، مثلاً تومان ⇒ ریال)
double? schedAmountFromInput(String ccy, String text) {
  if (ccy == 'IRR') {
    final int? stored = Fmt.parseMoney(text);
    return stored == null ? null : (stored * stlRialPerStored).toDouble();
  }
  return parseNum(text);
}

/// مبلغ به ارز فاکتور برای فیلد ورودی (ریالی: به واحد نمایش)
String schedAmountToInput(String ccy, double v) =>
    ccy == 'IRR' ? Fmt.number(Fmt.toDisplay(v / stlRialPerStored)) : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString());

/// شرح یک پرداخت نشسته روی سررسید (برای صفحه و چاپ)
String schedPayWho(SchedPay p) => <String>[
      if ((p.exchanger ?? '').isNotEmpty && !p.title.contains(p.exchanger!)) 'صراف: ${p.exchanger}',
      if ((p.holder ?? '').isNotEmpty) 'صاحب حساب: ${p.holder}',
      if ((p.account ?? '').isNotEmpty) 'حساب: ${p.account}',
      if ((p.holder ?? '').isNotEmpty && (p.party ?? '').isNotEmpty && p.holder != p.party) 'طرف‌حساب اصلی: ${p.party}',
    ].join(' • ');

Future<void> openDocSchedule(BuildContext context, {required bool isPurchase, required int docId}) async {
  if (docId <= 0) {
    snack(context, 'این فاکتور هنوز به سرور نرفته است؛ بعد از همگام‌سازی سررسید آن را ثبت کنید.');
    return;
  }
  if (!await EntityStore.I.isVisible(kSchedEntity)) {
    if (context.mounted) snack(context, 'سررسید فاکتور هنوز روی سرور فعال نشده است؛ پس از به‌روزرسانی سرور و همگام‌سازی در دسترس است.');
    return;
  }
  if (!context.mounted) return;
  await Navigator.push(context,
      MaterialPageRoute<void>(builder: (_) => DocScheduleScreen(docType: isPurchase ? 'purchase' : 'sale', docId: docId)));
}

class DocScheduleScreen extends StatefulWidget {
  final String docType;
  final int docId;
  const DocScheduleScreen({super.key, required this.docType, required this.docId});
  @override
  State<DocScheduleScreen> createState() => _DocScheduleScreenState();
}

class _DocScheduleScreenState extends State<DocScheduleScreen> {
  DocSchedState? _st;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  String _kind = 'lump';
  List<SchedItem> _items = <SchedItem>[];
  bool _dirty = false;
  String? _goods; // v99: شرح پستهٔ فاکتور

  bool get _isPurchase => widget.docType == 'purchase';
  bool get _canEdit => StaffPerms.I.can(_isPurchase ? 'payments.save' : 'receipts.save');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final DocSchedState? st = await loadSchedState(widget.docType, widget.docId);
      final String key = '${widget.docType == 'sale' ? 's' : 'p'}${widget.docId}';
      String? goods;
      try {
        goods = (await loadDocGoods(<String>[key]))[key]; // v99
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _st = st;
        _goods = goods;
        _loading = false;
        _error = st == null ? 'فاکتور پیدا نشد' : null;
        if (st != null) {
          _kind = st.schedule.kind;
          _items = <SchedItem>[...st.schedule.items];
          _dirty = st.schedule.fromLegacy && st.schedule.items.isNotEmpty;
        }
      });
    } catch (e) {
      if (mounted) setState(() {
          _loading = false;
          _error = '$e';
        });
    }
  }

  StlDoc get _doc => _st!.doc;
  String _amt(int q4) => stlAmount(_doc.ccy, q4 / kQ);

  /// وضعیت فعلی با ویرایش‌های ذخیره‌نشده (پرداخت‌ها دوباره روی سررسیدهای تازه می‌نشینند)
  (List<SchedItemState>, List<SchedPiece>) get _view {
    final List<SchedPay> pays = <SchedPay>{
      for (final SchedItemState i in _st!.items) for (final SchedPiece p in i.pieces) p.pay,
      for (final SchedPiece p in _st!.unscheduled) p.pay,
    }.toList();
    return schedAttach(_items, pays);
  }

  Future<void> _editItem([int? index]) async {
    final SchedItem? cur = index == null ? null : _items[index];
    final SchedItem? res = await showDialog<SchedItem>(
        context: context, builder: (BuildContext c) => _ItemDialog(ccy: _doc.ccy, item: cur));
    if (res == null || !mounted) return;
    setState(() {
      if (index == null) {
        _items.add(res);
      } else {
        _items[index] = res;
      }
      _items.sort((SchedItem a, SchedItem b) => a.date.compareTo(b.date));
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final int sum4 = _items.fold<int>(0, (int s, SchedItem i) => s + stlQ4(i.amount));
    if (_kind == 'lump' && _items.length > 1) {
      snack(context, 'پرداخت یکجا فقط یک سررسید دارد؛ نوع را «مرحله‌ای» کنید.');
      return;
    }
    if (sum4 > _doc.total4 + (_doc.ccy == 'IRR' ? 100000 : 50)) {
      snack(context, 'جمع سررسیدها (${_amt(sum4)}) از مبلغ فاکتور (${_amt(_doc.total4)}) بیشتر است.');
      return;
    }
    setState(() => _saving = true);
    try {
      await saveSchedule(DocSchedule(docType: widget.docType, docId: widget.docId, kind: _kind, items: _items));
      if (!mounted) return;
      snack(context, 'سررسیدها ذخیره شد');
      setState(() => _dirty = false);
      await _load();
    } catch (e) {
      if (mounted) snack(context, 'ذخیره ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<String> get _headers => <String>[
        'ردیف', 'تاریخ سررسید', 'مبلغ سررسید', 'چک', 'تاریخ پرداخت', 'مبلغ پرداخت', 'شرح پرداخت', 'صراف / حساب', 'ماندهٔ سررسید'];

  List<List<String>> _rows() {
    final (List<SchedItemState> items, List<SchedPiece> over) = _view;
    final List<List<String>> rows = <List<String>>[];
    int n = 0;
    for (final SchedItemState i in items) {
      n++;
      final String chq = i.item.cheque == null ? '' : '${i.item.cheque!.no} ${i.item.cheque!.bank}'.trim();
      if (i.pieces.isEmpty) {
        rows.add(<String>['$n', _jd(i.item.date), _amt(i.amount4), chq, '', '', '', '', _amt(i.open4)]);
      }
      for (int p = 0; p < i.pieces.length; p++) {
        final SchedPiece pc = i.pieces[p];
        rows.add(<String>[
          p == 0 ? '$n' : '',
          p == 0 ? _jd(i.item.date) : '',
          p == 0 ? _amt(i.amount4) : '',
          p == 0 ? chq : '',
          _jd(pc.pay.date),
          _amt(pc.q4),
          pc.pay.title,
          schedPayWho(pc.pay),
          p == i.pieces.length - 1 ? _amt(i.open4) : '',
        ]);
      }
    }
    for (final SchedPiece pc in over) {
      rows.add(<String>['', 'خارج از سررسید', '', '', _jd(pc.pay.date), _amt(pc.q4), pc.pay.title, schedPayWho(pc.pay), '']);
    }
    return rows;
  }

  Future<void> _export(bool excel) async {
    final String title = 'سررسیدهای ${_isPurchase ? 'خرید' : 'فروش'} #${widget.docId} — ${_doc.party}';
    try {
      if (excel) {
        final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
          (name: 'سررسید و پرداخت', rows: <List<String>>[_headers, ..._rows()]),
        ], filePrefix: 'doc_schedule');
        if (mounted) await ExcelIo.saveOrShare(context, f);
      } else {
        final (List<SchedItemState> items, _) = _view;
        final int open = items.fold<int>(0, (int s, SchedItemState i) => s + i.open4);
        final File f = await PdfService.buildTableReport(
            title: title,
            subtitle: '${(_goods ?? '').isEmpty ? '' : '$_goods\n'}مبلغ فاکتور ${_amt(_doc.total4)} •نوع پرداخت: ${_kind == 'lump' ? 'یکجا' : 'مرحله‌ای'} • ماندهٔ سررسیدها ${_amt(open)}',
            headers: _headers, // v120: rtlTable خودش ستون اول را راست می‌گذارد (برعکس دوباره ⇒ جدول چپ‌به‌راست می‌شد)
            rows: _rows(),
            filePrefix: 'doc_schedule',
            pageNumbers: true);
        if (mounted) await PdfOutput.show(context, f);
      }
    } catch (e) {
      if (mounted) snack(context, 'خروجی ناموفق بود: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title = 'سررسید ${_isPurchase ? 'خرید' : 'فروش'} #${widget.docId}';
    if (_loading) return Scaffold(appBar: AppBar(title: Text(title), actions: const <Widget>[GuideButton('doc_schedule')]), body: const Center(child: CircularProgressIndicator()));
    if (_error != null) return Scaffold(appBar: AppBar(title: Text(title), actions: const <Widget>[GuideButton('doc_schedule')]), body: Center(child: Text(_error!)));
    final (List<SchedItemState> items, List<SchedPiece> over) = _view;
    final int sched4 = _items.fold<int>(0, (int s, SchedItem i) => s + stlQ4(i.amount));
    final int open4 = items.fold<int>(0, (int s, SchedItemState i) => s + i.open4);
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: <Widget>[
        IconButton(tooltip: 'چاپ PDF', icon: const Icon(Icons.picture_as_pdf_outlined), onPressed: () => _export(false)),
        IconButton(tooltip: 'Excel', icon: const Icon(Icons.table_view_outlined), onPressed: () => _export(true)),
        const GuideButton('doc_schedule'),
      ]),
      floatingActionButton: _canEdit && (_kind == 'staged' || _items.isEmpty)
          ? FloatingActionButton.extended(onPressed: () => _editItem(), icon: const Icon(Icons.add), label: const Text('سررسید'))
          : null,
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: <Widget>[
              infoRow('طرف‌حساب', _doc.party),
              if ((_goods ?? '').isNotEmpty) infoRow('پسته', _goods!),
              infoRow('مبلغ فاکتور', _amt(_doc.total4)),
              infoRow('جمع سررسیدها', _amt(sched4)),
              infoRow('ماندهٔ سررسیدها', _amt(open4)),
              if (_doc.total4 - sched4 > (_doc.ccy == 'IRR' ? 100000 : 50))
                infoRow('بدون سررسید', _amt(_doc.total4 - sched4), valueColor: Colors.orange.shade800),
            ]),
          ),
        ),
        if (_st!.schedule.fromLegacy && _items.isNotEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text('این سررسیدها از روش قدیم منتقل شده‌اند؛ با «ذخیره» در روش جدید ثبت می‌شوند. ردیف‌های پرداخت‌شدهٔ قدیم همچنان پرداخت حساب می‌شوند.',
                style: TextStyle(fontSize: 12)),
          ),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const <ButtonSegment<String>>[
            ButtonSegment<String>(value: 'lump', label: Text('پرداخت یکجا')),
            ButtonSegment<String>(value: 'staged', label: Text('پرداخت مرحله‌ای')),
          ],
          selected: <String>{_kind},
          showSelectedIcon: false,
          onSelectionChanged: !_canEdit
              ? null
              : (Set<String> s) {
                  if (s.first == 'lump' && _items.length > 1) {
                    snack(context, 'برای یکجا فقط یک سررسید بگذارید.');
                    return;
                  }
                  setState(() {
                    _kind = s.first;
                    _dirty = true;
                  });
                },
        ),
        if (_items.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('هنوز سررسیدی برای این فاکتور ثبت نشده است.'))),
        for (int i = 0; i < items.length; i++) _itemCard(items[i], _items.indexWhere((SchedItem x) => x.id == items[i].item.id), i + 1),
        if (over.isNotEmpty) ...<Widget>[
          sectionTitle(context, 'پرداخت‌های خارج از سررسید'),
          for (final SchedPiece p in over) _pieceTile(p),
        ],
        if (_canEdit && _dirty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: const Text('ذخیرهٔ سررسیدها'),
            ),
          ),
      ]),
    );
  }

  Widget _pieceTile(SchedPiece p) {
    final String who = schedPayWho(p.pay);
    return ListTile(
      dense: true,
      leading: const Icon(Icons.check_circle_outline, size: 20, color: Colors.green),
      title: Text('${_amt(p.q4)} — ${p.pay.title}'),
      subtitle: Text('${_jd(p.pay.date)}${who.isEmpty ? '' : '\n$who'}'),
      isThreeLine: who.isNotEmpty,
    );
  }

  Widget _itemCard(SchedItemState s, int index, int n) {
    final SchedItem it = s.item;
    final bool done = s.open4 <= 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[
            Expanded(
              child: Text('$n) ${_jd(it.date)} — ${_amt(s.amount4)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            if (_canEdit && index >= 0) ...<Widget>[
              IconButton(tooltip: 'ویرایش', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _editItem(index)),
              IconButton(
                tooltip: 'حذف',
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: () async {
                  if (s.pieces.isNotEmpty &&
                      !await confirm(context, 'روی این سررسید پرداخت نشسته است؛ با حذف، پرداخت‌ها روی سررسیدهای دیگر می‌نشینند. حذف شود؟')) {
                    return;
                  }
                  setState(() {
                    _items.removeAt(index);
                    _dirty = true;
                  });
                },
              ),
            ],
          ]),
          if (it.cheque != null)
            Text('چک ${it.cheque!.no}${it.cheque!.bank.isEmpty ? '' : ' • ${it.cheque!.bank}'}${it.cheque!.sayad.isEmpty ? '' : ' • صیادی ${it.cheque!.sayad}'}'
                '${it.cheque!.owner.isEmpty ? '' : ' • ${it.cheque!.owner}'}'),
          for (final SchedPiece p in s.pieces) _pieceTile(p),
          Text(done ? 'تسویه شده' : 'مانده: ${_amt(s.open4)}',
              style: TextStyle(color: done ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// فرم یک سررسید: تاریخ و مبلغ؛ اگر چک است، اطلاعات چک
class _ItemDialog extends StatefulWidget {
  final String ccy;
  final SchedItem? item;
  const _ItemDialog({required this.ccy, this.item});
  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late DateTime _date;
  late final TextEditingController _amount;
  late bool _isCheque;
  late final TextEditingController _no, _bank, _sayad, _owner;

  @override
  void initState() {
    super.initState();
    final SchedItem? it = widget.item;
    _date = DateTime.tryParse(it?.date ?? '') ?? DateTime.now();
    _amount = TextEditingController(text: it == null ? '' : schedAmountToInput(widget.ccy, it.amount));
    _isCheque = it?.cheque != null;
    _no = TextEditingController(text: it?.cheque?.no ?? '');
    _bank = TextEditingController(text: it?.cheque?.bank ?? '');
    _sayad = TextEditingController(text: it?.cheque?.sayad ?? '');
    _owner = TextEditingController(text: it?.cheque?.owner ?? '');
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_amount, _no, _bank, _sayad, _owner]) {
      c.dispose();
    }
    super.dispose();
  }

  void _ok() {
    final double? a = schedAmountFromInput(widget.ccy, _amount.text);
    if (a == null || a <= 0) {
      snack(context, 'مبلغ سررسید را وارد کنید');
      return;
    }
    if (_isCheque && _no.text.trim().isEmpty) {
      snack(context, 'شمارهٔ چک را وارد کنید');
      return;
    }
    Navigator.pop(
        context,
        SchedItem(
          id: widget.item?.id ?? EntityStore.newUid(),
          date: _iso(_date),
          amount: a,
          legacy: widget.item?.legacy,
          cheque: _isCheque
              ? SchedCheque(no: _no.text.trim(), bank: _bank.text.trim(), sayad: _sayad.text.trim(), owner: _owner.text.trim())
              : null,
        ));
  }

  @override
  Widget build(BuildContext context) {
    final String unit = widget.ccy == 'IRR' ? Fmt.unitLabel() : widget.ccy;
    return AlertDialog(
      title: Text(widget.item == null ? 'سررسید تازه' : 'ویرایش سررسید'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          dateField(context, 'تاریخ سررسید', _date, (DateTime d) => setState(() => _date = d)),
          const SizedBox(height: 8),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <ThousandsInputFormatter>[ThousandsInputFormatter()], // v112: جداکنندهٔ سه‌رقمی
            decoration: InputDecoration(labelText: 'مبلغ ($unit)', border: const OutlineInputBorder()),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('پرداخت با چک'),
            value: _isCheque,
            onChanged: (bool v) => setState(() => _isCheque = v),
          ),
          if (_isCheque) ...<Widget>[
            for (final (TextEditingController c, String l) in <(TextEditingController, String)>[
              (_no, 'شمارهٔ چک'),
              (_bank, 'بانک'),
              (_sayad, 'شمارهٔ صیادی'),
              (_owner, 'صاحب چک'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(controller: c, decoration: InputDecoration(labelText: l, border: const OutlineInputBorder())),
              ),
          ],
        ]),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton(onPressed: _ok, child: const Text('تأیید')),
      ],
    );
  }
}
