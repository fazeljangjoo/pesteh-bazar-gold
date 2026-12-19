import 'package:flutter/material.dart';

import 'barcode_utils.dart';
import 'catalog_manage_ui.dart' show CatalogManageScreen; // v83
import 'charts.dart';
import 'code_kind.dart';
import 'feed_ui.dart' show FeedStockScreen;
import 'guide.dart';
import 'perms.dart' show StaffPerms;
import 'db.dart';
import 'live_query.dart';
import 'lot_cartex_ui.dart' show LotCartexView;
import 'lot_chain_ui.dart';
import 'lot_print.dart' show printLotDetails, lotWho; // v100
import 'mix_form.dart';
import 'mix_staged_ui.dart' show showMixOrSeparation; // v95
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'processing_ui.dart' show kProcReceived;
import 'separation_form.dart' show showSeparationLotSheet;
import 'stock_inproc.dart'; // v101
import 'stock_reports_screen.dart';
import 'fmt.dart' show Fmt;
import 'utils.dart';
import 'warehouse_ui.dart';
import 'widgets.dart';

// v101: صفحهٔ انبار بازطراحی شد — «یک فهرست موجودی»:
// • پیش‌فرض: همهٔ موجودی فعلی بدون فیلتر، با جزئیات؛ هر قلم با نام فروشنده یا نام لات.
// • لات‌های خرید، کوت، خروجی فراوری/جداسازی/شکست همه در همین یک فهرست‌اند؛ تنها فیلتر: «پستهٔ خام» / «پستهٔ فراوری‌شده».
// • نمای هر انبار (همان امکانات فهرست کلی) + «انبار برون‌سپاری» (لات‌های نزد فراوری‌کنندهٔ بیرونی با جزئیات) + «امانی دیگران».
// • فقط اقلام موجود؛ «فروش رفته»/«فراوری‌شده» دیگر بخش جدا ندارند.
// • لات ورودی فراوری/برون‌سپاری/کوت باز تا پایان فرایند با برچسب مرحله («در فرایند شکست»، «آبخندان»، «سورت»…) می‌ماند.

/// یکسان‌سازی «ي/ك» عربی و «ی/ک» فارسی برای جستجو
String _norm(String s) => toEnDigits(s.replaceAll('ي', 'ی').replaceAll('ك', 'ک')).trim().toLowerCase();

double _d(Object? v) => v is num ? v.toDouble() : 0.0;

/// کلید نماهای ویژهٔ انتخاب انبار.
const String _kAllWh = '';
const String _kOutWh = '__out'; // انبار برون‌سپاری
const String _kConsWh = '__cons'; // امانی دیگران (is_mix=3)

/// یک قلم فهرست موجودی (لات + برچسب‌های در فرایند).
class _Entry {
  final Map<String, dynamic> l;
  final List<InProcTag> tags;
  final bool processed;
  final String wh; // uid انبار (خالی ⇒ پیش‌فرض)
  _Entry(this.l, this.tags, this.processed, this.wh);

  int get id => (l['id'] as num).toInt();
  int get kind => _d(l['is_mix']).toInt(); // 0 خرید، 1 کوت/مخلوط، 2 خروجی جداسازی/فراوری/شکست، 3 امانی دیگران
  double get rem => _d(l['remaining']);
  bool get isCons => kind == 3;

  /// وزنی که از مانده کم شده ولی هنوز در فرایند است (ورودی فراوری امانی از مانده کم نشده ⇒ حساب نمی‌شود).
  double inProcKg({bool? outsourced}) => tags
      .where((InProcTag t) => t.direction != kProcReceived && (outsourced == null || t.outsourced == outsourced))
      .fold<double>(0, (double s, InProcTag t) => s + t.kg);
  bool get hasOutsourced => tags.any((InProcTag t) => t.outsourced);
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> with SingleTickerProviderStateMixin {
  bool get _canCartex => StaffPerms.I.canCartex;
  late final TabController _subTabs; // «موجودی انبار» | «کارتکس»

  String _query = '';
  String _wh = _kAllWh; // v101: نمای انبار
  String? _kind; // v101: null = همه، 'raw' = پستهٔ خام، 'proc' = پستهٔ فراوری‌شده
  int? _groupFilter; // T3b: کلید گروه مخلوطِ انتخاب‌شده (null = همه)
  InProcData _inproc = InProcLoader.last;
  bool _inprocBusy = false;
  List<WhOption> _whs = <WhOption>[];

  @override
  void initState() {
    super.initState();
    _subTabs = TabController(length: 2, vsync: this);
    _subTabs.addListener(() {
      if (mounted) setState(() {}); // فقط برای نمایش/پنهان‌کردن دکمهٔ شناور
    });
    StockLookup.warehouses(includeInactive: true).then((List<WhOption> w) {
      if (mounted) setState(() => _whs = w);
    }).catchError((Object _) {});
    _refreshInProc();
  }

  @override
  void dispose() {
    _subTabs.dispose();
    super.dispose();
  }

  Future<void> _refreshInProc({bool force = false}) async {
    if (_inprocBusy) return;
    setState(() => _inprocBusy = true);
    try {
      final InProcData v = await InProcLoader.load(force: force);
      if (mounted) setState(() => _inproc = v);
    } catch (_) {
      // بدون اینترنت و بدون کش ⇒ فقط برچسب‌ها نمایش داده نمی‌شوند
    } finally {
      if (mounted) setState(() => _inprocBusy = false);
    }
  }

  /// موجودی + نشانهٔ «فراوری‌شده» برای کوت‌هایی که ورودی فراوری‌شده دارند.
  Future<List<Map<String, dynamic>>> _loadInv() async {
    final List<Map<String, dynamic>> rows = await AppDb.I.inventoryAll();
    final d = await AppDb.I.db;
    final Set<int> procBlend = <int>{
      for (final Map<String, Object?> r in await d.rawQuery('''
          SELECT ms.mix_purchase_id AS id FROM mix_sources ms JOIN purchases s ON s.id = ms.source_purchase_id
          WHERE s.is_mix = 2 GROUP BY ms.mix_purchase_id'''))
        if (r['id'] is num) (r['id'] as num).toInt(),
    };
    return <Map<String, dynamic>>[
      for (final Map<String, dynamic> r in rows)
        <String, dynamic>{
          ...r,
          // v101: فراوری‌شده = خروجی فراوری/جداسازی/شکست، یا کوتی که (یا ظرف کوت مرحله‌ای‌اش) ورودی فراوری‌شده دارد
          'processed': _d(r['is_mix']).toInt() == 2 ||
              procBlend.contains((r['id'] as num).toInt()) ||
              procBlend.contains(_d(r['mix_parent_id']).toInt()),
        },
    ];
  }

  Future<void> _showMixDetails(BuildContext context, Map<String, dynamic> l) async {
    final sources = await AppDb.I.mixSourcesOf(l['id'] as int);
    final rem = (l['remaining'] as num).toDouble();
    final net = (l['net_weight'] as num).toDouble();
    final canUndo = rem >= net - 1e-6; // یعنی هنوز چیزی از این مخلوط فروخته نشده
    if (!context.mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${l['category_name']} - ${l['type_name']}', style: Theme.of(ctx).textTheme.titleMedium),
              infoRow('کد پسته', l['code'] as String? ?? '-'),
              BarcodeBox(l['code'] as String? ?? ''),
              const SizedBox(height: 4),
              const Text('اجناس مصرف‌شده در این مخلوط/جداسازی:', style: TextStyle(color: Colors.black54)),
              const SizedBox(height: 8),
              for (final s in sources)
                Card(
                  child: ListTile(
                    dense: true,
                    title: Text('${lotWho(s, isMixKey: 'source_is_mix')}  •  ${s['category_name']} - ${s['type_name']}'), // v101: نام فروشنده / لات
                    subtitle: Text('کد ${s['code'] ?? '-'}\u200F  •  ${faNum(s['weight'] as num)} کیلو (خالص)  •  '
                        '${jalaliDate(s['source_date'] as String)}'
                        '${(((s['small_sacks'] as num?) ?? 0) > 0 || ((s['large_sacks'] as num?) ?? 0) > 0) ? '\nگونی مصرفی: کوچک ${faNum((s['small_sacks'] as num?) ?? 0)} / بزرگ ${faNum((s['large_sacks'] as num?) ?? 0)}' : ''}'),
                    isThreeLine: ((s['small_sacks'] as num?) ?? 0) > 0 || ((s['large_sacks'] as num?) ?? 0) > 0,
                  ),
                ),
              const SizedBox(height: 8),
              infoRow('وزن این قلم (خالص)', '${faNum(net)} کیلو'),
              if (l['waste'] != null && (l['waste'] as num) > 0) infoRow('کم‌بود / ضایعات', '${faNum(l['waste'] as num)} کیلو'),
              if (l['waste'] != null && (l['waste'] as num) < 0) // v100
                infoRow('زیادبود وزن', '${faNum(-(l['waste'] as num))} کیلو'),
              if (StaffPerms.I.canPriceIn('stock') && l['price'] is num) // v100
                infoRow('بهای تمام‌شدهٔ هر کیلو', Fmt.money(l['price'] as num)),
              infoRow('مانده فعلی (خالص)', '${faNum(rem)} کیلو'),
              infoRow('گونی کوچک مانده', faNum((l['small_left'] as num?) ?? 0)),
              infoRow('گونی بزرگ مانده', faNum((l['large_left'] as num?) ?? 0)),
              if (l['ounce'] != null) infoRow('انس', faNum(l['ounce'] as num)),
              if (l['gram'] != null) infoRow('گرم', faNum(l['gram'] as num)),
              if (l['note'] != null && (l['note'] as String).isNotEmpty) infoRow('توضیحات', l['note'] as String),
              const SizedBox(height: 12),
              if (canUndo)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => MixForm(existing: l)));
                  },
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('ویرایش مخلوط/جداسازی'),
                ),
              OutlinedButton.icon(
                onPressed: () async {
                  final file = await PdfService.buildStockCard(
                    code: l['code'] as String? ?? '-',
                    totalWeight: (l['total_weight'] as num).toDouble(),
                    netWeight: net,
                    smallSacks: (l['small_sack_count'] as num).toDouble(),
                    largeSacks: (l['large_sack_count'] as num).toDouble(),
                  );
                  if (context.mounted) await PdfOutput.show(context, file);
                },
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('دریافت کارتکس A6'),
              ),
              OutlinedButton.icon( // v100
                onPressed: () => printLotDetails(context, l),
                icon: const Icon(Icons.print_outlined),
                label: const Text('چاپ مشخصات لات (با لات‌های ورودی)'),
              ),
              if (canUndo)
                OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await confirm(ctx, 'این مخلوط/جداسازی حذف شود و وزن/گونیِ برداشته‌شده به بارهای مبدأ برگردد؟');
                    if (!ok) return;
                    final done = await AppDb.I.deleteMix(l['id'] as int);
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      if (!done) {
                        snack(context, 'از این مخلوط/جداسازی فروش انجام شده؛ حذف امکان‌پذیر نیست');
                      }
                    }
                  },
                  icon: const Icon(Icons.undo),
                  label: const Text('حذف مخلوط/جداسازی و بازگرداندن به انبار'),
                )
              else
                const Text('چون بخشی از این قلم فروخته شده، دیگر قابل حذف نیست.', style: TextStyle(color: Colors.black54)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- v101: ساخت فهرست ----------------

  String get _defaultWh {
    for (final WhOption w in _whs) {
      if (w.isDefault) return w.uid;
    }
    return '';
  }

  String _whName(String uid) {
    for (final WhOption w in _whs) {
      if (w.uid == uid) return w.name;
    }
    return uid.isEmpty ? 'انبار اصلی' : 'انبار نامشخص';
  }

  /// وزن قلم در نمای جاری: نمای برون‌سپاری ⇒ فقط وزنِ نزد فراوری‌کننده؛ نمای یک انبار ⇒ مانده + در فرایند داخلی؛ همه ⇒ مانده + همهٔ در فرایند.
  double _kgIn(_Entry e) => _kgOf(_wh, e);
  static double _kgOf(String wh, _Entry e) {
    if (wh == _kOutWh) return e.inProcKg(outsourced: true);
    if (wh == _kAllWh || wh == _kConsWh) return e.rem + e.inProcKg();
    return e.rem + e.inProcKg(outsourced: false);
  }

  bool _inView(_Entry e) => _inViewOf(_wh, e);
  static bool _inViewOf(String wh, _Entry e) {
    if (wh == _kConsWh) return e.isCons;
    if (e.isCons) return false; // پستهٔ امانی دیگران جزو موجودی ما نیست
    if (wh == _kOutWh) return e.hasOutsourced;
    if (wh != _kAllWh && e.wh != wh) return false;
    return _kgOf(wh, e) > 1e-6;
  }

  bool _kindOk(_Entry e) => _kind == null || (_kind == 'proc') == e.processed;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('انبار'),
        actions: <Widget>[
          // v101: باغ، جداسازی و گزارش‌های کارگاه فعلاً حذف؛ امانی و گزارش خط شکست به منوی کناری رفتند
          IconButton(
            tooltip: 'بروزرسانی وضعیت فراوری و برون‌سپاری',
            icon: _inprocBusy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
            onPressed: _inprocBusy ? null : () => _refreshInProc(force: true),
          ),
          if (StaffPerms.I.can('workshop.feed'))
            IconButton(
              tooltip: 'موجودی پستهٔ خرجی (کارگاه‌ها)',
              icon: const Icon(Icons.inventory_2_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const FeedStockScreen())),
            ),
          IconButton(
            tooltip: 'دسته‌ها و انواع پسته (افزودن، تغییر نام، حذف)',
            icon: const Icon(Icons.category_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const CatalogManageScreen())),
          ),
          IconButton(
            tooltip: 'گردش انبار (PDF و اکسل)',
            icon: const Icon(Icons.assessment_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const StockReportsScreen())),
          ),
          const GuideButton('inventory'), // v127: راهنما
        ],
        // بدون مجوز stock.view زیرتب «کارتکس» نشان داده نمی‌شود
        bottom: _canCartex ? TabBar(controller: _subTabs, tabs: const [Tab(text: 'موجودی انبار'), Tab(text: 'کارتکس')]) : null,
      ),
      floatingActionButton: (_canCartex && _subTabs.index != 0)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showMixOrSeparation(context), // v95: «کوت‌ریزی» یا «جداکردن / غربال»
              icon: const Icon(Icons.merge_type),
              label: const Text('مخلوط / جداسازی'),
            ),
      body: TabBarView(controller: _subTabs, physics: const NeverScrollableScrollPhysics(), children: [
        LiveQuery<List<Map<String, dynamic>>>(
          tab: 3,
          load: _loadInv,
          builder: (context, s) {
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            return _stockList(context, s.data!);
          },
        ),
        if (_canCartex) const LotCartexView() else const SizedBox.shrink(),
      ]),
    );
  }

  Widget _stockList(BuildContext context, List<Map<String, dynamic>> data) {
    // v95: کوتِ در جریان (و ظرف کوت بسته) جزو موجودی قابل استفاده نیست؛ ورودی‌هایش با برچسب «در حال کوت‌ریزی» می‌مانند
    final List<Map<String, dynamic>> openMix = data.where((p) => p['mix_status'] == 'open').toList();
    final String defWh = _defaultWh;
    final List<_Entry> entries = <_Entry>[
      for (final Map<String, dynamic> p in data)
        if (p['mix_status'] == null)
          _Entry(p, _inproc.of((p['id'] as num).toInt()), p['processed'] == true,
              ((p['warehouse_uid'] as String?) ?? '').isEmpty ? defWh : p['warehouse_uid'] as String),
    ];
    // فقط اقلام موجود: مانده دارند یا هنوز در فرایند/برون‌سپاری‌اند (خروج فقط با فروش؛ مصرف در کوت/فراوری ⇒ خروجی‌ها جای آن را می‌گیرند)
    final List<_Entry> live = entries.where((e) => e.rem > 1e-6 || e.inProcKg() > 1e-6 || (e.isCons && e.tags.isNotEmpty)).toList();
    final List<_Entry> viewAll = live.where(_inView).toList();
    final List<_Entry> view = viewAll.where(_kindOk).toList();
    final String q = _norm(_query);
    bool match(_Entry e) =>
        q.isEmpty ||
        _norm('${e.l['code']} ${e.l['category_name']} ${e.l['type_name']} ${e.l['base_type'] ?? ''} ${lotWho(e.l)} ${e.l['note'] ?? ''}').contains(q);
    final List<_Entry> matched = view.where(match).toList();

    // T3b: راهنمای گروه‌های مخلوط
    final Map<int, int?> groupKeys = <int, int?>{
      for (final Map<String, dynamic> r in data)
        if (r['id'] is num) (r['id'] as num).toInt(): (r['mix_group'] as num?)?.toInt()
    };
    final List<Map<String, dynamic>> matchedLots = <Map<String, dynamic>>[for (final _Entry e in matched) e.l];
    final groups = mixGroupCounts(matchedLots, groupKeys);
    final int? gf = groups.any((g) => g.key == _groupFilter) ? _groupFilter : null;
    final List<_Entry> shown = gf == null
        ? matched
        : (matched.where((e) => groupKeys[e.id] == gf).toList()
          ..sort((a, b) => (a.id == gf ? 0 : 1).compareTo(b.id == gf ? 0 : 1))); // خودِ مخلوط اول

    final bool canCost = StaffPerms.I.canPriceIn('stock') /* v87 */;
    final bool consView = _wh == _kConsWh, outView = _wh == _kOutWh;
    final List<Widget> children = <Widget>[
      if (openMix.isNotEmpty) // v95: «کوت در جریان»
        Card(
          color: Theme.of(context).colorScheme.tertiaryContainer,
          child: ListTile(
            leading: const Icon(Icons.pending_actions),
            title: Text('در جریان (کوت / جداسازی): ${openMix.map((p) => '${p['type_name'] ?? ''} (${faNum((p['net_weight'] as num?) ?? 0)} کیلو)').join('، ')}'),
            subtitle: const Text('قابل فروش یا استفاده نیست تا خروجی‌ها ثبت و کوت بسته شود'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => showMixOrSeparation(context), // v96
          ),
        ),
      _warehouseBar(context, live),
      const SizedBox(height: 6),
      _kindBar(viewAll),
      const SizedBox(height: 8),
      _summaryCard(context, view, canCost: canCost && !consView, consView: consView, outView: outView),
      if (outView) _outsourceParties(context, view),
      if (!outView && view.isNotEmpty) ...<Widget>[const SizedBox(height: 4), _stockChart(context, view)],
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: TextField(
          decoration: const InputDecoration(
            labelText: 'جستجو: فروشنده، نام لات، کد پسته (مثلاً KH00012)، نوع یا دسته',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      if (_inproc.offline)
        const Padding(
          padding: EdgeInsets.only(bottom: 6),
          child: Text('وضعیت فراوری و برون‌سپاری از آخرین اطلاعات ذخیره‌شده است (اتصال به سرور برقرار نشد).',
              style: TextStyle(fontSize: 12, color: Colors.orange)),
        ),
      if (groups.isNotEmpty) _groupGuide(context, data, groups, gf),
    ];

    if (shown.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Text(q.isNotEmpty
              ? 'نتیجه‌ای پیدا نشد'
              : outView
                  ? 'هیچ لاتی نزد فراوری‌کنندهٔ بیرونی نیست'
                  : consView
                      ? 'پستهٔ امانی دیگران در انبار نیست'
                      : 'هیچ جنسی در این انبار موجود نیست'),
        ),
      ));
      if (_kind != null && viewAll.where(match).isNotEmpty) {
        children.add(OutlinedButton(onPressed: () => setState(() => _kind = null), child: const Text('برداشتن فیلتر خام / فراوری‌شده')));
      }
    } else {
      // دسته ← نوع ← لات‌ها
      final Map<String, Map<String, List<_Entry>>> g = <String, Map<String, List<_Entry>>>{};
      for (final _Entry e in shown) {
        g.putIfAbsent('${e.l['category_name'] ?? ''}', () => <String, List<_Entry>>{}).putIfAbsent('${e.l['type_name'] ?? ''}', () => <_Entry>[]).add(e);
      }
      for (final MapEntry<String, Map<String, List<_Entry>>> cat in g.entries) {
        children.add(sectionTitle(context, cat.key));
        for (final MapEntry<String, List<_Entry>> t in cat.value.entries) {
          final double kg = t.value.fold<double>(0, (double a, _Entry e) => a + _kgIn(e));
          children.add(Card(
            child: ExpansionTile(
              key: PageStorageKey<String>('v101/$_wh/$_kind/${cat.key}/${t.key}/${gf ?? ''}'),
              initiallyExpanded: true, // پیش‌فرض: همه با جزئیات
              title: Text(t.key),
              subtitle: Text('${faNum(kg)} کیلو (خالص)  •  ${faNum(t.value.length, dec: 0)} لات'),
              children: <Widget>[for (final _Entry e in t.value) _coloredLotTile(context, e)],
            ),
          ));
        }
      }
    }
    children.add(const SizedBox(height: 72));
    return RefreshIndicator(
      onRefresh: () => _refreshInProc(force: true),
      child: ListView(padding: const EdgeInsets.all(12), children: children),
    );
  }

  /// v101: انتخاب انبار — «همهٔ انبارها»، هر انبار، «انبار برون‌سپاری»، «امانی دیگران».
  Widget _warehouseBar(BuildContext context, List<_Entry> live) {
    int countOf(String key) => live.where((e) => _inViewOf(key, e)).length;

    final Set<String> uids = <String>{for (final WhOption w in _whs) w.uid};
    final List<String> orphan = <String>{for (final _Entry e in live) if (!e.isCons && !uids.contains(e.wh)) e.wh}.toList(); // لات با انبار ناشناخته
    final List<(String, String, IconData)> opts = <(String, String, IconData)>[
      (_kAllWh, 'همهٔ انبارها', Icons.warehouse_outlined),
      for (final WhOption w in _whs) (w.uid, w.name, Icons.store_mall_directory_outlined),
      for (final String u in orphan) (u, _whName(u), Icons.store_mall_directory_outlined),
      (_kOutWh, 'انبار برون‌سپاری', Icons.local_shipping_outlined),
      (_kConsWh, 'امانی دیگران', Icons.swap_horiz),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: <Widget>[
        for (final (String key, String name, IconData icon) in opts)
          if (key == _kAllWh || key == _wh || countOf(key) > 0) // انبار خالی (و انبار غیرفعال) چیپ ندارد
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(
                avatar: Icon(icon, size: 18),
                label: Text('$name (${faNum(countOf(key), dec: 0)})'),
                tooltip: key == _kOutWh
                    ? 'پسته‌هایی که برای فراوری نزد فراوری‌کنندهٔ بیرونی فرستاده شده‌اند'
                    : key == _kConsWh
                        ? 'پستهٔ امانی دیگران (فراوری امانی و امانی دریافتی)؛ جزو موجودی و ارزش انبار ما نیست'
                        : null,
                selected: _wh == key,
                onSelected: (_) => setState(() {
                  _wh = key;
                  _groupFilter = null;
                }),
              ),
            ),
      ]),
    );
  }

  /// v101: تنها فیلتر — «پستهٔ خام» / «پستهٔ فراوری‌شده» (لمس دوباره ⇒ همه).
  Widget _kindBar(List<_Entry> viewAll) {
    final int raw = viewAll.where((e) => !e.processed).length, proc = viewAll.length - raw;
    Widget chip(String key, String label, int n) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: FilterChip(
            label: Text('$label (${faNum(n, dec: 0)})'),
            selected: _kind == key,
            onSelected: (bool v) => setState(() => _kind = v ? key : null),
          ),
        );
    return Row(children: <Widget>[
      const Icon(Icons.filter_list, size: 18, color: Colors.black54),
      const SizedBox(width: 6),
      chip('raw', 'پستهٔ خام', raw),
      chip('proc', 'پستهٔ فراوری‌شده', proc),
    ]);
  }

  Widget _summaryCard(BuildContext context, List<_Entry> view, {required bool canCost, required bool consView, required bool outView}) {
    double kg = 0, value = 0, small = 0, large = 0, inProc = 0, outKg = 0;
    for (final _Entry e in view) {
      kg += outView ? 0 : e.rem;
      value += outView ? 0 : e.rem * _d(e.l['price']);
      small += outView ? 0 : _d(e.l['small_left']);
      large += outView ? 0 : _d(e.l['large_left']);
      inProc += e.inProcKg(outsourced: false);
      outKg += e.inProcKg(outsourced: true);
    }
    final String title = _wh == _kAllWh ? 'همهٔ انبارها' : outView ? 'انبار برون‌سپاری' : consView ? 'امانی دیگران' : _whName(_wh);
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: <Widget>[
          Align(alignment: AlignmentDirectional.centerStart, child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold))),
          infoRow('تعداد لات', '${faNum(view.length, dec: 0)} لات'),
          if (!outView) infoRow('موجودی (خالص)', '${faNum(kg)} کیلو'),
          if (!outView && canCost) infoRow('بهای تمام‌شدهٔ موجودی', Fmt.money(value)),
          if (consView) infoRow('مالکیت', 'امانی دیگران — جزو موجودی و ارزش انبار ما نیست'),
          if (!outView) infoRow('گونی کوچک / بزرگ', '${faNum(small)} / ${faNum(large)}'),
          if (!outView && inProc > 1e-6) infoRow('در فرایند (فراوری داخلی / کوت)', '${faNum(inProc)} کیلو'),
          if (outKg > 1e-6) infoRow(outView ? 'وزن نزد فراوری‌کنندگان' : 'در برون‌سپاری', '${faNum(outKg)} کیلو'),
        ]),
      ),
    );
  }

  /// v101: جمع وزن نزد هر فراوری‌کننده (انبار برون‌سپاری).
  Widget _outsourceParties(BuildContext context, List<_Entry> view) {
    final Map<String, double> by = <String, double>{};
    final Map<String, Set<int>> orders = <String, Set<int>>{};
    for (final _Entry e in view) {
      for (final InProcTag t in e.tags.where((t) => t.outsourced)) {
        final String p = t.party.isEmpty ? 'نامشخص' : t.party;
        by[p] = (by[p] ?? 0) + t.kg;
        orders.putIfAbsent(p, () => <int>{}).add(t.orderId);
      }
    }
    if (by.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          const Text('نزد هر فراوری‌کننده', style: TextStyle(fontWeight: FontWeight.bold)),
          for (final MapEntry<String, double> e in by.entries)
            infoRow(e.key, '${faNum(e.value)} کیلو  •  ${faNum(orders[e.key]?.length ?? 0, dec: 0)} سفارش'),
        ]),
      ),
    );
  }

  /// نمودار «تفکیک موجودی بر اساس نوع پسته» (قلم‌های کوت/فراوری بر اساس «نوع زیردسته»شان)
  Widget _stockChart(BuildContext context, List<_Entry> items) {
    final data = <String, double>{};
    for (final _Entry e in items) {
      final double kg = _kgIn(e);
      if (kg <= 1e-6) continue;
      final base = (e.l['base_type'] as String?)?.trim() ?? '';
      final key = base.isNotEmpty ? base : '${e.l['type_name']}';
      data[key] = (data[key] ?? 0) + kg;
    }
    return ChartCard(
      title: 'تفکیک موجودی بر اساس نوع پسته',
      subtitle: '${_kind == null ? 'همهٔ پسته‌ها' : (_kind == 'raw' ? 'پستهٔ خام' : 'پستهٔ فراوری‌شده')} • وزن (خالص)',
      child: data.isEmpty
          ? const ChartEmpty('موجودی‌ای برای نمایش نیست')
          : Center(
              child: DonutChart(
                slices: topSlices(data, maxSlices: 5),
                centerTitle: 'جمع موجودی (خالص)',
                format: (v) => '${faNum(v)} کیلو',
              ),
            ),
    );
  }

  /// T3b: برچسب گروه از خودِ key (اگر کد مخلوط در انبار هست همان، وگرنه #شماره).
  String _groupLabel(List<Map<String, dynamic>> all, int key) {
    for (final r in all) {
      if (r['id'] is num && (r['id'] as num).toInt() == key) {
        final c = (r['code'] as String?)?.trim() ?? '';
        if (c.isNotEmpty) return 'مخلوط $c';
      }
    }
    return 'مخلوط #${faNum(key, dec: 0)}';
  }

  /// T3b: ردیف راهنما — یک چیپ برای هر گروه؛ لمس = فیلتر، لمس دوباره = لغو.
  Widget _groupGuide(BuildContext context, List<Map<String, dynamic>> all, List<MixGroupCount> groups, int? gf) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final g in groups)
            Builder(builder: (ctx) {
              final c = groupColor(g.key);
              final on = gf == g.key;
              return FilterChip(
                selected: on,
                showCheckmark: false,
                avatar: CircleAvatar(radius: 6, backgroundColor: c),
                label: Text('${_groupLabel(all, g.key)} · ${faNum(g.count, dec: 0)} لات', style: const TextStyle(fontSize: 12)),
                selectedColor: c.withAlpha(60),
                side: BorderSide(color: c.withAlpha(on ? 230 : 140)),
                visualDensity: VisualDensity.compact,
                tooltip: on ? 'لغو فیلتر گروه' : 'نمایش فقط این گروه',
                onSelected: (_) => setState(() => _groupFilter = on ? null : g.key),
              );
            }),
        ],
      ),
    );
  }

  /// T3b: نوار رنگی ۴px سمت راست (start در RTL) + پس‌زمینهٔ ملایم؛ لات بدون گروه = همان کارت ساده.
  Widget _coloredLotTile(BuildContext context, _Entry e) {
    final key = (e.l['mix_group'] as num?)?.toInt();
    final tile = _lotTile(context, e);
    if (key == null) return tile;
    final c = groupColor(key);
    return Container(
      decoration: BoxDecoration(
        color: c.withAlpha(30),
        border: BorderDirectional(start: BorderSide(color: c, width: 4)),
      ),
      child: tile,
    );
  }

  Widget _tag(String text, Color color, {IconData? icon}) => Container(
        margin: const EdgeInsetsDirectional.only(end: 4, top: 3),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withAlpha(36),
          border: Border.all(color: color.withAlpha(150)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (icon != null) Padding(padding: const EdgeInsetsDirectional.only(end: 3), child: Icon(icon, size: 12, color: color)),
          Text(text, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _lotTile(BuildContext context, _Entry e) {
    final Map<String, dynamic> l = e.l;
    final int kind = e.kind;
    final bool isMix = kind == 1 || kind == 2;
    final bool isSep = kind == 2;
    final double rem = e.rem;
    final bool canPrice = StaffPerms.I.canPriceIn('stock') /* v87 */;
    final String who = lotWho(l);
    final List<InProcTag> tags = _wh == _kOutWh ? e.tags.where((t) => t.outsourced).toList() : e.tags;
    final String kindLabel = switch (kind) {
      0 => 'خرید',
      1 => 'کوت‌ریزی',
      2 => 'محصول فراوری / جداسازی',
      _ => 'امانی',
    };
    final lines = <String>[
      '${l['category_name'] ?? ''} • ${l['type_name'] ?? ''}${(l['base_type'] ?? '').toString().trim().isNotEmpty ? ' (${l['base_type']})' : ''}  •  کد ${l['code'] ?? '-'}',
      '$kindLabel ${jalaliDate(l['date'] as String)}'
          '${canPrice && kind != 3 ? '  •  بهای هر کیلو ${Fmt.money(_d(l['price']), label: false)}${rem > 1e-6 ? '  •  ارزش مانده ${Fmt.money(rem * _d(l['price']), label: false)}' : ''}' : ''}',
      if (rem > 1e-6) 'گونی مانده: کوچک ${faNum(_d(l['small_left']))} / بزرگ ${faNum(_d(l['large_left']))}',
      // v120: انس و گرم همیشه دیده شود (حتی وقتی کل لات به فراوری/کوت‌ریزی/شکست رفته و موجودی انبار صفر است)
      if (l['ounce'] != null || l['gram'] != null)
        <String>[
          if (l['ounce'] != null) 'انس ${faNum(l['ounce'] as num)}',
          if (l['gram'] != null) 'گرم ${faNum(l['gram'] as num)}',
        ].join('  •  '),
      if (isMix && _d(l['waste']) > 0.0005) 'ضایعات/خاک: ${faNum(_d(l['waste']))} کیلو',
      if (isMix && _d(l['waste']) < -0.0005) 'زیادبود وزن: ${faNum(-_d(l['waste']))} کیلو', // v100
      // جزئیات برون‌سپاری / فراوری هر برچسب
      for (final InProcTag t in tags)
        if (t.direction != 'mix')
          '${t.label}: ${faNum(t.kg)} کیلو${t.party.isNotEmpty ? '  •  ${t.outsourced ? 'نزد' : 'طرف'} ${t.party}' : ''}'
              '${t.date.isNotEmpty ? '  •  از ${jalaliDate(t.date)}' : ''}${t.ref.isNotEmpty ? '  •  قبض ${t.ref}' : ''}'
        else
          'در کوت‌ریزی ${t.ref}: ${faNum(t.kg)} کیلو',
    ];
    final double kgShown = _kgIn(e);
    return ListTile(
      dense: true,
      onTap: isMix ? () => (isSep ? showSeparationLotSheet(context, l) : _showMixDetails(context, l)) : null,
      leading: Tooltip(
        message: e.processed ? 'پستهٔ فراوری‌شده' : 'پستهٔ خام',
        child: CircleAvatar(
          radius: 16,
          backgroundColor: (e.processed ? Colors.teal : Colors.brown).withAlpha(40),
          child: Icon(kind == 1 ? Icons.merge_type : (kind == 2 ? Icons.precision_manufacturing_outlined : (kind == 3 ? Icons.swap_horiz : Icons.grass)),
              size: 18, color: e.processed ? Colors.teal.shade800 : Colors.brown.shade700),
        ),
      ),
      title: Text.rich(TextSpan(children: <InlineSpan>[
        TextSpan(text: who.isEmpty ? '—' : who, style: const TextStyle(fontWeight: FontWeight.bold)),
        TextSpan(text: '   ${faNum(kgShown)} کیلو${_wh == _kOutWh ? ' نزد فراوری‌کننده' : (rem > 1e-6 && kgShown - rem > 1e-6 ? ' (مانده ${faNum(rem)})' : '')}'),
      ])),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(lines.join('\n')),
          Wrap(children: <Widget>[
            for (final InProcTag t in tags)
              _tag(t.label, t.outsourced ? Colors.deepPurple : (t.direction == 'mix' ? Colors.indigo : Colors.orange.shade800),
                  icon: t.outsourced ? Icons.local_shipping_outlined : Icons.hourglass_top),
            if (l['mix_group'] is num)
              _tag('مخلوط #${faNum(l['mix_group'] as num, dec: 0)}', groupColor((l['mix_group'] as num).toInt())),
            if (_wh == _kAllWh && !e.isCons) _tag(_whName(e.wh), Colors.blueGrey, icon: Icons.warehouse_outlined),
          ]),
        ],
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
        // v100: چاپ مشخصات هر لات (لات کوت ⇒ همهٔ ورودی‌ها)
        IconButton(tooltip: 'چاپ مشخصات لات', icon: const Icon(Icons.print_outlined), onPressed: () => printLotDetails(context, l)),
        if (StaffPerms.I.can('stock.view') && StaffPerms.I.can('purchases.view') && (l['code'] ?? '').toString().trim().isNotEmpty && !isPendingCode(l['code'] as String?))
          IconButton(
            tooltip: 'مسیر پسته',
            icon: const Icon(Icons.timeline),
            onPressed: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => LotChainScreen(code: l['code'] as String))),
          ),
      ]),
      isThreeLine: true,
    );
  }
}
