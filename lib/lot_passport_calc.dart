// v115: شناسنامهٔ پسته (از لیست فروش) — منطق خالص (بدون Flutter؛ با flutter_test قابل‌آزمون).
// ورودی = پاسخ `lot_chain.get` (همان «مسیر پسته»؛ هیچ مبلغی ندارد) + انتقال‌های انبار + سند فروش محلی.
// خروجی = فهرست مرتب مراحل از ابتدا (خرید/باغ) تا انتها (همین فروش و نام خریدار). هیچ مبلغی در این فایل نیست.

import 'lot_chain_calc.dart' show chainDepths;

/// یک مرحله در شناسنامه.
/// kind: purchase | orchard | consign | lot | mix | separation | crack | workshop_internal | workshop_outside | transfer | sale
class PassportStep {
  final String kind;
  final String title;
  final String? code; // کد لاتی که این مرحله ساخت/به آن مربوط است
  final String? date; // میلادی (yyyy-mm-dd…)؛ نمایش شمسی در UI
  final double kg;
  final List<String> details; // سطرهای توضیح (فروشنده، نوع، ورودی‌ها، …)
  final double? yieldPct; // بازده عملیات برای همین مسیر (خروجی ÷ ورودی × ۱۰۰)
  final String? lotKey; // 'lot:ID' برای جای‌گذاری انتقال‌های انبار

  const PassportStep({
    required this.kind,
    required this.title,
    this.code,
    this.date,
    this.kg = 0,
    this.details = const <String>[],
    this.yieldPct,
    this.lotKey,
  });
}

/// شناسنامهٔ یک لاتِ فروخته‌شده در یک سند فروش.
class LotPassport {
  final String code;
  final String typeName;
  final double soldKg;
  final List<PassportStep> steps; // از ابتدا تا فروش (آخرین مرحله = فروش)
  final bool online; // false = فقط از دادهٔ گوشی/سیستم (خلاصه)
  final bool truncated;
  final String? note;

  const LotPassport({
    required this.code,
    required this.typeName,
    required this.soldKg,
    required this.steps,
    this.online = true,
    this.truncated = false,
    this.note,
  });
}

String passportKindLabel(String kind) {
  switch (kind) {
    case 'purchase':
      return 'خرید';
    case 'orchard':
      return 'برداشت باغ';
    case 'consign':
      return 'امانی';
    case 'lot':
      return 'لات';
    case 'mix':
      return 'کوت‌ریزی';
    case 'separation':
      return 'جداسازی';
    case 'crack':
      return 'شکستن';
    case 'workshop_internal':
      return 'فراوری (کارگاه داخلی)';
    case 'workshop_outside':
      return 'برون‌سپاری';
    case 'transfer':
      return 'انتقال انبار';
    case 'sale':
      return 'فروش';
    default:
      return kind;
  }
}

/// وزن با ارقام لاتین و بدون صفر اضافه (UI ارقام را فارسی می‌کند): 1250.0 ⇒ «1250 کیلو».
String passportKg(double v) {
  final String t = v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '$t کیلو';
}

double _n(dynamic v) => v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0.0);
String _s(dynamic v) => v == null ? '' : '$v'.trim();
bool _named(String s) => s.isNotEmpty && s != '—';

const Set<String> _skipKinds = <String>{'sale', 'sale_return', 'waste', 'purchase_return'};
const Set<String> _opKinds = <String>{'separation', 'crack', 'workshop_internal', 'workshop_outside'};

/// مراحل «پیش از فروش» یک لات از پاسخ `lot_chain.get` (دورترین اول، خود لات آخر).
/// خرید مستقیمِ یک لات با خودِ آن لات یک مرحله می‌شود («خرید از …» + کد و نوع).
List<PassportStep> passportStepsFromChain(Map<String, dynamic> r) {
  final Map<String, Map<String, dynamic>> nodes = <String, Map<String, dynamic>>{};
  for (final dynamic n in (r['nodes'] as List?) ?? const <dynamic>[]) {
    if (n is Map) nodes['${n['key']}'] = Map<String, dynamic>.from(n);
  }
  final Map<String, dynamic> lot = r['lot'] is Map ? Map<String, dynamic>.from(r['lot'] as Map) : <String, dynamic>{};
  final String root = 'lot:${lot['id']}';
  final Map<String, int> depth = <String, int>{...chainDepths(r['up']), root: 0};

  // یال‌های درون زیرگراف «اجداد» (بدون برگشت از فروش)
  final Map<String, List<Map<String, dynamic>>> inE = <String, List<Map<String, dynamic>>>{};
  final Map<String, List<Map<String, dynamic>>> outE = <String, List<Map<String, dynamic>>>{};
  for (final dynamic e in (r['edges'] as List?) ?? const <dynamic>[]) {
    if (e is! Map) continue;
    final String f = '${e['from']}', t = '${e['to']}';
    if (!depth.containsKey(f) || !depth.containsKey(t) || e['via'] == 'sale_return') continue;
    final Map<String, dynamic> m = Map<String, dynamic>.from(e);
    (inE[t] ??= <Map<String, dynamic>>[]).add(m);
    (outE[f] ??= <Map<String, dynamic>>[]).add(m);
  }

  Map<String, dynamic> node(String k) => nodes[k] ?? <String, dynamic>{'key': k, 'kind': k.startsWith('lot:') ? 'lot' : k.split(':').first, 'label': k};
  Map<String, dynamic> meta(String k) => node(k)['meta'] is Map ? Map<String, dynamic>.from(node(k)['meta'] as Map) : <String, dynamic>{};
  String kindOf(String k) {
    if (k == root && lot['is_mix'] is num && (lot['is_mix'] as num).toInt() == 1) return 'mix';
    return _s(node(k)['kind']);
  }

  String codeOf(String k) => _s(node(k)['code']).isNotEmpty ? _s(node(k)['code']) : (k == root ? _s(lot['code']) : '');
  String typeOf(String k) {
    final Map<String, dynamic> m = meta(k);
    final String cat = k == root ? _s(lot['category']) : _s(m['category']);
    final String type = k == root ? _s(lot['type_name']) : (_s(m['type_name']).isNotEmpty ? _s(m['type_name']) : _s(node(k)['label']));
    return '$cat $type'.trim();
  }

  double lotKg(String k) => k == root ? _n(lot['net_weight']) : _n(node(k)['kg']);

  // v120: کنار هر کد، نام فروشندهٔ لات (یا اگر نام فروشنده نیست/دسترسی ندارد، نام لات = دسته و نوع)
  String sellerOf(String k) => k == root ? _s(lot['seller']) : _s(meta(k)['seller']);
  String whoOf(String k) => _named(sellerOf(k)) ? sellerOf(k) : typeOf(k);
  String lotRef(String k) {
    final String c = codeOf(k), w = whoOf(k);
    if (c.isEmpty) return w.isNotEmpty ? w : _s(node(k)['label']);
    return w.isEmpty ? c : '$c ($w)';
  }

  // لات‌هایی که فقط از یک «خرید» با همان شناسه آمده‌اند ⇒ با مرحلهٔ خرید یکی می‌شوند
  final Set<String> merged = <String>{};
  for (final String k in depth.keys) {
    if (!k.startsWith('purchase:')) continue;
    final String l = 'lot:${k.substring(9)}';
    if (!depth.containsKey(l)) continue;
    final List<Map<String, dynamic>> ins = inE[l] ?? const <Map<String, dynamic>>[];
    if (ins.length == 1 && ins.first['from'] == k) merged.add(l);
  }

  final List<String> keys = depth.keys.where((String k) => !_skipKinds.contains(kindOf(k)) && !merged.contains(k)).toList()
    ..sort((String a, String b) {
      final int d = depth[b]!.compareTo(depth[a]!);
      if (d != 0) return d;
      final int t = _s(node(a)['date']).compareTo(_s(node(b)['date']));
      return t != 0 ? t : a.compareTo(b);
    });

  String inputLine(Map<String, dynamic> e) {
    return '${lotRef('${e['from']}')}: ${passportKg(_n(e['kg']))}'; // v120: کد + فروشنده/نام لات
  }

  final List<PassportStep> out = <PassportStep>[];
  for (final String k in keys) {
    final String kind = kindOf(k);
    final Map<String, dynamic> n = node(k);
    final Map<String, dynamic> m = meta(k);
    final String date = _s(n['date']);
    if (kind == 'purchase') {
      final String l = 'lot:${k.substring(9)}';
      final String seller = _s(m['seller']).isNotEmpty ? _s(m['seller']) : _s(n['label']);
      final bool withLot = merged.contains(l);
      out.add(PassportStep(
        kind: 'purchase',
        title: _named(seller) ? 'خرید از $seller' : 'خرید',
        code: withLot ? codeOf(l) : _s(n['code']),
        date: date,
        kg: withLot ? lotKg(l) : _n(n['kg']),
        details: <String>[if (withLot && typeOf(l).isNotEmpty) typeOf(l)],
        lotKey: withLot ? l : null,
      ));
    } else if (kind == 'orchard' || kind == 'consign') {
      out.add(PassportStep(kind: kind, title: '${passportKindLabel(kind)} — ${_s(n['label'])}', date: date, kg: _n(n['kg'])));
    } else if (kind == 'lot' || kind == 'mix') {
      final List<Map<String, dynamic>> ins = inE[k] ?? const <Map<String, dynamic>>[];
      final bool mix = kind == 'mix';
      final String seller = sellerOf(k);
      out.add(PassportStep(
        kind: mix ? 'mix' : 'lot',
        title: mix ? 'کوت‌ریزی (مخلوط) ⇐ لات ${lotRef(k)}' : 'لات ${lotRef(k)}', // v120: با نام فروشنده/لات
        code: codeOf(k),
        date: k == root ? _s(lot['date']) : date,
        kg: lotKg(k),
        details: <String>[
          if (typeOf(k).isNotEmpty) 'دسته و نوع: ${typeOf(k)}',
          if (!mix && _named(seller)) 'فروشنده: $seller',
          if (mix && ins.isNotEmpty) 'ورودی‌ها: ${ins.map(inputLine).join('، ')}',
        ],
        lotKey: k,
      ));
    } else if (_opKinds.contains(kind)) {
      final List<Map<String, dynamic>> ins = inE[k] ?? const <Map<String, dynamic>>[];
      final List<Map<String, dynamic>> outs = outE[k] ?? const <Map<String, dynamic>>[];
      final double inKg = ins.fold<double>(0, (double a, Map<String, dynamic> e) => a + _n(e['kg']));
      final double outKg = outs.fold<double>(0, (double a, Map<String, dynamic> e) => a + _n(e['kg']));
      final String party = _s(m['party']);
      out.add(PassportStep(
        kind: kind,
        title: _s(n['label']).isNotEmpty ? _s(n['label']) : passportKindLabel(kind),
        date: date,
        kg: inKg > 0 ? inKg : _n(n['kg']),
        details: <String>[
          if (ins.isNotEmpty) 'ورودی: ${ins.map(inputLine).join('، ')}',
          if (outs.isNotEmpty) 'خروجی: ${outs.map((Map<String, dynamic> e) => '${lotRef('${e['to']}')}: ${passportKg(_n(e['kg']))}').join('، ')}',
          if (kind == 'workshop_outside' && _named(party)) 'نزد: $party',
        ],
        yieldPct: inKg > 0 && outKg > 0 ? outKg / inKg * 100 : null,
      ));
    }
  }
  return out;
}

/// انتقال‌های انبار را بلافاصله پس از مرحلهٔ همان لات می‌گذارد (به ترتیب تاریخ). [names] = uid انبار ⇒ نام.
List<PassportStep> passportWithTransfers(List<PassportStep> steps, List<Map<String, dynamic>> transfers, Map<String, String> names) {
  final Map<String, List<Map<String, dynamic>>> byLot = <String, List<Map<String, dynamic>>>{};
  for (final Map<String, dynamic> t in transfers) {
    if (t['cancelled'] == true || t['cancelled'] == 1) continue;
    (byLot['lot:${t['lot_id']}'] ??= <Map<String, dynamic>>[]).add(t);
  }
  if (byLot.isEmpty) return steps;
  String wh(dynamic uid) => names[_s(uid)] ?? (_s(uid).isEmpty ? '—' : 'انبار ${_s(uid)}');
  final List<PassportStep> out = <PassportStep>[];
  for (final PassportStep s in steps) {
    out.add(s);
    final List<Map<String, dynamic>> ts = byLot.remove(s.lotKey) ?? const <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> sorted = List<Map<String, dynamic>>.of(ts)..sort((Map<String, dynamic> a, Map<String, dynamic> b) => _s(a['date']).compareTo(_s(b['date'])));
    for (final Map<String, dynamic> t in sorted) {
      out.add(PassportStep(
        kind: 'transfer',
        title: 'انتقال از ${wh(t['from_warehouse_uid'])} به ${wh(t['to_warehouse_uid'])}',
        code: s.code,
        date: _s(t['date']),
        kg: _n(t['kg']),
        details: <String>[if (_s(t['note']).isNotEmpty) _s(t['note'])],
      ));
    }
  }
  return out;
}

/// مرحلهٔ آخر: همین فروش (نام خریدار، تاریخ، وزن این قلم). بدون مبلغ.
PassportStep passportSaleStep(Map<String, dynamic> sale, Map<String, dynamic> item) {
  final String buyer = _s(sale['buyer']);
  return PassportStep(
    kind: 'sale',
    title: buyer.isEmpty ? 'فروش' : 'فروش به $buyer',
    code: _s(item['code']),
    date: _s(sale['date']),
    kg: _n(item['weight']) > 0 ? _n(item['weight']) : _n(sale['net_weight']),
    details: <String>[if (buyer.isNotEmpty) 'خریدار: $buyer'],
  );
}

/// شناسنامهٔ خلاصه از دادهٔ همین دستگاه (بدون اینترنت یا بدون دسترسی مسیر): لات + فروش.
/// [purchase] = ردیف محلی خرید/لات (seller, date, net_weight, is_mix, type_name, code). [mixSources] = ردیف‌های لات‌های ورودی کوت‌ریزی (اختیاری).
LotPassport passportLocal(Map<String, dynamic> sale, Map<String, dynamic> item, Map<String, dynamic>? purchase,
    {List<Map<String, dynamic>> mixSources = const <Map<String, dynamic>>[], String? note}) {
  final Map<String, dynamic> p = purchase ?? <String, dynamic>{};
  final String code = _s(item['code']).isNotEmpty ? _s(item['code']) : _s(p['code']);
  final String type = '${_s(item['category_name'])} ${_s(item['type_name']).isNotEmpty ? _s(item['type_name']) : _s(p['type_name'])}'.trim();
  final int isMix = p['is_mix'] is num ? (p['is_mix'] as num).toInt() : 0;
  final String seller = _s(p['seller']);
  final List<PassportStep> steps = <PassportStep>[
    for (final Map<String, dynamic> m in mixSources)
      PassportStep(
        kind: 'purchase',
        title: _named(_s(m['seller'])) ? 'خرید از ${_s(m['seller'])}' : 'خرید',
        code: _s(m['code']),
        date: _s(m['date']),
        kg: _n(m['weight'] ?? m['net_weight']),
        details: <String>[if (_s(m['type_name']).isNotEmpty) _s(m['type_name'])],
      ),
    PassportStep(
      kind: isMix == 1 ? 'mix' : 'purchase',
      title: isMix == 1 ? 'کوت‌ریزی (مخلوط) ⇐ لات $code' : (isMix == 0 && _named(seller) ? 'خرید از $seller' : 'لات $code'),
      code: code,
      date: _s(p['date']).isNotEmpty ? _s(p['date']) : _s(item['purchase_date']),
      kg: _n(p['net_weight']) > 0 ? _n(p['net_weight']) : _n(item['p_net_weight']),
      details: <String>[if (type.isNotEmpty) type],
    ),
    passportSaleStep(sale, item),
  ];
  return LotPassport(code: code, typeName: type, soldKg: _n(item['weight']), steps: steps, online: false, note: note);
}

/// شناسنامهٔ کامل یک قلم فروش از پاسخ سرور (+ انتقال‌ها) و سند فروش.
LotPassport passportOnline(Map<String, dynamic> sale, Map<String, dynamic> item, Map<String, dynamic> chain,
    {List<Map<String, dynamic>> transfers = const <Map<String, dynamic>>[], Map<String, String> warehouseNames = const <String, String>{}}) {
  final Map<String, dynamic> lot = chain['lot'] is Map ? Map<String, dynamic>.from(chain['lot'] as Map) : <String, dynamic>{};
  final List<PassportStep> steps = passportWithTransfers(passportStepsFromChain(chain), transfers, warehouseNames);
  return LotPassport(
    code: _s(lot['code']).isNotEmpty ? _s(lot['code']) : _s(item['code']),
    typeName: '${_s(lot['category'])} ${_s(lot['type_name'])}'.trim(),
    soldKg: _n(item['weight']),
    steps: <PassportStep>[...steps, passportSaleStep(sale, item)],
    truncated: chain['truncated'] == true,
  );
}
