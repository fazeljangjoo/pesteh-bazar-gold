// v122: «رهگیری بهای تمام‌شده» — مدل‌ها و منطق خالص (بدون Flutter؛ با flutter_test قابل‌آزمون).
// داده از اکشن سرور reports.cost_trace (cost_trace.php). مبالغ به واحد ذخیرهٔ purchases.price (نمایش با Fmt.money).

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0.0);
double? _dn(Object? v) => v == null || '$v'.isEmpty ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
int _i(Object? v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
String _s(Object? v) => v == null ? '' : '$v';
List<Map<String, dynamic>> _maps(Object? v) => <Map<String, dynamic>>[
      if (v is List)
        for (final Object? x in v)
          if (x is Map) Map<String, dynamic>.from(x),
    ];

class CtTag {
  final String key;
  final String label;
  const CtTag(this.key, this.label);
  factory CtTag.fromJson(Map<String, dynamic> j) => CtTag(_s(j['key']), _s(j['label']));
}

class CtLot {
  final int id;
  final String code, name, seller, category, typeName, date, origin, originLabel;
  final double? ounce, gram;
  final double netKg, remainingKg, unitCost, soldKg;
  final bool isFinal;
  final List<String> pending;
  final List<CtTag> tags;
  final int steps;
  final double? revenue, cogs, sellCost, profit, profitPerKg;

  const CtLot({
    required this.id,
    this.code = '',
    this.name = '',
    this.seller = '',
    this.category = '',
    this.typeName = '',
    this.date = '',
    this.origin = 'purchase',
    this.originLabel = '',
    this.ounce,
    this.gram,
    this.netKg = 0,
    this.remainingKg = 0,
    this.unitCost = 0,
    this.soldKg = 0,
    this.isFinal = true,
    this.pending = const <String>[],
    this.tags = const <CtTag>[],
    this.steps = 1,
    this.revenue,
    this.cogs,
    this.sellCost,
    this.profit,
    this.profitPerKg,
  });

  factory CtLot.fromJson(Map<String, dynamic> j) => CtLot(
        id: _i(j['id']),
        code: _s(j['code']),
        name: _s(j['name']),
        seller: _s(j['seller']),
        category: _s(j['category']),
        typeName: _s(j['type_name']),
        date: _s(j['date']),
        origin: _s(j['origin']),
        originLabel: _s(j['origin_label']),
        ounce: _dn(j['ounce']),
        gram: _dn(j['gram']),
        netKg: _d(j['net_kg']),
        remainingKg: _d(j['remaining_kg']),
        unitCost: _d(j['unit_cost']),
        soldKg: _d(j['sold_kg']),
        isFinal: j['final'] != false,
        pending: <String>[if (j['pending'] is List) for (final Object? x in j['pending'] as List) _s(x)],
        tags: <CtTag>[for (final Map<String, dynamic> t in _maps(j['tags'])) CtTag.fromJson(t)],
        steps: _i(j['steps']),
        revenue: _dn(j['revenue']),
        cogs: _dn(j['cogs']),
        sellCost: _dn(j['sell_cost']),
        profit: _dn(j['profit']),
        profitPerKg: _dn(j['profit_per_kg']),
      );

  /// نام فروشنده یا نام لات + کد (برای عنوان).
  String get title => code.isEmpty ? name : '$name · $code';
}

class CtLotRef {
  final int lotId;
  final String code, name;
  final double kg, unitCost, value;
  final bool onPath;
  const CtLotRef({required this.lotId, this.code = '', this.name = '', this.kg = 0, this.unitCost = 0, this.value = 0, this.onPath = false});
  factory CtLotRef.fromJson(Map<String, dynamic> j) => CtLotRef(
      lotId: _i(j['lot_id']), code: _s(j['code']), name: _s(j['name']), kg: _d(j['kg']), unitCost: _d(j['unit_cost']), value: _d(j['value']), onPath: j['on_path'] == true);
}

class CtCost {
  final String label;
  final double amount;
  final double? perKg;
  const CtCost(this.label, this.amount, this.perKg);
  factory CtCost.fromJson(Map<String, dynamic> j) => CtCost(_s(j['label']), _d(j['amount']), _dn(j['per_kg']));
}

/// مقصد لمس مرحله: purchase | cartex_mix | staged | sep | ws | outside | crack
class CtNav {
  final String type;
  final int id;
  final String code;
  const CtNav(this.type, this.id, [this.code = '']);
  static CtNav? fromJson(Object? v) => v is Map ? CtNav(_s(v['type']), _i(v['id']), _s(v['code'])) : null;
}

class CtStep {
  final String key, kind, title, date, note;
  final CtNav? nav;
  final String? pending;
  final List<CtLotRef> inputs, outputs;
  final double inKg, inValue, inUnit, wasteKg, outKg;
  final List<CtCost> costs;
  final double? unitAfter;

  const CtStep({
    required this.key,
    required this.kind,
    this.title = '',
    this.date = '',
    this.note = '',
    this.nav,
    this.pending,
    this.inputs = const <CtLotRef>[],
    this.outputs = const <CtLotRef>[],
    this.inKg = 0,
    this.inValue = 0,
    this.inUnit = 0,
    this.wasteKg = 0,
    this.outKg = 0,
    this.costs = const <CtCost>[],
    this.unitAfter,
  });

  factory CtStep.fromJson(Map<String, dynamic> j) => CtStep(
        key: _s(j['key']),
        kind: _s(j['kind']),
        title: _s(j['title']),
        date: _s(j['date']),
        note: _s(j['note']),
        nav: CtNav.fromJson(j['nav']),
        pending: j['pending'] == null ? null : _s(j['pending']),
        inputs: <CtLotRef>[for (final Map<String, dynamic> x in _maps(j['inputs'])) CtLotRef.fromJson(x)],
        outputs: <CtLotRef>[for (final Map<String, dynamic> x in _maps(j['outputs'])) CtLotRef.fromJson(x)],
        inKg: _d(j['in_kg']),
        inValue: _d(j['in_value']),
        inUnit: _d(j['in_unit']),
        wasteKg: _d(j['waste_kg']),
        outKg: _d(j['out_kg']),
        costs: <CtCost>[for (final Map<String, dynamic> x in _maps(j['costs'])) CtCost.fromJson(x)],
        unitAfter: _dn(j['unit_after']),
      );

  bool get isPending => pending != null && pending!.isNotEmpty;
}

class CtSale {
  final int saleId;
  final String date, buyer;
  final double kg;
  final double? price, revenue, cogs, sellCost, profit;
  const CtSale({required this.saleId, this.date = '', this.buyer = '', this.kg = 0, this.price, this.revenue, this.cogs, this.sellCost, this.profit});
  factory CtSale.fromJson(Map<String, dynamic> j) => CtSale(
      saleId: _i(j['sale_id']),
      date: _s(j['date']),
      buyer: _s(j['buyer']),
      kg: _d(j['kg']),
      price: _dn(j['price']),
      revenue: _dn(j['revenue']),
      cogs: _dn(j['cogs']),
      sellCost: _dn(j['sell_cost']),
      profit: _dn(j['profit']));
}

class CtYear {
  final int yearStart;
  final String label;
  const CtYear(this.yearStart, this.label);
}

class CtList {
  final String from, to, label;
  final int? yearStart;
  final List<CtYear> years;
  final bool canProfit;
  final List<CtLot> items;
  const CtList({this.from = '', this.to = '', this.label = '', this.yearStart, this.years = const <CtYear>[], this.canProfit = false, this.items = const <CtLot>[]});

  factory CtList.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> r = j['range'] is Map ? Map<String, dynamic>.from(j['range'] as Map) : <String, dynamic>{};
    return CtList(
      from: _s(r['from']),
      to: _s(r['to']),
      label: _s(r['label']),
      yearStart: r['year_start'] == null ? null : _i(r['year_start']),
      years: <CtYear>[for (final Map<String, dynamic> y in _maps(r['years'])) CtYear(_i(y['year_start']), _s(y['label']))],
      canProfit: j['can_profit'] == true,
      items: <CtLot>[for (final Map<String, dynamic> x in _maps(j['items'])) CtLot.fromJson(x)],
    );
  }
}

class CtDetail {
  final CtLot lot;
  final List<CtStep> steps;
  final List<CtSale> sales;
  final bool canProfit;
  const CtDetail({required this.lot, this.steps = const <CtStep>[], this.sales = const <CtSale>[], this.canProfit = false});
  factory CtDetail.fromJson(Map<String, dynamic> j) => CtDetail(
        lot: CtLot.fromJson(j['lot'] is Map ? Map<String, dynamic>.from(j['lot'] as Map) : <String, dynamic>{}),
        steps: <CtStep>[for (final Map<String, dynamic> x in _maps(j['steps'])) CtStep.fromJson(x)],
        sales: <CtSale>[for (final Map<String, dynamic> x in _maps(j['sales'])) CtSale.fromJson(x)],
        canProfit: j['can_profit'] == true,
      );
}

/// فیلترهای برچسب در فهرست (کلید ⇒ عنوان). 'not_final' = «بها نهایی نشده».
const List<(String, String)> ctTagFilters = <(String, String)>[
  ('not_final', 'بها نهایی نشده'),
  ('mix', 'کوت‌ریزی شده'),
  ('sep', 'جدا شده'),
  ('ws_internal', 'فراوری شده'),
  ('ws_outside', 'برون‌سپاری شده'),
  ('crack', 'شکسته شده'),
  ('sold', 'فروخته شده'),
];

String _norm(String s) {
  const Map<String, String> m = <String, String>{'ي': 'ی', 'ك': 'ک', '‌': ' '};
  String o = s;
  m.forEach((String a, String b) => o = o.replaceAll(a, b));
  const String fa = '۰۱۲۳۴۵۶۷۸۹';
  for (int i = 0; i < 10; i++) {
    o = o.replaceAll(fa[i], '$i');
  }
  return o.toLowerCase().trim();
}

/// برچسب «کوت‌ریزی شده» از mix و mix_out هر دو می‌آید (کلید سرور mix_out هم «کوت‌ریزی شده» یا «جدا شده» است) ⇒ تطبیق با عنوان.
bool ctHasTag(CtLot l, String key) {
  if (key == 'not_final') return !l.isFinal;
  if (key == 'sold') return l.soldKg > 0.0005;
  final String label = <String, String>{for (final (String, String) f in ctTagFilters) f.$1: f.$2}[key] ?? '';
  return l.tags.any((CtTag t) => t.key == key || (label.isNotEmpty && t.label == label));
}

/// جست‌وجو (نام، فروشنده، کد، دسته، نوع، انس) + برچسب.
List<CtLot> ctFilter(List<CtLot> items, {String query = '', String? tag}) {
  final List<String> words = _norm(query).split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).toList();
  return <CtLot>[
    for (final CtLot l in items)
      if ((tag == null || ctHasTag(l, tag)) &&
          words.every((String w) => _norm('${l.name} ${l.seller} ${l.code} ${l.category} ${l.typeName} ${l.ounce ?? ''} ${l.originLabel}').contains(w)))
        l,
  ];
}

/// پیشینهٔ بهای هر کیلو: (عنوان مرحله، تاریخ، بها پیش از مرحله، بها پس از مرحله) فقط مراحلی که خروجی‌شان روی مسیر همین لات است.
List<({String title, String date, double? before, double? after, bool pending})> ctCostHistory(List<CtStep> steps) {
  final List<({String title, String date, double? before, double? after, bool pending})> out = <({String title, String date, double? before, double? after, bool pending})>[];
  for (final CtStep s in steps) {
    final double? before = s.inputs.isEmpty ? null : (s.inKg > 0 ? s.inValue / s.inKg : s.inUnit);
    out.add((title: s.title, date: s.date, before: before, after: s.unitAfter, pending: s.isPending));
  }
  return out;
}

/// جمع‌های فهرست: تعداد، کیلوی مانده، ارزش مانده، سود (اگر مجاز)، تعداد «نهایی نشده».
({int count, double remainingKg, double remainingValue, double profit, int notFinal}) ctTotals(List<CtLot> items) {
  double kg = 0, val = 0, pr = 0;
  int nf = 0;
  for (final CtLot l in items) {
    kg += l.remainingKg;
    val += l.remainingKg * l.unitCost;
    pr += l.profit ?? 0;
    if (!l.isFinal) nf++;
  }
  return (count: items.length, remainingKg: kg, remainingValue: val, profit: pr, notFinal: nf);
}
