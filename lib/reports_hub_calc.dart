// v96 — بخش «گزارشات» (زیر خانه): محاسبه‌های خالص (بدون Flutter) برای گزارش فراوری، خرید، فروش و بدهکار/بستانکار.
// مبالغ ریالی به واحد ذخیره (برای نمایش: Fmt.money)؛ مانده‌های ارزی به همان ارز.

import 'ledger.dart' show PartyAccount;
import 'utils.dart' show faNum, purchaseExtraPerKg, saleExtraShare;

double _n(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

/// تاریخ سند (ISO یا yyyy/mm/dd میلادی) — نامعتبر ⇒ null (در هر بازه‌ای حساب می‌شود)
DateTime? repDate(Object? v) {
  final String s = '${v ?? ''}'.trim().replaceAll('/', '-');
  if (s.length < 10) return null;
  final DateTime? d = DateTime.tryParse(s.substring(0, 10));
  return (d != null && d.year > 1900) ? d : null;
}

bool repInRange(Object? date, DateTime? from) {
  if (from == null) return true;
  final DateTime? d = repDate(date);
  return d == null || !d.isBefore(from);
}

/// یک گروه «دسته / نوع پسته»
class RepGroup {
  RepGroup(this.category, this.type, {this.ccy = 'IRR'});
  final String category, type;
  /// v96: ارز فروش؛ غیر از IRR ⇒ amount/cost/extra/profit به همان ارز، و [fxGain] (ریالی، واحد ذخیره) سود/زیان نوسان ارز
  final String ccy;
  int count = 0;
  double kg = 0, amount = 0, cost = 0, extra = 0, remainingKg = 0, fxGain = 0;
  bool get isFx => ccy != 'IRR';
  String get label => (category.isEmpty || type.contains(category) ? type : '$category — $type') + (isFx ? ' ($ccy)' : '');
  double get profit => amount - cost - extra;
  double get avgPrice => kg > 0 ? amount / kg : 0;
  double get marginPct => amount > 0 ? profit / amount * 100 : 0;

  /// v96: طرف‌حساب‌های این گروه (فروشنده یا خریدار) با وزن هر کدام
  final Map<String, double> parties = <String, double>{};
  void addParty(Object? name, double kg) {
    final String n = '${name ?? ''}'.trim().isEmpty ? 'بدون نام' : '$name'.trim();
    parties[n] = (parties[n] ?? 0) + kg;
  }

  /// نام طرف‌حساب‌ها، پرحجم‌تر اول؛ بیش از [max] ⇒ «و N نفر دیگر»
  String partyNames({int max = 3}) {
    final List<String> l = (parties.entries.toList()..sort((MapEntry<String, double> a, MapEntry<String, double> b) => b.value.compareTo(a.value))).map((MapEntry<String, double> e) => e.key).toList();
    if (l.length <= max) return l.join('، ');
    return '${l.take(max).join('، ')} و ${faNum(l.length - max, dec: 0)} نفر دیگر';
  }
}

String _partyKey(Object? v) => '${v ?? ''}'.trim().isEmpty ? 'بدون نام' : '$v'.trim();

String _typeOf(Map<String, dynamic> m) => '${m['type_name'] ?? ''}'.trim().isEmpty ? 'نامشخص' : '${m['type_name']}'.trim();
String _catOf(Map<String, dynamic> m) => '${m['category_name'] ?? ''}'.trim();

/// خریدها به تفکیک دسته و نوع (فقط خرید واقعی؛ ورودی همان AppDb.purchases() که مخلوط را ندارد)
/// v96: [byParty] = به تفکیک فروشنده (به‌جای نوع پسته)
List<RepGroup> repPurchasesByType(List<Map<String, dynamic>> purchases, {DateTime? from, bool byParty = false}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  for (final Map<String, dynamic> p in purchases) {
    if (_n(p['is_mix']) != 0 || !repInRange(p['date'], from)) continue;
    final String c = byParty ? '' : _catOf(p), t = byParty ? _partyKey(p['seller']) : _typeOf(p);
    final RepGroup r = g.putIfAbsent('$c|$t', () => RepGroup(c, t));
    final double kg = _n(p['net_weight']);
    r.addParty(byParty ? _typeOf(p) : p['seller'], kg); // نوع: فروشنده‌ها؛ طرف‌حساب: نوع‌های پسته
    r.count++;
    r.kg += kg;
    r.amount += kg * _n(p['price']);
    r.extra += _n(p['labor_cost']) + _n(p['transport_cost']);
    r.remainingKg += _n(p['remaining']);
  }
  return g.values.toList()..sort((RepGroup a, RepGroup b) => b.kg.compareTo(a.kg));
}

/// فروش‌ها به تفکیک دسته و نوع پسته (از اقلام فروش): مبلغ فروش، بهای تمام‌شده (فی خرید/فراوری + هزینهٔ جانبی خرید)،
/// سهم هزینهٔ جانبی فروش و سود و زیان. ورودی = AppDb.sales() (هر فروش با items).
// ---------------- فروش ارزی: سود به ارز خودش + سود/زیان نوسان ارز (v96) ----------------

/// سند فروش ارزی است؟ (ارز غیر ریال با نرخ ثبت‌شده)
bool repIsFxSale(Map<String, dynamic> s) {
  final String c = '${s['ccy'] ?? ''}'.trim().toUpperCase();
  return c.isNotEmpty && c != 'IRR' && _n(s['fx_rate']) > 0;
}

/// یک قلم فروش ارزی. همهٔ مبالغ ارزی به ارز سند؛ ریالی‌ها به واحد ذخیره.
/// * درآمد ارزی = وزن × فی ارزی (فی قلم ÷ نرخ فروش، وگرنه total_ccy ÷ وزن خالص)
/// * بهای ارزی = اگر لات به همان ارز خریده شده: وزن × فی ارزی خرید (+ هزینهٔ جانبی خرید با نرخ خرید)؛
///   وگرنه بهای ریالی ÷ نرخ همان ارز در روز خرید ([rateOf])، و اگر نبود ÷ نرخ روز فروش
/// * سود/زیان نوسان ارز = سود ریالی − سود ارزی × نرخ فروش (بخشی از سود ریالی که از تغییر نرخ بین خرید و فروش آمده)
class RepFxLine {
  RepFxLine(this.ccy, this.rate);
  final String ccy;
  final double rate; // واحد ذخیره به‌ازای یک واحد ارز در روز فروش
  double revenue = 0, cost = 0, extra = 0; // ارزی
  double revenueStored = 0, costStored = 0, extraStored = 0; // ریالی (واحد ذخیره)
  double get profit => revenue - cost - extra;
  double get profitStored => revenueStored - costStored - extraStored;
  double? _fx; // جمع‌شده از چند قلم/فروش با نرخ‌های متفاوت
  double get fxGain => _fx ?? (profitStored - profit * rate);

  /// جمع: نوسان ارز هر بخش با نرخ خودش جمع می‌شود (نه با نرخ این شیء)
  void addAll(RepFxLine o) {
    _fx = fxGain + o.fxGain;
    revenue += o.revenue; cost += o.cost; extra += o.extra;
    revenueStored += o.revenueStored; costStored += o.costStored; extraStored += o.extraStored;
  }
}

RepFxLine repFxItem(Map<String, dynamic> s, Map<String, dynamic> m, {required double rialPerStored, double? Function(String ccy, String iso)? rateOf}) {
  final String ccy = '${s['ccy']}'.trim().toUpperCase();
  final double rs = _n(s['fx_rate']) / rialPerStored;
  final RepFxLine l = RepFxLine(ccy, rs);
  final double w = _n(m['weight']);
  final bool itemPrice = m['item_price'] != null && _n(m['item_price']) > 0;
  final double priceStored = itemPrice ? _n(m['item_price']) : _n(s['price']);
  final double net = _n(s['net_weight']);
  l.revenueStored = w * priceStored;
  l.revenue = (!itemPrice && _n(s['total_ccy']) > 0 && net > 0) ? w * _n(s['total_ccy']) / net : (rs > 0 ? l.revenueStored / rs : 0);
  final double extraKg = purchaseExtraPerKg(m);
  l.costStored = w * (_n(m['cost_price']) + extraKg);
  final bool sameCcyLot = '${m['p_ccy'] ?? ''}'.trim().toUpperCase() == ccy && _n(m['p_price_ccy']) > 0 && _n(m['p_fx_rate']) > 0;
  if (sameCcyLot) {
    l.cost = w * _n(m['p_price_ccy']) + w * extraKg / (_n(m['p_fx_rate']) / rialPerStored);
  } else {
    final String pd = '${m['purchase_date'] ?? ''}'.trim();
    final double? rb = (pd.isNotEmpty && rateOf != null) ? rateOf(ccy, pd) : null;
    final double r = (rb != null && rb > 0) ? rb : rs;
    l.cost = r > 0 ? l.costStored / r : 0;
  }
  l.extraStored = saleExtraShare(s, m);
  l.extra = rs > 0 ? l.extraStored / rs : 0;
  return l;
}

/// کل یک فروش ارزی (null = فروش ریالی)
RepFxLine? repFxSale(Map<String, dynamic> s, {required double rialPerStored, double? Function(String ccy, String iso)? rateOf}) {
  if (!repIsFxSale(s)) return null;
  final RepFxLine t = RepFxLine('${s['ccy']}'.trim().toUpperCase(), _n(s['fx_rate']) / rialPerStored);
  for (final Object? it in (s['items'] as List?) ?? const <Object?>[]) {
    if (it is Map) t.addAll(repFxItem(s, Map<String, dynamic>.from(it), rialPerStored: rialPerStored, rateOf: rateOf));
  }
  return t;
}

/// فروش‌ها به تفکیک دسته و نوع پسته (از اقلام فروش): مبلغ فروش، بهای تمام‌شده (فی خرید/فراوری + هزینهٔ جانبی خرید)،
/// سهم هزینهٔ جانبی فروش و سود و زیان. ورودی = AppDb.sales() (هر فروش با items).
/// v96: فروش ارزی در گروه جدای همان ارز، با مبالغ به ارز خودش و سود/زیان نوسان ارز (ریالی).
List<RepGroup> repSalesByType(List<Map<String, dynamic>> sales, {DateTime? from, double rialPerStored = 10, double? Function(String ccy, String iso)? rateOf, bool byParty = false}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  final Map<String, Set<Object?>> saleIds = <String, Set<Object?>>{};
  for (final Map<String, dynamic> s in sales) {
    if (!repInRange(s['date'], from)) continue;
    final bool fx = repIsFxSale(s);
    final String ccy = fx ? '${s['ccy']}'.trim().toUpperCase() : 'IRR';
    for (final Object? it in (s['items'] as List?) ?? const <Object?>[]) {
      if (it is! Map) continue;
      final Map<String, dynamic> m = Map<String, dynamic>.from(it);
      final String c = byParty ? '' : _catOf(m), t = byParty ? _partyKey(s['buyer']) : _typeOf(m);
      final String k = '$c|$t|$ccy';
      final RepGroup r = g.putIfAbsent(k, () => RepGroup(c, t, ccy: ccy));
      final double w = _n(m['weight']);
      r.kg += w;
      r.addParty(byParty ? _typeOf(m) : s['buyer'], w); // نوع: خریدارها؛ طرف‌حساب: نوع‌های پسته
      if (fx) {
        final RepFxLine l = repFxItem(s, m, rialPerStored: rialPerStored, rateOf: rateOf);
        r.amount += l.revenue;
        r.cost += l.cost;
        r.extra += l.extra;
        r.fxGain += l.fxGain;
      } else {
        final double price = m['item_price'] != null && _n(m['item_price']) > 0 ? _n(m['item_price']) : _n(s['price']);
        r.amount += w * price;
        r.cost += w * (_n(m['cost_price']) + purchaseExtraPerKg(m));
        r.extra += saleExtraShare(s, m);
      }
      (saleIds[k] ??= <Object?>{}).add(s['id']);
    }
  }
  for (final MapEntry<String, RepGroup> e in g.entries) {
    e.value.count = saleIds[e.key]?.length ?? 0;
  }
  // اول ریالی‌ها (به ترتیب مبلغ)، بعد هر ارز
  return g.values.toList()..sort((RepGroup a, RepGroup b) => a.ccy != b.ccy ? (a.ccy == 'IRR' ? -1 : (b.ccy == 'IRR' ? 1 : a.ccy.compareTo(b.ccy))) : b.amount.compareTo(a.amount));
}

// ---------------- بدهکاران و بستانکاران (به ارز خودشان) ----------------

class RepBalance {
  const RepBalance(this.party, this.ccy, this.amount, {this.exchanger = false});
  final String party, ccy; // 'IRR' = ریالی (واحد ذخیره)
  final double amount; // همیشه مثبت
  final bool exchanger; // v96: طرف‌حساب صراف است
}

class RepBalances {
  final List<RepBalance> debtors = <RepBalance>[]; // به ما بدهکارند
  final List<RepBalance> creditors = <RepBalance>[]; // ما بدهکاریم (طلبکارند)
  final Map<String, double> debtTotal = <String, double>{}, creditTotal = <String, double>{};

  void _add(RepBalance b, {required bool debt}) {
    (debt ? debtors : creditors).add(b);
    final Map<String, double> t = debt ? debtTotal : creditTotal;
    t[b.ccy] = (t[b.ccy] ?? 0) + b.amount;
  }

  void _sort() {
    int cmp(RepBalance x, RepBalance y) => x.ccy == y.ccy ? y.amount.compareTo(x.amount) : (x.ccy == 'IRR' ? -1 : (y.ccy == 'IRR' ? 1 : x.ccy.compareTo(y.ccy)));
    debtors.sort(cmp);
    creditors.sort(cmp);
  }

  /// v96: فقط صرافان (جمع‌ها هم دوباره حساب می‌شوند)
  RepBalances exchangersOnly() {
    final RepBalances r = RepBalances();
    for (final RepBalance b in debtors) {
      if (b.exchanger) r._add(b, debt: true);
    }
    for (final RepBalance b in creditors) {
      if (b.exchanger) r._add(b, debt: false);
    }
    return r;
  }
}

/// هر طرف‌حساب برای هر ارزی که مانده دارد یک ردیف (می‌تواند در یک ارز بدهکار و در ارز دیگر بستانکار باشد).
RepBalances repBalances(List<PartyAccount> parties) {
  final RepBalances r = RepBalances();
  for (final PartyAccount a in parties) {
    for (final MapEntry<String, double> e in a.openByCcy.entries) {
      r._add(RepBalance(a.name, e.key, e.value.abs(), exchanger: a.isExchanger), debt: e.value > 0);
    }
  }
  r._sort();
  return r;
}

/// v96: ردیف‌های چاپ بدهکار/بستانکار — اول نام، بعد مبلغ (و در حالت «همه» نوع مانده).
/// [side] = all | debt | credit
List<List<String>> repBalancePrintRows(RepBalances r, String side, String Function(String ccy, double v) fmt) => <List<String>>[
      if (side != 'credit')
        for (final RepBalance b in r.debtors) <String>[b.party, fmt(b.ccy, b.amount), if (side == 'all') 'بدهکار'],
      if (side != 'debt')
        for (final RepBalance b in r.creditors) <String>[b.party, fmt(b.ccy, b.amount), if (side == 'all') 'بستانکار'],
    ];

// ---------------- فراوری (پاسخ سرور reports.processing_ops) ----------------

const List<String> kRepOps = <String>['crack', 'production', 'abkhandan'];
const Map<String, String> kRepOpLabels = <String, String>{'crack': 'شکست', 'production': 'سورت (تولید)', 'abkhandan': 'آبخندان'};
const List<String> kRepDirs = <String>['internal', 'paid', 'received'];
const Map<String, String> kRepDirLabels = <String, String>{'internal': 'کارگاه داخلی', 'paid': 'برون‌سپاری', 'received': 'فراوری امانی'};

class RepProcCell {
  int count = 0;
  double inKg = 0, outKg = 0, profit = 0, doneInKg = 0, doneOutKg = 0;
  double? get wastePct => doneInKg > 0 ? (doneInKg - doneOutKg).clamp(0, double.infinity) / doneInKg * 100 : null;
}

class RepProcType {
  RepProcType(this.type);
  final String type;
  int count = 0, crackCount = 0;
  double inKg = 0, outKg = 0, profit = 0, revenue = 0, inputCost = 0, crackIn = 0, crackOut = 0, remainingKg = 0;
  double? get crackWastePct => crackIn > 0 ? (crackIn - crackOut).clamp(0, double.infinity) / crackIn * 100 : null;
}

class RepProc {
  RepProc(this.orders, {required this.money});
  final List<Map<String, dynamic>> orders;
  final bool money;

  /// [op][dir]
  late final Map<String, Map<String, RepProcCell>> matrix = _matrix();
  late final List<RepProcType> byType = _byType();

  static String opOf(Map<String, dynamic> o) => kRepOps.contains('${o['op_type']}') ? '${o['op_type']}' : 'other';

  /// نوع پستهٔ عملیات: نوع ثبت‌شده روی سفارش، وگرنه نوع اولین ورودی
  static String typeOf(Map<String, dynamic> o) {
    final String t = '${o['pistachio_type'] ?? ''}'.trim();
    if (t.isNotEmpty) return t;
    final List<dynamic> ins = (o['inputs'] as List?) ?? const <dynamic>[];
    for (final dynamic i in ins) {
      if (i is Map && '${i['type'] ?? ''}'.trim().isNotEmpty) return '${i['type']}'.trim();
    }
    return 'نامشخص';
  }

  Map<String, Map<String, RepProcCell>> _matrix() {
    final Map<String, Map<String, RepProcCell>> m = <String, Map<String, RepProcCell>>{
      for (final String op in <String>[...kRepOps, 'other']) op: <String, RepProcCell>{for (final String d in kRepDirs) d: RepProcCell()},
    };
    for (final Map<String, dynamic> o in orders) {
      final RepProcCell? c = m[opOf(o)]?['${o['direction']}'];
      if (c == null) continue;
      c.count++;
      c.inKg += _n(o['input_kg']);
      c.outKg += _n(o['output_kg']);
      c.profit += _n(o['profit']);
      if (o['waste_pct'] != null) {
        c.doneInKg += _n(o['input_kg']);
        c.doneOutKg += _n(o['output_kg']);
      }
    }
    return m;
  }

  List<RepProcType> _byType() {
    final Map<String, RepProcType> g = <String, RepProcType>{};
    for (final Map<String, dynamic> o in orders) {
      final RepProcType t = g.putIfAbsent(typeOf(o), () => RepProcType(typeOf(o)));
      t.count++;
      t.inKg += _n(o['input_kg']);
      t.outKg += _n(o['output_kg']);
      t.profit += _n(o['profit']);
      t.revenue += _n(o['revenue']);
      t.inputCost += _n(o['input_cost']);
      t.remainingKg += _n(o['remaining_kg']);
      if (opOf(o) == 'crack' && o['waste_pct'] != null) {
        t.crackCount++;
        t.crackIn += _n(o['input_kg']);
        t.crackOut += _n(o['output_kg']);
      }
    }
    return g.values.toList()..sort((RepProcType a, RepProcType b) => b.inKg.compareTo(a.inKg));
  }

  double get totalProfit => orders.fold<double>(0, (double s, Map<String, dynamic> o) => s + _n(o['profit']));
  double get totalRemainingKg => orders.fold<double>(0, (double s, Map<String, dynamic> o) => s + (o['direction'] == 'received' ? 0 : _n(o['remaining_kg'])));
}

/// متن کیفیت یک لات: «گرم ۳۰ · خندان ۹۵٪ · دهن‌بست ۵٪ · اونس ۲۸-۳۰»
String repQuality(Object? q, String Function(num v, {int dec}) fa) {
  if (q is! Map || q.isEmpty) return '';
  final List<String> o = <String>[];
  if (q['gram'] != null) o.add('گرم ${fa(_n(q['gram']), dec: 1)}');
  if (q['khandan'] != null) o.add('خندان ${fa(_n(q['khandan']), dec: 1)}٪');
  if (q['dombest'] != null) o.add('دهن‌بست ${fa(_n(q['dombest']), dec: 1)}٪');
  if (q['tuchin'] != null) o.add('توچین ${fa(_n(q['tuchin']), dec: 1)}٪');
  if (q['crooked'] != null) o.add('کج ${fa(_n(q['crooked']), dec: 1)}٪');
  if ('${q['ounce'] ?? ''}'.isNotEmpty) o.add('اونس ${q['ounce']}');
  return o.join(' · ');
}
