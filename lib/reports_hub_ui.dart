import 'dart:io';

import 'package:flutter/material.dart';

import 'charts.dart';
import 'db.dart' show AppDb;
import 'fmt.dart' show Fmt;
import 'fx_doc_field.dart' show kFxRialPerStoredUnit;
import 'fx_profit.dart' show FxRateBook;
import 'ledger.dart' show loadParties;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'reports_hub_calc.dart';
import 'utils.dart' show faNum, faCcy, jalaliDateFromDt;
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart' show snack;

// v96 — بخش «گزارشات» (زیر خانه): گزارش جامع فراوری، خریدها، فروش‌ها با سود و زیان، بدهکاران و بستانکاران.
// همه قابل چاپ (PDF) با نمودار. فراوری از سرور (reports.processing_ops)؛ بقیه از دادهٔ همین دستگاه (آفلاین).

bool get _canMoney => StaffPerms.I.canPriceIn('reports');

String _kg(num v) => Fmt.kg(v, dec: 0);
String _money(num v) => Fmt.money(v);
String _pct(num? v) => v == null ? '—' : '${faNum(v, dec: 1)}٪';
String _bal(String ccy, double v) => ccy == 'IRR' ? Fmt.money(v) : faCcy(ccy, v, dec: 2);
String _date(Object? iso) {
  final DateTime? d = repDate(iso);
  return d == null ? '${iso ?? ''}' : jalaliDateFromDt(d);
}

const Color _cGreen = Color(0xFF4F7A28), _cGold = Color(0xFFB08D3C), _cRed = Color(0xFFC0392B), _cBlue = Color(0xFF2F6690);

/// بازهٔ گزارش (روز؛ null = همه)
final ValueNotifier<int?> _period = ValueNotifier<int?>(null);
DateTime? get _from => _period.value == null ? null : DateTime.now().subtract(Duration(days: _period.value!));
String get _periodLabel => switch (_period.value) { 30 => '۳۰ روز اخیر', 90 => '۳ ماه اخیر', 365 => 'یک سال اخیر', _ => 'همهٔ دوره‌ها' };

Future<void> _print(BuildContext context, {required String title, required List<String> headers, required List<List<String>> rows, List<List<String>> kv = const <List<String>>[]}) async {
  try {
    final File f = await PdfService.buildTableReport(
        title: title, subtitle: _periodLabel, kv: kv, headers: headers, rows: rows, filePrefix: 'report', pageNumbers: true);
    if (context.mounted) await PdfOutput.show(context, f);
  } catch (e) {
    if (context.mounted) snack(context, 'خطا در ساخت PDF: $e');
  }
}

class ReportsHubScreen extends StatelessWidget {
  const ReportsHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final List<(String, IconData, Widget)> tabs = <(String, IconData, Widget)>[
      ('فراوری', Icons.precision_manufacturing_outlined, const _ProcTab()),
      ('خریدها', Icons.shopping_cart_outlined, const _PurchasesTab()),
      ('فروش‌ها', Icons.sell_outlined, const _SalesTab()),
      if (_canMoney) ('بدهکار / بستانکار', Icons.account_balance_wallet_outlined, const _BalancesTab()),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('گزارشات'),
          actions: <Widget>[
            ValueListenableBuilder<int?>(
              valueListenable: _period,
              builder: (BuildContext c, int? v, Widget? _) => PopupMenuButton<int>(
                tooltip: 'بازهٔ گزارش',
                initialValue: v ?? 0,
                onSelected: (int x) => _period.value = x == 0 ? null : x,
                itemBuilder: (_) => const <PopupMenuEntry<int>>[
                  PopupMenuItem<int>(value: 30, child: Text('۳۰ روز اخیر')),
                  PopupMenuItem<int>(value: 90, child: Text('۳ ماه اخیر')),
                  PopupMenuItem<int>(value: 365, child: Text('یک سال اخیر')),
                  PopupMenuItem<int>(value: 0, child: Text('همهٔ دوره‌ها')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: <Widget>[const Icon(Icons.date_range_outlined), const SizedBox(width: 4), Text(_periodLabel)]),
                ),
              ),
            ),
          ],
          bottom: TabBar(isScrollable: true, tabs: <Widget>[for (final (String, IconData, Widget) t in tabs) Tab(icon: Icon(t.$2), text: t.$1)]),
        ),
        body: TabBarView(children: <Widget>[for (final (String, IconData, Widget) t in tabs) t.$3]),
      ),
    );
  }
}

/// فقط آزمون: یک تب با دادهٔ آماده (بدون سرور و دیتابیس)
@visibleForTesting
Widget reportsTabForTest({RepProc? proc, List<Map<String, dynamic>>? purchases, List<Map<String, dynamic>>? sales, RepBalances? balances}) =>
    proc != null ? _ProcTab(initial: proc) : (purchases != null ? _PurchasesTab(rows: purchases) : (sales != null ? _SalesTab(rows: sales) : _BalancesTab(data: balances)));

Widget _wide(Widget child) => Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: child));

Widget _head(String title, VoidCallback onPrint, {String? subtitle}) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(children: <Widget>[
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          if (subtitle != null) Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ])),
        FilledButton.tonalIcon(onPressed: onPrint, icon: const Icon(Icons.print_outlined), label: const Text('چاپ')),
      ]),
    );

/// v96: کارت عدد خلاصه (MiniStat خودِ charts.dart فقط داخل Row کار می‌کند — Expanded است — و این‌جا صفحه را خاکستری می‌کرد)
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color});
  final String label, value;
  final Color? color;
  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Text(label, style: const TextStyle(fontSize: 11.5, color: Colors.black54), textAlign: TextAlign.center),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color), textAlign: TextAlign.center),
          ]),
        ),
      );
}

/// v96: «به تفکیک نوع پسته / به تفکیک طرف‌حساب»
Widget _byToggle(bool byParty, String partyLabel, ValueChanged<bool> on) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: <ButtonSegment<bool>>[
          const ButtonSegment<bool>(value: false, label: Text('به تفکیک نوع پسته')),
          ButtonSegment<bool>(value: true, label: Text('به تفکیک $partyLabel')),
        ],
        selected: <bool>{byParty},
        onSelectionChanged: (Set<bool> v) => on(v.first),
      ),
    );

Widget _stats(List<_Stat> s) => Wrap(spacing: 8, runSpacing: 8, children: <Widget>[for (final _Stat m in s) SizedBox(width: 180, child: m)]);

/// جدول ساده با اسکرول افقی
Widget _table(List<String> headers, List<List<String>> rows, {Set<int> numeric = const <int>{}, List<Color?>? rowColors}) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 38,
        dataRowMinHeight: 34,
        dataRowMaxHeight: 52,
        columnSpacing: 18,
        headingTextStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
        columns: <DataColumn>[for (int i = 0; i < headers.length; i++) DataColumn(label: Text(headers[i]), numeric: numeric.contains(i))],
        rows: <DataRow>[
          for (int r = 0; r < rows.length; r++)
            DataRow(cells: <DataCell>[
              for (int i = 0; i < rows[r].length; i++)
                DataCell(Text(rows[r][i], style: TextStyle(fontSize: 12.5, color: (rowColors != null && i == rows[r].length - 1) ? rowColors[r] : null))),
            ]),
        ],
      ),
    );

Color? _plColor(double v) => v > 0.5 ? _cGreen : (v < -0.5 ? _cRed : null);

// ============================================================ فراوری

class _ProcTab extends StatefulWidget {
  const _ProcTab({this.initial});
  final RepProc? initial; // آزمون: بدون سرور
  @override
  State<_ProcTab> createState() => _ProcTabState();
}

class _ProcTabState extends State<_ProcTab> {
  RepProc? _r;
  String? _err;
  bool _loading = true;
  String _opFilter = 'all';

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _r = widget.initial;
      _loading = false;
      return;
    }
    _period.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _period.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final DateTime? f = _from;
      final Map<String, dynamic> r = await StockApi.call('reports.processing_ops', <String, dynamic>{
        if (f != null) 'from': '${f.year.toString().padLeft(4, '0')}-${f.month.toString().padLeft(2, '0')}-${f.day.toString().padLeft(2, '0')}',
      });
      final List<Map<String, dynamic>> orders = <Map<String, dynamic>>[
        for (final dynamic o in (r['orders'] as List?) ?? const <dynamic>[]) if (o is Map) Map<String, dynamic>.from(o),
      ];
      if (!mounted) return;
      setState(() {
        _r = RepProc(orders, money: r['money'] == true);
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _err = e.network
            ? 'گزارش فراوری به اینترنت نیاز دارد؛ اتصال را بررسی کنید.'
            : (e.code == 404 || e.message.contains('نامعتبر') ? 'گزارش فراوری هنوز روی سرور فعال نشده است؛ پس از به‌روزرسانی سرور در دسترس است.' : e.message);
        _loading = false;
      });
    } catch (e) {
      // v96: هر خطای دیگر (پاسخ نامنتظره، …) ⇒ پیام به‌جای چرخش بی‌پایان
      if (!mounted) return;
      setState(() {
        _err = '$e'.contains('Timeout') ? 'سرور پاسخ نداد؛ اتصال اینترنت را بررسی و دوباره تلاش کنید.' : 'گزارش فراوری دریافت نشد: $e';
        _loading = false;
      });
    }
  }

  void _printAll() {
    final RepProc r = _r!;
    final bool m = r.money;
    _print(context,
        title: 'گزارش جامع فراوری',
        kv: <List<String>>[
          <String>['تعداد عملیات', faNum(r.orders.length, dec: 0)],
          if (m) <String>['سود و زیان کل', _money(r.totalProfit)],
          <String>['خروجی فروش‌نرفته', _kg(r.totalRemainingKg)],
        ],
        headers: <String>['تاریخ', 'عملیات', 'نوع فراوری', 'طرف', 'پسته', 'ورودی', 'خروجی', 'پرت', 'فروش‌رفته', if (m) 'سود و زیان'],
        rows: <List<String>>[
          for (final Map<String, dynamic> o in r.orders)
            <String>[
              _date(o['date']), '${o['op_label'] ?? ''}', kRepDirLabels['${o['direction']}'] ?? '', '${o['party'] ?? ''}', RepProc.typeOf(o),
              _kg((o['input_kg'] as num?) ?? 0), _kg((o['output_kg'] as num?) ?? 0), _pct(o['waste_pct'] as num?), _kg((o['sold_kg'] as num?) ?? 0),
              if (m) _money((o['profit'] as num?) ?? 0),
            ],
        ]);
  }

  void _printTypes() {
    final RepProc r = _r!;
    _print(context,
        title: 'فراوری — به تفکیک نوع پسته',
        headers: <String>['نوع پسته', 'تعداد', 'ورودی', 'خروجی', 'درصد پرت شکست', 'مانده فروش‌نرفته', if (r.money) 'سود و زیان'],
        rows: <List<String>>[
          for (final RepProcType t in r.byType)
            <String>[t.type, faNum(t.count, dec: 0), _kg(t.inKg), _kg(t.outKg), _pct(t.crackWastePct), _kg(t.remainingKg), if (r.money) _money(t.profit)],
        ]);
  }

  @override
  Widget build(BuildContext context) {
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
    final RepProc r = _r!;
    if (r.orders.isEmpty) return const Center(child: Text('در این بازه عملیات فراوری ثبت نشده است'));
    final bool m = r.money;
    final List<Map<String, dynamic>> list = _opFilter == 'all' ? r.orders : r.orders.where((Map<String, dynamic> o) => RepProc.opOf(o) == _opFilter).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        _head('گزارش جامع فراوری', _printAll, subtitle: 'هر عملیات: ورودی و خروجی (وزن، کیفیت${m ? '، قیمت' : ''})، درصد پرت${m ? '، و سود و زیان پس از فروش خروجی‌ها' : ''}'),
        _stats(<_Stat>[
          _Stat(label: 'تعداد عملیات', value: faNum(r.orders.length, dec: 0)),
          if (m) _Stat(label: 'سود و زیان کل', value: _money(r.totalProfit), color: _plColor(r.totalProfit)),
          _Stat(label: 'خروجی فروش‌نرفته', value: _kg(r.totalRemainingKg)),
        ]),
        const SizedBox(height: 12),
        // ---- سه ستون: شکست / سورت / آبخندان × داخلی / برون‌سپاری / امانی ----
        LayoutBuilder(builder: (BuildContext c, BoxConstraints bc) {
          final List<Widget> cols = <Widget>[for (final String op in kRepOps) _opColumn(op, r.matrix[op]!, m)];
          return bc.maxWidth > 760
              ? IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[for (final Widget w in cols) Expanded(child: w)]))
              : Column(children: cols);
        }),
        const SizedBox(height: 12),
        // ---- به تفکیک پسته ----
        ChartCard(
          title: 'به تفکیک نوع پسته',
          subtitle: m ? 'سود و زیان هر پسته و درصد پرت شکست' : 'وزن ورودی و خروجی و درصد پرت شکست',
          trailing: IconButton(tooltip: 'چاپ', icon: const Icon(Icons.print_outlined), onPressed: _printTypes),
          child: Column(children: <Widget>[
            if (r.byType.isNotEmpty)
              GroupedBarChart(
                groups: <BarGroup>[
                  for (final RepProcType t in r.byType.take(10)) BarGroup(t.type.length > 8 ? '${t.type.substring(0, 8)}…' : t.type, t.type, m ? <double>[t.profit] : <double>[t.inKg, t.outKg]),
                ],
                series: m
                    ? const <BarSeries>[BarSeries('سود و زیان', _cGreen, negativeColor: _cRed)]
                    : const <BarSeries>[BarSeries('ورودی', _cBlue), BarSeries('خروجی', _cGreen)],
                format: m ? (double v) => _money(v) : (double v) => _kg(v),
                compact: m ? faCompactMoney : (double v) => faCompact(v),
              ),
            _table(
              <String>['نوع پسته', 'تعداد', 'ورودی', 'خروجی', 'درصد پرت شکست', 'مانده', if (m) 'سود و زیان'],
              <List<String>>[
                for (final RepProcType t in r.byType)
                  <String>[t.type, faNum(t.count, dec: 0), _kg(t.inKg), _kg(t.outKg), _pct(t.crackWastePct), _kg(t.remainingKg), if (m) _money(t.profit)],
              ],
              numeric: const <int>{1, 2, 3, 4, 5, 6},
              rowColors: m ? <Color?>[for (final RepProcType t in r.byType) _plColor(t.profit)] : null,
            ),
          ]),
        ),
        const SizedBox(height: 12),
        // ---- عملیات دونه‌به‌دونه ----
        Row(children: <Widget>[
          const Expanded(child: Text('عملیات‌ها (دونه‌به‌دونه)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold))),
          DropdownButton<String>(
            value: _opFilter,
            items: <DropdownMenuItem<String>>[
              const DropdownMenuItem<String>(value: 'all', child: Text('همهٔ عملیات')),
              for (final String op in kRepOps) DropdownMenuItem<String>(value: op, child: Text(kRepOpLabels[op]!)),
              const DropdownMenuItem<String>(value: 'other', child: Text('سایر')),
            ],
            onChanged: (String? v) => setState(() => _opFilter = v ?? 'all'),
          ),
        ]),
        for (final Map<String, dynamic> o in list) _OrderTile(o: o, money: m),
      ])),
    );
  }

  Widget _opColumn(String op, Map<String, RepProcCell> cells, bool m) {
    final int total = cells.values.fold<int>(0, (int s, RepProcCell c) => s + c.count);
    return Card(
      margin: const EdgeInsets.all(4),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(kRepOpLabels[op]!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: _cGreen)),
          Text('${faNum(total, dec: 0)} عملیات', style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const Divider(),
          for (final String d in kRepDirs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(kRepDirLabels[d]!, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                if (cells[d]!.count == 0)
                  const Text('—', style: TextStyle(color: Colors.black38))
                else ...<Widget>[
                  Text('${faNum(cells[d]!.count, dec: 0)} عملیات · ورودی ${_kg(cells[d]!.inKg)} · خروجی ${_kg(cells[d]!.outKg)}', style: const TextStyle(fontSize: 12)),
                  Text('پرت: ${_pct(cells[d]!.wastePct)}${m ? '   ${d == 'received' ? 'درآمد' : 'سود و زیان'}: ${_money(cells[d]!.profit)}' : ''}',
                      style: TextStyle(fontSize: 12, color: m ? _plColor(cells[d]!.profit) : null)),
                ],
              ]),
            ),
        ]),
      ),
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.o, required this.money});
  final Map<String, dynamic> o;
  final bool money;

  @override
  Widget build(BuildContext context) {
    final String dir = '${o['direction']}';
    final double profit = ((o['profit'] as num?) ?? 0).toDouble();
    final List<Map<String, dynamic>> ins = <Map<String, dynamic>>[for (final dynamic i in (o['inputs'] as List?) ?? const <dynamic>[]) if (i is Map) Map<String, dynamic>.from(i)];
    final List<Map<String, dynamic>> outs = <Map<String, dynamic>>[for (final dynamic i in (o['outputs'] as List?) ?? const <dynamic>[]) if (i is Map) Map<String, dynamic>.from(i)];
    final bool ours = dir != 'received';
    String q(Object? x) => repQuality(x, faNum);
    String n(Object? v) => _kg((v as num?) ?? 0);
    String mo(Object? v) => v == null ? '—' : _money(v as num);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ExpansionTile(
        title: Text('${o['op_label'] ?? ''} — ${RepProc.typeOf(o)}  (${kRepDirLabels[dir] ?? dir})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(
          '${_date(o['date'])} · ${o['party'] ?? ''}${'${o['line'] ?? ''}'.isNotEmpty ? ' · ${o['line']}' : ''}\n'
          'ورودی ${n(o['input_kg'])} ← خروجی ${n(o['output_kg'])} · پرت ${_pct(o['waste_pct'] as num?)}'
          '${money ? ' · ${ours ? 'سود و زیان' : 'درآمد'}: ${_money(profit)}' : ''}',
          style: const TextStyle(fontSize: 12.5),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text('پسته ورودی', style: TextStyle(fontWeight: FontWeight.bold)),
          _table(
            <String>['کد', 'نوع', 'وزن', 'کیفیت دریافتی', if (money && ours) 'فی', if (money && ours) 'بها'],
            <List<String>>[
              for (final Map<String, dynamic> i in ins)
                <String>['${i['code']}', '${i['type']}', n(i['kg']), q(i['quality']), if (money && ours) mo(i['unit_cost']), if (money && ours) mo(i['cost'])],
            ],
            numeric: const <int>{2, 4, 5},
          ),
          const SizedBox(height: 8),
          const Text('پسته خروجی', style: TextStyle(fontWeight: FontWeight.bold)),
          if (outs.isEmpty)
            const Text('هنوز خروجی ثبت نشده (در جریان)', style: TextStyle(color: Colors.black54))
          else
            _table(
              <String>['کد', 'نوع', 'درجه', 'وزن', 'کیفیت', if (money && ours) 'فی تمام‌شده', 'فروش‌رفته', 'مانده', if (money && ours) 'میانگین فی فروش', if (money && ours) 'سود و زیان'],
              <List<String>>[
                for (final Map<String, dynamic> x in outs)
                  <String>[
                    '${x['code']}', '${x['type']}', '${x['grade'] ?? ''}', n(x['kg']), q(x['quality']), if (money && ours) mo(x['unit_cost']),
                    n(x['sold_kg']), n(x['remaining_kg']), if (money && ours) mo(x['avg_sale_price']), if (money && ours) mo(x['profit']),
                  ],
              ],
              numeric: const <int>{3, 5, 6, 7, 8, 9},
            ),
          if (money && ours) ...<Widget>[
            const SizedBox(height: 8),
            Wrap(spacing: 16, runSpacing: 4, children: <Widget>[
              Text('بهای ورودی: ${mo(o['input_cost'])}'),
              Text('هزینهٔ فراوری: ${mo(o['process_cost'])}'),
              Text('فروش خروجی‌ها: ${mo(o['revenue'])}'),
              Text('بهای فروش‌رفته: ${mo(o['cogs'])}'),
              Text('سود و زیان: ${_money(profit)}', style: TextStyle(fontWeight: FontWeight.bold, color: _plColor(profit))),
            ]),
          ],
          if (money && !ours) Text('درآمد (اجرت و هزینهٔ پرت): ${mo(o['income'])}', style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

// ============================================================ خریدها

class _PurchasesTab extends StatefulWidget {
  const _PurchasesTab({this.rows});
  final List<Map<String, dynamic>>? rows; // آزمون
  @override
  State<_PurchasesTab> createState() => _PurchasesTabState();
}

class _PurchasesTabState extends State<_PurchasesTab> {
  bool _byParty = false; // v96
  late Future<List<Map<String, dynamic>>> _f = widget.rows != null ? Future<List<Map<String, dynamic>>>.value(widget.rows!) : AppDb.I.purchases();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: _f,
        builder: (BuildContext c, AsyncSnapshot<List<Map<String, dynamic>>> s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return ValueListenableBuilder<int?>(
            valueListenable: _period,
            builder: (BuildContext c, int? _, Widget? __) {
              final List<RepGroup> g = repPurchasesByType(s.data!, from: _from, byParty: _byParty);
              final bool m = _canMoney;
              final double kg = g.fold<double>(0, (double a, RepGroup x) => a + x.kg);
              final double amt = g.fold<double>(0, (double a, RepGroup x) => a + x.amount);
              final double rem = g.fold<double>(0, (double a, RepGroup x) => a + x.remainingKg);
              final int cnt = g.fold<int>(0, (int a, RepGroup x) => a + x.count);
              final String by = _byParty ? 'فروشنده' : 'نوع پسته';
              final List<String> headers = <String>[by, _byParty ? 'نوع‌های پسته' : 'فروشنده‌ها', 'تعداد خرید', 'وزن خالص', if (m) 'مبلغ', if (m) 'میانگین فی', 'مانده در انبار', 'سهم وزنی'];
              final List<List<String>> rows = <List<String>>[
                for (final RepGroup x in g)
                  <String>[x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg), if (m) _money(x.amount), if (m) _money(x.avgPrice), _kg(x.remainingKg), _pct(kg > 0 ? x.kg / kg * 100 : 0)],
              ];
              return RefreshIndicator(
                onRefresh: () async => setState(() => _f = AppDb.I.purchases()),
                child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
                  _head('خریدها به تفکیک $by', () => _print(context, title: 'گزارش خریدها به تفکیک $by', headers: headers, rows: rows, kv: <List<String>>[
                        <String>['تعداد خرید', faNum(cnt, dec: 0)],
                        <String>['وزن کل', _kg(kg)],
                        if (m) <String>['مبلغ کل', _money(amt)],
                        <String>['مانده در انبار', _kg(rem)],
                      ])),
                  _byToggle(_byParty, 'فروشنده', (bool v) => setState(() => _byParty = v)),
                  _stats(<_Stat>[
                    _Stat(label: 'تعداد خرید', value: faNum(cnt, dec: 0)),
                    _Stat(label: 'وزن کل', value: _kg(kg)),
                    if (m) _Stat(label: 'مبلغ کل', value: _money(amt)),
                    if (m) _Stat(label: 'میانگین فی', value: _money(kg > 0 ? amt / kg : 0)),
                    _Stat(label: 'مانده در انبار', value: _kg(rem)),
                  ]),
                  const SizedBox(height: 12),
                  if (g.isEmpty)
                    const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('در این بازه خریدی ثبت نشده است')))
                  else ...<Widget>[
                    ChartCard(
                      title: 'سهم هر نوع از وزن خرید',
                      child: Center(
                        child: DonutChart(
                          slices: <ChartSlice>[for (int i = 0; i < g.length && i < 8; i++) ChartSlice(g[i].label, g[i].kg, _palette[i % _palette.length])],
                          centerTitle: 'وزن کل',
                          format: (double v) => _kg(v),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (m)
                      ChartCard(
                        title: 'مبلغ و میانگین فی هر نوع',
                        child: GroupedBarChart(
                          groups: <BarGroup>[for (final RepGroup x in g.take(10)) BarGroup(_short(x.type), x.label, <double>[x.amount])],
                          series: const <BarSeries>[BarSeries('مبلغ خرید', _cBlue)],
                          format: (double v) => _money(v),
                          compact: faCompactMoney,
                        ),
                      ),
                    const SizedBox(height: 12),
                    Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(headers, rows, numeric: const <int>{2, 3, 4, 5, 6, 7}))),
                  ],
                ])),
              );
            },
          );
        },
      );
}

const List<Color> _palette = <Color>[_cGreen, _cGold, _cBlue, Color(0xFF8E44AD), Color(0xFFD35400), Color(0xFF16A085), Color(0xFF7F8C8D), Color(0xFFC0392B)];
String _short(String s) => s.length > 8 ? '${s.substring(0, 8)}…' : s;

// ============================================================ فروش‌ها

class _SalesTab extends StatefulWidget {
  const _SalesTab({this.rows});
  final List<Map<String, dynamic>>? rows; // آزمون
  @override
  State<_SalesTab> createState() => _SalesTabState();
}

/// نرخ ثبت‌شدهٔ ارزها برای «بهای ارزی» لات‌های ریالی (روز خرید). بدون پلن ارزی یا خطا ⇒ null (نرخ روز فروش به‌کار می‌رود).
Future<FxRateBook?> _rateBook() async {
  try {
    return await FxRateBook.load();
  } catch (_) {
    return null;
  }
}

class _SalesTabState extends State<_SalesTab> {
  bool _byParty = false; // v96
  late Future<(List<Map<String, dynamic>>, FxRateBook?)> _f = _load();

  Future<(List<Map<String, dynamic>>, FxRateBook?)> _load() async =>
      (widget.rows ?? await AppDb.I.sales(), widget.rows != null ? null : await _rateBook());

  double get _rps {
    try {
      return kFxRialPerStoredUnit;
    } catch (_) {
      return 10;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(List<Map<String, dynamic>>, FxRateBook?)>(
        future: _f,
        builder: (BuildContext c, AsyncSnapshot<(List<Map<String, dynamic>>, FxRateBook?)> s) {
          if (s.hasError) return Center(child: Text('خطا در خواندن فروش‌ها: ${s.error}'));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return ValueListenableBuilder<int?>(
            valueListenable: _period,
            builder: (BuildContext c, int? _, Widget? __) {
              final FxRateBook? book = s.data!.$2;
              final List<RepGroup> all = repSalesByType(s.data!.$1, from: _from, rialPerStored: _rps, rateOf: book?.rateOf, byParty: _byParty);
              final List<RepGroup> g = all.where((RepGroup x) => !x.isFx).toList();
              final Map<String, List<RepGroup>> fx = <String, List<RepGroup>>{};
              for (final RepGroup x in all.where((RepGroup x) => x.isFx)) {
                (fx[x.ccy] ??= <RepGroup>[]).add(x);
              }
              final bool m = _canMoney;
              final double kg = all.fold<double>(0, (double a, RepGroup x) => a + x.kg);
              final double amt = g.fold<double>(0, (double a, RepGroup x) => a + x.amount);
              final double pr = g.fold<double>(0, (double a, RepGroup x) => a + x.profit);
              final double fxGain = all.fold<double>(0, (double a, RepGroup x) => a + x.fxGain);
              String cc(String ccy, double v) => faCcy(ccy, v, dec: 2);
              double sumOf(List<RepGroup> l, double Function(RepGroup) f) => l.fold<double>(0, (double a, RepGroup x) => a + f(x));
              final String by = _byParty ? 'خریدار' : 'نوع پسته';
              final List<String> headers = <String>[by, _byParty ? 'نوع‌های پسته' : 'خریدارها', 'تعداد فروش', 'وزن', if (m) 'مبلغ فروش', if (m) 'میانگین فی', if (m) 'بهای تمام‌شده', if (m) 'هزینهٔ جانبی', if (m) 'سود و زیان', if (m) 'حاشیه سود'];
              final List<List<String>> rows = <List<String>>[
                for (final RepGroup x in g)
                  <String>[
                    x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg),
                    if (m) _money(x.amount), if (m) _money(x.avgPrice), if (m) _money(x.cost), if (m) _money(x.extra), if (m) _money(x.profit), if (m) _pct(x.marginPct),
                  ],
              ];
              // جدول هر ارز: مبالغ به همان ارز + سود/زیان نوسان ارز (ریالی)
              final List<String> fxHeaders = <String>[...headers, if (m) 'سود/زیان نوسان ارز (ریالی)'];
              List<List<String>> fxRows(List<RepGroup> l) => <List<String>>[
                    for (final RepGroup x in l)
                      <String>[
                        x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg),
                        if (m) cc(x.ccy, x.amount), if (m) cc(x.ccy, x.avgPrice), if (m) cc(x.ccy, x.cost), if (m) cc(x.ccy, x.extra), if (m) cc(x.ccy, x.profit), if (m) _pct(x.marginPct),
                        if (m) _money(x.fxGain),
                      ],
                  ];
              void printAll() => _print(context,
                  title: 'گزارش فروش‌ها به تفکیک $by',
                  kv: <List<String>>[
                    <String>['وزن فروش', _kg(kg)],
                    if (m && g.isNotEmpty) <String>['فروش ریالی', _money(amt)],
                    if (m && g.isNotEmpty) <String>['سود و زیان ریالی', _money(pr)],
                    if (m)
                      for (final MapEntry<String, List<RepGroup>> e in fx.entries) ...<List<String>>[
                        <String>['فروش ${e.key}', cc(e.key, sumOf(e.value, (RepGroup x) => x.amount))],
                        <String>['سود و زیان ${e.key}', cc(e.key, sumOf(e.value, (RepGroup x) => x.profit))],
                      ],
                    if (m && fx.isNotEmpty) <String>['سود/زیان نوسان ارز (ریالی)', _money(fxGain)],
                  ],
                  headers: (m && fx.isNotEmpty) ? fxHeaders : headers,
                  rows: <List<String>>[
                    for (final List<String> r in rows) <String>[...r, if (m && fx.isNotEmpty) '—'],
                    for (final List<RepGroup> l in fx.values) ...fxRows(l),
                  ]);
              return RefreshIndicator(
                onRefresh: () async => setState(() => _f = _load()),
                child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
                  _head('فروش‌ها به تفکیک $by با سود و زیان', printAll,
                      subtitle: fx.isEmpty ? null : 'فروش‌های ارزی جدا و به ارز خودشان؛ سود/زیان نوسان ارز = سودی که از تغییر نرخ بین خرید و فروش آمده'),
                  _byToggle(_byParty, 'خریدار', (bool v) => setState(() => _byParty = v)),
                  _stats(<_Stat>[
                    _Stat(label: 'وزن فروش', value: _kg(kg)),
                    if (m && g.isNotEmpty) _Stat(label: 'فروش ریالی', value: _money(amt)),
                    if (m && g.isNotEmpty) _Stat(label: 'سود و زیان ریالی', value: _money(pr), color: _plColor(pr)),
                    if (m && g.isNotEmpty) _Stat(label: 'حاشیه سود ریالی', value: _pct(amt > 0 ? pr / amt * 100 : 0)),
                    if (m)
                      for (final MapEntry<String, List<RepGroup>> e in fx.entries) ...<_Stat>[
                        _Stat(label: 'فروش ${e.key}', value: cc(e.key, sumOf(e.value, (RepGroup x) => x.amount))),
                        _Stat(
                            label: 'سود و زیان ${e.key}',
                            value: cc(e.key, sumOf(e.value, (RepGroup x) => x.profit)),
                            color: _plColor(sumOf(e.value, (RepGroup x) => x.profit))),
                      ],
                    if (m && fx.isNotEmpty) _Stat(label: 'سود/زیان نوسان ارز', value: _money(fxGain), color: _plColor(fxGain)),
                  ]),
                  const SizedBox(height: 12),
                  if (all.isEmpty)
                    const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('در این بازه فروشی ثبت نشده است')))
                  else ...<Widget>[
                    if (g.isNotEmpty) ...<Widget>[
                      ChartCard(
                        title: m ? 'فروش و سود هر پسته (ریالی)' : 'وزن فروش هر پسته',
                        child: GroupedBarChart(
                          groups: <BarGroup>[for (final RepGroup x in g.take(10)) BarGroup(_short(x.type), x.label, m ? <double>[x.amount, x.profit] : <double>[x.kg])],
                          series: m
                              ? const <BarSeries>[BarSeries('مبلغ فروش', _cBlue), BarSeries('سود و زیان', _cGreen, negativeColor: _cRed)]
                              : const <BarSeries>[BarSeries('وزن', _cGreen)],
                          format: m ? (double v) => _money(v) : (double v) => _kg(v),
                          compact: m ? faCompactMoney : (double v) => faCompact(v),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (fx.isNotEmpty)
                        const Padding(padding: EdgeInsets.fromLTRB(4, 0, 4, 4), child: Text('فروش‌های ریالی', style: TextStyle(fontWeight: FontWeight.bold))),
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: _table(headers, rows,
                                  numeric: const <int>{2, 3, 4, 5, 6, 7, 8, 9}, rowColors: m ? <Color?>[for (final RepGroup x in g) _plColor(x.profit)] : null))),
                    ],
                    for (final MapEntry<String, List<RepGroup>> e in fx.entries) ...<Widget>[
                      const SizedBox(height: 12),
                      Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                          child: Text('فروش‌های ${e.key} (به ارز خودش)', style: const TextStyle(fontWeight: FontWeight.bold))),
                      if (m)
                        ChartCard(
                          title: 'فروش و سود هر پسته (${e.key})',
                          child: GroupedBarChart(
                            groups: <BarGroup>[for (final RepGroup x in e.value.take(10)) BarGroup(_short(x.type), x.label, <double>[x.amount, x.profit])],
                            series: const <BarSeries>[BarSeries('مبلغ فروش', _cBlue), BarSeries('سود و زیان', _cGreen, negativeColor: _cRed)],
                            format: (double v) => cc(e.key, v),
                            compact: (double v) => faCompact(v),
                          ),
                        ),
                      Card(
                          child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: _table(m ? fxHeaders : headers, fxRows(e.value), numeric: const <int>{2, 3, 4, 5, 6, 7, 8, 9, 10}))),
                    ],
                    if (m)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text(
                            'بهای تمام‌شده = فی خرید یا فی تمام‌شدهٔ فراوری هر لات + هزینهٔ کارگر و حمل خرید؛ هزینهٔ جانبی = کارگر و حمل همان فروش. '
                            'در فروش ارزی، بهای لاتی که به همان ارز خریده شده با فی ارزی خرید حساب می‌شود و بهای لات ریالی با نرخ همان ارز در روز خرید.',
                            style: TextStyle(fontSize: 11.5, color: Colors.black54)),
                      ),
                  ],
                ])),
              );
            },
          );
        },
      );
}

// ============================================================ بدهکاران و بستانکاران

class _BalancesTab extends StatefulWidget {
  const _BalancesTab({this.data});
  final RepBalances? data; // آزمون
  @override
  State<_BalancesTab> createState() => _BalancesTabState();
}

class _BalancesTabState extends State<_BalancesTab> {
  late Future<RepBalances> _f = widget.data != null ? Future<RepBalances>.value(widget.data!) : _load();
  Future<RepBalances> _load() async => repBalances(await loadParties());

  String _totals(Map<String, double> t) =>
      t.isEmpty ? '—' : (t.keys.toList()..sort((String a, String b) => a == 'IRR' ? -1 : (b == 'IRR' ? 1 : a.compareTo(b)))).map((String k) => _bal(k, t[k]!)).join('\n');

  Widget _col(String title, Color color, List<RepBalance> l, Map<String, double> t) => Card(
        margin: const EdgeInsets.all(4),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
            Text('${faNum(l.length, dec: 0)} مورد', style: const TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
              child: Text('جمع:\n${_totals(t)}', style: TextStyle(fontWeight: FontWeight.bold, color: color)),
            ),
            const Divider(),
            if (l.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('موردی نیست', textAlign: TextAlign.center)),
            for (final RepBalance b in l)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: <Widget>[
                  Expanded(child: Text(b.party, overflow: TextOverflow.ellipsis)),
                  Text(_bal(b.ccy, b.amount), style: TextStyle(fontWeight: FontWeight.bold, color: color)),
                ]),
              ),
          ]),
        ),
      );

  String _side = 'all'; // v96: all | debt | credit
  bool _xchOnly = false; // v96: فقط صرافان

  void _printBalances(RepBalances r) {
    final String who = _xchOnly ? ' — صرافان' : '';
    final String title = switch (_side) { 'debt' => 'گزارش بدهکاران', 'credit' => 'گزارش بستانکاران', _ => 'گزارش بدهکاران و بستانکاران' } + who;
    _print(context,
        title: title,
        kv: <List<String>>[
          if (_side != 'credit') <String>['جمع بدهکاران (طلب ما)', _totals(r.debtTotal).replaceAll('\n', ' ، ')],
          if (_side != 'debt') <String>['جمع بستانکاران (بدهی ما)', _totals(r.creditTotal).replaceAll('\n', ' ، ')],
        ],
        headers: <String>['نام', 'مبلغ', if (_side == 'all') 'وضعیت'],
        rows: repBalancePrintRows(r, _side, _bal));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RepBalances>(
        future: _f,
        builder: (BuildContext c, AsyncSnapshot<RepBalances> s) {
          if (s.hasError) return Center(child: Text('خطا در خواندن مانده‌ها: ${s.error}'));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final RepBalances r = _xchOnly ? s.data!.exchangersOnly() : s.data!;
          final bool showD = _side != 'credit', showC = _side != 'debt';
          final List<RepBalance> top = (showD ? r.debtors : r.creditors).where((RepBalance b) => b.ccy == 'IRR').take(8).toList();
          return RefreshIndicator(
            onRefresh: () async => setState(() => _f = _load()),
            child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
              _head('بدهکاران و بستانکاران', () => _printBalances(r), subtitle: 'هر مانده به همان ارزی که بدهی یا طلب است (ریالی، دلاری، …) — چاپ طبق فیلتر'),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const <ButtonSegment<String>>[
                    ButtonSegment<String>(value: 'all', label: Text('همه')),
                    ButtonSegment<String>(value: 'debt', label: Text('فقط بدهکاران')),
                    ButtonSegment<String>(value: 'credit', label: Text('فقط بستانکاران')),
                  ],
                  selected: <String>{_side},
                  onSelectionChanged: (Set<String> v) => setState(() => _side = v.first),
                ),
                FilterChip(
                  avatar: const Icon(Icons.currency_exchange, size: 18),
                  label: const Text('فقط صرافان'),
                  selected: _xchOnly,
                  onSelected: (bool v) => setState(() => _xchOnly = v),
                ),
              ]),
              const SizedBox(height: 8),
              if (top.isNotEmpty)
                ChartCard(
                  title: showD ? 'بزرگ‌ترین بدهکاران ریالی' : 'بزرگ‌ترین بستانکاران ریالی',
                  child: GroupedBarChart(
                    groups: <BarGroup>[for (final RepBalance b in top) BarGroup(_short(b.party), b.party, <double>[b.amount])],
                    series: <BarSeries>[BarSeries(showD ? 'بدهکاری' : 'بستانکاری', showD ? _cGold : _cRed)],
                    format: (double v) => _money(v),
                    compact: faCompactMoney,
                  ),
                ),
              const SizedBox(height: 8),
              LayoutBuilder(builder: (BuildContext c, BoxConstraints bc) {
                final List<Widget> cols = <Widget>[
                  if (showD) _col('بدهکاران (به ما بدهکارند)', _cGreen, r.debtors, r.debtTotal),
                  if (showC) _col('بستانکاران (ما بدهکاریم)', _cRed, r.creditors, r.creditTotal),
                ];
                return bc.maxWidth > 700 && cols.length > 1
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[for (final Widget w in cols) Expanded(child: w)])
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cols);
              }),
            ])),
          );
        },
      );
}
