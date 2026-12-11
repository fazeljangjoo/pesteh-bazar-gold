// v110: «دلال و کمیسیون» + کارگری/حمل در بهای تمام‌شدهٔ هر کیلو — توابع خالص (بدون دیتابیس/UI) که فرم‌ها، آینهٔ محلی و آزمون‌ها مشترک دارند.
//
// قواعد (آینهٔ سرور):
// * کمیسیون فی خرید/فروش را عوض نمی‌کند؛ فقط به هزینهٔ ما اضافه می‌شود (brokers.php pb_broker_calc، payer = us).
// * بهای هر کیلوی لات خرید = فی + کمیسیون خرید ÷ وزن + (کارگری + حمل) ÷ وزن  (PB_BROKER_COST_SQL / pb_pl_lot).
//   لات کوت/جداسازی/فراوری: همان فی ذخیره‌شده (سرور هزینه‌های مبدأ را داخل فی گذاشته است).
// * فروش: بهای کامل هر کیلو = بهای هر کیلوی لات + کمیسیون فروش هر کیلو + (کارگری + حمل + باسکولِ سهم ما) ÷ وزن فروش؛
//   سود هر کیلو = فی فروش − بهای کامل. در حسابداری، هزینه‌های فروش در حساب‌های هزینهٔ فروش (۵۲۰۲-۵۲۰۴) و
//   بهای لات در «بهای تمام‌شدهٔ کالای فروش‌رفته» می‌نشیند؛ جمع هر دو همین «بهای کامل» است.

/// مبلغ کمیسیون (عدد صحیح، واحد ذخیره) — همان pb_broker_calc سرور.
int brokerCalc(String basis, double value, double kg, double price) {
  if (basis == 'percent') return (kg * price * value / 100.0).round();
  if (basis == 'per_kg') return (kg * value).round();
  return value.round();
}

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

class BrokerCost {
  BrokerCost._();

  /// کمیسیون به حساب ما (payer = us) از ستون‌های یک ردیف خرید/فروش؛ ۰ وقتی دلال ندارد یا طرف مقابل می‌پردازد.
  static double usAmount(Map<String, dynamic> row) {
    final String payer = '${row['broker_payer'] ?? ''}';
    if (payer != 'us') return 0;
    return _d(row['broker_amount']);
  }

  /// کمیسیون هر کیلو (به حساب ما) از ردیف ذخیره‌شده؛ برای دلالِ «هر کیلو» همان مقدار، برای بقیه مبلغ ÷ وزن.
  static double perKgOf(Map<String, dynamic> row) {
    if ('${row['broker_payer'] ?? ''}' != 'us') return 0;
    if ('${row['broker_basis'] ?? ''}' == 'per_kg') return _d(row['broker_value']);
    final double net = _d(row['net_weight']);
    return net > 0 ? _d(row['broker_amount']) / net : 0;
  }

  /// آیا ردیف دلال دارد؟ (نام یا مبلغ)
  static bool has(Map<String, dynamic> row) => '${row['broker_name'] ?? ''}'.trim().isNotEmpty || (row['broker_basis'] != null && row['broker_basis'] != '');

  /// ستون‌های محلی دلال از دادهٔ فرم ([src] با کلیدهای broker_name / broker_value / broker_basis / broker_payer).
  /// نام خالی ⇒ همهٔ ستون‌ها null (بدون دلال). مبلغ مثل سرور از وزن خالص و فی همین سند حساب می‌شود.
  static Map<String, dynamic> localCols(Map<String, dynamic> src, double net, double price) {
    final String name = '${src['broker_name'] ?? ''}'.trim();
    if (name.isEmpty) {
      return <String, dynamic>{'broker_name': null, 'broker_basis': null, 'broker_value': null, 'broker_amount': null, 'broker_payer': null};
    }
    final String basis = (src['broker_basis'] is String && (src['broker_basis'] as String).isNotEmpty) ? src['broker_basis'] as String : 'per_kg';
    final String payer = (src['broker_payer'] is String && (src['broker_payer'] as String).isNotEmpty) ? src['broker_payer'] as String : 'us';
    final double value = _d(src['broker_value']);
    return <String, dynamic>{
      'broker_name': name.length > 100 ? name.substring(0, 100) : name,
      'broker_basis': basis,
      'broker_value': value,
      'broker_amount': brokerCalc(basis, value, net, price).toDouble(),
      'broker_payer': payer,
    };
  }

  /// کلیدهای payload سرور (فقط وقتی فرم بخش دلال را تغییر داده است). نام خالی ⇒ '' = حذف دلال روی سرور.
  static Map<String, dynamic> payload(Map<String, dynamic> cols) {
    final Object? name = cols['broker_name'];
    if (name == null || '$name'.trim().isEmpty) return <String, dynamic>{'broker_name': ''};
    return <String, dynamic>{
      'broker_name': name,
      'broker_basis': cols['broker_basis'] ?? 'per_kg',
      'broker_value': cols['broker_value'] ?? 0,
      'broker_payer': cols['broker_payer'] ?? 'us',
    };
  }

  /// بهای تمام‌شدهٔ هر کیلوی یک لات (null = نامعلوم، مثل کالای امانی).
  /// لات خرید عادی: فی + کمیسیون خرید ÷ وزن + (کارگری + حمل) ÷ وزن. لات کوت/جداسازی/فراوری: فی ذخیره‌شده.
  static double? lotCostPerKg(Map<String, dynamic> lot) {
    final int kind = (lot['is_mix'] as num?)?.toInt() ?? 0;
    final double price = _d(lot['price']);
    if (kind == 3) return null; // امانی: بها از قرارداد امانی (نه دفتر ما)
    if (kind != 0) return price;
    final double net = _d(lot['net_weight']);
    if (net <= 0) return null;
    // v124: باسکولِ به عهدهٔ ما + و تخفیف خرید − (روش کتاب، = kLotCostSql)
    final double weigh = '${lot['side_cost_payer'] ?? ''}' == 'party' ? 0 : _d(lot['weighbridge_cost']);
    return price + (usAmount(lot) + _d(lot['labor_cost']) + _d(lot['transport_cost']) + weigh - _d(lot['discount_amount'])) / net;
  }

  /// پیش‌نمایش فرم خرید: بهای هر کیلو با مقادیر فعلی فرم (کمیسیون هر کیلو مستقیم).
  static double purchasePreview({required double price, required double net, double labor = 0, double transport = 0, double commissionPerKg = 0}) {
    if (net <= 0) return price + commissionPerKg;
    return price + commissionPerKg + (labor + transport) / net;
  }
}

/// ریز بهای فروش برای نمایش در فرم فروش (مالک و کارکنِ دارای دسترسی قیمت).
class SaleCostBreakdown {
  final double kg;
  final double? purchaseCostPerKg; // بهای خرید هر کیلوی پستهٔ فروخته‌شده (null = نامعلوم)
  final double commissionPerKg; // کمیسیون دلال فروش هر کیلو (به حساب ما)
  final double laborTransportPerKg; // (کارگری + حمل + باسکولِ سهم ما) ÷ وزن فروش
  final double salePricePerKg;

  const SaleCostBreakdown({required this.kg, required this.purchaseCostPerKg, required this.commissionPerKg, required this.laborTransportPerKg, required this.salePricePerKg});

  /// [lotCostPerKg] از [BrokerCost.lotCostPerKg]. [weighbridgeOurs] = هزینهٔ باسکول وقتی بر عهدهٔ ماست (سرور pb_pl_weigh_own).
  factory SaleCostBreakdown.compute({
    required double kg,
    required double? lotCostPerKg,
    required double salePricePerKg,
    double commissionPerKg = 0,
    double labor = 0,
    double transport = 0,
    double weighbridgeOurs = 0,
  }) {
    final double lt = kg > 0 ? (labor + transport + weighbridgeOurs) / kg : 0;
    return SaleCostBreakdown(kg: kg, purchaseCostPerKg: lotCostPerKg, commissionPerKg: commissionPerKg, laborTransportPerKg: lt, salePricePerKg: salePricePerKg);
  }

  bool get known => purchaseCostPerKg != null;

  /// بهای کامل هر کیلو = خرید + کمیسیون + کارگری/حمل
  double? get totalCostPerKg => purchaseCostPerKg == null ? null : purchaseCostPerKg! + commissionPerKg + laborTransportPerKg;

  /// سود هر کیلو = فی فروش − بهای کامل
  double? get profitPerKg => totalCostPerKg == null ? null : salePricePerKg - totalCostPerKg!;

  double? get totalProfit => profitPerKg == null ? null : profitPerKg! * kg;

  /// درصد سود نسبت به فروش
  double? get marginPct => (profitPerKg == null || salePricePerKg <= 0) ? null : profitPerKg! * 100 / salePricePerKg;
}
