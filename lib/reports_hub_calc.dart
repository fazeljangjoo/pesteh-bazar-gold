// v96 — بخش «گزارشات» (زیر خانه): محاسبه‌های خالص (بدون Flutter) برای گزارش فراوری، خرید، فروش و بدهکار/بستانکار.
// مبالغ ریالی به واحد ذخیره (برای نمایش: Fmt.money)؛ مانده‌های ارزی به همان ارز.

import 'ledger.dart' show PartyAccount;
import 'utils.dart' show purchaseExtraPerKg, saleExtraShare;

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
  RepGroup(this.category, this.type);
  final String category, type;
  int count = 0;
  double kg = 0, amount = 0, cost = 0, extra = 0, remainingKg = 0;
  String get label => category.isEmpty || type.contains(category) ? type : '$category — $type';
  double get profit => amount - cost - extra;
  double get avgPrice => kg > 0 ? amount / kg : 0;
  double get marginPct => amount > 0 ? profit / amount * 100 : 0;
}

String _typeOf(Map<String, dynamic> m) => '${m['type_name'] ?? ''}'.trim().isEmpty ? 'نامشخص' : '${m['type_name']}'.trim();
String _catOf(Map<String, dynamic> m) => '${m['category_name'] ?? ''}'.trim();

/// خریدها به تفکیک دسته و نوع (فقط خرید واقعی؛ ورودی همان AppDb.purchases() که مخلوط را ندارد)
List<RepGroup> repPurchasesByType(List<Map<String, dynamic>> purchases, {DateTime? from}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  for (final Map<String, dynamic> p in purchases) {
    if (_n(p['is_mix']) != 0 || !repInRange(p['date'], from)) continue;
    final String c = _catOf(p), t = _typeOf(p);
    final RepGroup r = g.putIfAbsent('$c|$t', () => RepGroup(c, t));
    final double kg = _n(p['net_weight']);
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
List<RepGroup> repSalesByType(List<Map<String, dynamic>> sales, {DateTime? from}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  final Map<String, Set<Object?>> saleIds = <String, Set<Object?>>{};
  for (final Map<String, dynamic> s in sales) {
    if (!repInRange(s['date'], from)) continue;
    for (final Object? it in (s['items'] as List?) ?? const <Object?>[]) {
      if (it is! Map) continue;
      final Map<String, dynamic> m = Map<String, dynamic>.from(it);
      final String c = _catOf(m), t = _typeOf(m);
      final String k = '$c|$t';
      final RepGroup r = g.putIfAbsent(k, () => RepGroup(c, t));
      final double w = _n(m['weight']);
      final double price = m['item_price'] != null && _n(m['item_price']) > 0 ? _n(m['item_price']) : _n(s['price']);
      r.kg += w;
      r.amount += w * price;
      r.cost += w * (_n(m['cost_price']) + purchaseExtraPerKg(m));
      r.extra += saleExtraShare(s, m);
      (saleIds[k] ??= <Object?>{}).add(s['id']);
    }
  }
  for (final MapEntry<String, RepGroup> e in g.entries) {
    e.value.count = saleIds[e.key]?.length ?? 0;
  }
  return g.values.toList()..sort((RepGroup a, RepGroup b) => b.amount.compareTo(a.amount));
}

// ---------------- بدهکاران و بستانکاران (به ارز خودشان) ----------------

class RepBalance {
  const RepBalance(this.party, this.ccy, this.amount);
  final String party, ccy; // 'IRR' = ریالی (واحد ذخیره)
  final double amount; // همیشه مثبت
}

class RepBalances {
  final List<RepBalance> debtors = <RepBalance>[]; // به ما بدهکارند
  final List<RepBalance> creditors = <RepBalance>[]; // ما بدهکاریم (طلبکارند)
  final Map<String, double> debtTotal = <String, double>{}, creditTotal = <String, double>{};
}

/// هر طرف‌حساب برای هر ارزی که مانده دارد یک ردیف (می‌تواند در یک ارز بدهکار و در ارز دیگر بستانکار باشد).
RepBalances repBalances(List<PartyAccount> parties) {
  final RepBalances r = RepBalances();
  for (final PartyAccount a in parties) {
    for (final MapEntry<String, double> e in a.openByCcy.entries) {
      final RepBalance b = RepBalance(a.name, e.key, e.value.abs());
      if (e.value > 0) {
        r.debtors.add(b);
        r.debtTotal[e.key] = (r.debtTotal[e.key] ?? 0) + b.amount;
      } else {
        r.creditors.add(b);
        r.creditTotal[e.key] = (r.creditTotal[e.key] ?? 0) + b.amount;
      }
    }
  }
  int cmp(RepBalance x, RepBalance y) => x.ccy == y.ccy ? y.amount.compareTo(x.amount) : (x.ccy == 'IRR' ? -1 : (y.ccy == 'IRR' ? 1 : x.ccy.compareTo(y.ccy)));
  r.debtors.sort(cmp);
  r.creditors.sort(cmp);
  return r;
}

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
