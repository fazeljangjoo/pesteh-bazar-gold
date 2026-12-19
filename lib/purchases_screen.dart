import 'package:flutter/material.dart';
import 'guide.dart';
import 'fmt.dart' show Fmt;

import 'db.dart';
import 'doc_drafts.dart' show DraftsScreen;
import 'list_filter.dart';
import 'live_query.dart';
import 'license_service.dart';
import 'perms.dart' show StaffPerms;
import 'purchase_form.dart';
import 'code_kind.dart' show groupColor; // v86: رنگ گروه کوت
import 'stock_inproc.dart' show InProcLoader, InProcTag; // v102: لات‌های داخل فراوری باز (همان منطق صفحهٔ انبار)
import 'utils.dart';

/// v117: ردیف‌های فهرست خرید با کیلوی فروش/کوت/فراوری و گروه کوت (همان داده‌ای که فهرست خرید نشان می‌دهد).
Future<List<Map<String, dynamic>>> loadPurchaseListRows() => _PurchasesScreenState._loadRows();

/// v117: همان ردیف فشردهٔ فهرست خرید — هم‌رنگ برای هر کوت با برچسب «کوت ریزی شده»، و برچسب «فراوری شده» / «فروخته شده».
/// [p] باید از [loadPurchaseListRows] آمده باشد. [priced] = نمایش فی (کارمند بدون دسترسی قیمت ⇒ false). لمس ⇒ جزئیات خرید (فقط‌خواندنی).
class PurchaseListRow extends StatelessWidget {
  const PurchaseListRow({super.key, required this.p, required this.priced});
  final Map<String, dynamic> p;
  final bool priced;

  @override
  Widget build(BuildContext context) =>
      _PurchasesScreenState._row(context, p, priced, () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PurchaseForm(existing: p, locked: true))));
}

class PurchasesScreen extends StatefulWidget {
  /// اگر از اسکن آمده باشیم، جزئیات همین کد یک‌بار باز می‌شود
  const PurchasesScreen({super.key, this.openCode});

  final String? openCode;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

/// v102: فهرست خرید یک برگه شد (برگهٔ «کوت و فراوری» حذف شد). خریدهای یک کوت هم‌رنگ‌اند و برچسب «کوت ریزی شده» دارند؛
/// خریدهای فراوری‌شده و فروخته‌شده فقط برچسب می‌گیرند (بدون رنگ). ردیف‌ها فشرده‌اند و ترتیب انتخابی ذخیره می‌شود.
class _PurchasesScreenState extends State<PurchasesScreen> {
  static const String _kList = 'purchases'; // v102: کلید ذخیرهٔ ترتیب
  String _query = '';
  bool _openedCode = false;
  // پیش‌فرض: سال پسته‌ای جاری (۱ مهر تا ۳۱ شهریور سال بعد)، جدیدترین اول
  DocListFilter _filter = DocListFilter.defaults();
  // v86: فیلتر فروخته‌شده (همه / بدون فروخته‌شده / فقط فروخته‌شده) + «کوت‌های هم‌گروه کنار هم»
  String _soldMode = 'hide';
  bool _groupMix = false;
  // v87: نام‌های ساده: موجود / فروخته‌شده / همه

  @override
  void initState() {
    super.initState();
    _restoreOrder();
  }

  /// v102: ترتیب ذخیره‌شده (جدید/قدیم و ترتیب کوت‌ها) بعد از بازکردن دوبارهٔ برنامه.
  Future<void> _restoreOrder() async {
    final bool? newest = await DocListFilter.savedOrder(_kList);
    final String? grp = await DocListFilter.savedPref(_kList, 'group');
    if (!mounted || (newest == null && grp == null)) return;
    setState(() {
      if (newest != null) _filter = _filter.withOrder(newest);
      if (grp != null) _groupMix = grp == 'together';
    });
  }

  Future<List<Map<String, dynamic>>> _load() => loadPurchaseListRows(); // v117: مشترک با گزارش خریدها

  /// v86: خریدها + کیلوی فروش/کوت/برگشت + گروه کوت ⇒ «کوت‌ریزی یا فراوری‌شده» = بخشی از وزن به کوت رفته یا (خالص − مانده − فروش − کوت − برگشت) به فراوری.
  static Future<List<Map<String, dynamic>>> _loadRows() async {
    final List<Map<String, dynamic>> rows = await AppDb.I.purchases();
    final d = await AppDb.I.db;
    Future<Map<int, double>> sum(String sql) async {
      try {
        return <int, double>{
          for (final Map<String, Object?> r in await d.rawQuery(sql))
            if (r['id'] is num) (r['id'] as num).toInt(): ((r['kg'] as num?) ?? 0).toDouble(),
        };
      } catch (_) {
        return <int, double>{};
      }
    }

    final Map<int, double> sold = await sum('SELECT purchase_id AS id, SUM(weight) AS kg FROM sale_items GROUP BY purchase_id');
    final Map<int, double> kout = await sum('SELECT source_purchase_id AS id, SUM(weight) AS kg FROM mix_sources GROUP BY source_purchase_id');
    final Map<int, double> ret = await sum('SELECT lot_id AS id, SUM(kg) AS kg FROM purchase_return_items GROUP BY lot_id');
    final Map<int, int?> groups = await AppDb.I.mixGroupKeyMap();
    final inProc = InProcLoader.last; // v102: آخرین نتیجهٔ صفحهٔ انبار (بدون درخواست شبکه)
    return <Map<String, dynamic>>[
      for (final Map<String, dynamic> r in rows)
        () {
          final int id = (r['id'] as num).toInt();
          final double net = ((r['net_weight'] as num?) ?? 0).toDouble(), rem = ((r['remaining'] as num?) ?? 0).toDouble();
          final bool held = ((r['stock_hold'] as num?) ?? 0).toInt() == 1; // v89: بی‌فی ⇒ هنوز در موجودی نیست (مصرفی هم ندارد)
          final double k = kout[id] ?? 0, proc = held ? 0.0 : net - rem - (sold[id] ?? 0) - k - (ret[id] ?? 0);
          // v102: «فراوری شده» = وزنی به فراوری رفته (باز یا تمام‌شده) یا لات در سفارش فراوری/برون‌سپاری باز است
          final bool processed = proc > 1e-3 || inProc.of(id).any((InProcTag t) => t.direction != 'mix');
          return <String, dynamic>{...r, 'sold_kg': sold[id] ?? 0.0, 'kout_kg': k, 'proc_kg': proc > 1e-3 ? proc : 0.0, 'processed': processed, 'used': k > 1e-6 || processed, 'mix_group': k > 1e-6 ? groups[id] : null};
        }(),
    ];
  }

  bool _soldOk(Map<String, dynamic> p) => _soldMode == 'all' || (_soldMode == 'only' ? _isSold(p) : !_isSold(p));

  /// v86: «کوت‌های هم‌گروه کنار هم»: ترتیب فیلتر حفظ می‌شود؛ هر گروه کوت در جای اولین عضوش کنار هم می‌آید.
  static List<Map<String, dynamic>> _grouped(List<Map<String, dynamic>> list) {
    final Map<int, List<Map<String, dynamic>>> byG = <int, List<Map<String, dynamic>>>{};
    for (final Map<String, dynamic> p in list) {
      final int? g = (p['mix_group'] as num?)?.toInt();
      if (g != null) byG.putIfAbsent(g, () => <Map<String, dynamic>>[]).add(p);
    }
    final Set<int> done = <int>{};
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (final Map<String, dynamic> p in list) {
      final int? g = (p['mix_group'] as num?)?.toInt();
      if (g == null) {
        out.add(p);
      } else if (done.add(g)) {
        out.addAll(byG[g]!);
      }
    }
    return out;
  }

  /// v91 p3: جزئیات = همان فرم ثبت خرید به حالت قفل (فقط‌خواندنی)؛ «ویرایش» همه را باز می‌کند و همهٔ کارهای سند
  /// (پرداخت، کارتکس، باسکول، بارنامه، فاکتور، دلال، برگشت، سند اصلاحی، حذف) پایین همان فرم است.
  void _details(BuildContext context, Map<String, dynamic> p) {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PurchaseForm(existing: p, locked: true)));
  }

  /// یکسان‌سازی «ي/ك» عربی و «ی/ک» فارسی برای جستجو
  static String _norm(String s) => toEnDigits(s.replaceAll('ي', 'ی').replaceAll('ك', 'ک')).trim().toLowerCase();

  /// مثل وب: «فروخته‌شده» فقط وقتی است که وزنی از خودش نمانده باشد و مقداری از آن هم
  /// داخل مخلوطِ فروش‌نرفته نباشد.
  // v87: «فروخته‌شده» فقط وقتی واقعاً فروش ثبت شده (sale_items) و چیزی از آن نمانده؛ لاتِ تمام‌شده در فراوری/کوت «فروخته‌شده» نیست.
  static double _soldKg(Map<String, dynamic> p) => ((p['sold_kg'] as num?) ?? 0).toDouble();
  static bool _isSold(Map<String, dynamic> p) => _soldKg(p) > 1e-6 && !AppDb.isAvailable(p);

  /// وضعیت کارت: مانده / تمام‌شده (فروش، فراوری و کوت با برچسب جدا نشان داده می‌شوند — v102).
  static String _statusText(Map<String, dynamic> p) {
    if (((p['stock_hold'] as num?) ?? 0).toInt() == 1) return '⏳ منتظر فی — هنوز وارد موجودی نشده'; // v89
    if (AppDb.isAvailable(p)) return 'مانده ${faNum(p['remaining'] as num)} کیلو';
    return 'تمام‌شده';
  }

  static String _inMixText(Map<String, dynamic> p) {
    final codes = ((p['in_mix_codes'] as List?) ?? const []).cast<String>();
    if (codes.isEmpty) return '';
    final rem = (p['remaining'] as num).toDouble();
    return '🔀 ${rem <= 1e-6 ? 'کل' : 'بخشی'} داخل مخلوط ${codes.join('، ')}';
  }

  /// v102: برچسب کوچک کنار ردیف. [color] = رنگ گروه کوت؛ null = بی‌رنگ (فقط حاشیه). متن همیشه با رنگ متن تم ⇒ در تم روشن و تیره خواناست.
  static Widget _tag(BuildContext context, String text, {Color? color}) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsetsDirectional.only(end: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color?.withAlpha(70),
        border: Border.all(color: color ?? cs.outline),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, height: 1.3, color: color == null ? cs.onSurfaceVariant : cs.onSurface)),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> p, bool priced) => _row(context, p, priced, () => _details(context, p));

  /// v117: ردیف فشرده و رنگی فهرست خرید (مشترک با گزارش خریدها؛ [PurchaseListRow]).
  static Widget _row(BuildContext context, Map<String, dynamic> p, bool priced, VoidCallback onTap) {
    final hasPhoto = ((p['has_photo'] as num?) ?? 0) == 1;
    final int? g = (p['mix_group'] as num?)?.toInt(); // v86: خریدهایی که با هم کوت شده‌اند هم‌رنگ‌اند
    final double koutKg = ((p['kout_kg'] as num?) ?? 0).toDouble(), procKg = ((p['proc_kg'] as num?) ?? 0).toDouble();
    final String seller = (p['seller'] ?? '').toString().trim();
    final TextStyle? small = Theme.of(context).textTheme.bodySmall;
    // v102: جزئیات پسته در همان خط اول، بعد از نام فروشنده
    final String head = '  •  ${p['category_name']} - ${p['type_name']}  •  کد ${p['code'] ?? '-'}\u200F' // v121: RLM بعد از کد لاتین ⇒ ترتیب کد/تاریخ/وزن در متن راست‌به‌چپ جابه‌جا نشود
        '  •  ${jalaliDate(p['date'] as String)}  •  ${faNum(p['net_weight'] as num)} کیلو';
    final List<String> info = <String>[
      _statusText(p),
      if (priced)
        'فی ${Fmt.money((p['price'] as num?) ?? 0)}'
            '${(p['ccy'] ?? '').toString().isNotEmpty && p['ccy'] != 'IRT' ? ' [${faCcy('${p['ccy']}', (p['price_ccy'] as num?) ?? 0, dec: 2)}]' : ''}' // v91 p5: فی به ارز سند
            '${LicenseService.I.isFx.value && p['price_usd'] != null ? ' (${faUsd(p['price_usd'] as num, dec: 3)})' : ''}',
      if (_soldKg(p) > 1e-6) 'فروش ${faNum(_soldKg(p))}',
      if (koutKg > 1e-6) 'کوت ${faNum(koutKg)}${g == null ? '' : ' (#${faNum(g, dec: 0)})'}',
      if (procKg > 1e-3) 'فراوری ${faNum(procKg)}',
      if (_inMixText(p).isNotEmpty) _inMixText(p),
    ];
    final List<Widget> tags = <Widget>[
      if (koutKg > 1e-6) _tag(context, 'کوت ریزی شده', color: g == null ? null : groupColor(g)),
      if (p['processed'] == true) _tag(context, 'فراوری شده'),
      if (_isSold(p)) _tag(context, 'فروخته شده'),
    ];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      color: g == null ? null : groupColor(g).withAlpha(28),
      shape: g == null ? null : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: groupColor(g).withAlpha(170), width: 1.5)),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsetsDirectional.only(start: 10, end: 6),
        minLeadingWidth: 0,
        onTap: onTap,
        leading: CircleAvatar(radius: 16, child: Icon(hasPhoto ? Icons.photo_camera_outlined : Icons.grass, size: 18)),
        title: Text.rich(
          TextSpan(children: <InlineSpan>[
            TextSpan(text: seller.isEmpty ? '—' : seller, style: const TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(text: head),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text.rich(
          TextSpan(children: <InlineSpan>[
            for (final Widget t in tags) WidgetSpan(alignment: PlaceholderAlignment.middle, child: t),
            TextSpan(text: info.join('  •  ')),
          ]),
          style: small,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_left, size: 20), // v91 p3: کارها در پایین فرم جزئیات
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool priced = StaffPerms.I.canPriceIn('purchases'); // v102: کارمند بدون دسترسی قیمت، فی نمی‌بیند
    return Scaffold(
      appBar: AppBar(
        title: const Text('خرید'),
        actions: <Widget>[
          IconButton(
            tooltip: 'پیش‌نویس‌ها', // v87: پیش‌نویس همیشه در دسترس
            icon: const Icon(Icons.edit_note),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DraftsScreen(docType: 'purchase'))),
          ),
          const GuideButton('purchases'),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseForm())),
        icon: const Icon(Icons.add),
        label: const Text('خرید جدید'),
      ),
      body: LiveQuery<List<Map<String, dynamic>>>(
        tab: 1,
        load: _load, // v86
        builder: (context, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final all = s.data!;
          // اسکن موفق: جزئیات همان پسته یک‌بار باز شود
          if (widget.openCode != null && !_openedCode) {
            _openedCode = true;
            final hit = all.where((p) => p['code'] == widget.openCode).toList();
            if (hit.isNotEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _details(context, hit.first);
              });
            }
          }
          final q = _norm(_query);
          final byText = q.isEmpty
              ? all
              : all.where((p) => _norm('${p['code']} ${p['category_name']} ${p['type_name']} ${p['seller'] ?? ''}').contains(q)).toList();
          final filtered = _filter.apply(byText); // بازهٔ تاریخ + ترتیب
          final narrowed = (!_filter.isAll && all.isNotEmpty) || _soldMode != 'all';
          final list0 = filtered.where(_soldOk).toList();
          final list = _groupMix ? _grouped(list0) : list0; // v102: یک فهرست برای همهٔ خریدها
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: 'جستجو با کد، دسته، نوع یا فروشنده',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
              child: DocListFilterBar(
                value: _filter,
                onChanged: (f) {
                  if (f.newestFirst != _filter.newestFirst) DocListFilter.saveOrder(_kList, f.newestFirst); // v102
                  setState(() => _filter = f);
                },
                shown: list.length,
                total: all.length,
                // v87: وضعیت فروش و ترتیب کوت‌ها داخل «فیلتر و ترتیب» (نه بالای صفحه)
                extras: [
                  DocFilterExtra(key: 'sold', title: 'نمایش', options: const {'hide': 'فروش‌نرفته', 'only': 'فروخته‌شده', 'all': 'همه'}, value: _soldMode),
                  DocFilterExtra(key: 'group', title: 'ترتیب کوت‌ها', options: const {'date': 'طبق تاریخ', 'together': 'هم‌گروه‌ها کنار هم'}, value: _groupMix ? 'together' : 'date'),
                ],
                onExtras: (m) {
                  final bool together = m['group'] == 'together';
                  if (together != _groupMix) DocListFilter.savePref(_kList, 'group', together ? 'together' : 'date'); // v102
                  setState(() {
                    _soldMode = m['sold'] ?? _soldMode;
                    _groupMix = together;
                  });
                },
              ),
            ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(_query.trim().isEmpty && !narrowed
                          ? 'خریدی نیست'
                          : (_soldMode == 'only' && _query.trim().isEmpty ? 'خرید فروخته‌شده‌ای نیست' : 'نتیجه‌ای پیدا نشد')))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                      itemCount: list.length,
                      itemBuilder: (context, i) => _card(context, list[i], priced),
                    ),
            ),
          ]);
        },
      ),
    );
  }
}
