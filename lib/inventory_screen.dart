import 'package:flutter/material.dart';

import 'barcode_utils.dart';
import 'catalog_manage_ui.dart' show CatalogManageScreen; // v83
import 'charts.dart';
import 'code_kind.dart';
import 'consignment_ui.dart';
import 'crack_ui.dart' show CrackListScreen; // CP7
import 'feed_ui.dart' show FeedStockScreen;
import 'perms.dart' show StaffPerms;
import 'reports_ui.dart' show WorkshopReportsScreen;
import 'db.dart';
import 'live_query.dart';
import 'lot_cartex_ui.dart' show LotCartexView;
import 'lot_chain_ui.dart';
import 'lot_print.dart' show printLotDetails; // v100
import 'mix_form.dart';
import 'mix_staged_ui.dart' show showMixOrSeparation; // v95
import 'orchard_ui.dart';
import 'pdf_output.dart';
import 'pdf_service.dart';
import 'separation_form.dart';
import 'stock_reports_screen.dart';
import 'fmt.dart' show Fmt;
import 'utils.dart';
import 'warehouse_ui.dart';
import 'widgets.dart';

/// یکسان‌سازی «ي/ك» عربی و «ی/ک» فارسی برای جستجو
String _norm(String s) => toEnDigits(s.replaceAll('ي', 'ی').replaceAll('ك', 'ک')).trim().toLowerCase();

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> with SingleTickerProviderStateMixin {
  bool get _canCartex => StaffPerms.I.canCartex;
  late final TabController _subTabs; // مرحلهٔ ۱۱: «موجودی انبار» | «کارتکس»

  @override
  void initState() {
    super.initState();
    _subTabs = TabController(length: 2, vsync: this);
    _subTabs.addListener(() {
      if (mounted) setState(() {}); // فقط برای نمایش/پنهان‌کردن دکمهٔ شناور
    });
  }

  @override
  void dispose() {
    _subTabs.dispose();
    super.dispose();
  }

  String _query = '';
  // v83: موجود | فروش رفته (واقعاً فروخته) | کوت‌ریزی‌شده | فراوری‌شده (و سایر خروج‌ها) — بر اساس سند واقعی خروج هر لات
  String _seg = 'avail';
  bool get _showSold => _seg != 'avail';
  // v100: لات‌هایی که (عمدتاً) در کوت رفته‌اند دیگر در انبار فهرست نمی‌شوند؛ فقط لات جدید کوت دیده می‌شود
  // (ورودی‌هایش در جزئیات و چاپ همان لات کوت). خروج غالب «kout» ⇒ در هیچ بخشی نمی‌آید.
  static const Map<String, String> _segLabels = <String, String>{'sold': 'فروش رفته', 'proc': 'فراوری‌شده'};

  /// خروج غالب لات تمام‌شده: فروش (sale_items) / کوت (mix_sources) / بقیه = فراوری، شکست، برگشت و سایر.
  static String _exitOf(Map<String, dynamic> p) {
    final double net = ((p['net_weight'] as num?) ?? 0).toDouble();
    final double sold = ((p['sold_kg'] as num?) ?? 0).toDouble();
    final double kout = ((p['kout_kg'] as num?) ?? 0).toDouble();
    final double rest = net - sold - kout;
    if (sold >= kout && sold >= rest && sold > 1e-6) return 'sold';
    if (kout >= rest && kout > 1e-6) return 'kout';
    return 'proc';
  }

  /// موجودی + کیلوی فروخته و کوت‌شدهٔ هر لات (برای تفکیک خروج‌ها).
  Future<List<Map<String, dynamic>>> _loadInv() async {
    final List<Map<String, dynamic>> rows = await AppDb.I.inventoryAll();
    final d = await AppDb.I.db;
    final Map<int, double> sold = <int, double>{
      for (final Map<String, Object?> r in await d.rawQuery('SELECT purchase_id AS id, SUM(weight) AS kg FROM sale_items GROUP BY purchase_id'))
        if (r['id'] is num) (r['id'] as num).toInt(): ((r['kg'] as num?) ?? 0).toDouble(),
    };
    final Map<int, double> kout = <int, double>{
      for (final Map<String, Object?> r in await d.rawQuery('SELECT source_purchase_id AS id, SUM(weight) AS kg FROM mix_sources GROUP BY source_purchase_id'))
        if (r['id'] is num) (r['id'] as num).toInt(): ((r['kg'] as num?) ?? 0).toDouble(),
    };
    return <Map<String, dynamic>>[
      for (final Map<String, dynamic> r in rows)
        <String, dynamic>{...r, 'sold_kg': sold[(r['id'] as num).toInt()] ?? 0.0, 'kout_kg': kout[(r['id'] as num).toInt()] ?? 0.0},
    ];
  }
  bool _showMixed = false; // false = پسته‌های خریداری‌شده | true = مخلوط/جداسازی (ساخته‌شده از انبار خودمان)
  bool _showCons = false; // v82: «موجودی انبار امانی» (is_mix=3، مال دیگران) — جدا از موجودی و ارزش انبار خودمان
  int? _groupFilter; // T3b: کلید گروه مخلوطِ انتخاب‌شده (null = همه)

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
              Text('${l['category_name']} - ${l['type_name']}',
                  style: Theme.of(ctx).textTheme.titleMedium),
                infoRow('کد پسته', l['code'] as String? ?? '-'),
              BarcodeBox(l['code'] as String? ?? ''),
              const SizedBox(height: 4),
              const Text('اجناس مصرف‌شده در این مخلوط/جداسازی:',
                  style: TextStyle(color: Colors.black54)),
              const SizedBox(height: 8),
              for (final s in sources)
                Card(
                  child: ListTile(
                    dense: true,
                    title: Text('${s['category_name']} - ${s['type_name']}'),
                    subtitle: Text('کد ${s['code'] ?? '-'}  •  ${faNum(s['weight'] as num)} کیلو (خالص)  •  '
                        '${jalaliDate(s['source_date'] as String)}'
                        '${(((s['small_sacks'] as num?) ?? 0) > 0 || ((s['large_sacks'] as num?) ?? 0) > 0) ? '\nگونی مصرفی: کوچک ${faNum((s['small_sacks'] as num?) ?? 0)} / بزرگ ${faNum((s['large_sacks'] as num?) ?? 0)}' : ''}'),
                    isThreeLine: ((s['small_sacks'] as num?) ?? 0) > 0 || ((s['large_sacks'] as num?) ?? 0) > 0,
                  ),
                ),
              const SizedBox(height: 8),
              infoRow('وزن این قلم (خالص)', '${faNum(net)} کیلو'),
              if (l['waste'] != null && (l['waste'] as num) > 0)
                infoRow('کم‌بود / ضایعات', '${faNum(l['waste'] as num)} کیلو'),
              if (l['waste'] != null && (l['waste'] as num) < 0) // v100
                infoRow('زیادبود وزن', '${faNum(-(l['waste'] as num))} کیلو'),
              if (StaffPerms.I.canPriceIn('stock') && l['price'] is num) // v100
                infoRow('بهای تمام‌شدهٔ هر کیلو', Fmt.money(l['price'] as num)),
              infoRow('مانده فعلی (خالص)', '${faNum(rem)} کیلو'),
              infoRow('گونی کوچک مانده', faNum((l['small_left'] as num?) ?? 0)),
              infoRow('گونی بزرگ مانده', faNum((l['large_left'] as num?) ?? 0)),
              if (l['ounce'] != null) infoRow('انس', faNum(l['ounce'] as num)),
              if (l['gram'] != null) infoRow('گرم', faNum(l['gram'] as num)),
              if (l['note'] != null && (l['note'] as String).isNotEmpty)
                infoRow('توضیحات', l['note'] as String),
              const SizedBox(height: 12),
              if (canUndo)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context,
                        MaterialPageRoute(builder: (_) => MixForm(existing: l)));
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
                  await PdfOutput.show(context, file);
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
                    final ok = await confirm(ctx,
                        'این مخلوط/جداسازی حذف شود و وزن/گونیِ برداشته‌شده به بارهای مبدأ برگردد؟');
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
                const Text('چون بخشی از این قلم فروخته شده، دیگر قابل حذف نیست.',
                    style: TextStyle(color: Colors.black54)),
            ],
          ),
        ),
      ),
    );
  }

  /// نمودار کروی «تفکیک موجودی خالص بر اساس نوع پسته»؛ قلم‌های مخلوط/جداسازی بر اساس «نوع زیردسته»شان حساب می‌شوند
  Widget _stockChart(BuildContext context, List<Map<String, dynamic>> items) {
    final data = <String, double>{};
    for (final l in items) {
      final rem = (l['remaining'] as num).toDouble();
      if (rem <= 1e-6) continue;
      final base = (l['base_type'] as String?)?.trim() ?? '';
      final key = base.isNotEmpty ? base : '${l['type_name']}';
      data[key] = (data[key] ?? 0) + rem;
    }
    return ChartCard(
      title: 'تفکیک موجودی بر اساس نوع پسته',
      subtitle: '${_showMixed ? 'مخلوط / جداسازی' : 'خریداری‌شده'} • وزن (خالص)',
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('انبار'),
        actions: <Widget>[
          IconButton(
            tooltip: 'جداسازی چندخروجی و ردیابی',
            icon: const Icon(Icons.call_split),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const SeparationsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'باغ‌ها و عملکرد',
            icon: const Icon(Icons.park_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const OrchardsScreen()),
            ),
          ),
          if (StaffPerms.I.can('workshop.manage')) // CP7: مدیر کارگاه ⇒ ثبت/فهرست گزارش‌های خط شکست
            IconButton(
              tooltip: 'گزارش‌های خط شکست (ثبت جدید و فهرست)',
              icon: const Icon(Icons.factory_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const CrackListScreen(pushed: true)),
              ),
            ),
          if (StaffPerms.I.can('workshop.feed'))
            IconButton(
              tooltip: 'موجودی پستهٔ خرجی (کارگاه‌ها)',
              icon: const Icon(Icons.inventory_2_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const FeedStockScreen()),
              ),
            ),
          if (StaffPerms.I.can('workshop.feed'))
            IconButton(
              tooltip: 'گزارش‌های کارگاه (کارتکس مالک، خلاصه، مقایسه)',
              icon: const Icon(Icons.assessment_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const WorkshopReportsScreen()),
              ),
            ),
          IconButton(
            tooltip: 'دسته‌ها و انواع پسته (افزودن، تغییر نام، حذف)',
            icon: const Icon(Icons.category_outlined),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const CatalogManageScreen())),
          ),
          IconButton(
            tooltip: 'امانی (دریافتی و ارسالی)',
            icon: const Icon(Icons.swap_horiz),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const ConsignmentsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'گزارش‌های انبار',
            icon: const Icon(Icons.assessment_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const StockReportsScreen()),
            ),
          ),
        ],
        // بدون مجوز stock.view زیرتب «کارتکس» نشان داده نمی‌شود (TabBar حذف؛ کنترلر ۲تایی می‌ماند، ولی تب دوم قابل‌دسترس نیست)
        bottom: _canCartex ? TabBar(controller: _subTabs, tabs: const [Tab(text: 'موجودی انبار'), Tab(text: 'کارتکس')]) : null,
      ),
      floatingActionButton: (_canCartex && _subTabs.index != 0) ? null : FloatingActionButton.extended(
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
            // v95: لات کوتِ در جریان (و کوتِ بسته‌شده که فقط ظرف خروجی‌هاست) جزو موجودی قابل استفاده نیست؛ کوت باز در کارت بالا نشان داده می‌شود
            final List<Map<String, dynamic>> openMix = s.data!.where((p) => p['mix_status'] == 'open').toList();
            final all = s.data!.where((p) => p['mix_status'] == null).toList();
            if (all.isEmpty && openMix.isEmpty) return const Center(child: Text('انبار خالی است'));

            // انبار دو دسته است: پسته‌های خریداری‌شده | مخلوط/جداسازی‌شده (ساخته‌شده از انبار خودمان)
            // v82: لات امانی (is_mix=3، فراوری امانی/امانی دریافتی) در موجودی ما نیست؛ فقط با فیلتر «موجودی انبار امانی».
            bool isCons(Map<String, dynamic> p) => ((p['is_mix'] as num?) ?? 0).toInt() == 3;
            bool isMixRow(Map<String, dynamic> p) => ((p['is_mix'] as num?) ?? 0) >= 1 && !isCons(p); // 1 = mix, 2 = separation output (S07)
            final consAll = all.where(isCons).toList();
            final boughtAll = all.where((p) => !isMixRow(p) && !isCons(p)).toList();
            final mixedAll = all.where(isMixRow).toList();
            final kindItems = _showCons ? consAll : (_showMixed ? mixedAll : boughtAll);
            final otherKindItems = _showCons ? <Map<String, dynamic>>[] : (_showMixed ? boughtAll : mixedAll);
            final bool canCost = StaffPerms.I.canPriceIn('stock') /* v87 */;

            // «موجود» مثل وب: هنوز وزنی از خودش مانده، یا مقداری از آن داخل مخلوطِ فروش‌نرفته است
            bool avail(Map<String, dynamic> p) => ((p['remaining'] as num?) ?? 0).toDouble() > 1e-6;
            final available = kindItems.where(avail).toList();
            final gone = kindItems.where((p) => !avail(p)).toList();
            final Map<String, int> segCount = <String, int>{for (final String k in _segLabels.keys) k: gone.where((p) => _exitOf(p) == k).length};
            final soldOut = gone.where((p) => _exitOf(p) == (_seg == 'avail' ? 'sold' : _seg)).toList();
            final q = _norm(_query);
            bool match(Map<String, dynamic> p) =>
                q.isEmpty ||
                _norm('${p['code']} ${p['category_name']} ${p['type_name']}').contains(q);
            final base = _showSold ? soldOut : available;
            final other = _showSold ? available : soldOut;
            final matched = base.where(match).toList();
            // T3b: راهنمای گروه‌های مخلوط (از فهرست جاری، پیش از اعمال فیلتر گروه)
            final groupKeys = <int, int?>{
              for (final r in all)
                if (r['id'] is num) (r['id'] as num).toInt(): (r['mix_group'] as num?)?.toInt()
            };
            final groups = mixGroupCounts(matched, groupKeys);
            final int? gf = groups.any((g) => g.key == _groupFilter) ? _groupFilter : null;
            final lots = gf == null
                ? matched
                : (matched.where((l) => groupKeys[(l['id'] as num).toInt()] == gf).toList()
                  ..sort((a, b) {
                    int rank(Map<String, dynamic> l) => (l['id'] as num).toInt() == gf ? 0 : 1; // خودِ مخلوط اول
                    return rank(a).compareTo(rank(b));
                  }));

            final totalWaste = mixedAll.fold<double>(0, (a, p) => a + (((p['waste'] as num?) ?? 0).toDouble().clamp(0, double.infinity))); // v100: زیادبود (منفی) ضایعات نیست
            final children = <Widget>[
              if (openMix.isNotEmpty) // v95: «کوت در جریان» (دیده می‌شود، قابل فروش و استفاده نیست)
                Card(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.pending_actions),
                    title: Text('در جریان (کوت / جداسازی): ${openMix.map((p) => '${p['type_name'] ?? ''} (${faNum((p['net_weight'] as num?) ?? 0)} کیلو)').join('، ')}'),
                    subtitle: const Text('قابل فروش یا استفاده نیست تا خروجی‌ها ثبت و کوت بسته شود'),
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => showMixOrSeparation(context), // v96: کوت یا جداسازی
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilterChip(
                  selected: _showCons,
                  avatar: const Icon(Icons.swap_horiz, size: 18),
                  label: Text('موجودی انبار امانی (${faNum(consAll.where(AppDb.isAvailable).length, dec: 0)})'),
                  tooltip: 'پستهٔ امانی دیگران (فراوری امانی و امانی دریافتی)؛ در موجودی و ارزش انبار ما حساب نمی‌شود',
                  onSelected: (v) => setState(() => _showCons = v),
                ),
              ),
              const SizedBox(height: 8),
              if (!_showCons) SegmentedButton<bool>(
                segments: <ButtonSegment<bool>>[
                  ButtonSegment<bool>(
                      value: false,
                      label: Text('خریداری‌شده (${faNum(boughtAll.where(AppDb.isAvailable).length, dec: 0)})')),
                  ButtonSegment<bool>(
                      value: true,
                      label: Text('مخلوط/جداسازی (${faNum(mixedAll.where(AppDb.isAvailable).length, dec: 0)})')),
                ],
                selected: <bool>{_showMixed},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _showMixed = v.first),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<String>(
                  segments: <ButtonSegment<String>>[
                    ButtonSegment<String>(value: 'avail', label: Text('موجود (${faNum(available.length, dec: 0)})')),
                    for (final MapEntry<String, String> e in _segLabels.entries)
                      ButtonSegment<String>(value: e.key, label: Text('${e.value} (${faNum(segCount[e.key] ?? 0, dec: 0)})')),
                  ],
                  selected: <String>{_seg},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _seg = v.first),
                ),
              ),
              const SizedBox(height: 8),
            ];

            if (!_showSold) {
              double totalKg = 0, totalValue = 0, totalSmall = 0, totalLarge = 0;
              for (final l in available) {
                final rem = (l['remaining'] as num).toDouble();
                totalKg += rem;
                totalValue += rem * (l['price'] as num).toDouble();
                totalSmall += (l['small_left'] as num).toDouble();
                totalLarge += (l['large_left'] as num).toDouble();
              }
              children.add(Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    infoRow('مجموع موجودی (خالص)', '${faNum(totalKg)} کیلو'),
                    if (!_showCons && canCost) infoRow('بهای تمام‌شدهٔ موجودی', Fmt.money(totalValue)),
                    if (_showCons) infoRow('مالکیت', 'امانی دیگران — جزو موجودی و ارزش انبار ما نیست'),
                    infoRow('تعداد گونی کل', '${faNum(totalSmall + totalLarge)} عدد'),
                    infoRow('گونی کوچک', faNum(totalSmall)),
                    infoRow('گونی بزرگ', faNum(totalLarge)),
                    if (_showMixed && totalWaste > 0.0005)
                      infoRow('مجموع ضایعات ثبت‌شده', '${faNum(totalWaste)} کیلو'),
                  ]),
                ),
              ));
              children.add(const SizedBox(height: 4));
              children.add(_stockChart(context, available));
            } else {
              double soldKg = 0, soldValue = 0;
              for (final p in soldOut) {
                final w = (p['net_weight'] as num).toDouble();
                soldKg += w;
                soldValue += w * (p['price'] as num).toDouble();
              }
              children.add(Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    infoRow('تعداد لات‌های ${_segLabels[_seg] ?? ''}', '${faNum(soldOut.length, dec: 0)} لات'),
                    infoRow('مجموع وزن (خالص)', '${faNum(soldKg)} کیلو'),
                    if (!_showCons && canCost) infoRow('بهای تمام‌شدهٔ آن‌ها', Fmt.money(soldValue)),
                    if (_showMixed && totalWaste > 0.0005)
                      infoRow('مجموع ضایعات ثبت‌شده', '${faNum(totalWaste)} کیلو'),
                  ]),
                ),
              ));
            }

            children.add(Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: 'جستجو با کد پسته (مثلاً KH00012 یا MX00003)، نوع یا دسته',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ));

            if (groups.isNotEmpty) children.add(_groupGuide(context, all, groups, gf));

            if (lots.isEmpty) {
              final otherHits = q.isEmpty ? 0 : other.where(match).length;
              final otherKindHits = q.isEmpty ? 0 : otherKindItems.where(match).length;
              children.add(Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                    child: Text(q.isNotEmpty
                        ? 'نتیجه‌ای پیدا نشد'
                        : (_showSold
                            ? (_showMixed
                                ? 'هنوز هیچ مخلوط/جداسازی‌ای به‌طور کامل فروش نرفته است'
                                : 'هنوز هیچ خریدی به‌طور کامل فروش نرفته است')
                            : (_showMixed
                                ? 'هیچ مخلوط/جداسازی‌ای در انبار موجود نیست'
                                : 'هیچ جنسی در انبار موجود نیست')))),
              ));
              if (otherHits > 0) {
                children.add(OutlinedButton(
                  onPressed: () => setState(() => _seg = _showSold ? 'avail' : 'sold'),
                  child: Text(
                      '${faNum(otherHits, dec: 0)} مورد در بخش «${_showSold ? 'موجود' : 'فروش رفته'}» پیدا شد — نمایش'),
                ));
              }
              if (otherKindHits > 0) {
                children.add(OutlinedButton(
                  onPressed: () => setState(() => _showMixed = !_showMixed),
                  child: Text(
                      '${faNum(otherKindHits, dec: 0)} مورد در دستهٔ «${_showMixed ? 'خریداری‌شده' : 'مخلوط/جداسازی'}» پیدا شد — نمایش'),
                ));
              }
            } else {
              // دسته -> نوع -> بارها
              final Map<String, Map<String, List<Map<String, dynamic>>>> g = {};
              for (final l in lots) {
                g
                    .putIfAbsent(l['category_name'] as String, () => {})
                    .putIfAbsent(l['type_name'] as String, () => [])
                    .add(l);
              }
              for (final catEntry in g.entries) {
                children.add(sectionTitle(context, catEntry.key));
                for (final e in catEntry.value.entries) {
                  final sumRem =
                      e.value.fold<double>(0, (a, l) => a + (l['remaining'] as num).toDouble());
                  final sumNet =
                      e.value.fold<double>(0, (a, l) => a + (l['net_weight'] as num).toDouble());
                  children.add(Card(
                    child: ExpansionTile(
                      // هنگام جستجو نتیجه‌ها باز نمایش داده می‌شوند
                      key: PageStorageKey('${_showMixed}/${_showSold}/${catEntry.key}/${e.key}/${q.isNotEmpty}/${gf ?? ''}'),
                      initiallyExpanded: q.isNotEmpty || gf != null,
                      title: Text(e.key),
                      subtitle: Text(
                          '${faNum(_showSold ? sumNet : sumRem)} کیلو (خالص)  •  ${faNum(e.value.length, dec: 0)} بار'),
                      children: [for (final l in e.value) _coloredLotTile(context, l)],
                    ),
                  ));
                }
              }
            }
            children.add(const SizedBox(height: 72));
            return ListView(padding: const EdgeInsets.all(12), children: children);
          },
      ),
        if (_canCartex) const LotCartexView() else const SizedBox.shrink(),
      ]),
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
                label: Text('${_groupLabel(all, g.key)} · ${faNum(g.count, dec: 0)} لات',
                    style: const TextStyle(fontSize: 12)),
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

  /// T3b: نوار رنگی ۴px سمت راست (start در RTL) + پس‌زمینهٔ ملایم (آلفا ≈ ۱۲٪)؛ لات بدون گروه = همان کارت ساده.
  Widget _coloredLotTile(BuildContext context, Map<String, dynamic> l) {
    final key = (l['mix_group'] as num?)?.toInt();
    final tile = _lotTile(context, l);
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

  Widget _lotTile(BuildContext context, Map<String, dynamic> l) {
    final int mixKind = ((l['is_mix'] as num?) ?? 0).toInt(); // 0 buy, 1 mix, 2 separation output
    final isMix = mixKind == 1 || mixKind == 2; // v82: امانی (۳) مخلوط نیست
    final isSep = mixKind == 2;
    final net = (l['net_weight'] as num).toDouble();
    final rem = (l['remaining'] as num).toDouble();
    final soldW = net - rem < 0 ? 0.0 : net - rem;
    final codes = ((l['in_mix_codes'] as List?) ?? const []).cast<String>();
    final sold = ((l['remaining'] as num?) ?? 0).toDouble() <= 1e-6; // v83: تمام‌شده (خروج واقعی در خط بعد)
    final double soldKg = ((l['sold_kg'] as num?) ?? 0).toDouble(), koutKg = ((l['kout_kg'] as num?) ?? 0).toDouble();
    final double otherKg = (net - rem - soldKg - koutKg) > 1e-3 ? net - rem - soldKg - koutKg : 0; // فراوری، شکست، برگشت، امانی و…
    final lines = <String>[
      'کد پسته: ${l['code'] ?? '-'}',
      if (mixKind == 3)
        'امانی ${(l['seller'] ?? '').toString().isEmpty ? '' : '(${l['seller']}) '}از ${jalaliDate(l['date'] as String)}'
      else if (StaffPerms.I.canPriceIn('stock') /* v87 */)
        '${mixKind == 0 ? 'خرید' : 'ساخت'} ${jalaliDate(l['date'] as String)}  •  بهای تمام‌شدهٔ هر کیلو ${Fmt.money(l['price'] as num, label: false)}'
            '${rem > 1e-6 ? '  •  ارزش مانده ${Fmt.money(rem * (l['price'] as num).toDouble(), label: false)}' : ''}'
      else
        '${mixKind == 0 ? 'خرید' : 'ساخت'} ${jalaliDate(l['date'] as String)}',
      if (soldW > 1e-6)
        'خروج از ${faNum(net)} کیلو: ${<String>[
          if (soldKg > 1e-6) 'فروش ${faNum(soldKg)}',
          if (koutKg > 1e-6) 'کوت ${faNum(koutKg)}',
          if (otherKg > 1e-6) 'فراوری/سایر ${faNum(otherKg)}',
        ].join('  •  ')} کیلو',
      if (codes.isNotEmpty)
        '🔀 ${rem <= 1e-6 ? 'کل موجودی آن' : 'بخشی از آن'} داخل مخلوط/جداسازی ${codes.join('، ')} است (هنوز کامل فروش نرفته)',
      if (isMix && ((l['waste'] as num?) ?? 0) > 0.0005) 'ضایعات/خاک: ${faNum(l['waste'] as num)} کیلو',
      if (isMix && ((l['waste'] as num?) ?? 0) < -0.0005) 'زیادبود وزن: ${faNum(-(l['waste'] as num))} کیلو', // v100
      if (!sold)
        'گونی مانده: کوچک ${faNum(l['small_left'] as num)} / بزرگ ${faNum(l['large_left'] as num)}'
            '${l['ounce'] != null ? '  •  انس ${faNum(l['ounce'] as num)}' : ''}'
            '${l['gram'] != null ? '  •  گرم ${faNum(l['gram'] as num)}' : ''}',
    ];
    return ListTile(
      dense: true,
      onTap: isMix ? () => (isSep ? showSeparationLotSheet(context, l) : _showMixDetails(context, l)) : null,
      leading: isMix
          ? Tooltip(
              message: isSep ? 'محصول جداسازی / کارگاه / فراوری — ردیابی با «مسیر پسته»' : 'مخلوط/جداسازی — از جنس‌های خودِ انبار ساخته شده',
              child: Icon(isSep ? Icons.call_split : Icons.merge_type))
          : null,
      title: Text(sold
          ? '${faNum(net)} کیلو (خالص)  •  ${_segLabels[_exitOf(l)] ?? 'کوت‌ریزی‌شده'}${isMix ? (isSep ? '  •  محصول فراوری/جداسازی' : '  •  مخلوط/کوت') : ''}'
          : '${faNum(rem)} کیلو (خالص) مانده${isMix ? (isSep ? '  •  محصول فراوری/جداسازی' : '  •  مخلوط/کوت') : ''}'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(lines.join('\n')),
          if (l['mix_group'] is num)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: groupColor((l['mix_group'] as num).toInt()).withAlpha(45),
                  border: Border.all(color: groupColor((l['mix_group'] as num).toInt()).withAlpha(160)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('مخلوط #${faNum(l['mix_group'] as num, dec: 0)}',
                    style: TextStyle(fontSize: 11, color: groupColor((l['mix_group'] as num).toInt()))),
              ),
            ),
          // S01: انبار / درجه‌بندی اونس (بارِ بدون انبار = انبار پیش‌فرض)
          FutureBuilder<String>(
            future: StockLookup.lotLabel(l),
            builder: (BuildContext c, AsyncSnapshot<String> snap) {
              final t = snap.data ?? '';
              return t.isEmpty ? const SizedBox.shrink() : Text(t, style: const TextStyle(color: Colors.black54));
            },
          ),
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
      isThreeLine: lines.length >= 3,
    );
  }
}
