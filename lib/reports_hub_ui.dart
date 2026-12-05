import 'dart:io';

import 'package:flutter/material.dart';

import 'charts.dart';
import 'db.dart' show AppDb;
import 'excel_io.dart';
import 'fx_reval_api.dart' show FxRevalPerms;
import 'fmt.dart' show Fmt;
import 'fx_doc_field.dart' show kFxRialPerStoredUnit;
import 'fx_profit.dart' show FxRateBook;
import 'ledger.dart' show loadParties;
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'pnl_center_ui.dart' show PnlCenterScreen, pnlCanView; // v104
import 'reports_hub_calc.dart';
import 'utils.dart' show faNum, faCcy, jalaliDateFromDt;
import 'warehouse_ui.dart' show StockApi, StockApiException, StockLookup;
import 'widgets.dart' show pickDate, snack;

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

/// بازهٔ گزارش: [days] روز اخیر، یا v96: بازهٔ دلخواه [from]..[to] (شامل)؛ همه null = همهٔ دوره‌ها
class _Rng {
  const _Rng({this.days, this.from, this.to});
  final int? days;
  final DateTime? from, to;
}

final ValueNotifier<_Rng> _period = ValueNotifier<_Rng>(const _Rng());
DateTime? get _from => _period.value.days != null ? DateTime.now().subtract(Duration(days: _period.value.days!)) : _period.value.from;
DateTime? get _to => _period.value.days != null ? null : _period.value.to;
String _isoD(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String get _periodLabel {
  final _Rng r = _period.value;
  if (r.days != null) return switch (r.days) { 30 => '۳۰ روز اخیر', 90 => '۳ ماه اخیر', 365 => 'یک سال اخیر', _ => '${faNum(r.days!, dec: 0)} روز اخیر' };
  if (r.from == null && r.to == null) return 'همهٔ دوره‌ها';
  return 'از ${r.from == null ? 'ابتدا' : jalaliDateFromDt(r.from!)} تا ${r.to == null ? 'امروز' : jalaliDateFromDt(r.to!)}';
}

/// v96: انتخاب بازهٔ دلخواه با تقویم شمسی
Future<void> _pickRange(BuildContext context) async {
  final DateTime? f = await pickDate(context, initial: _from ?? DateTime.now().subtract(const Duration(days: 30)));
  if (f == null || !context.mounted) return;
  final DateTime? t = await pickDate(context, initial: _to ?? DateTime.now(), firstDate: f);
  if (t == null) return;
  _period.value = _Rng(from: f, to: t);
}

Future<void> _print(BuildContext context, {required String title, required List<String> headers, required List<List<String>> rows, List<List<String>> kv = const <List<String>>[]}) async {
  try {
    // v96: جدول PDF ستون‌ها را چپ‌به‌راست می‌چیند؛ برعکس می‌کنیم تا ستون اول (نوع پسته / نام) سمت راست بیاید و راست‌به‌چپ خوانده شود.
    final File f = await PdfService.buildTableReport(
        title: title, subtitle: _periodLabel, kv: kv, headers: headers.reversed.toList(), rows: <List<String>>[for (final List<String> r in rows) r.reversed.toList()],
        filePrefix: 'report', pageNumbers: true);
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
      ('دید کلی', Icons.inventory_2_outlined, const _StockTab()), // v96: موجودی انبار
      ('فراوری', Icons.precision_manufacturing_outlined, const _ProcTab()),
      ('خریدها', Icons.shopping_cart_outlined, const _PurchasesTab()),
      ('فروش‌ها', Icons.sell_outlined, const _SalesTab()),
      ('کوت‌ریزی / جداسازی', Icons.blender_outlined, const _KoutSepTab()), // v96
      if (_canMoney) ('بدهکار / بستانکار', Icons.account_balance_wallet_outlined, const _BalancesTab()),
      if (FxRevalPerms.canView) ('سود و زیان ارز', Icons.currency_exchange_outlined, const _FxPnlTab()),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('گزارشات'),
          actions: <Widget>[
            ValueListenableBuilder<_Rng>(
              valueListenable: _period,
              builder: (BuildContext c, _Rng v, Widget? _) => PopupMenuButton<int>(
                tooltip: 'بازهٔ گزارش',
                onSelected: (int x) {
                  if (x == -1) {
                    _pickRange(c);
                  } else {
                    _period.value = x == 0 ? const _Rng() : _Rng(days: x);
                  }
                },
                itemBuilder: (_) => const <PopupMenuEntry<int>>[
                  PopupMenuItem<int>(value: 30, child: Text('۳۰ روز اخیر')),
                  PopupMenuItem<int>(value: 90, child: Text('۳ ماه اخیر')),
                  PopupMenuItem<int>(value: 365, child: Text('یک سال اخیر')),
                  PopupMenuItem<int>(value: 0, child: Text('همهٔ دوره‌ها')),
                  PopupMenuDivider(),
                  PopupMenuItem<int>(value: -1, child: Text('بازهٔ دلخواه (از تاریخ … تا تاریخ …)')),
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

/// گزارش یکپارچهٔ سود و زیان تحقق‌یافته/تحقق‌نیافته از اسناد حسابداری ثبت‌شده.
/// از API موجود reports.fx استفاده می‌کند تا محاسبات موازی با سرور ایجاد نشود.
class _FxPnlTab extends StatefulWidget {
  const _FxPnlTab();

  @override
  State<_FxPnlTab> createState() => _FxPnlTabState();
}

class _FxPnlTabState extends State<_FxPnlTab> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _report = <String, dynamic>{};
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _period.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _period.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final int generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    final Map<String, dynamic> p = <String, dynamic>{'kind': 'diff'};
    if (_from != null) p['from'] = _isoD(_from!);
    if (_to != null) p['to'] = _isoD(_to!);
    try {
      final Map<String, dynamic> r = await StockApi.call('reports.fx', p);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _report = r;
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = e.network ? 'برای دریافت گزارش سود و زیان ارز اتصال به سرور لازم است.' : e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = 'دریافت گزارش ناموفق بود: $e';
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _rows => <Map<String, dynamic>>[
        for (final dynamic x in (_report['rows'] as List<dynamic>? ?? <dynamic>[]))
          if (x is Map) Map<String, dynamic>.from(x),
      ];

  int _n(Object? v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);
  String _rial(Object? v) => Fmt.money(_n(v), from: 'rial', to: 'rial');

  List<String> _headers() => <String>['ماه', 'ارز', 'سود تحقق‌یافته (ریال)', 'زیان تحقق‌یافته (ریال)', 'خالص تحقق‌یافته (ریال)', 'سود تحقق‌نیافته (ریال)', 'زیان تحقق‌نیافته (ریال)', 'خالص تحقق‌نیافته (ریال)', 'خالص کل (ریال)'];

  List<List<String>> _tableRows() => <List<String>>[
        for (final Map<String, dynamic> r in _rows)
          <String>[
            '${r['jmonth'] ?? r['month'] ?? ''}', '${r['ccy'] ?? 'نامشخص'}', _rial(r['realized_gain']), _rial(r['realized_loss']), _rial(r['realized']),
            _rial(r['unrealized_gain']), _rial(r['unrealized_loss']), _rial(r['unrealized']), _rial(r['total']),
          ],
      ];

  Future<void> _excel() async {
    try {
      final List<List<String>> summary = <List<String>>[
        <String>['شاخص', 'مبلغ (ریال)'],
        <String>['بازه', _periodLabel],
        <String>['سود تحقق‌یافته (ریال)', _rial(_report['total_gain'])],
        <String>['زیان تحقق‌یافته (ریال)', _rial(_report['total_loss'])],
        <String>['خالص تحقق‌یافته (ریال)', _rial(_report['total_realized'])],
        <String>['سود تحقق‌نیافته (ریال)', _rial(_report['total_unrealized_gain'])],
        <String>['زیان تحقق‌نیافته (ریال)', _rial(_report['total_unrealized_loss'])],
        <String>['خالص تحقق‌نیافته (ریال)', _rial(_report['total_unrealized'])],
        <String>['خالص کل (ریال)', _rial(_report['total_net'])],
      ];
      final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
        (name: 'خلاصه', rows: summary),
        (name: 'ماه و ارز', rows: <List<String>>[_headers(), ..._tableRows()]),
      ], filePrefix: 'fx_profit_loss');
      if (mounted) await ExcelIo.saveOrShare(context, f);
    } catch (e) {
      if (mounted) snack(context, 'ساخت Excel ناموفق بود: $e');
    }
  }

  Future<void> _pdf() async {
    try {
      final File f = await PdfService.buildTableReport(
        title: 'گزارش سود و زیان ارز', subtitle: _periodLabel,
        kv: <List<String>>[
          <String>['تحقق‌یافته', _rial(_report['total_realized'])],
          <String>['تحقق‌نیافته', _rial(_report['total_unrealized'])],
          <String>['خالص کل', _rial(_report['total_net'])],
        ],
        headers: _headers().reversed.toList(), rows: <List<String>>[for (final List<String> r in _tableRows()) r.reversed.toList()],
        filePrefix: 'fx_profit_loss', pageNumbers: true,
        footnote: 'مبالغ بر پایهٔ اسناد حسابداری ثبت‌شده‌اند. تحقق‌یافته و تحقق‌نیافته جدا هستند؛ جمع خالص به ریال است.',
      );
      if (mounted) await PdfOutput.show(context, f);
    } catch (e) {
      if (mounted) snack(context, 'ساخت PDF ناموفق بود: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
        Text(_error!, textAlign: TextAlign.center), const SizedBox(height: 12), FilledButton(onPressed: _load, child: const Text('تلاش دوباره')),
      ])));
    }
    final List<Map<String, dynamic>> rows = _rows;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        _head('سود و زیان نوسان ارز', _pdf, subtitle: 'مبنای گزارش: اسناد حسابداری ثبت‌شده در بازهٔ انتخابی'),
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _excel, icon: const Icon(Icons.table_view_outlined), label: const Text('خروجی Excel'))),
        if (pnlCanView()) // v104: همین گزارش به‌همراه سود و زیان عملیاتی، ترازنامه، مراکز هزینه و کنترل‌ها
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PnlCenterScreen(initialTab: 2))), icon: const Icon(Icons.assessment_outlined), label: const Text('گزارش کامل در «مرکز سود و زیان»'))),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          _Stat(label: 'خالص تحقق‌یافته', value: _rial(_report['total_realized']), color: _n(_report['total_realized']) >= 0 ? _cGreen : _cRed),
          _Stat(label: 'خالص تحقق‌نیافته', value: _rial(_report['total_unrealized']), color: _n(_report['total_unrealized']) >= 0 ? _cGreen : _cRed),
          _Stat(label: 'خالص کل (ریال)', value: _rial(_report['total_net']), color: _n(_report['total_net']) >= 0 ? _cGreen : _cRed),
        ]))),
        const Padding(padding: EdgeInsets.fromLTRB(4, 8, 4, 12), child: Text('«تحقق‌یافته» از تفاوت نرخ ثبت‌شده هنگام تسویه می‌آید؛ «تحقق‌نیافته» از تسعیر مانده‌های باز. ارزها جدا نمایش داده می‌شوند و فقط مبلغ ریالی خالص جمع می‌شود.', style: TextStyle(fontSize: 12))),
        if (rows.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('برای این بازه سند سود/زیان ارزی ثبت‌شده‌ای وجود ندارد.', textAlign: TextAlign.center)))
        else
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
            columns: <DataColumn>[for (final String h in _headers()) DataColumn(label: Text(h))],
            rows: <DataRow>[
              for (final Map<String, dynamic> r in rows)
                DataRow(cells: <DataCell>[
                  DataCell(Text('${r['jmonth'] ?? r['month'] ?? ''}')), DataCell(Text('${r['ccy'] ?? 'نامشخص'}')),
                  DataCell(Text(_rial(r['realized_gain']))), DataCell(Text(_rial(r['realized_loss']))), DataCell(Text(_rial(r['realized']))),
                  DataCell(Text(_rial(r['unrealized_gain']))), DataCell(Text(_rial(r['unrealized_loss']))), DataCell(Text(_rial(r['unrealized']))), DataCell(Text(_rial(r['total']))),
                ]),
            ],
          )),
      ]),
    );
  }
}

/// فقط آزمون: تب «دید کلی» با دادهٔ آماده
@visibleForTesting
Widget stockTabForTest(List<Map<String, dynamic>> lots, {Map<int, (double, String)> koutUse = const <int, (double, String)>{}, Map<int, double> sold = const <int, double>{}}) =>
    _StockTab(data: _StockData(lots, koutUse, const <int, int>{}, sold, const <String, String>{}, const <String, String>{}));

/// فقط آزمون: یک تب با دادهٔ آماده (بدون سرور و دیتابیس)
@visibleForTesting
Widget reportsTabForTest({RepProc? proc, List<Map<String, dynamic>>? purchases, List<Map<String, dynamic>>? sales, RepBalances? balances, List<RepKout>? kouts, List<RepSep>? seps}) =>
    (kouts != null || seps != null) ? _KoutSepTab(kouts: kouts, seps: seps) : proc != null ? _ProcTab(initial: proc) : (purchases != null ? _PurchasesTab(rows: purchases) : (sales != null ? _SalesTab(rows: sales) : _BalancesTab(data: balances)));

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

/// v96: فیلتر نام طرف‌حساب (جست‌وجو در نام‌ها) — «همه» با پاک کردن
class _PartyFilter extends StatelessWidget {
  const _PartyFilter({required this.names, required this.value, required this.label, required this.onChanged});
  final List<String> names;
  final String? value;
  final String label;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: <Widget>[
          Expanded(
            child: Autocomplete<String>(
              key: ValueKey<String?>(value),
              initialValue: TextEditingValue(text: value ?? ''),
              optionsBuilder: (TextEditingValue v) {
                final String q = v.text.trim();
                return q.isEmpty ? names : names.where((String n) => n.contains(q));
              },
              onSelected: onChanged,
              fieldViewBuilder: (BuildContext c, TextEditingController ctl, FocusNode fn, VoidCallback submit) => TextField(
                controller: ctl,
                focusNode: fn,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.person_search_outlined),
                  labelText: 'فیلتر نام $label',
                  hintText: 'همهٔ ${label}ها',
                ),
                onSubmitted: (String t) {
                  final String q = t.trim();
                  if (q.isEmpty) return onChanged(null);
                  final Iterable<String> m = names.where((String n) => n == q || n.contains(q));
                  if (m.isNotEmpty) onChanged(m.first);
                },
              ),
            ),
          ),
          if (value != null) ...<Widget>[
            const SizedBox(width: 8),
            InputChip(label: Text(value!), onDeleted: () => onChanged(null), deleteButtonTooltipMessage: 'همه'),
          ],
        ]),
      );
}

/// خلاصهٔ «چقدر با این شخص کار کردیم»
Widget _partyBanner(String party) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: _cGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
      child: Text('کار با «$party» — $_periodLabel', style: const TextStyle(fontWeight: FontWeight.bold, color: _cGreen)),
    );

Widget _stats(List<_Stat> s) => Wrap(spacing: 8, runSpacing: 8, children: <Widget>[for (final _Stat m in s) SizedBox(width: 180, child: m)]);

/// جدول ساده با اسکرول افقی
Widget _table(List<String> headers, List<List<String>> rows, {Set<int> numeric = const <int>{}, List<Color?>? rowColors, bool boldGroups = false}) => SingleChildScrollView(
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
                DataCell(Text(rows[r][i],
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: boldGroups && rows[r].isNotEmpty && !rows[r][0].startsWith(' ') ? FontWeight.bold : null, // v96: ردیف گروه (نوع پسته / طرف‌حساب)؛ خط‌های زیرش با فاصله شروع می‌شوند
                        color: (rowColors != null && r < rowColors.length && i == rows[r].length - 1) ? rowColors[r] : null))),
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
      final DateTime? f = _from, to = _to;
      final Map<String, dynamic> r = await StockApi.call('reports.processing_ops', <String, dynamic>{
        if (f != null) 'from': _isoD(f),
        if (to != null) 'to': _isoD(to), // v96: بازهٔ دلخواه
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
  String? _party; // v96: فیلتر نام فروشنده
  late Future<List<Map<String, dynamic>>> _f = widget.rows != null ? Future<List<Map<String, dynamic>>>.value(widget.rows!) : AppDb.I.purchases();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: _f,
        builder: (BuildContext c, AsyncSnapshot<List<Map<String, dynamic>>> s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return ValueListenableBuilder<_Rng>(
            valueListenable: _period,
            builder: (BuildContext c, _Rng _, Widget? __) {
              final List<RepGroup> g = repPurchasesByType(s.data!, from: _from, to: _to, party: _party, byParty: _byParty);
              final bool m = _canMoney;
              final double kg = g.fold<double>(0, (double a, RepGroup x) => a + x.kg);
              final double amt = g.fold<double>(0, (double a, RepGroup x) => a + x.amount);
              final double rem = g.fold<double>(0, (double a, RepGroup x) => a + x.remainingKg);
              final int cnt = g.fold<int>(0, (int a, RepGroup x) => a + x.count);
              final String by = _byParty ? 'فروشنده' : 'نوع پسته';
              final List<String> headers = <String>[by, _byParty ? 'نوع‌های پسته' : 'فروشنده‌ها', 'تعداد خرید', 'وزن خالص', if (m) 'مبلغ', if (m) 'میانگین فی', 'مانده در انبار', 'سهم وزنی'];
              // v96: ردیف گروه (بدون فاصله، پررنگ) و زیرش هر خرید یک خط جدا با مشخصات خودش
              final List<List<String>> rows = <List<String>>[
                for (final RepGroup x in g) ...<List<String>>[
                  <String>[x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg), if (m) _money(x.amount), if (m) _money(x.avgPrice), _kg(x.remainingKg), _pct(kg > 0 ? x.kg / kg * 100 : 0)],
                  for (final RepLine l in x.lines)
                    <String>['    ${_date(l.date)}  ${l.code}', _byParty ? l.type : l.party, '', _kg(l.kg), if (m) _money(l.amount), if (m) _money(l.price), _kg(l.remainingKg), ''],
                ],
              ];
              return RefreshIndicator(
                onRefresh: () async => setState(() => _f = AppDb.I.purchases()),
                child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
                  _head('خریدها به تفکیک $by', () => _print(context, title: 'گزارش خریدها به تفکیک $by${_party == null ? '' : ' — $_party'}', headers: headers, rows: rows, kv: <List<String>>[
                        <String>['تعداد خرید', faNum(cnt, dec: 0)],
                        <String>['وزن کل', _kg(kg)],
                        if (m) <String>['مبلغ کل', _money(amt)],
                        <String>['مانده در انبار', _kg(rem)],
                      ])),
                  _byToggle(_byParty, 'فروشنده', (bool v) => setState(() => _byParty = v)),
                  _PartyFilter(names: repPartyNames(s.data!, 'seller'), value: _party, label: 'فروشنده', onChanged: (String? v) => setState(() => _party = v)),
                  if (_party != null) _partyBanner(_party!),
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
                    Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(headers, rows, numeric: const <int>{2, 3, 4, 5, 6, 7}, boldGroups: true))),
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
  String? _party; // v96: فیلتر نام خریدار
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
          return ValueListenableBuilder<_Rng>(
            valueListenable: _period,
            builder: (BuildContext c, _Rng _, Widget? __) {
              final FxRateBook? book = s.data!.$2;
              final List<RepGroup> all = repSalesByType(s.data!.$1, from: _from, rialPerStored: _rps, rateOf: book?.rateOf, byParty: _byParty, to: _to, party: _party);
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
              // v96: ردیف گروه (بدون فاصله، پررنگ) و زیرش هر قلم فروش یک خط جدا
              final List<Color?> rowColors = <Color?>[];
              final List<List<String>> rows = <List<String>>[];
              for (final RepGroup x in g) {
                rows.add(<String>[
                  x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg),
                  if (m) _money(x.amount), if (m) _money(x.avgPrice), if (m) _money(x.cost), if (m) _money(x.extra), if (m) _money(x.profit), if (m) _pct(x.marginPct),
                ]);
                rowColors.add(_plColor(x.profit));
                for (final RepLine l in x.lines) {
                  rows.add(<String>[
                    '    ${_date(l.date)}  ${l.code}', _byParty ? l.type : l.party, '', _kg(l.kg),
                    if (m) _money(l.amount), if (m) _money(l.price), if (m) _money(l.cost), if (m) _money(l.extra), if (m) _money(l.profit), if (m) _pct(l.marginPct),
                  ]);
                  rowColors.add(_plColor(l.profit));
                }
              }
              // جدول هر ارز: مبالغ به همان ارز + سود/زیان نوسان ارز (ریالی)
              final List<String> fxHeaders = <String>[...headers, if (m) 'سود/زیان نوسان ارز (ریالی)'];
              List<List<String>> fxRows(List<RepGroup> l) => <List<String>>[
                    for (final RepGroup x in l) ...<List<String>>[
                      <String>[
                        x.label, x.partyNames(), faNum(x.count, dec: 0), _kg(x.kg),
                        if (m) cc(x.ccy, x.amount), if (m) cc(x.ccy, x.avgPrice), if (m) cc(x.ccy, x.cost), if (m) cc(x.ccy, x.extra), if (m) cc(x.ccy, x.profit), if (m) _pct(x.marginPct),
                        if (m) _money(x.fxGain),
                      ],
                      for (final RepLine e in x.lines)
                        <String>[
                          '    ${_date(e.date)}  ${e.code}', _byParty ? e.type : e.party, '', _kg(e.kg),
                          if (m) cc(x.ccy, e.amount), if (m) cc(x.ccy, e.price), if (m) cc(x.ccy, e.cost), if (m) cc(x.ccy, e.extra), if (m) cc(x.ccy, e.profit), if (m) _pct(e.marginPct),
                          if (m) _money(e.fxGain),
                        ],
                    ],
                  ];
              void printAll() => _print(context,
                  title: 'گزارش فروش‌ها به تفکیک $by${_party == null ? '' : ' — $_party'}',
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
                  _PartyFilter(names: repPartyNames(s.data!.$1, 'buyer'), value: _party, label: 'خریدار', onChanged: (String? v) => setState(() => _party = v)),
                  if (_party != null) _partyBanner(_party!),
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
                                  numeric: const <int>{2, 3, 4, 5, 6, 7, 8, 9}, rowColors: m ? rowColors : null, boldGroups: true))),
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
                              child: _table(m ? fxHeaders : headers, fxRows(e.value), numeric: const <int>{2, 3, 4, 5, 6, 7, 8, 9, 10}, boldGroups: true))),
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

// ============================================================ کوت‌ریزی / جداسازی (v96)

/// کوت‌ها از دادهٔ همین دستگاه؛ جداسازی‌ها از سرور (separations.list / separations.get)
Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>, Map<String, String>, Map<int, Map<String, dynamic>>)> _loadKoutData() async {
  final d = await AppDb.I.db;
  final List<Map<String, dynamic>> mixes = (await d.rawQuery(
          'SELECT id, code, type_name, date, net_weight, price, gram, ounce, ounce_uid, mix_status FROM purchases WHERE is_mix = 1 ORDER BY date DESC, id DESC'))
      .map((Map<String, Object?> r) => Map<String, dynamic>.from(r))
      .toList();
  final List<Map<String, dynamic>> src = (await d.rawQuery(
          'SELECT ms.mix_purchase_id, ms.weight, p.code, p.type_name, p.seller, p.price, p.gram, p.ounce, p.ounce_uid '
          'FROM mix_sources ms JOIN purchases p ON p.id = ms.source_purchase_id ORDER BY ms.id'))
      .map((Map<String, Object?> r) => Map<String, dynamic>.from(r))
      .toList();
  // لات‌های محلی برای فروشنده/گرم/اونس ورودی‌های جداسازی
  final Map<int, Map<String, dynamic>> lots = <int, Map<String, dynamic>>{
    for (final Map<String, Object?> r in await d.rawQuery('SELECT id, seller, gram, ounce, ounce_uid, price FROM purchases'))
      (r['id'] as num).toInt(): Map<String, dynamic>.from(r),
  };
  Map<String, String> codes = <String, String>{};
  try {
    codes = await StockLookup.ounceCodes();
  } catch (_) {}
  return (mixes, src, codes, lots);
}

String _g(double? v) => v == null ? '—' : faNum(v, dec: 1);
String _ounceOf(Object? ounce, Object? uid, Map<String, String> codes) {
  final String u = '${uid ?? ''}';
  if (u.isNotEmpty && codes[u] != null) return codes[u]!;
  final double o = (ounce as num?)?.toDouble() ?? double.tryParse('${ounce ?? ''}') ?? 0;
  return o > 0 ? faNum(o, dec: o == o.roundToDouble() ? 0 : 1) : '—';
}

class _KoutSepTab extends StatefulWidget {
  const _KoutSepTab({this.kouts, this.seps});
  final List<RepKout>? kouts; // آزمون
  final List<RepSep>? seps; // آزمون
  @override
  State<_KoutSepTab> createState() => _KoutSepTabState();
}

class _KoutSepTabState extends State<_KoutSepTab> {
  String _show = 'all'; // all | kout | sep
  bool _loading = true;
  List<Map<String, dynamic>> _mixes = <Map<String, dynamic>>[], _src = <Map<String, dynamic>>[], _sepRows = <Map<String, dynamic>>[];
  Map<String, String> _codes = <String, String>{};
  Map<int, Map<String, dynamic>> _lots = <int, Map<String, dynamic>>{};
  String? _sepErr;

  @override
  void initState() {
    super.initState();
    if (widget.kouts != null || widget.seps != null) {
      _loading = false;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final (List<Map<String, dynamic>> m, List<Map<String, dynamic>> s, Map<String, String> c, Map<int, Map<String, dynamic>> l) = await _loadKoutData();
      _mixes = m;
      _src = s;
      _codes = c;
      _lots = l;
    } catch (_) {}
    try {
      final Map<String, dynamic> r = await StockApi.call('separations.list', <String, dynamic>{});
      final Object? list = r['items'] ?? r['rows'] ?? r['list'] ?? r['separations'];
      _sepRows = <Map<String, dynamic>>[for (final dynamic x in (list is List ? list : const <dynamic>[])) if (x is Map) Map<String, dynamic>.from(x)];
      _sepErr = null;
    } on StockApiException catch (e) {
      _sepErr = e.network ? 'جداسازی‌ها به اینترنت نیاز دارند.' : e.message;
    } catch (e) {
      _sepErr = '$e'.contains('Timeout') ? 'سرور پاسخ نداد.' : 'فهرست جداسازی‌ها دریافت نشد: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  List<RepKout> get _kouts => widget.kouts ?? repKouts(_mixes, _src, ounceCodes: _codes, from: _from, to: _to);
  List<RepSep> get _seps => widget.seps ?? repSeps(_sepRows, from: _from, to: _to);

  /// ردیف‌های چاپ کوت‌ها: ردیف خود کوت (میانگین‌ها و بهای تمام‌شده) و زیرش لات‌های ورودی
  List<List<String>> _koutPrintRows(List<RepKout> ks, bool m) => <List<String>>[
        for (final RepKout k in ks) ...<List<String>>[
          <String>[
            'کوت: ${k.name} (${k.code})', _date(k.date), _kg(k.finalKg), _g(k.avgGram),
            k.avgOunce != null ? faNum(k.avgOunce!, dec: 1) : (k.ounce.isEmpty ? '—' : k.ounce),
            if (m) _money(k.unitCost), if (m) _money(k.totalCost),
          ],
          for (final RepLotIn x in k.inputs)
            <String>['    • ${x.code} ${x.type}', x.seller.isEmpty ? '—' : x.seller, _kg(x.kg), _g(x.gram), x.ounce.isEmpty ? '—' : x.ounce, if (m) _money(x.price), if (m) _money(x.cost)],
        ],
      ];

  Future<void> _printKouts(List<RepKout> ks) async {
    final bool m = _canMoney;
    await _print(context,
        title: 'گزارش کوت‌ریزی',
        kv: <List<String>>[
          <String>['تعداد کوت', faNum(ks.length, dec: 0)],
          <String>['وزن نهایی کل', _kg(ks.fold<double>(0, (double a, RepKout k) => a + k.finalKg))],
          if (m) <String>['بهای تمام‌شدهٔ کل', _money(ks.fold<double>(0, (double a, RepKout k) => a + k.totalCost))],
        ],
        headers: <String>['کوت / پستهٔ ورودی', 'تاریخ / فروشنده', 'وزن', 'گرم', 'اونس', if (m) 'بها هر کیلو', if (m) 'بهای کل'],
        rows: _koutPrintRows(ks, m));
  }

  Future<void> _printSeps(List<RepSep> ss) async {
    final bool m = _canMoney;
    final List<List<String>> rows = <List<String>>[];
    for (final RepSep s in ss) {
      rows.add(<String>['جداسازی: ${s.title}', _date(s.date), _kg(s.inputKg), _kg(s.outputKg), _kg(s.wasteKg), if (m) _money(s.costPerKg)]);
      try {
        final Map<String, dynamic> d = await StockApi.call('separations.get', <String, dynamic>{'id': s.id});
        for (final dynamic x in (d['inputs'] as List?) ?? const <dynamic>[]) {
          if (x is! Map) continue;
          final Map<String, dynamic>? l = _lots[(x['lot_id'] as num?)?.toInt() ?? -1];
          rows.add(<String>['    ← ورودی ${x['code'] ?? ''} ${x['type_name'] ?? ''}', '${l?['seller'] ?? '—'}', _kg((x['kg'] as num?) ?? 0), '', '', if (m) _money((x['unit_cost'] as num?) ?? 0)]);
        }
        for (final dynamic x in (d['outputs'] as List?) ?? const <dynamic>[]) {
          if (x is! Map) continue;
          rows.add(<String>[
            '    → خروجی ${x['code'] ?? ''} ${x['type_name'] ?? ''}',
            'گرم ${_g((x['gram'] as num?)?.toDouble())} · اونس ${_ounceOf(x['ounce'], x['ounce_uid'], _codes)}',
            '', _kg((x['kg'] as num?) ?? 0), '', if (m) _money((x['unit_cost'] as num?) ?? 0),
          ]);
        }
      } catch (_) {}
    }
    if (!mounted) return;
    await _print(context,
        title: 'گزارش جداسازی',
        kv: <List<String>>[
          <String>['تعداد جداسازی', faNum(ss.length, dec: 0)],
          <String>['ورودی کل', _kg(ss.fold<double>(0, (double a, RepSep s) => a + s.inputKg))],
          <String>['خروجی کل', _kg(ss.fold<double>(0, (double a, RepSep s) => a + s.outputKg))],
        ],
        headers: <String>['جداسازی / لات', 'تاریخ / فروشنده / کیفیت', 'ورودی', 'خروجی', 'پرت', if (m) 'بها هر کیلو'],
        rows: rows);
  }

  Future<void> _printAll(List<RepKout> ks, List<RepSep> ss) async {
    if (_show == 'kout') return _printKouts(ks);
    if (_show == 'sep') return _printSeps(ss);
    await _printKouts(ks);
    if (mounted && ss.isNotEmpty) await _printSeps(ss);
  }

  Widget _koutCol(List<RepKout> ks) => Card(
        margin: const EdgeInsets.all(4),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Text('کوت‌ها (${faNum(ks.length, dec: 0)})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: _cGreen)),
            const Divider(),
            if (ks.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('در این بازه کوتی نیست', textAlign: TextAlign.center)),
            for (final RepKout k in ks)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.blender_outlined, color: _cGreen),
                title: Text('${k.name}  (${k.code})${k.open ? '  — در جریان' : ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${_date(k.date)} · ${faNum(k.inputs.length, dec: 0)} لات · وزن نهایی ${_kg(k.finalKg)} · گرم ${_g(k.avgGram)}'
                    '${_canMoney ? ' · بها هر کیلو ${_money(k.unitCost)}' : ''}'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _KoutDetailPage(k: k))),
              ),
          ]),
        ),
      );

  Widget _sepCol(List<RepSep> ss) => Card(
        margin: const EdgeInsets.all(4),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Text('جداسازی‌ها (${faNum(ss.length, dec: 0)})', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: _cBlue)),
            const Divider(),
            if (_sepErr != null) Padding(padding: const EdgeInsets.all(12), child: Text(_sepErr!, textAlign: TextAlign.center, style: const TextStyle(color: _cRed))),
            if (_sepErr == null && ss.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('در این بازه جداسازی نیست', textAlign: TextAlign.center)),
            for (final RepSep s in ss)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.call_split, color: _cBlue),
                title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${_date(s.date)} · ورودی ${_kg(s.inputKg)} · خروجی ${_kg(s.outputKg)} (${faNum(s.outputsCount, dec: 0)} لات)'
                    '${_canMoney && s.costPerKg > 0 ? ' · بها هر کیلو ${_money(s.costPerKg)}' : ''}'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _SepDetailPage(s: s, lots: _lots, codes: _codes))),
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ValueListenableBuilder<_Rng>(
      valueListenable: _period,
      builder: (BuildContext c, _Rng _, Widget? __) {
        final List<RepKout> ks = _kouts;
        final List<RepSep> ss = _seps;
        final bool showK = _show != 'sep', showS = _show != 'kout';
        return RefreshIndicator(
          onRefresh: _load,
          child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
            _head(switch (_show) { 'kout' => 'کوت‌ریزی', 'sep' => 'جداسازی', _ => 'کوت‌ریزی و جداسازی' }, () => _printAll(ks, ss),
                subtitle: 'روی هر کوت یا جداسازی بزنید تا لات‌ها با فروشنده، گرم، اونس، وزن و بها نمایش داده شوند — چاپ طبق فیلتر'),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const <ButtonSegment<String>>[
                  ButtonSegment<String>(value: 'all', label: Text('همه')),
                  ButtonSegment<String>(value: 'kout', label: Text('فقط کوت‌ها')),
                  ButtonSegment<String>(value: 'sep', label: Text('فقط جداسازی‌ها')),
                ],
                selected: <String>{_show},
                onSelectionChanged: (Set<String> v) => setState(() => _show = v.first),
              ),
            ),
            LayoutBuilder(builder: (BuildContext c, BoxConstraints bc) {
              final List<Widget> cols = <Widget>[if (showK) _koutCol(ks), if (showS) _sepCol(ss)];
              return bc.maxWidth > 700 && cols.length > 1
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[for (final Widget w in cols) Expanded(child: w)])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cols);
            }),
          ])),
        );
      },
    );
  }
}

class _KoutDetailPage extends StatelessWidget {
  const _KoutDetailPage({required this.k});
  final RepKout k;

  @override
  Widget build(BuildContext context) {
    final bool m = _canMoney;
    final List<String> headers = <String>['کد لات', 'نوع', 'فروشنده', 'وزن', 'گرم', 'اونس', if (m) 'بها هر کیلو', if (m) 'بهای کل'];
    final List<List<String>> rows = <List<String>>[
      for (final RepLotIn x in k.inputs)
        <String>[x.code, x.type, x.seller.isEmpty ? '—' : x.seller, _kg(x.kg), _g(x.gram), x.ounce.isEmpty ? '—' : x.ounce, if (m) _money(x.price), if (m) _money(x.cost)],
    ];
    final String avgOunce = k.avgOunce != null ? faNum(k.avgOunce!, dec: 1) : (k.ounce.isEmpty ? '—' : k.ounce);
    final List<List<String>> kv = <List<String>>[
      <String>['کوت', '${k.name} (${k.code})'],
      <String>['تاریخ', _date(k.date)],
      <String>['وزن ورودی', _kg(k.inputKg)],
      <String>['وزن نهایی', _kg(k.finalKg)],
      if (k.wastePct != null) <String>['پرت', _pct(k.wastePct)],
      <String>['میانگین گرم', _g(k.avgGram)],
      <String>['اونس', avgOunce],
      if (m) <String>['بها تمام‌شدهٔ هر کیلو', _money(k.unitCost)],
      if (m) <String>['بها تمام‌شدهٔ کل', _money(k.totalCost)],
    ];
    return Scaffold(
      appBar: AppBar(title: Text('کوت ${k.name}'), actions: <Widget>[
        IconButton(
            tooltip: 'چاپ',
            icon: const Icon(Icons.print_outlined),
            onPressed: () => _print(context, title: 'کوت ${k.name} (${k.code})', kv: kv, headers: headers, rows: rows)),
      ]),
      body: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        _stats(<_Stat>[for (final List<String> e in kv.skip(2)) _Stat(label: e[0], value: e[1])]),
        const SizedBox(height: 12),
        const Text('پسته‌های داخل کوت', style: TextStyle(fontWeight: FontWeight.bold)),
        Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(headers, rows, numeric: const <int>{3, 4, 6, 7}))),
      ])),
    );
  }
}

class _SepDetailPage extends StatefulWidget {
  const _SepDetailPage({required this.s, required this.lots, required this.codes});
  final RepSep s;
  final Map<int, Map<String, dynamic>> lots;
  final Map<String, String> codes;
  @override
  State<_SepDetailPage> createState() => _SepDetailPageState();
}

class _SepDetailPageState extends State<_SepDetailPage> {
  Map<String, dynamic>? _d;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final Map<String, dynamic> d = await StockApi.call('separations.get', <String, dynamic>{'id': widget.s.id});
      if (mounted) setState(() => _d = d);
    } on StockApiException catch (e) {
      if (mounted) setState(() => _err = e.network ? 'جزئیات جداسازی به اینترنت نیاز دارد.' : e.message);
    } catch (e) {
      if (mounted) setState(() => _err = 'جزئیات دریافت نشد: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final RepSep s = widget.s;
    final bool m = _canMoney;
    final List<Map<String, dynamic>> ins = <Map<String, dynamic>>[for (final dynamic x in (_d?['inputs'] as List?) ?? const <dynamic>[]) if (x is Map) Map<String, dynamic>.from(x)];
    final List<Map<String, dynamic>> outs = <Map<String, dynamic>>[for (final dynamic x in (_d?['outputs'] as List?) ?? const <dynamic>[]) if (x is Map) Map<String, dynamic>.from(x)];
    Map<String, dynamic>? lot(Object? id) => widget.lots[(id as num?)?.toInt() ?? -1];
    final List<String> hIn = <String>['کد لات', 'نوع', 'فروشنده', 'وزن', 'گرم', 'اونس', if (m) 'بها هر کیلو', if (m) 'بهای کل'];
    final List<List<String>> rIn = <List<String>>[
      for (final Map<String, dynamic> x in ins)
        <String>[
          '${x['code'] ?? ''}', '${x['type_name'] ?? ''}', '${lot(x['lot_id'])?['seller'] ?? '—'}', _kg((x['kg'] as num?) ?? 0),
          _g((lot(x['lot_id'])?['gram'] as num?)?.toDouble()), _ounceOf(lot(x['lot_id'])?['ounce'], lot(x['lot_id'])?['ounce_uid'], widget.codes),
          if (m) _money((x['unit_cost'] as num?) ?? 0), if (m) _money((x['cost'] as num?) ?? 0),
        ],
    ];
    final List<String> hOut = <String>['کد لات', 'نوع', 'وزن', 'گرم', 'اونس', if (m) 'بها هر کیلو', if (m) 'بهای کل'];
    final List<List<String>> rOut = <List<String>>[
      for (final Map<String, dynamic> x in outs)
        <String>[
          '${x['code'] ?? ''}', '${x['type_name'] ?? ''}', _kg((x['kg'] as num?) ?? 0), _g((x['gram'] as num?)?.toDouble()), _ounceOf(x['ounce'], x['ounce_uid'], widget.codes),
          if (m) _money((x['unit_cost'] as num?) ?? 0), if (m) _money((x['cost'] as num?) ?? 0),
        ],
    ];
    final List<List<String>> kv = <List<String>>[
      <String>['تاریخ', _date(s.date)],
      <String>['ورودی', _kg(s.inputKg)],
      <String>['خروجی', _kg(s.outputKg)],
      <String>['پرت', _kg(s.wasteKg)],
      if (m && s.costPerKg > 0) <String>['بها هر کیلو', _money(s.costPerKg)],
      if (m && s.inputCost > 0) <String>['بهای ورودی', _money(s.inputCost)],
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.title), actions: <Widget>[
        if (_d != null)
          IconButton(
              tooltip: 'چاپ',
              icon: const Icon(Icons.print_outlined),
              onPressed: () => _print(context, title: 'جداسازی — ${s.title}', kv: kv, headers: hIn, rows: <List<String>>[
                    ...rIn,
                    <String>['خروجی‌ها', '', '', '', '', '', if (m) '', if (m) ''],
                    for (final List<String> r in rOut) <String>[r[0], r[1], '', r[2], r[3], r[4], if (m) r[5], if (m) r[6]],
                  ])),
      ]),
      body: _err != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_err!, textAlign: TextAlign.center)))
          : _d == null
              ? const Center(child: CircularProgressIndicator())
              : _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
                  _stats(<_Stat>[for (final List<String> e in kv) _Stat(label: e[0], value: e[1])]),
                  const SizedBox(height: 12),
                  const Text('پستهٔ ورودی', style: TextStyle(fontWeight: FontWeight.bold)),
                  Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(hIn, rIn, numeric: const <int>{3, 4, 6, 7}))),
                  const SizedBox(height: 8),
                  const Text('پستهٔ خروجی', style: TextStyle(fontWeight: FontWeight.bold)),
                  Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(hOut, rOut, numeric: const <int>{2, 3, 5, 6}))),
                ])),
    );
  }
}

// ============================================================ دید کلی موجودی (v96)

class _StockData {
  _StockData(this.lots, this.koutUse, this.koutInputs, this.sold, this.codes, this.warehouses);
  final List<Map<String, dynamic>> lots;
  final Map<int, (double, String)> koutUse;
  final Map<int, int> koutInputs;
  final Map<int, double> sold;
  final Map<String, String> codes, warehouses;
}

Future<_StockData> _loadStock() async {
  final d = await AppDb.I.db;
  List<Map<String, dynamic>> q(List<Map<String, Object?>> r) => r.map((Map<String, Object?> e) => Map<String, dynamic>.from(e)).toList();
  final List<Map<String, dynamic>> lots = q(await d.rawQuery(
      'SELECT p.id, p.code, p.type_name, p.date, p.net_weight, p.remaining, p.small_sacks_remaining, p.large_sacks_remaining, p.gram, p.ounce, p.ounce_uid, '
      'p.price, p.seller, p.is_mix, p.mix_status, p.mix_kind, p.stock_hold, p.warehouse_uid, c.name AS category_name '
      'FROM purchases p JOIN categories c ON c.id = p.category_id WHERE p.remaining > 0.0005'));
  final Map<int, (double, String)> koutUse = <int, (double, String)>{
    for (final Map<String, dynamic> r in q(await d.rawQuery(
        'SELECT ms.source_purchase_id AS id, SUM(ms.weight) AS kg, GROUP_CONCAT(m.code, \'، \') AS codes FROM mix_sources ms JOIN purchases m ON m.id = ms.mix_purchase_id GROUP BY ms.source_purchase_id')))
      (r['id'] as num).toInt(): (((r['kg'] as num?) ?? 0).toDouble(), '${r['codes'] ?? ''}'),
  };
  final Map<int, int> koutInputs = <int, int>{
    for (final Map<String, dynamic> r in q(await d.rawQuery('SELECT mix_purchase_id AS id, COUNT(*) AS n FROM mix_sources GROUP BY mix_purchase_id')))
      (r['id'] as num).toInt(): (r['n'] as num).toInt(),
  };
  final Map<int, double> sold = <int, double>{
    for (final Map<String, dynamic> r in q(await d.rawQuery('SELECT purchase_id AS id, SUM(weight) AS kg FROM sale_items GROUP BY purchase_id')))
      (r['id'] as num).toInt(): ((r['kg'] as num?) ?? 0).toDouble(),
  };
  Map<String, String> codes = <String, String>{}, wh = <String, String>{};
  try {
    codes = await StockLookup.ounceCodes();
  } catch (_) {}
  try {
    wh = await StockLookup.warehouseNames();
  } catch (_) {}
  return _StockData(lots, koutUse, koutInputs, sold, codes, wh);
}

class _StockTab extends StatefulWidget {
  const _StockTab({this.data});
  final _StockData? data; // آزمون
  @override
  State<_StockTab> createState() => _StockTabState();
}

class _StockTabState extends State<_StockTab> {
  late Future<_StockData> _f = widget.data != null ? Future<_StockData>.value(widget.data!) : _loadStock();
  String _q = '';
  bool _consigned = true;

  String _ops(RepStockLot l) => l.ops.isEmpty ? 'بدون عملیات' : l.ops.map((RepStockOp o) => o.kg == null ? o.text : '${o.text} ${_kg(o.kg!)}').join(' · ');
  String _sacks(RepStockLot l) => l.smallLeft <= 0 && l.largeLeft <= 0 ? '—' : '${faNum(l.smallLeft, dec: 0)} کوچک / ${faNum(l.largeLeft, dec: 0)} بزرگ';

  @override
  Widget build(BuildContext context) => FutureBuilder<_StockData>(
        future: _f,
        builder: (BuildContext c, AsyncSnapshot<_StockData> s) {
          if (s.hasError) return Center(child: Text('خطا در خواندن موجودی: ${s.error}'));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final _StockData d = s.data!;
          final List<RepStockGroup> g = repStock(d.lots,
              koutUse: d.koutUse, koutInputs: d.koutInputs, sold: d.sold, ounceCodes: d.codes, warehouses: d.warehouses, includeConsigned: _consigned, query: _q);
          final bool m = _canMoney;
          final double kg = g.fold<double>(0, (double a, RepStockGroup x) => a + x.remainingKg);
          final double val = g.fold<double>(0, (double a, RepStockGroup x) => a + x.value);
          final int lots = g.fold<int>(0, (int a, RepStockGroup x) => a + x.lots.length);
          final List<String> headers = <String>['نوع پسته / تاریخ و کد لات', 'فروشنده', 'مانده', 'وزن خالص', 'گونی مانده', 'گرم', 'اونس', 'انبار', if (m) 'بها هر کیلو', if (m) 'ارزش مانده', 'عملیات / وضعیت'];
          final List<List<String>> rows = <List<String>>[
            for (final RepStockGroup x in g) ...<List<String>>[
              <String>[x.label, '${faNum(x.lots.length, dec: 0)} لات', _kg(x.remainingKg), _kg(x.netKg), '', _g(x.avgGram), '', '', if (m) _money(x.avgPrice), if (m) _money(x.value), ''],
              for (final RepStockLot l in x.lots)
                <String>[
                  '    ${_date(l.date)}  ${l.code}', l.seller.isEmpty ? '—' : l.seller, _kg(l.remainingKg), _kg(l.netKg), _sacks(l), _g(l.gram), l.ounce.isEmpty ? '—' : l.ounce,
                  l.warehouse.isEmpty ? '—' : l.warehouse, if (m) l.consigned ? '—' : _money(l.price), if (m) l.consigned ? '—' : _money(l.value), _ops(l),
                ],
            ],
          ];
          return RefreshIndicator(
            onRefresh: () async => setState(() => _f = _loadStock()),
            child: _wide(ListView(padding: const EdgeInsets.all(12), children: <Widget>[
              _head(
                'دید کلی موجودی انبار',
                () => _print(context,
                    title: 'دید کلی موجودی انبار${_q.isEmpty ? '' : ' — «$_q»'}',
                    kv: <List<String>>[
                      <String>['تعداد لات', faNum(lots, dec: 0)],
                      <String>['موجودی کل', _kg(kg)],
                      if (m) <String>['ارزش موجودی (بدون امانی)', _money(val)],
                    ],
                    headers: headers,
                    rows: rows),
                subtitle: 'همهٔ لات‌های دارای مانده، به تفکیک نوع؛ با جزئیات هر لات و عملیاتی که روی آن انجام شده (موجودی امروز؛ بازهٔ تاریخ روی این تب اثری ندارد)',
              ),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                SizedBox(
                  width: 320,
                  child: TextField(
                    decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), labelText: 'جست‌وجوی کد، نوع یا فروشنده'),
                    onChanged: (String v) => setState(() => _q = v.trim()),
                  ),
                ),
                FilterChip(label: const Text('پستهٔ امانی هم باشد'), selected: _consigned, onSelected: (bool v) => setState(() => _consigned = v)),
              ]),
              const SizedBox(height: 8),
              _stats(<_Stat>[
                _Stat(label: 'تعداد لات', value: faNum(lots, dec: 0)),
                _Stat(label: 'موجودی کل', value: _kg(kg)),
                if (m) _Stat(label: 'ارزش موجودی', value: _money(val)),
                _Stat(label: 'تعداد نوع', value: faNum(g.length, dec: 0)),
              ]),
              const SizedBox(height: 12),
              if (g.isEmpty)
                const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('پسته‌ای در انبار نیست')))
              else ...<Widget>[
                ChartCard(
                  title: 'سهم هر نوع از موجودی',
                  child: Center(
                    child: DonutChart(
                      slices: <ChartSlice>[for (int i = 0; i < g.length && i < 8; i++) ChartSlice(g[i].label, g[i].remainingKg, _palette[i % _palette.length])],
                      centerTitle: 'موجودی',
                      format: (double v) => _kg(v),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(child: Padding(padding: const EdgeInsets.all(8), child: _table(headers, rows, numeric: const <int>{2, 3, 5, 8, 9}, boldGroups: true))),
              ],
            ])),
          );
        },
      );
}
