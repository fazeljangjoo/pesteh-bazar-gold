// v101 — لات‌های «در فرایند» برای صفحهٔ انبار (فایل مشترک اندروید و ویندوز).
// ورودی سفارش فراوری/برون‌سپاری روی سرور همان روز ثبت از مانده کم می‌شود (proc_out)، ولی از نظر کاربر تا وقتی
// خروجی‌ها ثبت و فرایند تمام نشده هنوز «در انبار، در فرایند …» است. این فایل سفارش‌های باز را از سرور
// (processing.list + processing.get هر سفارش باز؛ بدون تغییر سرور) یا از کش آفلاین می‌خواند و برای هر لات برچسب مرحله می‌سازد.
// ورودی‌های کوتِ باز (کوت مرحله‌ای در جریان) هم از جدول محلی mix_sources برچسب «در حال کوت‌ریزی» می‌گیرند.
import 'db.dart';
import 'perms.dart' show StaffPerms;
import 'processing_ui.dart' show ProcessingStore, kProcInternal, kProcPaid, kProcReceived;
import 'returns_ui.dart' show ReturnsHelp;
import 'warehouse_ui.dart' show StockApi;
import 'workshop_calc.dart' show kWsOpLabels;

/// یک برچسب «در فرایند» روی یک لات.
class InProcTag {
  final int orderId; // 0 = کوت باز (محلی)
  final String direction; // paid | internal | received | mix
  final String step; // نام مرحله (شکست، آبخندان، سورت، …)
  final String party; // فراوری‌کننده (برون‌سپاری) / صاحب کالا
  final String date; // تاریخ شروع (ISO)
  final double kg;
  final String ref; // کد کوت باز یا شمارهٔ قبض
  const InProcTag({required this.orderId, required this.direction, required this.step, this.party = '', this.date = '', required this.kg, this.ref = ''});

  /// لات نزد فراوری‌کنندهٔ بیرونی است ⇒ «انبار برون‌سپاری».
  bool get outsourced => direction == kProcPaid;

  /// متن برچسب: «در فرایند شکست»، «برون‌سپاری: آبخندان»، «در حال کوت‌ریزی».
  String get label {
    if (direction == 'mix') return 'در حال کوت‌ریزی';
    if (outsourced) return step.isEmpty ? 'برون‌سپاری' : 'برون‌سپاری: $step';
    return step.isEmpty ? 'در فرایند فراوری' : 'در فرایند $step';
  }
}

/// نتیجهٔ بارگذاری: برچسب‌های هر لات + آیا از کش آفلاین آمده.
class InProcData {
  final Map<int, List<InProcTag>> byLot;
  final bool offline;
  const InProcData(this.byLot, {this.offline = false});
  static const InProcData empty = InProcData(<int, List<InProcTag>>{});

  List<InProcTag> of(int lotId) => byLot[lotId] ?? const <InProcTag>[];
  double kgOf(int lotId, {bool? outsourced}) =>
      of(lotId).where((InProcTag t) => outsourced == null || t.outsourced == outsourced).fold<double>(0, (double s, InProcTag t) => s + t.kg);
}

/// نام مرحله: نوع عملیات (شکست/آبخندان/سورت) یا نوع خدمت برون‌سپاری قدیمی.
String inProcStep(Map<String, dynamic> o) {
  final String op = '${o['op_type'] ?? ''}';
  if (op == 'production') {
    final String k = '${o['prod_kind'] ?? ''}'.trim();
    return k.isEmpty ? 'سورت' : 'سورت ($k)';
  }
  if (kWsOpLabels.containsKey(op)) return kWsOpLabels[op]!;
  const Map<String, String> services = <String, String>{
    'hulling': 'پوست‌گیری',
    'drying': 'خشک‌کردن',
    'sorting': 'سورت',
    'splitting': 'مغزگیری',
  };
  return services['${o['service'] ?? ''}'] ?? '';
}

bool _isOpen(Map<String, dynamic> o) {
  final String s = '${o['status'] ?? ''}';
  final String d = '${o['direction'] ?? ''}';
  if (d == kProcInternal) return s == 'open';
  return (d == kProcPaid || d == kProcReceived) && s == 'in_progress';
}

class InProcLoader {
  InProcLoader._();
  static InProcData? _last;
  static DateTime? _at;

  /// آخرین نتیجهٔ حافظه (برای نمایش فوری هنگام بازگشت به صفحه).
  static InProcData get last => _last ?? InProcData.empty;

  /// سفارش‌های باز فراوری + کوت‌های باز. [force] = نادیده‌گرفتن حافظهٔ ۶۰ ثانیه‌ای.
  static Future<InProcData> load({bool force = false}) async {
    if (!force && _last != null && _at != null && DateTime.now().difference(_at!) < const Duration(seconds: 60)) return _last!;
    final Map<int, List<InProcTag>> by = <int, List<InProcTag>>{};
    bool offline = false;
    // ۱) کوت مرحله‌ای باز: ورودی‌ها از جدول محلی
    try {
      final d = await AppDb.I.db;
      for (final Map<String, Object?> r in await d.rawQuery('''
          SELECT ms.source_purchase_id AS src, SUM(ms.weight) AS kg, m.code AS code, MIN(m.date) AS date
          FROM mix_sources ms JOIN purchases m ON m.id = ms.mix_purchase_id
          WHERE m.mix_status = 'open' GROUP BY ms.source_purchase_id, m.id''')) {
        if (r['src'] is! num) continue;
        by.putIfAbsent((r['src'] as num).toInt(), () => <InProcTag>[]).add(InProcTag(
              orderId: 0, direction: 'mix', step: 'کوت‌ریزی', kg: ((r['kg'] as num?) ?? 0).toDouble(), ref: '${r['code'] ?? ''}', date: '${r['date'] ?? ''}'));
      }
    } catch (_) {}
    // ۲) سفارش‌های باز فراوری (برون‌سپاری، کارگاه داخلی، امانی) — فقط با مجوز دیدن انبار (همان مجوز processing.list سرور)
    if (StaffPerms.I.can('stock.view')) {
      List<Map<String, dynamic>> items;
      try {
        items = ReturnsHelp.maps((await StockApi.call('processing.list'))['items']);
        await ProcessingStore.cacheList(items);
      } catch (_) {
        offline = true;
        items = await ProcessingStore.cachedList();
      }
      final List<Map<String, dynamic>> open = items.where(_isOpen).take(80).toList();
      for (final Map<String, dynamic> o in open) {
        final int id = ReturnsHelp.d(o['id']).toInt();
        if (id <= 0) continue;
        Map<String, dynamic>? det;
        if (!offline) {
          try {
            det = await StockApi.call('processing.get', <String, dynamic>{'id': id});
            await ProcessingStore.cacheDetail('id$id', det);
          } catch (_) {
            det = null;
          }
        }
        det ??= await ProcessingStore.cachedDetail('id$id');
        if (det == null) continue;
        final String step = inProcStep(<String, dynamic>{...o, ...det});
        final String rno = '${det['receipt_no'] ?? o['receipt_no'] ?? ''}'.trim();
        for (final Map<String, dynamic> i in ReturnsHelp.maps(det['inputs'])) {
          final int lot = ReturnsHelp.d(i['lot_id']).toInt();
          final double kg = ReturnsHelp.d(i['kg']);
          if (lot <= 0 || kg <= 1e-6) continue;
          by.putIfAbsent(lot, () => <InProcTag>[]).add(InProcTag(
                orderId: id, direction: '${o['direction']}', step: step, party: '${o['party'] ?? ''}', date: '${o['date'] ?? ''}', kg: kg, ref: rno));
        }
      }
    }
    _last = InProcData(by, offline: offline);
    _at = DateTime.now();
    return _last!;
  }
}
