// v122: «رهگیری بهای تمام‌شده» — فهرست لات‌های نهایی سال پسته‌ای + جزئیات مراحل اثرگذار بر بهای هر کیلو + سود نهایی + چاپ.
// داده: reports.cost_trace (سرور cost_trace.php). جدول‌های PDF با rtlTable از راست پر می‌شوند (ستون‌ها را اینجا برعکس نکنید).
import 'dart:io' show File;

import 'package:flutter/material.dart';

import 'cost_trace_calc.dart';
import 'crack_ui.dart' show CrackListScreen;
import 'fmt.dart' show Fmt;
import 'guide.dart'; // v127: راهنما
import 'lot_cartex_ui.dart' show LotCartexFocusScreen;
import 'mix_staged_ui.dart' show MixProcessScreen;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'processing_ui.dart' show ProcessingDetailScreen;
import 'purchases_screen.dart' show PurchasesScreen;
import 'separation_form.dart' show SeparationDetailScreen;
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart' show pickDate;
import 'workshop_flow_ui.dart' show WorkshopOpScreen;

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _jd(String iso) => iso.isEmpty ? '-' : jalaliDate(iso);
String _kg(num v) => faNum(v, dec: 3);
String _m(num? v) => v == null ? '-' : Fmt.money(v);
String _num(double? v) => v == null ? '-' : faNum(v, dec: 2);

String _errText(Object e) {
  if (e is StockApiException) {
    if (e.code == 404 && e.message.contains('نامعتبر')) {
      return 'سرور هنوز این بخش را ندارد؛ فایل backend/api/cost_trace.php و app.php جدید باید روی هاست بارگذاری شوند.';
    }
    if (e.network) return 'اتصال به سرور برقرار نشد. این گزارش فقط آنلاین است.';
    return e.message;
  }
  return '$e';
}

/// رنگ برچسب بر اساس کلید سرور.
Color ctTagColor(String key, String label) {
  if (key == 'not_final' || key == 'pending') return Colors.red.shade700;
  if (key == 'sold') return label.startsWith('بخشی') ? Colors.teal.shade400 : Colors.teal.shade700;
  if (label.contains('کوت')) return Colors.deepPurple;
  if (label.contains('جدا')) return Colors.indigo;
  if (label.contains('برون')) return Colors.brown;
  if (label.contains('فراوری')) return Colors.orange.shade800;
  if (label.contains('شکست') || label.contains('شکسته')) return Colors.blueGrey;
  return Colors.grey.shade700;
}

class CtTagChip extends StatelessWidget {
  const CtTagChip(this.tag, {super.key});
  final CtTag tag;
  @override
  Widget build(BuildContext context) {
    final Color c = ctTagColor(tag.key, tag.label);
    return Container(
      margin: const EdgeInsetsDirectional.only(end: 4, bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), border: Border.all(color: c.withValues(alpha: 0.6)), borderRadius: BorderRadius.circular(10)),
      child: Text(tag.label, style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600)),
    );
  }
}

// ───────────────────────────── فهرست ─────────────────────────────

class CostTraceScreen extends StatefulWidget {
  const CostTraceScreen({super.key});
  @override
  State<CostTraceScreen> createState() => _CostTraceScreenState();
}

class _CostTraceScreenState extends State<CostTraceScreen> {
  CtList? _r;
  bool _loading = true;
  String? _err;
  int? _year;
  String? _from, _to; // بازهٔ دلخواه (ISO)
  String _q = '';
  String? _tag;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final Map<String, dynamic> p = <String, dynamic>{
        if (_from != null && _to != null) ...<String, dynamic>{'from': _from, 'to': _to} else if (_year != null) 'year_start': _year,
      };
      final Map<String, dynamic> j = await StockApi.call('reports.cost_trace', p);
      if (!mounted) return;
      setState(() {
        _r = CtList.fromJson(j);
        _year ??= _r!.yearStart;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = _errText(e);
        _loading = false;
      });
    }
  }

  Future<void> _pickRange() async {
    final DateTime? a = await pickDate(context, initial: _from == null ? null : DateTime.tryParse(_from!));
    if (a == null || !mounted) return;
    final DateTime? b = await pickDate(context, initial: _to == null ? a : DateTime.tryParse(_to!), firstDate: a);
    if (b == null) return;
    _from = _iso(a);
    _to = _iso(b);
    await _load();
  }

  List<CtLot> get _items => ctFilter(_r?.items ?? const <CtLot>[], query: _q, tag: _tag);

  Future<void> _print() async {
    final CtList? r = _r;
    if (r == null) return;
    final List<CtLot> items = _items;
    final bool pr = r.canProfit;
    final t = ctTotals(items);
    final List<String> headers = <String>['نام فروشنده / لات', 'کد', 'انس', 'گرم', 'منشأ', 'تاریخ', 'وزن (کیلو)', 'مانده (کیلو)', 'بهای هر کیلو', 'وضعیت', if (pr) 'فروخته (کیلو)', if (pr) 'سود نهایی'];
    final List<List<String>> rows = <List<String>>[
      for (final CtLot l in items)
        <String>[
          l.name,
          l.code,
          _num(l.ounce),
          _num(l.gram),
          l.originLabel,
          _jd(l.date),
          _kg(l.netKg),
          _kg(l.remainingKg),
          l.isFinal ? Fmt.money(l.unitCost) : '${Fmt.money(l.unitCost)} (موقت)',
          l.tags.map((CtTag x) => x.label).join('، '),
          if (pr) _kg(l.soldKg),
          if (pr) _m(l.profit),
        ],
    ];
    try {
      final File f = await PdfService.buildTableReport(
        title: 'رهگیری بهای تمام‌شده',
        subtitle: '${r.label.isNotEmpty ? '${r.label}  ·  ' : ''}از ${_jd(r.from)} تا ${_jd(r.to)}${_q.isNotEmpty ? '  ·  جست‌وجو: $_q' : ''}',
        kv: <List<String>>[
          <String>['تعداد لات', faNum(t.count, dec: 0)],
          <String>['مانده (کیلو)', _kg(t.remainingKg)],
          <String>['ارزش مانده', Fmt.money(t.remainingValue)],
          if (pr) <String>['جمع سود', Fmt.money(t.profit)],
          if (t.notFinal > 0) <String>['بها نهایی نشده', faNum(t.notFinal, dec: 0)],
        ],
        headers: headers,
        rows: rows,
        filePrefix: 'cost_trace',
        pageNumbers: true,
        footnote: 'بهای «موقت» یعنی پسته هنوز در عملیات باز است (فراوری/کوت‌ریزی/شکست) و بها نهایی نشده.',
      );
      if (mounted) await PdfOutput.show(context, f);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ساخت PDF ناموفق بود: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final CtList? r = _r;
    final List<CtLot> items = _items;
    final t = ctTotals(items);
    return Scaffold(
      appBar: AppBar(title: const Text('رهگیری بها تمام شده'), actions: <Widget>[
        IconButton(tooltip: 'چاپ', icon: const Icon(Icons.print), onPressed: r == null ? null : _print),
        IconButton(tooltip: 'بازخوانی', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _load),
        const GuideButton('cost_trace'), // v127: راهنما
      ]),
      body: Column(children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            if ((r?.years ?? const <CtYear>[]).isNotEmpty)
              DropdownButton<int>(
                value: _from == null && r!.years.any((CtYear y) => y.yearStart == _year) ? _year : null,
                hint: const Text('سال پسته‌ای'),
                items: <DropdownMenuItem<int>>[for (final CtYear y in r!.years) DropdownMenuItem<int>(value: y.yearStart, child: Text(y.label))],
                onChanged: (int? v) {
                  _year = v;
                  _from = _to = null;
                  _load();
                },
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.date_range, size: 18),
              label: Text(_from == null ? 'بازهٔ دلخواه' : '${_jd(_from!)} تا ${_jd(_to!)}'),
              onPressed: _pickRange,
            ),
            if (_from != null)
              TextButton(
                  onPressed: () {
                    _from = _to = null;
                    _load();
                  },
                  child: const Text('سال پسته‌ای')),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: TextField(
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'جست‌وجو: نام، کد، انس، نوع…', border: OutlineInputBorder()),
            onChanged: (String v) => setState(() => _q = v),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), children: <Widget>[
            for (final (String, String) f in ctTagFilters)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: FilterChip(
                  label: Text(f.$2, style: const TextStyle(fontSize: 12)),
                  selected: _tag == f.$1,
                  visualDensity: VisualDensity.compact,
                  onSelected: (bool s) => setState(() => _tag = s ? f.$1 : null),
                ),
              ),
          ]),
        ),
        if (r != null)
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Wrap(spacing: 14, runSpacing: 2, children: <Widget>[
              Text('${faNum(t.count, dec: 0)} لات'),
              Text('مانده: ${_kg(t.remainingKg)} کیلو'),
              Text('ارزش مانده: ${Fmt.money(t.remainingValue)}'),
              if (r.canProfit) Text('سود: ${Fmt.money(t.profit)}', style: TextStyle(color: t.profit < 0 ? Colors.red : Colors.green.shade800)),
              if (t.notFinal > 0) Text('${faNum(t.notFinal, dec: 0)} لات بها نهایی نشده', style: TextStyle(color: Colors.red.shade700)),
            ]),
          ),
        Expanded(child: _body(items)),
      ]),
    );
  }

  Widget _body(List<CtLot> items) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_err != null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Text(_err!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(onPressed: _load, child: const Text('تلاش دوباره')),
              ])));
    }
    if (items.isEmpty) return const Center(child: Text('لاتی در این بازه نیست.'));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        itemCount: items.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (BuildContext c, int i) => _row(items[i]),
      ),
    );
  }

  Widget _row(CtLot l) {
    final bool pr = _r?.canProfit ?? false;
    return ListTile(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CostTraceLotScreen(lotId: l.id, initial: l))),
      title: Text('${l.name}  ·  کد ${l.code.isEmpty ? '-' : l.code}‏', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(
          '${l.ounce != null ? 'انس ${_num(l.ounce)}' : 'انس -'}  •  ${l.gram != null ? 'گرم ${_num(l.gram)}' : 'گرم -'}  •  مانده ${_kg(l.remainingKg)} از ${_kg(l.netKg)} کیلو  •  ${_jd(l.date)}',
          style: const TextStyle(fontSize: 12),
        ),
        if (l.tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Wrap(children: <Widget>[for (final CtTag t in l.tags) CtTagChip(t)])),
      ]),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
        Text(Fmt.money(l.unitCost), style: TextStyle(fontWeight: FontWeight.bold, color: l.isFinal ? null : Colors.red.shade700)),
        Text(l.isFinal ? 'هر کیلو' : 'موقت / هر کیلو', style: const TextStyle(fontSize: 11)),
        if (pr && l.profit != null && l.soldKg > 0.0005)
          Text('سود ${Fmt.money(l.profit!)}', style: TextStyle(fontSize: 11, color: l.profit! < 0 ? Colors.red : Colors.green.shade800)),
      ]),
    );
  }
}

// ───────────────────────────── جزئیات لات ─────────────────────────────

class CostTraceLotScreen extends StatefulWidget {
  const CostTraceLotScreen({super.key, required this.lotId, this.initial});
  final int lotId;
  final CtLot? initial;
  @override
  State<CostTraceLotScreen> createState() => _CostTraceLotScreenState();
}

class _CostTraceLotScreenState extends State<CostTraceLotScreen> {
  CtDetail? _d;
  bool _loading = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final Map<String, dynamic> j = await StockApi.call('reports.cost_trace', <String, dynamic>{'lot_id': widget.lotId});
      if (!mounted) return;
      setState(() {
        _d = CtDetail.fromJson(j);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = _errText(e);
        _loading = false;
      });
    }
  }

  void _open(CtStep s) {
    final CtNav? n = s.nav;
    if (n == null) return;
    Widget? page;
    switch (n.type) {
      case 'purchase':
        page = PurchasesScreen(openCode: n.code.isEmpty ? null : n.code);
      case 'cartex_mix':
        page = LotCartexFocusScreen(lotId: n.id, code: n.code, date: s.date.isEmpty ? null : s.date);
      case 'staged':
        page = MixProcessScreen(mixId: n.id, title: s.title);
      case 'sep':
        page = SeparationDetailScreen(id: n.id);
      case 'ws':
        page = WorkshopOpScreen(id: n.id);
      case 'outside':
        page = ProcessingDetailScreen(id: n.id);
      case 'crack':
        page = const CrackListScreen(pushed: true);
    }
    if (page != null) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page!));
  }

  String _refName(CtLotRef x) => '${x.name.isEmpty ? '#${x.lotId}' : x.name}${x.code.isEmpty ? '' : ' · ${x.code}‏'}';

  Future<void> _print() async {
    final CtDetail? d = _d;
    if (d == null) return;
    final CtLot l = d.lot;
    final bool pr = d.canProfit;
    final List<({String title, List<String> headers, List<List<String>> rows})> pre = <({String title, List<String> headers, List<List<String>> rows})>[];
    // پیشینهٔ بها
    pre.add((
      title: 'پیشینهٔ بهای هر کیلو',
      headers: <String>['ردیف', 'مرحله', 'تاریخ', 'ورودی (کیلو)', 'ضایعات (کیلو)', 'خروجی (کیلو)', 'بهای هر کیلو پیش از مرحله', 'بهای هر کیلو پس از مرحله'],
      rows: <List<String>>[
        for (int i = 0; i < d.steps.length; i++)
          <String>[
            faNum(i + 1, dec: 0),
            d.steps[i].title,
            _jd(d.steps[i].date),
            d.steps[i].inKg > 0 ? _kg(d.steps[i].inKg) : '-',
            d.steps[i].wasteKg > 0.0005 ? _kg(d.steps[i].wasteKg) : '-',
            d.steps[i].outKg > 0 ? _kg(d.steps[i].outKg) : '-',
            d.steps[i].inputs.isEmpty ? '-' : Fmt.money(d.steps[i].inKg > 0 ? d.steps[i].inValue / d.steps[i].inKg : d.steps[i].inUnit),
            d.steps[i].isPending ? 'نهایی نشده' : _m(d.steps[i].unitAfter),
          ],
      ],
    ));
    // ورودی‌ها و هزینه‌های هر مرحله
    for (int i = 0; i < d.steps.length; i++) {
      final CtStep s = d.steps[i];
      final List<List<String>> rows = <List<String>>[
        for (final CtLotRef x in s.inputs) <String>['ورودی${x.onPath ? ' (مسیر این لات)' : ''}', _refName(x), _kg(x.kg), Fmt.money(x.unitCost), Fmt.money(x.value)],
        for (final CtCost c in s.costs) <String>['هزینه', c.label, '-', c.perKg == null ? '-' : Fmt.money(c.perKg!), c.amount == 0 ? '-' : Fmt.money(c.amount)],
        for (final CtLotRef x in s.outputs) <String>['خروجی${x.onPath ? ' (این لات)' : ''}', _refName(x), _kg(x.kg), Fmt.money(x.unitCost), Fmt.money(x.value)],
      ];
      if (rows.isEmpty) continue;
      pre.add((
        title: '${faNum(i + 1, dec: 0)}. ${s.title}${s.date.isEmpty ? '' : ' — ${_jd(s.date)}'}${s.isPending ? ' — ${s.pending}' : ''}',
        headers: <String>['ردیف', 'شرح', 'کیلو', 'هر کیلو', 'مبلغ'],
        rows: rows,
      ));
    }
    final List<String> headers = pr
        ? <String>['تاریخ', 'خریدار', 'کیلو', 'فی فروش', 'درآمد', 'بهای تمام‌شده', 'هزینهٔ فروش', 'سود']
        : <String>['تاریخ', 'خریدار', 'کیلو'];
    final List<List<String>> rows = <List<String>>[
      for (final CtSale s in d.sales)
        pr
            ? <String>[_jd(s.date), s.buyer, _kg(s.kg), _m(s.price), _m(s.revenue), _m(s.cogs), _m(s.sellCost), _m(s.profit)]
            : <String>[_jd(s.date), s.buyer, _kg(s.kg)],
    ];
    try {
      final File f = await PdfService.buildTableReport(
        title: 'رهگیری بهای تمام‌شده — ${l.name}',
        subtitle: 'کد ${l.code.isEmpty ? '-' : l.code}‏  ·  ${l.originLabel}  ·  ${_jd(l.date)}',
        kv: <List<String>>[
          <String>['نام فروشنده / لات', l.name],
          <String>['کد', l.code],
          <String>['دسته / نوع', '${l.category} ${l.typeName}'.trim()],
          <String>['انس / گرم', '${_num(l.ounce)} / ${_num(l.gram)}'],
          <String>['وزن / مانده (کیلو)', '${_kg(l.netKg)} / ${_kg(l.remainingKg)}'],
          <String>['بهای تمام‌شدهٔ هر کیلو', l.isFinal ? Fmt.money(l.unitCost) : '${Fmt.money(l.unitCost)} — موقت، بها نهایی نشده'],
          if (l.pending.isNotEmpty) <String>['وضعیت', l.pending.join('؛ ')],
          if (pr) <String>['فروخته (کیلو)', _kg(l.soldKg)],
          if (pr) <String>['سود نهایی', _m(l.profit)],
          if (pr && l.profitPerKg != null) <String>['سود هر کیلو', _m(l.profitPerKg)],
        ],
        preTables: pre,
        headers: headers,
        rows: rows.isEmpty ? <List<String>>[List<String>.filled(headers.length, '-')..[1] = 'فروشی ثبت نشده'] : rows,
        filePrefix: 'cost_trace_lot',
        pageNumbers: true,
        footnote: 'جدول آخر: فروش‌های این لات${pr ? ' و سود هر فروش' : ''}.',
      );
      if (mounted) await PdfOutput.show(context, f);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ساخت PDF ناموفق بود: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final CtLot? l = _d?.lot ?? widget.initial;
    return Scaffold(
      appBar: AppBar(title: Text(l == null ? 'رهگیری بها' : '${l.name} · ${l.code}‏'), actions: <Widget>[
        IconButton(tooltip: 'چاپ گزارش', icon: const Icon(Icons.print), onPressed: _d == null ? null : _print),
        IconButton(tooltip: 'بازخوانی', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _load),
        const GuideButton('cost_trace'), // v127: راهنما
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err != null
              ? Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                        Text(_err!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('تلاش دوباره')),
                      ])))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.all(10), children: <Widget>[
                    _header(_d!),
                    const SizedBox(height: 10),
                    _history(_d!),
                    const SizedBox(height: 10),
                    Text('مراحل اثرگذار بر بها (برای دیدن هر عملیات لمس کنید)', style: Theme.of(context).textTheme.titleSmall),
                    for (int i = 0; i < _d!.steps.length; i++) _stepCard(i + 1, _d!.steps[i]),
                    if (_d!.sales.isNotEmpty) ...<Widget>[const SizedBox(height: 10), _salesCard(_d!)],
                  ]),
                ),
    );
  }

  Widget _header(CtDetail d) {
    final CtLot l = d.lot;
    const TextStyle big = TextStyle(fontSize: 20, fontWeight: FontWeight.bold);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          if (!l.isFinal)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.red.shade50, border: Border.all(color: Colors.red.shade300), borderRadius: BorderRadius.circular(8)),
              child: Row(children: <Widget>[
                Icon(Icons.warning_amber, color: Colors.red.shade700),
                const SizedBox(width: 8),
                Expanded(
                    child: Text('هنوز بها نهایی نشده: ${l.pending.join('؛ ')}\nبهای نمایش‌داده‌شده موقت است و پس از ثبت خروجی‌ها تغییر می‌کند.',
                        style: TextStyle(color: Colors.red.shade900))),
              ]),
            ),
          Text('${l.name}  ·  کد ${l.code.isEmpty ? '-' : l.code}‏', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('${l.originLabel}  •  ${'${l.category} ${l.typeName}'.trim()}  •  ${_jd(l.date)}'),
          Text('انس ${_num(l.ounce)}  •  گرم ${_num(l.gram)}  •  وزن ${_kg(l.netKg)}  •  مانده ${_kg(l.remainingKg)} کیلو'),
          if (l.tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(children: <Widget>[for (final CtTag t in l.tags) CtTagChip(t)])),
          const Divider(),
          Row(children: <Widget>[
            Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(l.isFinal ? 'بهای تمام‌شدهٔ هر کیلو' : 'بهای موقت هر کیلو'),
              Text(Fmt.money(l.unitCost), style: big.copyWith(color: l.isFinal ? null : Colors.red.shade700)),
            ])),
            if (d.canProfit && l.soldKg > 0.0005)
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text('سود نهایی (${_kg(l.soldKg)} کیلو فروخته)'),
                Text(_m(l.profit), style: big.copyWith(color: (l.profit ?? 0) < 0 ? Colors.red : Colors.green.shade800)),
                if (l.profitPerKg != null) Text('هر کیلو ${Fmt.money(l.profitPerKg!)}', style: const TextStyle(fontSize: 12)),
              ])),
          ]),
        ]),
      ),
    );
  }

  Widget _history(CtDetail d) {
    final h = ctCostHistory(d.steps);
    if (h.length < 2) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text('پیشینهٔ بهای هر کیلو', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          for (int i = 0; i < h.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: <Widget>[
                SizedBox(width: 22, child: Text(faNum(i + 1, dec: 0))),
                Expanded(child: Text(h[i].title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (h[i].before != null) Text('${Fmt.money(h[i].before!)}  ←  ', style: const TextStyle(fontSize: 12)),
                Text(h[i].pending ? 'نهایی نشده' : _m(h[i].after),
                    style: TextStyle(fontWeight: FontWeight.w600, color: h[i].pending ? Colors.red.shade700 : null)),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _stepCard(int n, CtStep s) {
    final bool nav = s.nav != null;
    return Card(
      shape: s.isPending ? RoundedRectangleBorder(side: BorderSide(color: Colors.red.shade300), borderRadius: BorderRadius.circular(12)) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: nav ? () => _open(s) : null,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Row(children: <Widget>[
              CircleAvatar(radius: 12, child: Text(faNum(n, dec: 0), style: const TextStyle(fontSize: 12))),
              const SizedBox(width: 8),
              Expanded(child: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w600))),
              if (s.date.isNotEmpty) Text(_jd(s.date), style: const TextStyle(fontSize: 12)),
              if (nav) const Icon(Icons.chevron_left, size: 20),
            ]),
            if (s.isPending)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text('⚠ ${s.pending} — بها نهایی نشده', style: TextStyle(color: Colors.red.shade700))),
            if (s.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.note, style: const TextStyle(fontSize: 12))),
            if (s.inputs.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              const Text('ورودی‌ها:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              for (final CtLotRef x in s.inputs) _refLine(x),
            ],
            if (s.costs.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              const Text('هزینه‌ها:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              for (final CtCost c in s.costs)
                Row(children: <Widget>[
                  Expanded(child: Text('• ${c.label}', style: const TextStyle(fontSize: 12))),
                  if (c.amount != 0) Text(Fmt.money(c.amount), style: const TextStyle(fontSize: 12)),
                  if (c.perKg != null) Text('  (هر کیلو ${Fmt.money(c.perKg!)})', style: const TextStyle(fontSize: 11)),
                ]),
            ],
            if (s.inKg > 0 || s.outKg > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${s.inKg > 0 ? 'ورودی ${_kg(s.inKg)}' : ''}${s.wasteKg > 0.0005 ? '  •  ضایعات ${_kg(s.wasteKg)}' : ''}${s.outKg > 0 ? '  •  خروجی ${_kg(s.outKg)}' : ''} کیلو',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (s.outputs.length > 1) ...<Widget>[
              const SizedBox(height: 6),
              const Text('خروجی‌ها:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              for (final CtLotRef x in s.outputs) _refLine(x),
            ],
            const Divider(height: 14),
            Row(children: <Widget>[
              const Text('بهای هر کیلو پس از این مرحله: '),
              Text(s.isPending ? 'نهایی نشده' : _m(s.unitAfter),
                  style: TextStyle(fontWeight: FontWeight.bold, color: s.isPending ? Colors.red.shade700 : Colors.green.shade800)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _refLine(CtLotRef x) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(children: <Widget>[
          Expanded(
              child: Text('${x.onPath ? '◀ ' : '• '}${_refName(x)}  —  ${_kg(x.kg)} کیلو',
                  style: TextStyle(fontSize: 12, fontWeight: x.onPath ? FontWeight.w600 : null), maxLines: 2)),
          Text('${Fmt.money(x.unitCost)} / کیلو', style: const TextStyle(fontSize: 11)),
        ]),
      );

  Widget _salesCard(CtDetail d) => Card(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(d.canProfit ? 'فروش و سود' : 'فروش', style: Theme.of(context).textTheme.titleSmall),
            for (final CtSale s in d.sales)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: <Widget>[
                  Expanded(child: Text('${_jd(s.date)}  •  ${s.buyer}  •  ${_kg(s.kg)} کیلو${s.price != null ? '  •  فی ${Fmt.money(s.price!)}' : ''}', style: const TextStyle(fontSize: 12))),
                  if (s.profit != null)
                    Text('سود ${Fmt.money(s.profit!)}', style: TextStyle(fontSize: 12, color: s.profit! < 0 ? Colors.red : Colors.green.shade800)),
                ]),
              ),
          ]),
        ),
      );
}
