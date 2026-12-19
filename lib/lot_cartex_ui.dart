// مرحلهٔ ۱۱ — «کارتکس لات» (زیرتب «کارتکس» در تب انبار و تنها صفحهٔ نقش «کارتکس»). غیر از «کارتکس مالک» (reports_ui.dart).
// v109: فقط دو تب:
//   • «دید کلی»: همهٔ پسته‌های بازه (حتی فروش‌رفته‌ها). لات کوت زیر نوع خودش با لات‌های ورودی (بسته، با لمس باز می‌شود)؛
//     لات ساخته‌شده از فراوری با برچسب منبع («شکسته شده از پستهٔ …»)؛ خریداران لات فروش‌رفته.
//   • «موجود در انبار»: همهٔ موجودی فعلی (فارغ از سال) با انبار و وضعیت (در انبار / در فراوری / برون‌سپاری‌شده)؛ وزن هیچ ردیفی صفر نیست.
// بهای تمام‌شدهٔ هر کیلو فقط با «نمایش بها» و فقط وقتی سرور unit_costs می‌دهد (مجوز price.view)؛ لات در فراوری ⇒ آخرین بها + «نهایی نشده».
// داده: StockApi 'stock.lot_cartex'؛ سرور در دسترس نبود ⇒ محاسبهٔ محلی (lotCartexBuild) از SQLite، بدون فراوری.
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'guide.dart'; // v127: راهنما

import 'db.dart';
import 'pdf_output.dart'; // v122
import 'pdf_service.dart'; // v122
import 'fmt.dart' show Fmt; // v82
import 'form_layout.dart' show FormGrid;
import 'lot_cartex_calc.dart';
import 'perms.dart' show StaffPerms;
import 'returns_ui.dart' show ReturnsHelp;
import 'utils.dart';
import 'warehouse_ui.dart' show StockApi, StockApiException, StockLookup, WhOption;

const List<String> _kJMonths = [
  'فروردین', 'اردیبهشت', 'خرداد', 'تیر', 'مرداد', 'شهریور', 'مهر', 'آبان', 'آذر', 'دی', 'بهمن', 'اسفند',
];

String _jd(String? iso) {
  if (iso == null || iso.length < 10) return '—';
  try {
    return jalaliDate(iso.substring(0, 10));
  } catch (_) {
    return '—';
  }
}

String _kgTxt(double v) => '${faNum(v, dec: 3)} کیلو';

/// انس/گرم اختیاری‌اند؛ ندارد ⇒ «—».
String _og(double? v) => v == null ? '—' : faNum(v, dec: 3);

/// نام نمایشی لات: نام طرف، یا «لات کد» برای لات کوت/ساخته‌شده بی‌نام.
String _who(String party, String code, int lotId) => party.isNotEmpty ? party : 'لات ${code.isNotEmpty ? code : '#$lotId'}';

class LotCartexView extends StatefulWidget {
  const LotCartexView({super.key, this.focusLotId, this.focusDate});

  /// v122: از «رهگیری بهای تمام‌شده» — «دید کلی» فقط روی همین کوت (باز) با دکمهٔ «نمایش همه»؛ سال پسته‌ایِ [focusDate] خودکار.
  final int? focusLotId;
  final String? focusDate;
  @override
  State<LotCartexView> createState() => _LotCartexViewState();
}

/// v122: کارتکس در یک صفحهٔ جدا، باز روی یک کوت (از رهگیری بهای تمام‌شده).
class LotCartexFocusScreen extends StatelessWidget {
  const LotCartexFocusScreen({super.key, required this.lotId, this.code = '', this.date});
  final int lotId;
  final String code;
  final String? date;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('کارتکس — کوت ${code.isNotEmpty ? code : '#$lotId'}'), actions: const <Widget>[GuideButton('cartex')]),
        body: LotCartexView(focusLotId: lotId, focusDate: date),
      );
}

class _LotCartexViewState extends State<LotCartexView> with SingleTickerProviderStateMixin {
  static int _lastMonth = 7, _lastDay = 1; // آخرین تنظیم دیده‌شده از سرور (برای حالت آفلاین)

  late final TabController _tc;
  LotCartexReport? _r;
  bool _loading = true;
  String? _err;
  int? _yearStart; // null = سال پسته‌ای جاری (پیش‌فرض سرور)
  String _q = '';
  // v82: بهای هر کیلو (فقط وقتی سرور unit_costs می‌دهد = مجوز price.view)
  static bool _showCost = false;
  Map<int, double> _costs = <int, double>{};
  List<WhOption> _localWhs = <WhOption>[]; // v109: نام انبارها وقتی سرور نمی‌فرستد
  int? _focus; // v122: فقط همین کوت در «دید کلی»
  bool _focusYearDone = false;

  @override
  void initState() {
    super.initState();
    _focus = widget.focusLotId;
    _tc = TabController(length: 2, vsync: this);
    StockLookup.warehouses(includeInactive: true).then((List<WhOption> w) {
      if (mounted) setState(() => _localWhs = w);
    }).catchError((Object _) {});
    _load();
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    LotCartexReport? r;
    String? err;
    try {
      final j = await StockApi.call('stock.lot_cartex', <String, dynamic>{if (_yearStart != null) 'year_start': _yearStart});
      r = LotCartexReport.fromJson(j);
      final Object? uc = j['unit_costs'];
      _costs = <int, double>{
        if (uc is Map)
          for (final MapEntry<dynamic, dynamic> e in uc.entries)
            if (int.tryParse('${e.key}') != null) int.parse('${e.key}'): double.tryParse('${e.value}') ?? 0,
      };
      _lastMonth = r.month;
      _lastDay = r.day;
    } on StockApiException catch (e) {
      if (e.network) {
        try {
          r = await _offline();
          _costs = <int, double>{};
        } catch (e2) {
          err = 'خواندن اطلاعات محلی ممکن نشد: $e2';
        }
      } else {
        err = e.message;
      }
    } catch (e) {
      err = '$e';
    }
    if (!mounted) return;
    setState(() {
      _r = r ?? _r;
      _err = err;
      _loading = false;
    });
    // v122: کوتِ سال دیگر ⇒ یک بار سال پسته‌ایِ همان تاریخ را بیاور
    final String fd = widget.focusDate ?? '';
    if (!_focusYearDone && r != null && fd.length >= 10 && (fd.substring(0, 10).compareTo(r.from) < 0 || fd.substring(0, 10).compareTo(r.to) > 0)) {
      _focusYearDone = true;
      _yearStart = lotCartexStartYearOf(fd.substring(0, 10), r.month, r.day);
      await _load();
    }
    _focusYearDone = true;
  }

  /// v122: چاپ «دید کلی» (همان ردیف‌های فیلترشده؛ جدول راست‌به‌چپ؛ ورودی‌های کوت زیر همان کوت).
  Future<void> _printOverview() async {
    final r = _r;
    if (r == null) return;
    final bool cost = _costOn;
    final List<String> headers = <String>['نوع', 'نام / کوت', 'کد', 'وزن (کیلو)', 'مانده (کیلو)', 'فروخته (کیلو)', 'انس', 'گرم', 'تاریخ', 'وضعیت / منبع', 'خریدار', if (cost) 'بهای هر کیلو'];
    final List<List<String>> rows = <List<String>>[];
    for (final t in r.types) {
      for (final x in t.tree.where(_hitTree)) {
        final bool blend = x.kind == 'blend';
        rows.add(<String>[
          t.typeName.isEmpty ? '(بدون نوع)' : t.typeName,
          blend ? 'کوت ${x.code.isNotEmpty ? x.code : '#${x.lotId}'}' : _who(x.party, x.code, x.lotId),
          x.code,
          faNum(x.weightKg, dec: 3),
          faNum(x.remainingKg, dec: 3),
          x.soldKg > 0 ? faNum(x.soldKg, dec: 3) : '',
          _og(x.ounce),
          _og(x.gram),
          _jd(x.entryDate),
          <String>[if (x.status.isNotEmpty) x.status, if (x.sourceLabel.isNotEmpty) x.sourceLabel].join(' — '),
          x.buyers.join('، '),
          if (cost) _costTxt(x.lotId, x.unfinished),
        ]);
        if (blend) {
          for (final b in x.blendItems) {
            rows.add(<String>[
              '',
              '   ↲ ورودی: ${_who(b.party, b.code, b.lotId)}',
              b.code,
              faNum(b.weightKg, dec: 3),
              '',
              '',
              _og(b.ounce),
              _og(b.gram),
              _jd(b.entryDate),
              b.typeName,
              '',
              if (cost) _costs[b.lotId] == null ? '' : Fmt.money(_costs[b.lotId]!),
            ]);
          }
        }
      }
    }
    try {
      final File f = await PdfService.buildTableReport(
        title: _focus != null ? 'کارتکس — کوت' : 'کارتکس — دید کلی',
        subtitle: '${r.label.isNotEmpty ? '${r.label}  ·  ' : ''}از ${_jd(r.from)} تا ${_jd(r.to)}${_q.isNotEmpty ? '  ·  جست‌وجو: $_q' : ''}',
        headers: headers,
        rows: rows,
        filePrefix: 'cartex',
        pageNumbers: true,
      );
      if (mounted) await PdfOutput.show(context, f);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ساخت PDF ناموفق بود: $e')));
    }
  }

  /// آفلاین: فقط خرید/فروش/کوت از آینهٔ SQLite؛ فراوری/شکست فقط روی سرور است.
  Future<LotCartexReport> _offline() async {
    final d = await AppDb.I.db;
    String day(Object? v) {
      final s = '${v ?? ''}';
      return s.length >= 10 ? s.substring(0, 10) : s;
    }

    final lots = <Map<String, dynamic>>[
      for (final x in await d.rawQuery(
          'SELECT id, code, type_name, seller, net_weight, remaining, date, is_mix, ounce, gram, warehouse_uid, mix_status FROM purchases WHERE is_mix IN (0,1,2)'))
        {...Map<String, dynamic>.from(x), 'date': day(x['date'])}
    ];
    final ms = <Map<String, dynamic>>[
      for (final x in await d.rawQuery('SELECT mix_purchase_id, source_purchase_id, weight FROM mix_sources')) Map<String, dynamic>.from(x)
    ];
    final si = <Map<String, dynamic>>[
      for (final x in await d.rawQuery(
          'SELECT si.purchase_id AS purchase_id, si.weight AS weight, s.date AS date, s.buyer AS buyer FROM sale_items si JOIN sales s ON s.id = si.sale_id'))
        {...Map<String, dynamic>.from(x), 'date': day(x['date'])}
    ];
    final today = ReturnsHelp.iso(DateTime.now());
    final years = lotCartexYears([for (final l in lots) '${l['date']}'], today, _lastMonth, _lastDay);
    final yr = _yearStart ?? lotCartexStartYearOf(today, _lastMonth, _lastDay);
    final rg = lotCartexRange(yr, _lastMonth, _lastDay);
    final base = lotCartexBuild(lots, ms, const <Map<String, dynamic>>[], si, from: rg.from, to: rg.to, label: rg.label, offline: true);
    return LotCartexReport(
        from: base.from, to: base.to, label: base.label, types: base.types, years: years, month: _lastMonth, day: _lastDay,
        offline: true, stock: base.stock);
  }

  // ---------------- بها (فقط با مجوز و «نمایش بها») ----------------
  bool get _canCost => _costs.isNotEmpty && StaffPerms.I.canPriceIn('stock');
  bool get _costOn => _showCost && _canCost;

  String _costTxt(int lotId, bool unfinished) {
    final c = _costs[lotId];
    if (c == null) return '—';
    return '${Fmt.money(c)}${unfinished ? ' (نهایی نشده)' : ''}';
  }

  // ---------------- انبار ----------------
  String _whName(LotCartexStockRow x) {
    if (x.outsourced) return 'انبار برون‌سپاری';
    final r = _r;
    final uid = x.warehouseUid ?? '';
    final fromServer = r?.warehouses ?? const <LotCartexWarehouse>[];
    for (final w in fromServer) {
      if (uid.isEmpty ? w.isDefault : w.uid == uid) return w.name;
    }
    for (final w in _localWhs) {
      if (uid.isEmpty ? w.isDefault : w.uid == uid) return w.name;
    }
    return uid.isEmpty ? 'انبار اصلی' : 'انبار نامشخص';
  }

  // ---------------- فیلتر جست‌وجو (نام طرف، کد، خریدار، لات‌های ورودی/منبع) ----------------
  bool _hitText(String s) => _q.isEmpty || persianSortKey(s).contains(persianSortKey(_q));
  bool _hitTree(LotCartexTreeRow x) => (_focus == null || x.lotId == _focus) && _hitTree0(x); // v122
  bool _hitTree0(LotCartexTreeRow x) =>
      _q.isEmpty ||
      _hitText(x.party) ||
      _hitText(x.code) ||
      x.buyers.any(_hitText) ||
      x.blendItems.any((b) => _hitText(b.party) || _hitText(b.code)) ||
      x.sources.any((s) => _hitText(s.party) || _hitText(s.code));
  bool _hitStock(LotCartexStockRow x) => _q.isEmpty || _hitText(x.party) || _hitText(x.code) || _hitText(x.status);

  // ---------------- ساخت ----------------
  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _topBar(context, r),
      if (r != null && r.offline)
        _banner('اتصال به سرور برقرار نیست؛ داده از اطلاعات محلی محاسبه شد (فراوری، شکست و برون‌سپاری نمایش داده نمی‌شود).'),
      if (_focus != null) // v122
        Container(
          color: Colors.indigo.withAlpha(25),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 2),
          child: Row(children: [
            const Icon(Icons.filter_alt_outlined, size: 18, color: Colors.indigo),
            const SizedBox(width: 6),
            const Expanded(child: Text('فقط همین کوت در «دید کلی» نمایش داده می‌شود', style: TextStyle(fontSize: 12))),
            TextButton(onPressed: () => setState(() => _focus = null), child: const Text('نمایش همه')),
          ]),
        ),
      if (r != null && r.legacy)
        _banner('سرور هنوز به‌روز نشده؛ انبار، خریدار و وضعیت فراوری نمایش داده نمی‌شود و «موجود در انبار» فقط لات‌های همین سال است.'),
      TabBar(controller: _tc, tabs: const [
        Tab(text: 'دید کلی'),
        Tab(text: 'موجود در انبار'),
      ]),
      Expanded(child: _body(context, r)),
    ]);
  }

  Widget _banner(String t) => Container(
        color: Colors.amber.withAlpha(40),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 6),
        child: Text(t, style: const TextStyle(fontSize: 12)),
      );

  Widget _topBar(BuildContext context, LotCartexReport? r) {
    int? cur;
    if (r != null && r.from.length >= 10) cur = lotCartexStartYearOf(r.from, r.month, r.day);
    final years = r?.years ?? const <LotCartexYear>[];
    final hasCur = cur != null && years.any((y) => y.yearStart == cur);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
      child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (years.isNotEmpty)
          DropdownButton<int>(
            value: hasCur ? cur : null,
            hint: Text(r?.label ?? 'سال پسته‌ای'),
            isDense: true,
            items: [for (final y in years) DropdownMenuItem<int>(value: y.yearStart, child: Text(y.label))],
            onChanged: (v) {
              if (v == null) return;
              _yearStart = v;
              _load();
            },
          ),
        OutlinedButton.icon(
          onPressed: _loading ? null : () => _settingsDialog(context),
          icon: const Icon(Icons.tune, size: 18),
          label: const Text('تنظیم بازه'),
        ),
        IconButton(tooltip: 'تازه‌سازی', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        IconButton(tooltip: 'چاپ دید کلی', onPressed: r == null ? null : _printOverview, icon: const Icon(Icons.print_outlined)), // v122
        if (_canCost)
          FilterChip(
            selected: _showCost,
            label: const Text('نمایش بها'),
            tooltip: 'بهای تمام‌شدهٔ هر کیلو',
            onSelected: (v) => setState(() => _showCost = v),
          ),
        SizedBox(
          width: 240,
          child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 20),
              hintText: 'جست‌وجو: نام طرف، کد، خریدار',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => _q = v.trim()),
          ),
        ),
        if (r != null && r.from.isNotEmpty)
          Text('${r.label.isNotEmpty ? '${r.label}  ·  ' : ''}از ${_jd(r.from)} تا ${_jd(r.to)}',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ]),
    );
  }

  Widget _body(BuildContext context, LotCartexReport? r) {
    if (_loading && r == null) return const Center(child: CircularProgressIndicator());
    if (r == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_err ?? 'اطلاعاتی دریافت نشد', textAlign: TextAlign.center),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('تلاش دوباره')),
        ]),
      );
    }
    return Stack(children: [
      TabBarView(controller: _tc, children: [
        _refreshable(_tabOverview(context, r)),
        _refreshable(_tabStock(r)),
      ]),
      if (_loading) const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator()),
      if (_err != null)
        Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            color: Colors.red.shade50,
            child: Padding(padding: const EdgeInsets.all(8), child: Text(_err!, style: const TextStyle(color: Colors.red))),
          ),
        ),
    ]);
  }

  Widget _refreshable(Widget child) => RefreshIndicator(onRefresh: _load, child: child);

  Widget _empty(String msg) => ListView(children: [
        const SizedBox(height: 80),
        Center(child: Text(msg, style: const TextStyle(color: Colors.black54))),
      ]);

  Widget _list(List<Widget> tiles) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: tiles);

  Widget _typeTile(String tab, String typeName, double kg, int count, List<Widget> children) {
    final name = typeName.isEmpty ? '(بدون نوع)' : typeName;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        key: PageStorageKey<String>('lotcartex109-$tab-$typeName'),
        initiallyExpanded: true,
        title: Text('$name  ·  ${_kgTxt(kg)}', style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('${faNum(count, dec: 0)} ردیف', style: const TextStyle(fontSize: 12)),
        childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _tag(String t, Color c, {IconData? icon, VoidCallback? onTap}) {
    final chip = Container(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withAlpha(30), borderRadius: BorderRadius.circular(10), border: Border.all(color: c.withAlpha(120))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 4)],
        Flexible(child: Text(t, style: TextStyle(fontSize: 11.5, color: c))),
      ]),
    );
    return onTap == null ? chip : InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, child: chip);
  }

  // ---------------- تب ۱: دید کلی ----------------
  Widget _tabOverview(BuildContext context, LotCartexReport r) {
    final tiles = <Widget>[];
    for (final t in r.types) {
      final rows = t.tree.where(_hitTree).toList();
      if (rows.isEmpty) continue;
      tiles.add(_typeTile('o', t.typeName, rows.fold<double>(0, (a, x) => a + x.weightKg), rows.length,
          [for (final x in rows) _treeTile(context, x)]));
    }
    return tiles.isEmpty ? _empty(_q.isEmpty ? 'در این بازه پسته‌ای ثبت نشده' : 'موردی پیدا نشد') : _list(tiles);
  }

  Widget _treeTile(BuildContext context, LotCartexTreeRow x) {
    final isBlend = x.kind == 'blend';
    final title = isBlend ? 'کوت ${x.code.isNotEmpty ? x.code : '#${x.lotId}'}' : _who(x.party, x.code, x.lotId);
    final info = <String>[
      'وزن ${_kgTxt(x.weightKg)}',
      'مانده ${_kgTxt(x.remainingKg)}',
      if (x.soldKg > 0) 'فروخته ${_kgTxt(x.soldKg)}',
      'انس ${_og(x.ounce)}',
      'گرم ${_og(x.gram)}',
      '${isBlend ? 'ساخت' : 'ورود'} ${_jd(x.entryDate)}',
    ];
    final tags = <Widget>[
      if (x.status.isNotEmpty) _tag(x.status, Colors.blueGrey),
      if (x.sourceLabel.isNotEmpty)
        _tag(x.sourceLabel, Colors.deepPurple, icon: Icons.call_split, onTap: x.sources.isEmpty ? null : () => _showSources(context, x)),
      if (x.buyers.isNotEmpty) _tag('خریدار: ${x.buyers.join('، ')}', Colors.teal, icon: Icons.person_outline),
      if (_costOn) _tag('بهای تمام‌شدهٔ هر کیلو: ${_costTxt(x.lotId, false)}', Colors.brown),
      if (_costOn && x.unfinished && _costs[x.lotId] != null) _tag('نهایی نشده', Colors.orange.shade800, icon: Icons.hourglass_bottom),
    ];
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 12, runSpacing: 2, children: [for (final i in info) Text(i, style: const TextStyle(fontSize: 12.5))]),
      if (tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 6, runSpacing: 4, children: tags)),
    ]);
    if (!isBlend) {
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(8)),
        child: ListTile(dense: true, title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), subtitle: body),
      );
    }
    // لات کوت: ورودی‌ها زیر خودش، بسته؛ با لمس باز می‌شود
    const c = Colors.indigo;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(border: Border.all(color: c.withAlpha(120)), borderRadius: BorderRadius.circular(8), color: c.withAlpha(12)),
      child: ExpansionTile(
        key: PageStorageKey<String>('lotcartex109-blend-${x.lotId}'),
        initiallyExpanded: _focus == x.lotId, // v122: کوتِ هدف باز
        leading: Icon(Icons.merge_type, color: c),
        title: Text('$title  ·  ${faNum(x.blendItems.length, dec: 0)} لات ورودی', style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: body,
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (x.blendItems.isEmpty)
            const Padding(padding: EdgeInsets.all(8), child: Text('لات ورودی ثبت نشده', style: TextStyle(fontSize: 12, color: Colors.black54)))
          else
            for (final b in x.blendItems) _itemLine(b, shareLabel: 'سهم در کوت'),
        ],
      ),
    );
  }

  Widget _itemLine(LotCartexKotItem b, {required String shareLabel}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Wrap(spacing: 12, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(_who(b.party, b.code, b.lotId), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          if (b.typeName.isNotEmpty) Text(b.typeName, style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
          Text('$shareLabel ${_kgTxt(b.weightKg)}', style: const TextStyle(fontSize: 12.5)),
          Text('انس ${_og(b.ounce)} · گرم ${_og(b.gram)}', style: const TextStyle(fontSize: 12.5)),
          Text('ورود ${_jd(b.entryDate)}', style: const TextStyle(fontSize: 12.5)),
        ]),
      );

  void _showSources(BuildContext context, LotCartexTreeRow x) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('منبع ${_who(x.party, x.code, x.lotId)}'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(x.sourceLabel, style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
              const Divider(),
              for (final s in x.sources) _itemLine(s, shareLabel: 'وزن ورودی'),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن'))],
      ),
    );
  }

  // ---------------- تب ۲: موجود در انبار ----------------
  Widget _tabStock(LotCartexReport r) {
    final tiles = <Widget>[];
    for (final s in r.stock) {
      final rows = s.rows.where((x) => x.weightKg > 0 && _hitStock(x)).toList(); // وزن صفر هرگز
      if (rows.isEmpty) continue;
      tiles.add(_typeTile('s', s.typeName, rows.fold<double>(0, (a, x) => a + x.weightKg), rows.length, [_stockTable(rows)]));
    }
    return tiles.isEmpty ? _empty(_q.isEmpty ? 'پسته‌ای در انبارها موجود نیست' : 'موردی پیدا نشد') : _list(tiles);
  }

  // v96: کلید جدا برای اسکرول افقی؛ وگرنه با کلید ExpansionTile یکی می‌شد.
  Widget _stockTable(List<LotCartexStockRow> rows) => SingleChildScrollView(
        key: const PageStorageKey<String>('hscroll'),
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 640),
          child: DataTable(
            columnSpacing: 20,
            headingRowHeight: 34,
            dataRowMinHeight: 30,
            dataRowMaxHeight: 44,
            columns: [
              const DataColumn(label: Text('نام طرف / لات')),
              const DataColumn(label: Text('وزن خالص (کیلو)'), numeric: true),
              const DataColumn(label: Text('انبار')),
              const DataColumn(label: Text('وضعیت')),
              const DataColumn(label: Text('انس'), numeric: true),
              const DataColumn(label: Text('گرم'), numeric: true),
              const DataColumn(label: Text('تاریخ ورود')),
              if (_costOn) const DataColumn(label: Text('بهای تمام‌شدهٔ هر کیلو'), numeric: true),
            ],
            rows: [
              for (final x in rows)
                DataRow(
                  color: x.outsourced
                      ? WidgetStatePropertyAll<Color>(Colors.orange.withAlpha(24))
                      : (x.unfinished ? WidgetStatePropertyAll<Color>(Colors.blue.withAlpha(18)) : null),
                  cells: [
                    DataCell(Text(x.isMix == 1 ? 'کوت ${x.code.isNotEmpty ? x.code : '#${x.lotId}'}' : _who(x.party, x.code, x.lotId))),
                    DataCell(Text(faNum(x.weightKg, dec: 3))),
                    DataCell(Text(_whName(x))),
                    DataCell(Text(x.status.isEmpty ? '—' : x.status)),
                    DataCell(Text(_og(x.ounce))),
                    DataCell(Text(_og(x.gram))),
                    DataCell(Text(_jd(x.entryDate))),
                    if (_costOn) DataCell(Text(_costTxt(x.lotId, x.unfinished))),
                  ],
                ),
            ],
          ),
        ),
      );

  // ---------------- تنظیم بازه ----------------
  Future<void> _settingsDialog(BuildContext context) async {
    var m = _r?.month ?? _lastMonth;
    var d = _r?.day ?? _lastDay;
    final res = await showDialog<(int, int)>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        final maxDay = lotCartexDaysInJMonth(m);
        if (d > maxDay) d = maxDay;
        return AlertDialog(
          title: const Text('تنظیم بازهٔ سال پسته‌ای'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('روز و ماه شروع سال پسته‌ای (پیش‌فرض: ۱ مهر تا ۳۱ شهریور). «موجود در انبار» همیشه کل موجودی فعلی است.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 10),
              FormGrid(minColWidth: 170, children: [
                DropdownButtonFormField<int>(
                  value: m,
                  decoration: const InputDecoration(labelText: 'ماه شروع'),
                  items: [for (var i = 1; i <= 12; i++) DropdownMenuItem<int>(value: i, child: Text(_kJMonths[i - 1]))],
                  onChanged: (v) => setD(() => m = v ?? m),
                ),
                DropdownButtonFormField<int>(
                  key: ValueKey<int>(m),
                  value: d,
                  decoration: const InputDecoration(labelText: 'روز شروع'),
                  items: [for (var i = 1; i <= maxDay; i++) DropdownMenuItem<int>(value: i, child: Text(faNum(i, dec: 0)))],
                  onChanged: (v) => setD(() => d = v ?? d),
                ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(ctx, (m, d)), child: const Text('ذخیره')),
          ],
        );
      }),
    );
    if (res == null || !mounted) return;
    try {
      await StockApi.call('stock.lot_cartex_settings', <String, dynamic>{'save': true, 'month': res.$1, 'day': res.$2});
      _yearStart = null;
      await _load();
    } on StockApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.network ? 'برای ذخیرهٔ تنظیم باید آنلاین باشید' : e.message)));
    }
  }
}