// v96 — بخش «گزارشات» (زیر خانه): محاسبه‌های خالص (بدون Flutter) برای گزارش فراوری، خرید، فروش و بدهکار/بستانکار.
// مبالغ ریالی به واحد ذخیره (برای نمایش: Fmt.money)؛ مانده‌های ارزی به همان ارز.

import 'ledger.dart' show PartyAccount;
import 'utils.dart' show faNum, purchaseExtraPerKg, saleExtraShare;
import 'workshop_calc.dart' show wsCrackResult; // v117: درصد پرت شکست با فرمول خودمان (افت گرم ارسالی و دریافتی)

double _n(Object? v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);

/// تاریخ سند (ISO یا yyyy/mm/dd میلادی) — نامعتبر ⇒ null (در هر بازه‌ای حساب می‌شود)
DateTime? repDate(Object? v) {
  final String s = '${v ?? ''}'.trim().replaceAll('/', '-');
  if (s.length < 10) return null;
  final DateTime? d = DateTime.tryParse(s.substring(0, 10));
  return (d != null && d.year > 1900) ? d : null;
}

/// v96: [to] = تا پایان همان روز (شامل)
bool repInRange(Object? date, DateTime? from, [DateTime? to]) {
  if (from == null && to == null) return true;
  final DateTime? d = repDate(date);
  if (d == null) return true;
  if (from != null && d.isBefore(DateTime(from.year, from.month, from.day))) return false;
  if (to != null && !d.isBefore(DateTime(to.year, to.month, to.day + 1))) return false;
  return true;
}

/// v96: نام طرف‌حساب‌های خرید ([field]=seller) یا فروش ([field]=buyer)، الفبایی
List<String> repPartyNames(List<Map<String, dynamic>> docs, String field) {
  final Set<String> s = <String>{for (final Map<String, dynamic> d in docs) if ('${d[field] ?? ''}'.trim().isNotEmpty) '${d[field]}'.trim()};
  return s.toList()..sort();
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

  /// v96: هر خرید (یا هر قلم فروش) یک خط جدا زیر همین گروه، با مشخصات خودش
  final List<RepLine> lines = <RepLine>[];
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

/// یک خرید یا یک قلم فروش (مبالغ مثل گروهش: ریالی یا به ارز فروش)
class RepLine {
  RepLine({this.date = '', this.code = '', this.party = '', this.type = '', this.kg = 0, this.amount = 0, this.cost = 0, this.extra = 0, this.remainingKg = 0, this.fxGain = 0, this.gram, this.src});
  final String date, code, party, type; // party = فروشنده/خریدار؛ type = نوع پسته
  final double kg, amount, cost, extra, remainingKg, fxGain;
  final double? gram;

  /// v117: ردیف اصلی (خرید یا سند فروش) برای ردیف فشردهٔ گزارش، مثل همان فهرست خرید/فروش
  final Map<String, dynamic>? src;
  double get price => kg > 0 ? amount / kg : 0;
  double get profit => amount - cost - extra;
  double get marginPct => amount > 0 ? profit / amount * 100 : 0;
}

String _partyKey(Object? v) => '${v ?? ''}'.trim().isEmpty ? 'بدون نام' : '$v'.trim();

String _typeOf(Map<String, dynamic> m) => '${m['type_name'] ?? ''}'.trim().isEmpty ? 'نامشخص' : '${m['type_name']}'.trim();
String _catOf(Map<String, dynamic> m) => '${m['category_name'] ?? ''}'.trim();

/// خریدها به تفکیک دسته و نوع (فقط خرید واقعی؛ ورودی همان AppDb.purchases() که مخلوط را ندارد)
/// v96: [byParty] = به تفکیک فروشنده (به‌جای نوع پسته)
List<RepGroup> repPurchasesByType(List<Map<String, dynamic>> purchases, {DateTime? from, DateTime? to, String? party, bool byParty = false}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  for (final Map<String, dynamic> p in purchases) {
    if (_n(p['is_mix']) != 0 || !repInRange(p['date'], from, to)) continue;
    if (party != null && _partyKey(p['seller']) != party) continue; // v96: فیلتر نام
    final String c = byParty ? '' : _catOf(p), t = byParty ? _partyKey(p['seller']) : _typeOf(p);
    final RepGroup r = g.putIfAbsent('$c|$t', () => RepGroup(c, t));
    final double kg = _n(p['net_weight']);
    r.addParty(byParty ? _typeOf(p) : p['seller'], kg); // نوع: فروشنده‌ها؛ طرف‌حساب: نوع‌های پسته
    r.lines.add(RepLine(
        date: '${p['date'] ?? ''}', code: '${p['code'] ?? ''}', party: _partyKey(p['seller']), type: _typeOf(p), kg: kg, amount: kg * _n(p['price']),
        extra: _n(p['labor_cost']) + _n(p['transport_cost']), remainingKg: _n(p['remaining']), gram: _n(p['gram']) > 0 ? _n(p['gram']) : null, src: p));
    r.count++;
    r.kg += kg;
    r.amount += kg * _n(p['price']);
    r.extra += _n(p['labor_cost']) + _n(p['transport_cost']);
    r.remainingKg += _n(p['remaining']);
  }
  for (final RepGroup x in g.values) {
    x.lines.sort((RepLine a, RepLine b) => b.date.compareTo(a.date)); // تازه‌ترها اول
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
List<RepGroup> repSalesByType(List<Map<String, dynamic>> sales, {DateTime? from, double rialPerStored = 10, double? Function(String ccy, String iso)? rateOf, bool byParty = false, DateTime? to, String? party}) {
  final Map<String, RepGroup> g = <String, RepGroup>{};
  final Map<String, Set<Object?>> saleIds = <String, Set<Object?>>{};
  for (final Map<String, dynamic> s in sales) {
    if (!repInRange(s['date'], from, to)) continue;
    if (party != null && _partyKey(s['buyer']) != party) continue; // v96: فیلتر نام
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
        r.lines.add(RepLine(date: '${s['date'] ?? ''}', code: '${m['code'] ?? ''}', party: _partyKey(s['buyer']), type: _typeOf(m), kg: w, amount: l.revenue, cost: l.cost, extra: l.extra, fxGain: l.fxGain, src: s));
      } else {
        final double price = m['item_price'] != null && _n(m['item_price']) > 0 ? _n(m['item_price']) : _n(s['price']);
        final double cost = w * (_n(m['cost_price']) + purchaseExtraPerKg(m)), extra = saleExtraShare(s, m);
        r.amount += w * price;
        r.cost += cost;
        r.extra += extra;
        r.lines.add(RepLine(date: '${s['date'] ?? ''}', code: '${m['code'] ?? ''}', party: _partyKey(s['buyer']), type: _typeOf(m), kg: w, amount: w * price, cost: cost, extra: extra, src: s));
      }
      (saleIds[k] ??= <Object?>{}).add(s['id']);
    }
  }
  for (final MapEntry<String, RepGroup> e in g.entries) {
    e.value.count = saleIds[e.key]?.length ?? 0;
    e.value.lines.sort((RepLine a, RepLine b) => b.date.compareTo(a.date)); // تازه‌ترها اول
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

  /// v117: درصد پرت هر عملیات «شکست» بسته‌شده (فرمول خودمان، [RepProc.gramWastePct]) ⇒ میانگین ساده
  final List<double> gramWaste = <double>[];
  double? get avgGramWastePct => repAvg(gramWaste);
}

class RepProcType {
  RepProcType(this.type);
  final String type;
  int count = 0, crackCount = 0;
  double inKg = 0, outKg = 0, profit = 0, revenue = 0, inputCost = 0, crackIn = 0, crackOut = 0, remainingKg = 0;
  double? get crackWastePct => crackIn > 0 ? (crackIn - crackOut).clamp(0, double.infinity) / crackIn * 100 : null;

  /// v117: مثل [RepProcCell.gramWaste]
  final List<double> gramWaste = <double>[];
  double? get avgGramWastePct => repAvg(gramWaste);
}

/// v117: میانگین ساده (هر عملیات یک رأی)؛ خالی ⇒ null
double? repAvg(List<double> v) => v.isEmpty ? null : v.reduce((double a, double b) => a + b) / v.length;

class RepProc {
  RepProc(this.orders, {required this.money});
  final List<Map<String, dynamic>> orders;
  final bool money;

  /// [op][dir]
  late final Map<String, Map<String, RepProcCell>> matrix = _matrix();
  late final List<RepProcType> byType = _byType();

  static String opOf(Map<String, dynamic> o) => kRepOps.contains('${o['op_type']}') ? '${o['op_type']}' : 'other';

  /// v117: عملیات بسته‌شده = وضعیت done (خروجی دریافت شد) یا closed (به مشتری تحویل شد) — مثل processing.php
  static bool isClosed(Map<String, dynamic> o) => o['status'] == 'done' || o['status'] == 'closed';

  /// v117: «درصد پرت» یک عملیات شکستِ بسته‌شده — دقیقاً همان «درصد پرتی» صفحهٔ فراوری (wsCrackResult.lossPct = آینهٔ pb_ws_crack_result):
  ///   گرم دریافتی = مغز × ۱۰۰ ÷ وزن ورودی · افت گرم = گرم ارسالی − گرم دریافتی · درصد پرت = افت گرم × ۱۰۰ ÷ گرم ارسالی.
  /// گرم ارسالی = input_gram (میانگین وزنی گرم لات‌های ورودی که سرور روی سفارش نگه می‌دارد) وگرنه sent_gram_pct (قبض برون‌سپاری)؛
  /// سرور قدیمی که این‌ها را نمی‌فرستد ⇒ همان میانگین وزنی گرم ورودی‌ها (pb_proc_set_input_gram). سرور v117 خودش crack_waste_pct را می‌فرستد.
  /// عملیات غیرشکست، باز، بدون مغز یا بدون گرم ⇒ null (از وزن حساب نمی‌شود).
  static double? gramWastePct(Map<String, dynamic> o) {
    if (opOf(o) != 'crack' || !isClosed(o)) return null;
    if (o.containsKey('crack_waste_pct')) return o['crack_waste_pct'] == null ? null : _n(o['crack_waste_pct']);
    double kernel = 0;
    for (final dynamic x in (o['outputs'] as List?) ?? const <dynamic>[]) {
      if (x is Map && x['grade'] == 'kernel') kernel += _n(x['kg']);
    }
    final double inKg = _n(o['input_kg']);
    if (kernel <= 0 || inKg <= 0) return null;
    // همان ترتیب procOpInfo: input_gram، وگرنه sent_gram_pct
    double? gram = o['input_gram'] != null ? _n(o['input_gram']) : (o['sent_gram_pct'] != null ? _n(o['sent_gram_pct']) : null);
    if (gram == null && !o.containsKey('input_gram')) {
      double gk = 0, k = 0;
      for (final dynamic i in (o['inputs'] as List?) ?? const <dynamic>[]) {
        if (i is! Map) continue;
        final double g = i['quality'] is Map ? _n((i['quality'] as Map)['gram']) : 0;
        if (g > 0) {
          gk += _n(i['kg']) * g;
          k += _n(i['kg']);
        }
      }
      if (k > 0) gram = ((gk / k) * 100).round() / 100; // مثل round(..., 2) سرور
    }
    return wsCrackResult(inKg: inKg, gram: gram, kernelKg: kernel).lossPct;
  }

  /// v117: عملیات شکستِ بسته‌شده‌ای که درصد پرت دارند
  List<double> get _gramWastes => <double>[for (final Map<String, dynamic> o in orders) if (gramWastePct(o) != null) gramWastePct(o)!];

  /// v117: میانگین ساده درصد پرت همهٔ شکست‌های بسته‌شده و تعدادشان
  double? get avgGramWastePct => repAvg(_gramWastes);
  int get gramWasteCount => _gramWastes.length;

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
      final double? gw = gramWastePct(o); // v117
      if (gw != null) c.gramWaste.add(gw);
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
      final double? gw = gramWastePct(o); // v117
      if (gw != null) t.gramWaste.add(gw);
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

// ---------------- کوت‌ریزی و جداسازی (v96) ----------------

/// یک لات ورودی کوت/جداسازی
class RepLotIn {
  RepLotIn({this.code = '', this.type = '', this.seller = '', this.kg = 0, this.price = 0, this.gram, this.ounce = ''});
  final String code, type, seller, ounce; // ounce = کد درجه‌بندی یا عدد اونس
  final double kg, price; // price = بها هر کیلو (واحد ذخیره)
  final double? gram;
  double get cost => kg * price;
  double? get ounceNum => double.tryParse(ounce);
}

double? _wAvg(Iterable<(double, double?)> xs) {
  double w = 0, s = 0;
  for (final (double kg, double? v) in xs) {
    if (v == null || v <= 0 || kg <= 0) continue;
    w += kg;
    s += kg * v;
  }
  return w > 0 ? s / w : null;
}

/// کوت (ردیف خرید is_mix=1) با لات‌های ورودی‌اش
class RepKout {
  RepKout({required this.id, this.code = '', this.name = '', this.date = '', this.finalKg = 0, this.costPerKg = 0, this.gram, this.ounce = '', this.open = false, List<RepLotIn>? inputs})
      : inputs = inputs ?? <RepLotIn>[];
  final int id;
  final String code, name, date, ounce;
  final double finalKg, costPerKg;
  final double? gram;
  final bool open; // کوت مرحله‌ای هنوز بسته نشده
  final List<RepLotIn> inputs;

  double get inputKg => inputs.fold<double>(0, (double a, RepLotIn x) => a + x.kg);
  double get inputCost => inputs.fold<double>(0, (double a, RepLotIn x) => a + x.cost);
  /// میانگین وزنی گرم ورودی‌ها (اگر ورودی‌ها گرم نداشتند ⇒ گرم خود کوت)
  double? get avgGram => _wAvg(inputs.map((RepLotIn x) => (x.kg, x.gram))) ?? gram;
  /// میانگین وزنی اونس عددی ورودی‌ها (null اگر اونس‌ها کد غیرعددی‌اند)
  double? get avgOunce => _wAvg(inputs.map((RepLotIn x) => (x.kg, x.ounceNum)));
  /// بهای تمام‌شدهٔ کل = وزن نهایی × بهای هر کیلوی کوت (اگر ثبت نشده: بهای ورودی‌ها)
  double get totalCost => costPerKg > 0 && finalKg > 0 ? finalKg * costPerKg : inputCost;
  double get unitCost => finalKg > 0 ? totalCost / finalKg : 0;
  double? get wastePct => inputKg > 0 && finalKg > 0 ? (inputKg - finalKg).clamp(0, double.infinity) / inputKg * 100 : null;
}

String _ounceText(Map<String, dynamic> r, Map<String, String> codes) {
  final String u = '${r['ounce_uid'] ?? ''}';
  if (u.isNotEmpty && codes[u] != null) return codes[u]!;
  final double o = _n(r['ounce']);
  return o > 0 ? (o == o.roundToDouble() ? o.toStringAsFixed(0) : '$o') : '';
}

/// [mixes] = ردیف‌های purchases با is_mix=1؛ [sources] = mix_sources JOIN purchases (ستون‌های mix_purchase_id، weight، code، type_name، seller، price، gram، ounce، ounce_uid)
List<RepKout> repKouts(List<Map<String, dynamic>> mixes, List<Map<String, dynamic>> sources, {Map<String, String> ounceCodes = const <String, String>{}, DateTime? from, DateTime? to}) {
  final Map<int, List<RepLotIn>> ins = <int, List<RepLotIn>>{};
  for (final Map<String, dynamic> s in sources) {
    (ins[_n(s['mix_purchase_id']).toInt()] ??= <RepLotIn>[]).add(RepLotIn(
      code: '${s['code'] ?? ''}',
      type: '${s['type_name'] ?? ''}',
      seller: '${s['seller'] ?? ''}'.trim(),
      kg: _n(s['weight']),
      price: _n(s['price']),
      gram: _n(s['gram']) > 0 ? _n(s['gram']) : null,
      ounce: _ounceText(s, ounceCodes),
    ));
  }
  final List<RepKout> out = <RepKout>[
    for (final Map<String, dynamic> m in mixes)
      if (repInRange(m['date'], from, to))
        RepKout(
          id: _n(m['id']).toInt(),
          code: '${m['code'] ?? ''}',
          name: '${m['type_name'] ?? ''}',
          date: '${m['date'] ?? ''}',
          finalKg: _n(m['net_weight']),
          costPerKg: _n(m['price']),
          gram: _n(m['gram']) > 0 ? _n(m['gram']) : null,
          ounce: _ounceText(m, ounceCodes),
          open: '${m['mix_status'] ?? ''}' == 'open',
          inputs: ins[_n(m['id']).toInt()] ?? <RepLotIn>[],
        ),
  ];
  out.sort((RepKout a, RepKout b) => b.date.compareTo(a.date));
  return out;
}

/// جداسازی (از separations.list؛ جزئیات از separations.get)
class RepSep {
  RepSep(this.row);
  final Map<String, dynamic> row;
  int get id => _n(row['id']).toInt();
  String get date => '${row['date'] ?? ''}';
  String get note => '${row['note'] ?? ''}'.trim();
  double get inputKg => _n(row['input_kg']);
  double get outputKg => _n(row['output_kg']);
  double get wasteKg => _n(row['waste_kg']);
  double get inputCost => _n(row['input_cost']);
  double get costPerKg => _n(row['cost_per_kg']);
  int get outputsCount => _n(row['outputs_count']).toInt();
  String get title => note.isNotEmpty ? note : 'جداسازی شمارهٔ $id';
}

/// فیلتر بازهٔ تاریخ جداسازی‌ها
List<RepSep> repSeps(List<Map<String, dynamic>> rows, {DateTime? from, DateTime? to}) => <RepSep>[
      for (final Map<String, dynamic> r in rows)
        if (repInRange(r['date'], from, to)) RepSep(r),
    ]..sort((RepSep a, RepSep b) => b.date.compareTo(a.date));

// ---------------- دید کلی موجودی انبار (v96) ----------------

/// یک عملیات/وضعیت روی لات (متن + وزن اختیاری)
class RepStockOp {
  const RepStockOp(this.text, [this.kg]);
  final String text;
  final double? kg;
}

/// یک لات موجود در انبار
class RepStockLot {
  RepStockLot({
    required this.id,
    this.code = '',
    this.type = '',
    this.category = '',
    this.seller = '',
    this.date = '',
    this.netKg = 0,
    this.remainingKg = 0,
    this.smallLeft = 0,
    this.largeLeft = 0,
    this.gram,
    this.ounce = '',
    this.price = 0,
    this.warehouse = '',
    this.consigned = false,
    List<RepStockOp>? ops,
  }) : ops = ops ?? <RepStockOp>[];
  final int id;
  final String code, type, category, seller, date, ounce, warehouse;
  final double netKg, remainingKg, smallLeft, largeLeft, price;
  final double? gram;
  final bool consigned; // امانی (مال دیگران)
  final List<RepStockOp> ops;
  double get value => remainingKg * price;
}

class RepStockGroup {
  RepStockGroup(this.category, this.type);
  final String category, type;
  final List<RepStockLot> lots = <RepStockLot>[];
  String get label => category.isEmpty || type.contains(category) ? type : '$category — $type';
  double get remainingKg => lots.fold<double>(0, (double a, RepStockLot l) => a + l.remainingKg);
  double get netKg => lots.fold<double>(0, (double a, RepStockLot l) => a + l.netKg);
  double get value => lots.fold<double>(0, (double a, RepStockLot l) => a + (l.consigned ? 0 : l.value));
  double? get avgGram => _wAvg(lots.map((RepStockLot l) => (l.remainingKg, l.gram)));
  double get avgPrice {
    final double kg = lots.where((RepStockLot l) => !l.consigned).fold<double>(0, (double a, RepStockLot l) => a + l.remainingKg);
    return kg > 0 ? value / kg : 0;
  }
}

/// [lots] = ردیف‌های purchases با مانده (+ category_name)؛ [koutUse] = لات ⇒ (کیلوی رفته در کوت، کدهای کوت)؛
/// [koutInputs] = کوت ⇒ تعداد لات ورودی؛ [sold] = لات ⇒ کیلوی فروش‌رفته.
List<RepStockGroup> repStock(
  List<Map<String, dynamic>> lots, {
  Map<int, (double, String)> koutUse = const <int, (double, String)>{},
  Map<int, int> koutInputs = const <int, int>{},
  Map<int, double> sold = const <int, double>{},
  Map<String, String> ounceCodes = const <String, String>{},
  Map<String, String> warehouses = const <String, String>{},
  bool includeConsigned = true,
  String query = '',
}) {
  final String q = query.trim();
  final Map<String, RepStockGroup> g = <String, RepStockGroup>{};
  for (final Map<String, dynamic> p in lots) {
    final double rem = _n(p['remaining']);
    if (rem <= 0.0005) continue;
    final int mix = _n(p['is_mix']).toInt();
    if (mix == 3 && !includeConsigned) continue;
    final int id = _n(p['id']).toInt();
    final String code = '${p['code'] ?? ''}';
    final List<RepStockOp> ops = <RepStockOp>[];
    if (mix == 1) {
      final bool sep = '${p['mix_kind'] ?? ''}' == 'sep';
      final int n = koutInputs[id] ?? 0;
      ops.add(RepStockOp('${sep ? 'جداسازی' : 'کوت'}${n > 0 ? ' از ${faNum(n, dec: 0)} لات' : ''}${'${p['mix_status'] ?? ''}' == 'open' ? ' — در جریان' : ''}'));
    } else if (mix == 2) {
      ops.add(RepStockOp(code.startsWith('B') ? 'خروجی فراوری' : (code.startsWith('S') ? 'خروجی جداسازی' : 'خروجی فراوری / جداسازی')));
    } else if (mix == 3) {
      ops.add(const RepStockOp('امانی (پستهٔ دیگران)'));
    }
    final (double, String)? ku = koutUse[id];
    if (ku != null && ku.$1 > 0) ops.add(RepStockOp('رفته در کوت ${ku.$2}', ku.$1));
    final double s = sold[id] ?? 0;
    if (s > 0) ops.add(RepStockOp('فروش', s));
    if (_n(p['stock_hold']) > 0) ops.add(const RepStockOp('بی‌فی — منتظر ثبت فی'));
    final String type = _typeOf(p), cat = _catOf(p), seller = '${p['seller'] ?? ''}'.trim();
    if (q.isNotEmpty && !code.contains(q) && !type.contains(q) && !seller.contains(q) && !cat.contains(q)) continue;
    final String wh = '${p['warehouse_uid'] ?? ''}';
    final RepStockGroup grp = g.putIfAbsent('$cat|$type', () => RepStockGroup(cat, type));
    grp.lots.add(RepStockLot(
      id: id,
      code: code,
      type: type,
      category: cat,
      seller: seller,
      date: '${p['date'] ?? ''}',
      netKg: _n(p['net_weight']),
      remainingKg: rem,
      smallLeft: _n(p['small_sacks_remaining']),
      largeLeft: _n(p['large_sacks_remaining']),
      gram: _n(p['gram']) > 0 ? _n(p['gram']) : null,
      ounce: _ounceText(p, ounceCodes),
      price: _n(p['price']),
      warehouse: wh.isEmpty ? '' : (warehouses[wh] ?? ''),
      consigned: mix == 3,
      ops: ops,
    ));
  }
  for (final RepStockGroup x in g.values) {
    x.lots.sort((RepStockLot a, RepStockLot b) => b.date.compareTo(a.date));
  }
  return g.values.toList()..sort((RepStockGroup a, RepStockGroup b) => b.remainingKg.compareTo(a.remainingKg));
}
