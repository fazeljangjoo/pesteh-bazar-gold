import 'dart:io';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'guide.dart';

import 'charts.dart' show faCompact;
import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'pnl_center_ui.dart';
import 'pnl_model.dart';
import 'utils.dart' show faNum, toFaDigits;
import 'warehouse_ui.dart' show StockApiException;
import 'widgets.dart' show snack;

// v104 — «تحلیل سود و زیان»: نمودارها و شاخص‌های تصمیم‌گیری، همه از همان بستهٔ reports.pnl_suite (اسناد ثبت‌شده).
// حاشیه هر کیلو از reports.margin (اسناد خرید/فروش) است و با دفتر کنترل می‌شود (کنترل kg_vs_ledger).
// رنگ‌ها برای تم روشن و تیره جدا انتخاب شده‌اند (_c).

String _cm(num rial) => faCompact(Fmt.toDisplay(rial, from: 'rial').toDouble());

/// رنگ خوانا در هر دو تم: [light] در تم روشن، [dark] در تم تیره.
Color _c(BuildContext context, int light, int dark) => Color(Theme.of(context).brightness == Brightness.dark ? dark : light);
Color _sales(BuildContext c) => _c(c, 0xFF2F6F8A, 0xFF7CC4E0);
Color _costC(BuildContext c) => _c(c, 0xFFB5552E, 0xFFF0A07C);
Color _netC(BuildContext c) => _c(c, 0xFF4F7A28, 0xFFA5D46A);
Color _goldC(BuildContext c) => _c(c, 0xFF9A7420, 0xFFE8C46A);
Color _purpleC(BuildContext c) => _c(c, 0xFF6A5AA8, 0xFFB7A8F0);
List<Color> _pal(BuildContext c) => <Color>[_sales(c), _costC(c), _netC(c), _goldC(c), _purpleC(c), _c(c, 0xFF3E8E8A, 0xFF7FD3CD)];

class PnlAnalysisScreen extends StatefulWidget {
  const PnlAnalysisScreen({super.key, this.preset});
  /// فقط برای آزمون: گزارش آماده (بدون تماس با سرور)
  final PnlSuite? preset;

  @override
  State<PnlAnalysisScreen> createState() => _PnlAnalysisScreenState();
}

class _PnlAnalysisScreenState extends State<PnlAnalysisScreen> {
  final PnlFilter _f = PnlFilter();
  PnlSuite? _s;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.preset != null) {
      _s = widget.preset;
      return;
    }
    _boot();
  }

  Future<void> _boot() async {
    try {
      await _f.loadYears();
    } on StockApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    await _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final PnlSuite s = await PnlLoader.load(_f, compare: true, kg: true);
      if (!mounted) return;
      setState(() {
        _s = s;
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.network ? 'اتصال به سرور برقرار نشد؛ این تحلیل آنلاین است.' : e.message;
        _loading = false;
      });
    }
  }

  // ---------------------------------------------------------------- جدول‌های چاپ/اکسل
  List<List<String>> _indicatorRows(PnlSuite s) {
    final Map<String, dynamic> i = s.indicators;
    String d(String k) => i[k] == null ? '—' : '${faNum(pDbl(i[k])!, dec: 0)} روز';
    String r(String k) => i[k] == null ? '—' : faNum(pDbl(i[k])!, dec: 2);
    return <List<String>>[
      <String>['حاشیه سود ناخالص', pnlPct(s.pnl.pctOfSales(s.pnl.grossProfit))],
      <String>['حاشیه سود عملیاتی', pnlPct(s.pnl.pctOfSales(s.pnl.operatingProfit))],
      <String>['حاشیه سود خالص', pnlPct(s.pnl.pctOfSales(s.pnl.netProfit))],
      <String>['سهم ارز از سود خالص', pnlPct(pDbl(i['fx_share_pct']))],
      <String>['دورهٔ وصول مطالبات (DSO)', d('dso')],
      <String>['دورهٔ نگهداری موجودی (DIO)', d('dio')],
      <String>['دورهٔ پرداخت بدهی (DPO)', d('dpo')],
      <String>['چرخهٔ تبدیل نقد (CCC)', d('ccc')],
      <String>['نسبت جاری', r('current_ratio')],
      <String>['نسبت آنی', r('quick_ratio')],
      <String>['سرمایهٔ در گردش', pnlMoney(pInt(i['working_capital']))],
      <String>['مطالبات', pnlMoney(pInt(i['receivables']))],
      <String>['بدهی‌های تجاری', pnlMoney(pInt(i['payables']))],
      <String>['موجودی کالا', pnlMoney(pInt(i['inventory']))],
      <String>['نقد و بانک و صراف', pnlMoney(pInt(i['cash']))],
    ];
  }

  static const List<String> _monthH = <String>['ماه', 'فروش', 'بهای تمام‌شده', 'سود ناخالص', 'هزینهٔ عملیاتی', 'ارز تحقق‌یافته', 'تسعیر', 'سود خالص', 'مطالبات', 'بدهی‌ها', 'موجودی کالا', 'نقد'];
  List<List<String>> _monthRows(PnlSuite s) => <List<String>>[
        for (final PnlMonth m in s.monthly)
          <String>[
            toFaDigits(m.jmonth),
            pnlMoney(m.pnl.sales),
            pnlMoney(m.pnl.cogs),
            pnlMoney(m.pnl.grossProfit),
            pnlMoney(m.pnl.opex),
            pnlMoney(m.pnl.fxRealized),
            pnlMoney(m.pnl.fxUnrealized),
            pnlMoney(m.pnl.netProfit),
            pnlMoney(m.receivables),
            pnlMoney(m.payables),
            pnlMoney(m.inventory),
            pnlMoney(m.cash),
          ],
      ];

  static const List<String> _kgH = <String>['نوع', 'کیلو', 'فروش', 'بهای تمام‌شده', 'سود ناخالص', 'حاشیه٪', 'سود هر کیلو'];
  List<List<String>> _kgRows(PnlSuite s) => <List<String>>[
        for (final Map<String, dynamic> r in pList(s.kg?['rows']))
          <String>['${r['label']}', faNum(pDbl(r['kg']) ?? 0, dec: 0), pnlMoney(pInt(r['sales'])), pnlMoney(pInt(r['cogs'])), pnlMoney(pInt(r['gm'])), pnlPct(pDbl(r['gm_pct'])), r['gm_kg'] == null ? '—' : pnlMoney(pInt(r['gm_kg']))],
        if (s.kg != null)
          <String>['جمع', faNum(pDbl(s.kg!['kg']) ?? 0, dec: 0), pnlMoney(pInt(s.kg!['sales'])), pnlMoney(pInt(s.kg!['cogs'])), pnlMoney(pInt(s.kg!['gm'])), pnlPct(pDbl(s.kg!['gm_pct'])), s.kg!['gm_kg'] == null ? '—' : pnlMoney(pInt(s.kg!['gm_kg']))],
      ];

  Future<void> _pdf() async {
    final PnlSuite? s = _s;
    if (s == null) return;
    final List<List<String>> rows = <List<String>>[
      for (final List<String> r in _indicatorRows(s)) <String>[r[0], r[1]],
      <String>['', ''],
      for (final String t in _insights(s)) <String>['نکته', t],
    ];
    await pnlPrint(context,
        title: 'تحلیل سود و زیان — شاخص‌ها',
        subtitle: pnlSubtitle(s),
        headers: const <String>['شاخص', 'مقدار'],
        rows: rows,
        kv: <List<String>>[
          <String>['سود خالص', pnlMoney(s.pnl.netProfit), 'b'],
          <String>['سود عملیاتی (واقعی)', pnlMoney(s.pnl.operatingProfit)],
        ],
        footnote: 'روند ماه‌به‌ماه و حاشیهٔ هر کیلو در خروجی اکسل همین صفحه آمده است.');
  }

  Future<void> _excel() async {
    final PnlSuite? s = _s;
    if (s == null) return;
    try {
      final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
        (name: 'شاخص‌ها', rows: <List<String>>[<String>['شاخص', 'مقدار'], ..._indicatorRows(s)]),
        (name: 'روند ماهانه', rows: <List<String>>[_monthH, ..._monthRows(s)]),
        if (s.kg != null) (name: 'حاشیه هر کیلو', rows: <List<String>>[_kgH, ..._kgRows(s)]),
        (name: 'مراکز هزینه', rows: <List<String>>[PnlTables.ccSummaryHeaders, ...pnlTables(s).ccSummary()]),
        (name: 'موقعیت ارزی', rows: <List<String>>[PnlTables.exposureHeaders, ...pnlTables(s).exposureRows((num v) => faNum(v, dec: 4))]),
        (name: 'نکته‌ها', rows: <List<String>>[<String>['نکته'], for (final String t in _insights(s)) <String>[t]]),
      ], filePrefix: 'profit_analysis');
      if (mounted) await ExcelIo.saveOrShare(context, f);
    } catch (e) {
      if (mounted) snack(context, 'خطا در ساخت اکسل: $e');
    }
  }

  // ---------------------------------------------------------------- نکته‌های تصمیم (قاعده‌های ساده روی همین اعداد)
  List<String> _insights(PnlSuite s) {
    final List<String> o = <String>[];
    final PnlSummary p = s.pnl;
    final PnlSummary? prev = s.compare['prev'];
    final double? gm = p.pctOfSales(p.grossProfit);
    if (prev != null && gm != null) {
      final double? gm0 = prev.pctOfSales(prev.grossProfit);
      if (gm0 != null && (gm - gm0).abs() >= 2) {
        o.add('حاشیهٔ سود ناخالص از ${pnlPct(gm0)} به ${pnlPct(gm)} ${gm > gm0 ? 'رسید (بهتر شد)' : 'افت کرد؛ قیمت فروش یا بهای خرید را بررسی کنید'}.');
      }
    }
    if (p.netProfit != 0 && p.fxTotal.abs() * 100 >= p.netProfit.abs() * 30) {
      o.add('${pnlPct(p.fxTotal.abs() * 100 / p.netProfit.abs())} از سود خالص از نوسان ارز است؛ سود عملیاتی (${pnlMoney(p.operatingProfit)}) معیار واقعی‌تر عملکرد است.');
    }
    if (p.fxUnrealized != 0) {
      o.add('سود/زیان تسعیر (${pnlMoney(p.fxUnrealized)}) هنوز نقد نشده و با نرخ روز تغییر می‌کند؛ برای تقسیم سود یا تصمیم نقدینگی روی آن حساب نکنید.');
    }
    for (final Map<String, dynamic> e in s.exposure) {
      final int sens = pInt(e['sens_1pct']);
      if (e['market'] != null && p.netProfit != 0 && sens.abs() * 10 * 100 >= p.netProfit.abs() * 20) {
        o.add('موقعیت باز ${e['ccy']}: هر ۱۰٪ تغییر نرخ حدود ${pnlMoney(sens * 10)} اثر دارد (بیش از ۲۰٪ سود دوره)؛ پوشش ریسک یا تسویهٔ زودتر را بسنجید.');
      }
    }
    final double? dso = pDbl(s.indicators['dso']), dpo = pDbl(s.indicators['dpo']), dio = pDbl(s.indicators['dio']);
    if (dso != null && dpo != null && dso > dpo + 15) o.add('پول فروش (${faNum(dso, dec: 0)} روز) دیرتر از پرداخت به فروشنده (${faNum(dpo, dec: 0)} روز) وصول می‌شود؛ نقدینگی در مطالبات قفل است.');
    if (dio != null && dio > 120) o.add('موجودی به‌طور میانگین ${faNum(dio, dec: 0)} روز می‌ماند؛ هزینهٔ نگهداری و ریسک قیمت را در نظر بگیرید.');
    final double? cr = pDbl(s.indicators['current_ratio']);
    if (cr != null && cr < 1) o.add('نسبت جاری کمتر از ۱ است (${faNum(cr, dec: 2)})؛ بدهی‌های کوتاه‌مدت از دارایی‌های جاری بیشتر است.');
    final List<Map<String, dynamic>> kg = pList(s.kg?['rows'])..sort((Map<String, dynamic> a, Map<String, dynamic> b) => pInt(b['gm_kg']).compareTo(pInt(a['gm_kg'])));
    if (kg.length >= 2 && kg.first['gm_kg'] != null && kg.last['gm_kg'] != null) {
      o.add('پرسودترین نوع در هر کیلو: «${kg.first['label']}» (${pnlMoney(pInt(kg.first['gm_kg']))})؛ کم‌سودترین: «${kg.last['label']}» (${pnlMoney(pInt(kg.last['gm_kg']))}).');
    }
    if (s.ccRows.isNotEmpty) {
      final Map<String, dynamic> top = s.ccRows.first;
      if (pInt(top['expense']) > 0 && top['cost_center_id'] != null) o.add('بیشترین هزینه با مرکز «${top['name']}» است (${pnlPct(pDbl(top['expense_share']))} هزینه‌ها).');
    }
    if (s.errorCount > 0) o.insert(0, 'هشدار: ${faNum(s.errorCount, dec: 0)} کنترل تطبیق شکست خورده؛ پیش از تصمیم، اسناد را در «مرکز سود و زیان ← کنترل‌ها» بررسی کنید.');
    if (o.isEmpty) o.add('نکتهٔ خاصی دیده نشد؛ روندها را با دورهٔ قبل مقایسه کنید.');
    return o;
  }

  // ---------------------------------------------------------------- ویجت‌ها
  Widget _card(String title, Widget child, {String? sub}) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: cs.surfaceContainerLow,
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: cs.outlineVariant)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: cs.onSurface)),
          if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant))),
          const SizedBox(height: 10),
          child,
        ]),
      ),
    );
  }

  Widget _legend(List<(String, Color)> items) => Wrap(spacing: 14, runSpacing: 4, children: <Widget>[
        for (final (String t, Color c) in items)
          Row(mainAxisSize: MainAxisSize.min, children: <Widget>[Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))), const SizedBox(width: 4), Flexible(child: Text(t, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)))]),
      ]);

  FlTitlesData _titles(List<String> labels, {bool money = true}) {
    final Color tc = Theme.of(context).colorScheme.onSurfaceVariant;
    final int step = math.max(1, (labels.length / 6).ceil());
    return FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
          sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 62,
              getTitlesWidget: (double v, TitleMeta m) => v == m.max || v == m.min && v != 0 ? const SizedBox.shrink() : Text(money ? _cm(v) : faNum(v, dec: 0), style: TextStyle(fontSize: 9.5, color: tc)))),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 24,
          interval: 1,
          getTitlesWidget: (double v, TitleMeta m) {
            final int i = v.round();
            if (i < 0 || i >= labels.length || i % step != 0 || (v - i).abs() > 0.01) return const SizedBox.shrink();
            return Padding(padding: const EdgeInsets.only(top: 4), child: Text(labels[i], style: TextStyle(fontSize: 9.5, color: tc)));
          },
        ),
      ),
    );
  }

  FlGridData _grid() {
    final Color g = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.6);
    return FlGridData(drawVerticalLine: false, getDrawingHorizontalLine: (double v) => FlLine(color: g, strokeWidth: 0.8));
  }

  String _ml(String jm) => toFaDigits(jm.length >= 7 ? jm.substring(2) : jm); // ۰۵/۰۱

  /// نمودار خطی چند سری روی ماه‌ها.
  Widget _lines(List<String> labels, List<(String, Color, List<int>)> series, {double height = 230}) {
    if (labels.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('داده‌ای نیست'));
    final List<double> all = <double>[for (final (_, _, List<int> v) in series) ...v.map((int x) => x.toDouble())];
    double lo = all.fold<double>(0, math.min), hi = all.fold<double>(0, math.max);
    if (hi == lo) hi = lo + 1;
    final double pad = (hi - lo) * 0.12;
    final Color tip = Theme.of(context).colorScheme.inverseSurface, tipText = Theme.of(context).colorScheme.onInverseSurface;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      SizedBox(
        height: height,
        child: Directionality(
          textDirection: TextDirection.ltr, // محور زمان چپ‌به‌راست (ماه قدیمی سمت چپ) مثل سایر نمودارهای برنامه
          child: LineChart(LineChartData(
            minY: lo - (lo < 0 ? pad : 0),
            maxY: hi + pad,
            gridData: _grid(),
            borderData: FlBorderData(show: false),
            titlesData: _titles(labels),
            extraLinesData: ExtraLinesData(horizontalLines: <HorizontalLine>[HorizontalLine(y: 0, color: Theme.of(context).colorScheme.outline, strokeWidth: 1)]),
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => tip,
                getTooltipItems: (List<LineBarSpot> s) => <LineTooltipItem>[
                  for (final LineBarSpot x in s) LineTooltipItem('${series[x.barIndex].$1}: ${pnlMoney(x.y)}', TextStyle(color: tipText, fontSize: 11)),
                ],
              ),
            ),
            lineBarsData: <LineChartBarData>[
              for (final (_, Color c, List<int> v) in series)
                LineChartBarData(
                  spots: <FlSpot>[for (int i = 0; i < v.length; i++) FlSpot(i.toDouble(), v[i].toDouble())],
                  isCurved: true,
                  preventCurveOverShooting: true,
                  color: c,
                  barWidth: 2.6,
                  dotData: FlDotData(show: v.length <= 12),
                ),
            ],
          )),
        ),
      ),
      const SizedBox(height: 6),
      _legend(<(String, Color)>[for (final (String t, Color c, _) in series) (t, c)]),
    ]);
  }

  /// ستون‌های گروهی (مثبت/منفی) روی ماه‌ها.
  Widget _bars(List<String> labels, List<(String, Color, List<int>)> series, {double height = 210}) {
    if (labels.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('داده‌ای نیست'));
    final List<double> all = <double>[for (final (_, _, List<int> v) in series) ...v.map((int x) => x.toDouble())];
    double lo = all.fold<double>(0, math.min), hi = all.fold<double>(0, math.max);
    if (hi == lo) hi = lo + 1;
    final double pad = (hi - lo) * 0.12;
    final Color tip = Theme.of(context).colorScheme.inverseSurface, tipText = Theme.of(context).colorScheme.onInverseSurface;
    final double w = math.max(4, math.min(16, 220 / (labels.length * series.length)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      SizedBox(
        height: height,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: BarChart(BarChartData(
            minY: lo < 0 ? lo - pad : 0,
            maxY: hi + pad,
            gridData: _grid(),
            borderData: FlBorderData(show: false),
            titlesData: _titles(labels),
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => tip,
                getTooltipItem: (BarChartGroupData g, int gi, BarChartRodData r, int ri) =>
                    BarTooltipItem('${labels[g.x]}\n${series[ri].$1}: ${pnlMoney(r.toY)}', TextStyle(color: tipText, fontSize: 11)),
              ),
            ),
            barGroups: <BarChartGroupData>[
              for (int i = 0; i < labels.length; i++)
                BarChartGroupData(x: i, barsSpace: 2, barRods: <BarChartRodData>[
                  for (final (_, Color c, List<int> v) in series) BarChartRodData(toY: v[i].toDouble(), color: c, width: w, borderRadius: BorderRadius.circular(2)),
                ]),
            ],
          )),
        ),
      ),
      const SizedBox(height: 6),
      _legend(<(String, Color)>[for (final (String t, Color c, _) in series) (t, c)]),
    ]);
  }

  /// میله‌های افقی ساده (برچسب بلند فارسی) — بدون نمودار تا روی گوشی خوانا باشد.
  Widget _hbars(List<(String, int, String)> items, Color pos, Color neg) {
    if (items.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('داده‌ای نیست'));
    final int mx = items.map(((String, int, String) e) => e.$2.abs()).fold<int>(1, math.max);
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Column(children: <Widget>[
      for (final (String label, int v, String text) in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: <Widget>[
            SizedBox(width: 120, child: Text(label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
            Expanded(
              child: LayoutBuilder(
                builder: (BuildContext c, BoxConstraints bc) => Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(height: 14, width: math.max(2, bc.maxWidth * v.abs() / mx), decoration: BoxDecoration(color: v < 0 ? neg : pos, borderRadius: BorderRadius.circular(3))),
                ),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(width: 110, child: Text(text, textAlign: TextAlign.left, style: TextStyle(fontSize: 11.5, color: v < 0 ? cs.error : cs.onSurface))),
          ]),
        ),
    ]);
  }

  Widget _kpi(String title, int v, PnlSuite s, int Function(PnlSummary p) pick) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    Widget chg(String t, PnlSummary? p) {
      if (p == null) return const SizedBox.shrink();
      final double? c = pctChange(v, pick(p));
      final bool up = (c ?? 0) >= 0;
      return Text('$t: ${c == null ? pnlMoney(pick(p)) : '${up ? '▲' : '▼'} ${pnlPct(c.abs())}'}', style: TextStyle(fontSize: 11, color: c == null ? cs.onSurfaceVariant : (up ? _netC(context) : cs.error)));
    }

    return Container(
      width: 165,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(title, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
        const SizedBox(height: 2),
        Text(_cm(v), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: v < 0 ? cs.error : cs.onSurface)),
        chg('دورهٔ قبل', s.compare['prev']),
        chg('سال قبل', s.compare['yoy']),
      ]),
    );
  }

  Widget _ind(String t, String v, String hint) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: hint,
      child: Container(
        width: 150,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(t, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
          Text(v, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: cs.onSurface)),
        ]),
      ),
    );
  }

  Widget _content(PnlSuite s) {
    final List<String> ml = <String>[for (final PnlMonth m in s.monthly) _ml(m.jmonth)];
    final Map<String, dynamic> i = s.indicators;
    String days(String k) => i[k] == null ? '—' : '${faNum(pDbl(i[k])!, dec: 0)} روز';
    String ratio(String k) => i[k] == null ? '—' : faNum(pDbl(i[k])!, dec: 2);
    final List<Map<String, dynamic>> kg = pList(s.kg?['rows']);
    final List<Map<String, dynamic>> cc = s.ccRows.where((Map<String, dynamic> r) => pInt(r['expense']) != 0).toList();
    final List<Color> pal = _pal(context);
    final ColorScheme cs = Theme.of(context).colorScheme;

    return ListView(padding: const EdgeInsets.only(bottom: 32), children: <Widget>[
      PnlCheckBanner(s: s),
      // ۱) شاخص‌های اصلی و مقایسه
      _card(
        'نتیجهٔ دوره و مقایسه',
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          _kpi('فروش خالص', s.pnl.sales, s, (PnlSummary p) => p.sales),
          _kpi('سود ناخالص', s.pnl.grossProfit, s, (PnlSummary p) => p.grossProfit),
          _kpi('سود عملیاتی (واقعی)', s.pnl.operatingProfit, s, (PnlSummary p) => p.operatingProfit),
          _kpi('سود و زیان ارز', s.pnl.fxTotal, s, (PnlSummary p) => p.fxTotal),
          _kpi('سود خالص', s.pnl.netProfit, s, (PnlSummary p) => p.netProfit),
        ]),
        sub: s.compare.isEmpty ? null : 'دورهٔ قبل = همین تعداد روز درست پیش از بازه؛ سال قبل = همین تاریخ‌ها در سال گذشته',
      ),
      // ۲) نکته‌ها
      _card('نکته‌های تصمیم‌گیری', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        for (final String t in _insights(s)) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('• $t', style: const TextStyle(fontSize: 12.5, height: 1.5))),
      ])),
      // ۳) روند ماهانه
      if (s.monthly.isNotEmpty)
        _card(
          'روند ماهانهٔ درآمد، هزینه و سود خالص',
          _lines(ml, <(String, Color, List<int>)>[
            ('فروش خالص', _sales(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.sales]),
            ('بهای تمام‌شده + هزینه‌ها', _costC(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.cogs + m.pnl.opex + m.pnl.otherExpense]),
            ('سود خالص', _netC(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.netProfit]),
          ]),
          sub: 'ماه‌های شمسی؛ هر نقطه جمع اسناد ثبت‌شدهٔ همان ماه',
        ),
      if (s.monthly.isNotEmpty)
        _card(
          'سود ناخالص و عملیاتی ماه‌به‌ماه',
          _bars(ml, <(String, Color, List<int>)>[
            ('سود ناخالص', _goldC(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.grossProfit]),
            ('سود عملیاتی', _netC(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.operatingProfit]),
          ]),
        ),
      // ۴) حاشیه هر کیلو
      if (kg.isNotEmpty)
        _card(
          'سود ناخالص هر کیلو به تفکیک نوع',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            _hbars(<(String, int, String)>[for (final Map<String, dynamic> r in kg) ('${r['label']}', pInt(r['gm_kg']), r['gm_kg'] == null ? '—' : pnlMoney(pInt(r['gm_kg'])))], _netC(context), cs.error),
            const SizedBox(height: 8),
            PnlTable(headers: _kgH, rows: _kgRows(s), bold: (List<String> r) => r.first == 'جمع'),
          ]),
          sub: 'از اسناد خرید و فروش (بهای اصلی لات)؛ جمع آن با دفتر در «کنترل‌ها» مقایسه می‌شود',
        ),
      // ۵) ارز
      if (s.monthly.isNotEmpty && s.monthly.any((PnlMonth m) => m.pnl.fxTotal != 0))
        _card(
          'روند سود و زیان ارز: تحقق‌یافته در برابر تسعیر',
          _bars(ml, <(String, Color, List<int>)>[
            ('تحقق‌یافته (نقد شده)', _sales(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.fxRealized]),
            ('تسعیر (تحقق‌نیافته)', _purpleC(context), <int>[for (final PnlMonth m in s.monthly) m.pnl.fxUnrealized]),
          ]),
          sub: 'مثبت = سود، منفی = زیان (ریالی)',
        ),
      if (s.exposure.isNotEmpty || s.fxByCcy.isNotEmpty)
        _card(
          'ارز به تفکیک: سود و زیان و موقعیت باز',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            if (s.fxByCcy.isNotEmpty) PnlTable(headers: PnlTables.fxSummaryHeaders, rows: pnlTables(s).fxSummary()),
            if (s.exposure.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              PnlTable(headers: PnlTables.exposureHeaders, rows: pnlTables(s).exposureRows((num v) => faNum(v, dec: 2)), bold: (_) => false),
            ],
          ]),
          sub: 'هر ارز جدا؛ فقط مبالغ ریالی جمع می‌شوند. موقعیت مثبت = طلب ارزی (با بالا رفتن نرخ سود می‌کنید)، منفی = بدهی ارزی',
        ),
      // ۶) مراکز هزینه
      if (cc.isNotEmpty)
        _card(
          'سهم مراکز هزینه از هزینه‌ها',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            SizedBox(
              height: 190,
              child: Row(children: <Widget>[
                Expanded(
                  child: PieChart(PieChartData(sectionsSpace: 2, centerSpaceRadius: 36, sections: <PieChartSectionData>[
                    for (int k = 0; k < math.min(cc.length, 6); k++)
                      PieChartSectionData(
                        value: pInt(cc[k]['expense']).abs().toDouble(),
                        color: k < 5 ? pal[k % pal.length] : cs.outline,
                        radius: 52,
                        title: pDbl(cc[k]['expense_share']) == null || pDbl(cc[k]['expense_share'])!.abs() < 6 ? '' : pnlPct(pDbl(cc[k]['expense_share'])),
                        titleStyle: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                  ])),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _legend(<(String, Color)>[for (int k = 0; k < math.min(cc.length, 6); k++) ('${cc[k]['name']}', k < 5 ? pal[k % pal.length] : cs.outline)]),
                ),
              ]),
            ),
            PnlTable(headers: PnlTables.ccSummaryHeaders, rows: pnlTables(s).ccSummary()),
          ]),
        ),
      // ۷) سرمایهٔ در گردش
      if (s.monthly.isNotEmpty)
        _card(
          'سرمایهٔ در گردش: مطالبات، بدهی‌ها، موجودی و نقد (پایان هر ماه)',
          _lines(ml, <(String, Color, List<int>)>[
            ('مطالبات', _sales(context), <int>[for (final PnlMonth m in s.monthly) m.receivables]),
            ('بدهی‌های تجاری', _costC(context), <int>[for (final PnlMonth m in s.monthly) m.payables]),
            ('موجودی کالا', _goldC(context), <int>[for (final PnlMonth m in s.monthly) m.inventory]),
            ('نقد، بانک و صراف', _netC(context), <int>[for (final PnlMonth m in s.monthly) m.cash]),
          ]),
        ),
      if (i.isNotEmpty)
        _card(
          'شاخص‌های سرمایهٔ در گردش و سودآوری',
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            _ind('دورهٔ وصول مطالبات', days('dso'), 'مطالبات پایان دوره ÷ فروش × روزهای دوره: پول فروش به‌طور میانگین چند روز بعد وصول می‌شود'),
            _ind('دورهٔ نگهداری موجودی', days('dio'), 'موجودی ÷ بهای تمام‌شده × روزها: کالا به‌طور میانگین چند روز در انبار می‌ماند'),
            _ind('دورهٔ پرداخت بدهی', days('dpo'), 'بدهی تجاری ÷ بهای تمام‌شده × روزها: به فروشنده چند روز بعد پرداخت می‌شود'),
            _ind('چرخهٔ تبدیل نقد', days('ccc'), 'وصول + نگهداری − پرداخت: چند روز پول شما در کار قفل است (کمتر بهتر)'),
            _ind('نسبت جاری', ratio('current_ratio'), 'دارایی‌های جاری ÷ بدهی‌های جاری (بالای ۱ یعنی توان پرداخت کوتاه‌مدت)'),
            _ind('نسبت آنی', ratio('quick_ratio'), '(دارایی جاری − موجودی) ÷ بدهی جاری'),
            _ind('سرمایهٔ در گردش', _cm(pInt(i['working_capital'])), 'دارایی‌های جاری − بدهی‌های جاری'),
            _ind('سهم ارز از سود', pnlPct(pDbl(i['fx_share_pct'])), 'سود و زیان ارز ÷ سود خالص'),
          ]),
        ),
      if (s.legacy)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text('برای روند ماهانه، سرمایهٔ در گردش، حاشیهٔ هر کیلو و موقعیت ارزی، فایل‌های سرور نسخهٔ ۱۰۴ باید بارگذاری شوند.'),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final PnlSuite? s = _s;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تحلیل سود و زیان', style: TextStyle(fontSize: 16)),
          actions: <Widget>[
            IconButton(tooltip: 'چاپ PDF شاخص‌ها', onPressed: s == null || _loading ? null : _pdf, icon: const Icon(Icons.picture_as_pdf_outlined)),
            IconButton(tooltip: 'اکسل', onPressed: s == null || _loading ? null : _excel, icon: const Icon(Icons.table_chart_outlined)),
            IconButton(tooltip: 'تازه‌سازی', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
            const GuideButton('pnl_analysis'),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(children: <Widget>[
              PnlFilterBar(f: _f, onChanged: _load),
              if (_loading) const LinearProgressIndicator(),
              if (s != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(pnlSubtitle(s), style: const TextStyle(fontSize: 12))),
              Expanded(
                child: s == null
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_loading ? '' : (_error ?? 'داده‌ای نیست'))))
                    : _content(s),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
