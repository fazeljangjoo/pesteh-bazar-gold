import 'dart:io';

import 'package:flutter/material.dart';
import 'guide.dart';

import 'crack_profit_ui.dart' show CrackProfitScreen, cpCanProfit;
import 'excel_io.dart';
import 'fmt.dart' show Fmt;
import 'margin_ui.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'perms.dart';
import 'pnl_analysis_ui.dart';
import 'pnl_model.dart';
import 'statements_ui.dart' show StatementsScreen;
import 'utils.dart' show faNum, jalaliDate, jalaliDateFromDt;
import 'warehouse_ui.dart' show StockApi, StockApiException;
import 'widgets.dart' show pickDate, snack;

// v104 — «مرکز سود و زیان»: یک‌جا سود و زیان عملیاتی، سود و زیان ارز (تحقق‌یافته و تسعیر)، ترازنامه، مراکز هزینه و کنترل‌های تطبیق.
// همه از اسناد حسابداری ثبت‌شده (سرور reports.pnl_suite). سرور قدیمی ⇒ همان گزارش از reports.income/balance/cc_pnl/fx (PnlSuite.fromLegacy).
// هر بخش: خلاصه و تفصیلی، چاپ PDF راست‌به‌چپ و خروجی اکسل. صفحهٔ تحلیل جدا: pnl_analysis_ui.dart

/// دسترسی: مالک، یا کارکنِ دارای «مشاهدهٔ حسابداری» و نمایش مبالغ بخش مالی.
bool pnlCanView() => StaffPerms.I.can('accounting.view') && StaffPerms.I.canPriceIn('finance');

String pnlMoney(num rial) => Fmt.money(rial, label: false, from: 'rial');
String pnlPct(num? v) => v == null ? '—' : '${faNum(v, dec: 1)}٪';
String pnlCount(num v) => faNum(v, dec: 0);
PnlTables pnlTables(PnlSuite s) => PnlTables(s, money: pnlMoney, pct: pnlPct, count: pnlCount);

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// فیلتر مشترک دو صفحه (سال مالی، بازه، وضعیت اسناد).
class PnlFilter {
  int? fy;
  DateTime? from, to;
  String status = 'posted';
  List<Map<String, dynamic>> years = <Map<String, dynamic>>[];

  Map<String, dynamic> params({bool compare = false, bool kg = false}) => <String, dynamic>{
        'status': status,
        if (fy != null) 'fiscal_year_id': fy,
        if (from != null) 'from': _iso(from!),
        if (to != null) 'to': _iso(to!),
        if (compare) 'compare': 1,
        if (kg) 'kg': 1,
      };

  Future<void> loadYears() async {
    final Map<String, dynamic> y = await StockApi.call('fiscal_years.list');
    years = pList(y['items']);
    for (final Map<String, dynamic> f in years) {
      if (f['is_current'] == true || f['is_current'] == 1) fy = pInt(f['id']);
    }
  }
}

/// بارگذاری: اکشن تازهٔ سرور؛ اگر سرور هنوز v104 نیست (اکشن ناشناخته) از اکشن‌های قدیمی ساخته می‌شود.
class PnlLoader {
  static bool _oldServer(StockApiException e) => e.code == 404 || (e.code == 403 && '${e.data?['need'] ?? ''}' == 'reports.pnl_suite');

  static Future<PnlSuite> load(PnlFilter f, {bool compare = false, bool kg = false}) async {
    try {
      return PnlSuite.fromJson(await StockApi.call('reports.pnl_suite', f.params(compare: compare, kg: kg)));
    } on StockApiException catch (e) {
      if (!_oldServer(e)) rethrow;
    }
    final Map<String, dynamic> p = f.params();
    final Map<String, dynamic> income = await StockApi.call('reports.income', p);
    final Map<String, dynamic> balance = await StockApi.call('reports.balance', <String, dynamic>{...p}..remove('from'));
    final Map<String, dynamic> cc = await StockApi.call('reports.cc_pnl', p);
    Map<String, dynamic>? fx;
    try {
      fx = await StockApi.call('reports.fx', <String, dynamic>{'kind': 'diff', 'status': f.status, 'from': income['from'], 'to': income['to']});
    } on StockApiException {
      fx = null; // پلن ارزی ندارد
    }
    return PnlSuite.fromLegacy(income: income, balance: balance, cc: cc, fxDiff: fx);
  }
}

/// چاپ جدول. v116: ستون‌ها را دیگر برعکس نمی‌کنیم؛ PdfService.rtlTable (v101) خودش ستون اول را سمت راست می‌گذارد
/// (برعکس کردن دوباره، PDF و اکسل سود و زیان را چپ‌به‌راست می‌کرد).
Future<void> pnlPrint(BuildContext context, {required String title, required String subtitle, required List<String> headers, required List<List<String>> rows, List<List<String>> kv = const <List<String>>[], String footnote = ''}) async {
  try {
    final File f = await PdfService.buildTableReport(
        title: title,
        subtitle: subtitle,
        kv: kv,
        headers: headers, // v116
        rows: rows, // v116
        filePrefix: 'profit_loss',
        pageNumbers: true,
        footnote: footnote);
    if (context.mounted) await PdfOutput.show(context, f);
  } catch (e) {
    if (context.mounted) snack(context, 'خطا در ساخت PDF: $e');
  }
}

String pnlSubtitle(PnlSuite s) => '${s.fyName.isEmpty ? '' : 'سال مالی ${s.fyName} · '}از ${jalaliDate(s.from)} تا ${jalaliDate(s.to)} · مبالغ به ${Fmt.unitLabel()}';

/// نوار فیلتر مشترک.
class PnlFilterBar extends StatelessWidget {
  const PnlFilterBar({super.key, required this.f, required this.onChanged, this.trailing = const <Widget>[]});
  final PnlFilter f;
  final VoidCallback onChanged;
  final List<Widget> trailing;

  Future<void> _pick(BuildContext context, bool from) async {
    final DateTime? d = await pickDate(context, initial: (from ? f.from : f.to) ?? DateTime.now());
    if (d == null) return;
    if (from) {
      f.from = d;
    } else {
      f.to = d;
    }
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
        DropdownButton<int?>(
          value: f.years.any((Map<String, dynamic> y) => pInt(y['id']) == f.fy) ? f.fy : null,
          hint: const Text('سال مالی'),
          items: <DropdownMenuItem<int?>>[for (final Map<String, dynamic> y in f.years) DropdownMenuItem<int?>(value: pInt(y['id']), child: Text('${y['name']}'))],
          onChanged: (int? v) {
            f.fy = v;
            f.from = null;
            f.to = null;
            onChanged();
          },
        ),
        DropdownButton<String>(
          value: f.status,
          items: const <DropdownMenuItem<String>>[
            DropdownMenuItem<String>(value: 'posted', child: Text('اسناد ثبت‌شده')),
            DropdownMenuItem<String>(value: 'final', child: Text('فقط قطعی')),
            DropdownMenuItem<String>(value: 'all', child: Text('همه (با پیش‌نویس)')),
          ],
          onChanged: (String? v) {
            if (v == null) return;
            f.status = v;
            onChanged();
          },
        ),
        OutlinedButton(onPressed: () => _pick(context, true), child: Text(f.from == null ? 'از ابتدای سال' : 'از ${jalaliDateFromDt(f.from!)}')),
        OutlinedButton(onPressed: () => _pick(context, false), child: Text(f.to == null ? 'تا امروز' : 'تا ${jalaliDateFromDt(f.to!)}')),
        if (f.from != null || f.to != null)
          IconButton(
              tooltip: 'کل سال مالی',
              onPressed: () {
                f.from = null;
                f.to = null;
                onChanged();
              },
              icon: const Icon(Icons.clear)),
        ...trailing,
      ]),
    );
  }
}

/// نوار وضعیت کنترل‌ها (رنگ‌ها از تم ⇒ خوانا در روشن و تیره).
class PnlCheckBanner extends StatelessWidget {
  const PnlCheckBanner({super.key, required this.s, this.onTap});
  final PnlSuite s;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final int e = s.errorCount, w = s.warnCount;
    final (Color bg, Color fg, IconData ic, String t) = e > 0
        ? (cs.errorContainer, cs.onErrorContainer, Icons.error_outline, '${faNum(e, dec: 0)} کنترل تطبیق شکست خورد؛ اعداد این گزارش با هم یا با دفتر نمی‌خوانند. جزئیات: «کنترل‌ها»')
        : w > 0
            ? (cs.tertiaryContainer, cs.onTertiaryContainer, Icons.warning_amber_rounded, 'گزارش تطبیق دارد؛ ${faNum(w, dec: 0)} هشدار (مثلاً سند پیش‌نویس یا حساب نگاشت‌نشده)')
            : (cs.secondaryContainer, cs.onSecondaryContainer, Icons.verified_outlined, 'همهٔ کنترل‌ها درست: ترازنامه تراز، سود = تغییر حقوق صاحبان سرمایه، جمع مراکز = سود و زیان');
    return Column(children: <Widget>[
      if (s.legacy)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
          child: Text('سرور هنوز به نسخهٔ ۱۰۴ به‌روز نشده: گزارش از گزارش‌های قبلی ساخته شد؛ روند ماهانه، سرمایهٔ در گردش، موقعیت ارزی و بعضی کنترل‌ها در دسترس نیست.',
              style: TextStyle(fontSize: 12, color: cs.onSurface)),
        ),
      InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
          child: Row(children: <Widget>[Icon(ic, color: fg), const SizedBox(width: 8), Expanded(child: Text(t, style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 12.5)))]),
        ),
      ),
    ]);
  }
}

/// جدول ساده (ردیف‌هایی که با «جمع»/«سود» شروع می‌شوند یا تورفتگی ندارند پررنگ‌اند).
class PnlTable extends StatelessWidget {
  const PnlTable({super.key, required this.headers, required this.rows, this.bold});
  final List<String> headers;
  final List<List<String>> rows;
  final bool Function(List<String> r)? bold;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('موردی یافت نشد')));
    final TextStyle neg = TextStyle(color: Theme.of(context).colorScheme.error);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columnSpacing: 22,
        headingRowHeight: 40,
        dataRowMinHeight: 34,
        dataRowMaxHeight: 44,
        columns: <DataColumn>[for (final String h in headers) DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.bold)))],
        rows: <DataRow>[
          for (final List<String> r in rows)
            DataRow(cells: <DataCell>[
              for (final String c in r)
                DataCell(Text(c,
                    style: (c.startsWith('-') || c.startsWith('−') ? neg : const TextStyle())
                        .copyWith(fontWeight: (bold ?? _defaultBold)(r) ? FontWeight.bold : FontWeight.normal))),
            ]),
        ],
      ),
    );
  }

  static bool _defaultBold(List<String> r) => !r.first.startsWith(' ') && (r.first.startsWith('جمع') || r.first.startsWith('سود') || r.first.startsWith('خالص') || r.length > 1 && r[1].isEmpty);
}

class PnlCenterScreen extends StatefulWidget {
  const PnlCenterScreen({super.key, this.initialTab = 0, this.preset});
  final int initialTab;
  /// فقط برای آزمون: گزارش آماده (بدون تماس با سرور)
  final PnlSuite? preset;

  @override
  State<PnlCenterScreen> createState() => _PnlCenterScreenState();
}

class _PnlCenterScreenState extends State<PnlCenterScreen> with SingleTickerProviderStateMixin {
  static const List<String> _tabs = <String>['خلاصه', 'سود و زیان', 'سود و زیان ارز', 'ترازنامه', 'مراکز هزینه', 'کنترل‌ها'];
  late final TabController _tc = TabController(length: _tabs.length, vsync: this, initialIndex: widget.initialTab.clamp(0, _tabs.length - 1));
  final PnlFilter _f = PnlFilter();
  PnlSuite? _s;
  bool _loading = false;
  bool _detail = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tc.addListener(() => setState(() {}));
    if (widget.preset != null) {
      _s = widget.preset;
      return;
    }
    _boot();
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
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
      final PnlSuite s = await PnlLoader.load(_f, compare: true);
      if (!mounted) return;
      setState(() {
        _s = s;
        _loading = false;
      });
    } on StockApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.network ? 'اتصال به سرور برقرار نشد؛ این گزارش آنلاین است.' : e.message;
        _loading = false;
      });
    }
  }

  // ---------------- جدول هر زبانه (همان برای صفحه، PDF و اکسل)
  (String, List<String>, List<List<String>>, List<List<String>>) _section(int tab, PnlSuite s, {bool? detail}) {
    final bool d = detail ?? _detail;
    final PnlTables t = pnlTables(s);
    switch (tab) {
      case 1:
        return d
            ? ('سود و زیان (تفصیلی به تفکیک حساب)', PnlTables.pnlDetailHeaders, t.pnlDetail(), _kvPnl(s))
            : ('صورت سود و زیان', t.pnlSummaryHeaders, t.pnlSummary(), _kvPnl(s));
      case 2:
        return d
            ? ('سود و زیان ارز (تفصیلی: ماه و ارز)', PnlTables.fxDetailHeaders, t.fxDetail(), _kvFx(s))
            : ('سود و زیان ارز (خلاصه به تفکیک ارز)', PnlTables.fxSummaryHeaders, t.fxSummary(), _kvFx(s));
      case 3:
        return (d ? 'ترازنامه (تفصیلی به تفکیک حساب)' : 'ترازنامه', PnlTables.bsHeaders, <List<String>>[...t.balance(detail: d), if (t.equityRoll().isNotEmpty) ...<List<String>>[<String>['گردش حقوق صاحبان سرمایه در دوره', ''], ...t.equityRoll()]], _kvBs(s));
      case 4:
        return d
            ? ('مراکز هزینه (تفصیلی به تفکیک حساب)', PnlTables.ccDetailHeaders, t.ccDetail(), _kvCc(s))
            : ('سود و زیان مراکز هزینه', PnlTables.ccSummaryHeaders, t.ccSummary(), _kvCc(s));
      case 5:
        return ('کنترل‌های تطبیق گزارش‌ها', PnlTables.checkHeaders, t.checkRows(), <List<String>>[]);
      default:
        return ('خلاصهٔ سود و زیان', t.pnlSummaryHeaders, t.pnlSummary(), <List<String>>[..._kvPnl(s), ..._kvBs(s)]);
    }
  }

  List<List<String>> _kvPnl(PnlSuite s) => <List<String>>[
        <String>['سود عملیاتی (واقعی، بدون ارز)', pnlMoney(s.pnl.operatingProfit)],
        <String>['سود و زیان ارز (تحقق‌یافته / تسعیر)', '${pnlMoney(s.pnl.fxRealized)} / ${pnlMoney(s.pnl.fxUnrealized)}'],
        <String>['سود خالص', pnlMoney(s.pnl.netProfit), 'b'],
      ];
  List<List<String>> _kvFx(PnlSuite s) => <List<String>>[
        <String>['تحقق‌یافته (تسویهٔ دریافت/پرداخت ارزی، حساب 5207)', pnlMoney(s.pnl.fxRealized)],
        <String>['تحقق‌نیافته (تسعیر پایان دوره، حساب 5209)', pnlMoney(s.pnl.fxUnrealized)],
        <String>['جمع سود و زیان ارز (ریالی)', pnlMoney(s.pnl.fxTotal), 'b'],
      ];
  List<List<String>> _kvBs(PnlSuite s) => <List<String>>[
        <String>['جمع دارایی‌ها', pnlMoney(pInt(s.balance['assets']))],
        <String>['جمع بدهی‌ها و حقوق صاحبان سرمایه', pnlMoney(pInt(s.balance['liab_equity_result']))],
        <String>['وضعیت', s.balance['balanced'] == true ? 'تراز است' : 'تراز نیست', 'b'],
      ];
  List<List<String>> _kvCc(PnlSuite s) => <List<String>>[
        <String>['جمع خالص مراکز', pnlMoney(pInt(s.ccTotals['net']))],
        <String>['سود خالص صورت سود و زیان', pnlMoney(s.pnl.netProfit)],
      ];

  Future<void> _pdf() async {
    final PnlSuite? s = _s;
    if (s == null) return;
    final (String title, List<String> h, List<List<String>> rows, List<List<String>> kv) = _section(_tc.index, s);
    final List<List<String>> extra = _tc.index == 2 && s.exposure.isNotEmpty ? pnlTables(s).exposureRows((num v) => faNum(v, dec: 2)) : <List<String>>[];
    await pnlPrint(context,
        title: title,
        subtitle: pnlSubtitle(s),
        headers: h,
        rows: rows,
        kv: kv,
        footnote: <String>[
          'منبع همهٔ ارقام: اسناد حسابداری ثبت‌شده (${s.checks.any((PnlCheck c) => c.isError) ? 'هشدار: بعضی کنترل‌های تطبیق شکست خورده‌اند' : 'کنترل‌های تطبیق درست'}).',
          if (extra.isNotEmpty) 'موقعیت باز ارزی: ${extra.map((List<String> r) => '${r[0]} ${r[1]} (ارزش روز ${r[3]})').join('، ')}',
        ].join('\n'));
  }

  Future<void> _excel() async {
    final PnlSuite? s = _s;
    if (s == null) return;
    try {
      final PnlTables t = pnlTables(s);
      List<List<String>> withH(List<String> h, List<List<String>> r) => <List<String>>[h, ...r];
      final File f = await ExcelIo.exportSheets(<({String name, List<List<String>> rows})>[
        (name: 'سود و زیان', rows: withH(t.pnlSummaryHeaders, t.pnlSummary())),
        (name: 'سود و زیان تفصیلی', rows: withH(PnlTables.pnlDetailHeaders, t.pnlDetail())),
        (name: 'ارز خلاصه', rows: withH(PnlTables.fxSummaryHeaders, t.fxSummary())),
        (name: 'ارز ماه به ماه', rows: withH(PnlTables.fxDetailHeaders, t.fxDetail())),
        if (s.exposure.isNotEmpty) (name: 'موقعیت ارزی', rows: withH(PnlTables.exposureHeaders, t.exposureRows((num v) => faNum(v, dec: 4)))),
        (name: 'ترازنامه', rows: withH(PnlTables.bsHeaders, t.balance(detail: true))),
        if (t.equityRoll().isNotEmpty) (name: 'حقوق صاحبان سرمایه', rows: withH(PnlTables.bsHeaders, t.equityRoll())),
        (name: 'مراکز هزینه', rows: withH(PnlTables.ccSummaryHeaders, t.ccSummary())),
        (name: 'مراکز هزینه تفصیلی', rows: withH(PnlTables.ccDetailHeaders, t.ccDetail())),
        (name: 'کنترل‌ها', rows: withH(PnlTables.checkHeaders, t.checkRows())),
      ], filePrefix: 'profit_loss');
      if (mounted) await ExcelIo.saveOrShare(context, f);
    } catch (e) {
      if (mounted) snack(context, 'خطا در ساخت اکسل: $e');
    }
  }

  Widget _tile(String t, int v, {String? sub}) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      width: 170,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(t, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Text(pnlMoney(v), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: v < 0 ? cs.error : cs.onSurface)),
        if (sub != null) Text(sub, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _summary(PnlSuite s) {
    final PnlSummary? prev = s.compare['prev'];
    String? chg(int cur, int Function(PnlSummary p) pick) {
      if (prev == null) return null;
      final double? c = pctChange(cur, pick(prev));
      return c == null ? 'دورهٔ قبل: ${pnlMoney(pick(prev))}' : 'نسبت به دورهٔ قبل: ${c >= 0 ? '+' : ''}${pnlPct(c)}';
    }

    final (_, List<String> h, List<List<String>> rows, _) = _section(0, s);
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: <Widget>[
      Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          _tile('فروش خالص', s.pnl.sales, sub: chg(s.pnl.sales, (PnlSummary p) => p.sales)),
          _tile('سود ناخالص', s.pnl.grossProfit, sub: 'حاشیه ${pnlPct(s.pnl.pctOfSales(s.pnl.grossProfit))}'),
          _tile('سود عملیاتی (واقعی)', s.pnl.operatingProfit, sub: chg(s.pnl.operatingProfit, (PnlSummary p) => p.operatingProfit)),
          _tile('سود و زیان ارز تحقق‌یافته', s.pnl.fxRealized),
          _tile('سود و زیان تسعیر (تحقق‌نیافته)', s.pnl.fxUnrealized),
          _tile('سود خالص', s.pnl.netProfit, sub: chg(s.pnl.netProfit, (PnlSummary p) => p.netProfit)),
          _tile('جمع دارایی‌ها', pInt(s.balance['assets'])),
          _tile('حقوق صاحبان سرمایه (با نتیجه)', pInt(s.balance['equity']) + pInt(s.balance['prior_years_result']) + pInt(s.balance['current_year_result'])),
        ]),
      ),
      PnlTable(headers: h, rows: rows),
      Padding(
        padding: const EdgeInsets.all(12),
        child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PnlAnalysisScreen())),
          icon: const Icon(Icons.insights_outlined),
          label: const Text('صفحهٔ تحلیل: روندها، حاشیه هر کیلو، ارز، سرمایهٔ در گردش'),
        ),
      ),
    ]);
  }

  Widget _body() {
    final PnlSuite? s = _s;
    if (s == null) {
      return _loading ? const SizedBox.shrink() : Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error ?? 'داده‌ای نیست')));
    }
    return TabBarView(controller: _tc, children: <Widget>[
      _summary(s),
      for (int i = 1; i < _tabs.length; i++) _tabView(i, s),
    ]);
  }

  Widget _tabView(int i, PnlSuite s) {
    final (_, List<String> h, List<List<String>> rows, List<List<String>> kv) = _section(i, s);
    final ColorScheme cs = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: <Widget>[
      if (kv.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 16, runSpacing: 4, children: <Widget>[
            for (final List<String> e in kv) Text('${e[0]}: ${e[1]}', style: TextStyle(fontWeight: e.length > 2 ? FontWeight.bold : FontWeight.normal, color: cs.onSurface)),
          ]),
        ),
      if (i == 2 && s.fx == null && !s.legacy)
        const Padding(padding: EdgeInsets.all(8), child: Text('تفکیک ارزی در دسترس نیست؛ مبالغ ریالی سود و زیان ارز بالا آمده است.')),
      PnlTable(
        headers: h,
        rows: rows,
        bold: i == 5 ? (List<String> r) => r[1] != 'درست' : null,
      ),
      if (i == 2 && s.exposure.isNotEmpty) ...<Widget>[
        const Padding(padding: EdgeInsets.fromLTRB(12, 16, 12, 4), child: Text('موقعیت باز ارزی (حساب‌های پولی) در تاریخ پایان گزارش', style: TextStyle(fontWeight: FontWeight.bold))),
        PnlTable(headers: PnlTables.exposureHeaders, rows: pnlTables(s).exposureRows((num v) => faNum(v, dec: 2)), bold: (_) => false),
        const Padding(
            padding: EdgeInsets.all(12),
            child: Text('ارز هر ردیف جدا نمایش داده می‌شود؛ فقط مبالغ ریالی با هم جمع می‌شوند. «اثر ۱٪» = اگر نرخ آن ارز ۱٪ بالا برود، ارزش ریالی موقعیت چقدر تغییر می‌کند (مثبت = سود برای موقعیت طلب‌کار).',
                style: TextStyle(fontSize: 12))),
      ],
      if (i == 5)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
              'خطا = اعداد بخش‌ها با هم یا با دفتر نمی‌خوانند (سند ناتراز، داده ناقص). هشدار = گزارش درست است ولی چیزی بیرون مانده (پیش‌نویس، حساب نگاشت‌نشده). اطلاع = برای تصمیم‌گیری بدانید (هزینهٔ بدون مرکز، اختلاف تحلیل کیلویی با دفتر).',
              style: TextStyle(fontSize: 12)),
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
          title: const Text('مرکز سود و زیان', style: TextStyle(fontSize: 16)),
          actions: <Widget>[
            IconButton(tooltip: 'تحلیل', onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PnlAnalysisScreen())), icon: const Icon(Icons.insights_outlined)),
            IconButton(tooltip: 'چاپ PDF همین بخش', onPressed: s == null || _loading ? null : _pdf, icon: const Icon(Icons.picture_as_pdf_outlined)),
            IconButton(tooltip: 'اکسل همهٔ بخش‌ها', onPressed: s == null || _loading ? null : _excel, icon: const Icon(Icons.table_chart_outlined)),
            IconButton(tooltip: 'تازه‌سازی', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
            PopupMenuButton<String>(
              tooltip: 'گزارش‌های مرتبط',
              onSelected: (String v) {
                final Widget w = switch (v) {
                  'margin' => const MarginScreen(),
                  'crack' => const CrackProfitScreen(),
                  'map' => const StatementMapScreen(),
                  _ => const StatementsScreen(),
                };
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => w));
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                const PopupMenuItem<String>(value: 'margin', child: Text('حاشیه سود (لات / نوع / اونس)')),
                if (cpCanProfit()) const PopupMenuItem<String>(value: 'crack', child: Text('سود خط شکست')),
                if (StaffPerms.I.can('settings.manage')) const PopupMenuItem<String>(value: 'map', child: Text('نگاشت حساب‌ها به سطرهای صورت مالی')),
                const PopupMenuItem<String>(value: 'old', child: Text('نمای سادهٔ قبلی صورت‌ها')),
              ],
            ),
            const GuideButton('pnl_center'),
          ],
          bottom: TabBar(controller: _tc, isScrollable: true, tabAlignment: TabAlignment.start, tabs: <Widget>[
            for (int i = 0; i < _tabs.length; i++)
              Tab(
                  child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Text(_tabs[i]),
                if (i == 5 && s != null && s.errorCount > 0) ...<Widget>[const SizedBox(width: 4), Icon(Icons.error, size: 16, color: Theme.of(context).colorScheme.error)],
              ])),
          ]),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280), // ویندوز: صفحهٔ پهن ⇒ ستون وسط
            child: Column(children: <Widget>[
              PnlFilterBar(f: _f, onChanged: _load, trailing: <Widget>[
                if (_tc.index >= 1 && _tc.index <= 4)
                  SegmentedButton<bool>(
                    segments: const <ButtonSegment<bool>>[ButtonSegment<bool>(value: false, label: Text('خلاصه')), ButtonSegment<bool>(value: true, label: Text('تفصیلی'))],
                    selected: <bool>{_detail},
                    showSelectedIcon: false,
                    onSelectionChanged: (Set<bool> v) => setState(() => _detail = v.first),
                  ),
              ]),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null && s != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              if (s != null) ...<Widget>[
                Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(pnlSubtitle(s), style: const TextStyle(fontSize: 12))),
                PnlCheckBanner(s: s, onTap: () => _tc.animateTo(5)),
              ],
              Expanded(child: _body()),
            ]),
          ),
        ),
      ),
    );
  }
}
