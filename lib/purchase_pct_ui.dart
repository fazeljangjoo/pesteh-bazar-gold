import 'package:flutter/material.dart';

import 'buy_mode_ui.dart'; // v85: سه روش خرید
import 'db.dart';
import 'entity_store.dart' show EntityStore;
import 'fmt.dart' show Fmt, MoneyField;
import 'perms.dart';
import 'pricing_engine.dart';
import 'utils.dart' show ThousandsInputFormatter, faCcy, parseNum; // v91: روش خرید ارزی
import 'warehouse_ui.dart' show StockApi;

/// v84 — درصدهای فرم خرید دقیقاً مثل اتاق انس (فایل مشترک اندروید و ویندوز):
///   ثبت: ردیف‌های پویا «نوع درصد (pct_defs) + درصد + گرم مغز در ۱۰۰ گرم»؛ جمع ≤ ۱۰۰.
///   قیمت (فقط مالک و حسابدار = مجوز price.view): مثل «قطعی‌سازی پذیرش» — قیمت پایه + «خرید گرمی» پستهٔ اصلی،
///   برای هر درصد «قیمت جدا» + «خرید گرمی»؛ میانگین هر کیلو و مبلغ کل با همان موتور (pricing_engine = آینهٔ pb_price_blend).
///   ذخیره: چهار درصد اصلی ⇒ ستون‌های pct_*؛ بقیه و گرم‌های مغز ⇒ custom_specs (برچسب «…» با مقدار «x%» و «گرم مغز …»).
///   فی خرید = میانگین هر کیلوی محاسبه‌شده (اگر قیمت جدا دارد)، وگرنه قیمت پایه.
/// v85: «خرید گرمی» قبلی ⇒ «فی پایه ۵۰ گرم» (فی ÷ ۵۰ × گرم)؛ «خرید گرمی» تازه = فی هر گرم (فی پایه ۵۰ گرم = فی × ۵۰؛ فی مؤثر = فی × گرم)؛
///   «خرید با یک فی». پستهٔ اصلی و هر درصد یکی از این سه را دارد (buy_mode_ui.dart). گرم پستهٔ اصلی = گرم فرم خرید (یا مقدار جدا).

const Map<String, String> kPctCoreCols = <String, String>{'tuchin': 'pct_tuchin', 'dombest': 'pct_dombest', 'crooked': 'pct_crooked', 'khandan': 'pct_khandan'};
const List<Map<String, dynamic>> _kFallbackDefs = <Map<String, dynamic>>[
  <String, dynamic>{'key': 'tuchin', 'label': 'توچین'},
  <String, dynamic>{'key': 'dombest', 'label': 'دهن‌بست'},
  <String, dynamic>{'key': 'crooked', 'label': 'کج'},
  <String, dynamic>{'key': 'khandan', 'label': 'خندان'},
];
const String _kKernelPrefix = 'گرم مغز ';

double? _num(String s) {
  final String t = s.trim().replaceAll('٫', '.').replaceAll(',', '');
  const String fa = '۰۱۲۳۴۵۶۷۸۹';
  final StringBuffer b = StringBuffer();
  for (final int r in t.runes) {
    final String ch = String.fromCharCode(r);
    final int i = fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : ch);
  }
  return double.tryParse(b.toString().replaceAll('%', ''));
}

String _plain(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

class PurchasePctRow {
  PurchasePctRow({this.defKey, String pct = '', String kernel = ''})
      : pct = TextEditingController(text: pct),
        kernel = TextEditingController(text: kernel);
  String? defKey;
  final TextEditingController pct;
  final TextEditingController kernel;
  bool separate = false; // «قیمت جدا» (خاموش = فقط ثبت درصد)
  BuyMode mode = BuyMode.fixed; // v85: یک فی / فی پایه ۵۰ گرم / خرید گرمی
  bool get gram => buyModeIsGram(mode);
  final TextEditingController q = TextEditingController();
  final TextEditingController g = TextEditingController();
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[pct, kernel, q, g]) {
      c.dispose();
    }
  }
}

/// v91: نتیجهٔ قیمت‌گذاری فرم خرید به واحد سند (ریال/تومان، یا ارز با اعشار).
class PctBlend {
  const PctBlend._(this.ok, this.error, this.avgPerKg, this.total, this.lines);
  factory PctBlend.from(PriceBlendResult r, double scale) => PctBlend._(
        r.ok,
        r.error,
        r.avgPerKg / scale,
        r.total / scale,
        scale == 1
            ? r.lines
            : <PriceBlendLine>[
                for (final PriceBlendLine l in r.lines)
                  PriceBlendLine(pct: l.pct, q: l.q == null ? null : l.q! / scale, effQ: l.effQ == null ? null : l.effQ! / scale, gramMode: l.gramMode, g: l.g),
              ],
      );
  final bool ok;
  final String? error;
  final double avgPerKg;
  final double total;
  final List<PriceBlendLine> lines;
}

class PurchasePctCtl {
  /// v95: [sale] ⇒ همین درصدها و قیمت‌گذاری در فرم فروش (دسترسی قیمت فروش، برچسب‌های «فروش»).
  PurchasePctCtl({this.sale = false, this.allowPricing = true});
  final bool sale;
  /// v96: false ⇒ فقط درصدها و گرم مغز هر درصد (خروجی کوت/جداسازی؛ بدون قیمت‌گذاری)
  final bool allowPricing;
  final List<PurchasePctRow> rows = <PurchasePctRow>[];
  List<Map<String, dynamic>> defs = _kFallbackDefs;
  BuyMode baseMode = BuyMode.fixed; // v85: روش خرید پستهٔ اصلی
  bool get baseGram => buyModeIsGram(baseMode);
  final TextEditingController baseG = TextEditingController(); // خالی ⇒ گرم فرم خرید
  /// گرم ثبت‌شده در فرم خرید (پیش‌فرض «گرم» پستهٔ اصلی در دو حالت گرمی).
  double? Function()? gramSource;
  double refGram = 50;
  static double? _cachedRef;

  static bool get canPrice => StaffPerms.I.canPriceIn('purchases'); // v87: قیمت بخش خرید
  bool get canPriceHere => allowPricing && (sale ? StaffPerms.I.canPriceIn('sales') : canPrice); // v95 · v96
  String get _verb => sale ? 'فروش' : 'خرید';

  // ── v91: روش خرید ارزی — در سند ارزی همهٔ قیمت‌های روش خرید (پایه، قیمت جدای درصدها) به همان ارز و با اعشار ──
  String? fxCcy;
  int fxDecimals = 2;
  bool get fx => fxCcy != null;

  /// ارز سند عوض شد (ریال ⇄ ارز یا ارز دیگر) ⇒ قیمت‌های جدای درصدها پاک می‌شوند تا عدد ریالی به‌جای ارزی خوانده نشود.
  /// true = قیمتی پاک شد.
  bool syncFx(String? ccy, int decimals) {
    fxDecimals = decimals;
    if (ccy == fxCcy) return false;
    fxCcy = ccy;
    bool cleared = false;
    for (final PurchasePctRow r in rows) {
      if (r.q.text.trim().isNotEmpty) {
        r.q.clear();
        cleared = true;
      }
    }
    return cleared;
  }

  /// قیمت جدای یک ردیف درصد: ارزی (عدد اعشاری) یا ریالی/تومانی (واحد ذخیره).
  double? qOf(PurchasePctRow r) {
    if (!fx) return MoneyField.stored(r.q)?.toDouble();
    final double? v = parseNum(r.q.text);
    return (v == null || v < 0) ? null : v;
  }

  /// نمایش مبلغ به ارز سند (یا واحد پول برنامه).
  String money(num v) => fx ? faCcy(fxCcy!, v, dec: fxDecimals) : Fmt.money(v);

  /// تعریف درصدها (اتاق انس) + گرم مرجع R (سرور؛ آفلاین ⇒ آخرین مقدار یا ۵۰).
  Future<void> init() async {
    try {
      final List<Map<String, dynamic>> d = (await EntityStore.I.list('pct_defs')).where((Map<String, dynamic> x) => x['active'] != false && x['active'] != 0).toList()
        ..sort((Map<String, dynamic> a, Map<String, dynamic> b) => ((a['sort'] as num?) ?? 0).compareTo((b['sort'] as num?) ?? 0));
      if (d.isNotEmpty) defs = d;
    } catch (_) {}
    refGram = _cachedRef ?? 50;
    if (canPriceHere) {
      try {
        final Map<String, dynamic> r = await StockApi.call('intake.price_settings');
        final double? v = (r['ref_gram'] as num?)?.toDouble();
        if (v != null && v > 0) refGram = _cachedRef = v;
      } catch (_) {}
    }
  }

  String labelOf(String? key) {
    for (final Map<String, dynamic> d in defs) {
      if (d['key'] == key) return '${d['label'] ?? key}';
    }
    return key ?? '';
  }

  String? keyOfLabel(String label) {
    for (final Map<String, dynamic> d in defs) {
      if ('${d['label']}' == label) return '${d['key']}';
    }
    return null;
  }

  /// آیا این مشخصهٔ ذخیره‌شده مال همین بخش است (درصد یا گرم مغز)؟ ⇒ در فهرست «مشخصات دلخواه» نشان داده نشود.
  bool ownsSpec(String label, String value) =>
      label.startsWith(_kKernelPrefix) || (value.trim().endsWith('%') && keyOfLabel(label) != null);

  /// بارگذاری از خرید ذخیره‌شده (ستون‌های pct_* + custom_specs).
  void loadFrom(Map<String, dynamic> e) {
    final Map<String, String> kernels = <String, String>{};
    final List<Map<String, String>> specs = AppDb.decodeCustomSpecs(e['custom_specs'] as String?);
    for (final Map<String, String> s in specs) {
      final String l = s['label'] ?? '', v = s['value'] ?? '';
      if (l.startsWith(_kKernelPrefix)) kernels[l.substring(_kKernelPrefix.length)] = v;
    }
    for (final MapEntry<String, String> c in kPctCoreCols.entries) {
      final Object? v = e[c.value];
      if (v is num) rows.add(PurchasePctRow(defKey: c.key, pct: _plain(v.toDouble()), kernel: kernels[labelOf(c.key)] ?? ''));
    }
    for (final Map<String, String> s in specs) {
      final String l = s['label'] ?? '', v = s['value'] ?? '';
      if (l.startsWith(_kKernelPrefix) || !v.trim().endsWith('%')) continue;
      final String? k = keyOfLabel(l);
      if (k == null || kPctCoreCols.containsKey(k)) continue;
      final double? p = _num(v);
      if (p != null) rows.add(PurchasePctRow(defKey: k, pct: _plain(p), kernel: kernels[l] ?? ''));
    }
  }

  double get sum => rows.fold<double>(0, (double s, PurchasePctRow r) => s + (_num(r.pct.text) ?? 0));

  String? validate() {
    final Set<String> seen = <String>{};
    for (final PurchasePctRow r in rows) {
      if (r.defKey == null) return 'برای هر ردیف درصد، نوع درصد را انتخاب کنید';
      if (!seen.add(r.defKey!)) return 'هر نوع درصد فقط یک‌بار می‌تواند باشد';
      final double p = _num(r.pct.text) ?? -1;
      if (p < 0 || p > 100) return 'درصد «${labelOf(r.defKey)}» باید بین ۰ و ۱۰۰ باشد';
      final double? k = r.kernel.text.trim().isEmpty ? null : _num(r.kernel.text);
      if (k != null && (k <= 0 || k > 100)) return 'گرم مغز «${labelOf(r.defKey)}» باید بین ۰ و ۱۰۰ باشد';
      if (canPriceHere && r.separate && (qOf(r) ?? -1) < 0) return 'قیمت «${labelOf(r.defKey)}» را وارد کنید';
      if (canPriceHere && r.separate && r.gram) {
        final double? g = _num(r.g.text) ?? k;
        if (g == null || g <= 0 || g > 100) return '«گرم مغز در ۱۰۰ گرم» برای «${labelOf(r.defKey)}» را وارد کنید';
      }
    }
    if (sum > 100.0001) return 'جمع درصدها از ۱۰۰ بیشتر است';
    if (canPriceHere && baseGram && ((baseGram0 ?? 0) <= 0 || (baseGram0 ?? 0) > 100)) return '«گرم» پستهٔ اصلی را (بیشتر از ۰ تا ۱۰۰) در فرم $_verb وارد کنید';
    return null;
  }

  /// ستون‌های چهار درصد اصلی (غایب ⇒ null).
  Map<String, dynamic> fields() {
    final Map<String, dynamic> out = <String, dynamic>{for (final String c in kPctCoreCols.values) c: null};
    for (final PurchasePctRow r in rows) {
      final String? col = kPctCoreCols[r.defKey];
      if (col != null) out[col] = _num(r.pct.text);
    }
    return out;
  }

  /// درصدهای غیراصلی و گرم‌های مغز ⇒ مشخصات.
  List<Map<String, String>> specRows() => <Map<String, String>>[
        for (final PurchasePctRow r in rows)
          if (r.defKey != null && !kPctCoreCols.containsKey(r.defKey) && _num(r.pct.text) != null)
            <String, String>{'label': labelOf(r.defKey), 'value': '${_plain(_num(r.pct.text)!)}%'},
        for (final PurchasePctRow r in rows)
          if (r.defKey != null && _num(r.kernel.text) != null) <String, String>{'label': '$_kKernelPrefix${labelOf(r.defKey)}', 'value': _plain(_num(r.kernel.text)!)},
      ];

  bool get pricing => canPriceHere && (baseGram || rows.any((PurchasePctRow r) => r.separate));

  /// v85: گرم پستهٔ اصلی برای حالت‌های گرمی: مقدار جدا یا گرم فرم خرید.
  double? get baseGram0 => gramSource?.call() ?? _num(baseG.text); // v87: گرم فرم خرید

  /// v85: برچسب فیلد قیمت فرم خرید بر اساس روش خرید پستهٔ اصلی.
  String priceLabel({required bool pricedRows}) {
    switch (baseMode) {
      case BuyMode.base50:
        return '${buyModeBaseName(refGram)} (پستهٔ اصلی) — فی $_verb = فی ÷ ${_plain(refGram)} × گرم';
      case BuyMode.perGram:
        return 'فی هر گرم (پستهٔ اصلی) — فی $_verb = فی × گرم';
      case BuyMode.fixed:
        return pricedRows ? 'قیمت پایه (هر کیلو) — فی $_verb از قیمت‌گذاری درصدها' : 'فی $_verb (به ازای هر کیلو)';
    }
  }

  /// قیمت‌گذاری با موتور اتاق انس. null ⇒ قیمت پایه یا وزن نامعتبر.
  /// v91: سند ارزی ⇒ موتور (که مثل سرور به عدد صحیح گرد می‌کند) روی مبالغ × ۱۰^اعشار اجرا و نتیجه برگردانده می‌شود
  /// تا گرد کردن به اندازهٔ اعشار ارز (مثلاً سنت) باشد؛ خود موتور و هم‌خوانی‌اش با PHP دست نمی‌خورد.
  PctBlend? blend(num? basePrice, double netKg) {
    if (basePrice == null || basePrice <= 0 || netKg <= 0) return null;
    double scale = 1;
    if (fx) {
      for (int i = 0; i < fxDecimals; i++) {
        scale *= 10;
      }
    }
    final PriceBlendResult r = priceBlend(<String, dynamic>{
      'base_price': buyModeEngineValue(baseMode, basePrice.toDouble(), refGram) * scale, // v85
      'weight_kg': netKg,
      'ref_gram': refGram,
      'items': <Map<String, dynamic>>[
        for (final PurchasePctRow r in rows)
          if (r.separate && canPriceHere)
            <String, dynamic>{
              'pct': _num(r.pct.text) ?? 0,
              'q': qOf(r) == null ? null : buyModeEngineValue(r.mode, qOf(r)!, refGram) * scale, // v85 · v91: ارزی یا ریالی
              'gram_mode': r.gram,
              'g': _num(r.g.text) ?? _num(r.kernel.text),
            }
          else
            <String, dynamic>{'pct': _num(r.pct.text) ?? 0, 'q': null},
      ],
      if (baseGram) ...<String, dynamic>{'base_gram_mode': true, 'base_g': baseGram0},
    });
    return PctBlend.from(r, scale);
  }

  void dispose() {
    baseG.dispose();
    for (final PurchasePctRow r in rows) {
      r.dispose();
    }
  }
}

/// بخش «درصدها» (+ قیمت‌گذاری برای مالک/حسابدار) فرم خرید.
class PurchasePctSection extends StatelessWidget {
  const PurchasePctSection({super.key, required this.ctl, required this.basePrice, required this.netKg, required this.onChanged, this.readOnly = false, this.priceField});
  /// v87: فیلد «فی» فرم خرید (فقط مالک/حسابدار) ⇒ زیر «روش خرید پستهٔ اصلی» نمایش داده می‌شود.
  final Widget? priceField;
  final PurchasePctCtl ctl;
  final num? basePrice;
  final double netKg;
  final VoidCallback onChanged;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final bool price = ctl.canPriceHere; // v95: فروش ⇒ دسترسی قیمت فروش
    final PctBlend? res = ctl.pricing ? ctl.blend(basePrice, netKg) : null;
    final double sum = ctl.sum;
    InputDecoration dec(String l, {String? suffix, String? helper}) => InputDecoration(labelText: l, suffixText: suffix, helperText: helper, border: const OutlineInputBorder(), isDense: true);
    TextField num(TextEditingController c, String l, {String? suffix, double? width, bool money = false}) => TextField(
          controller: c,
          enabled: !readOnly,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: money ? <ThousandsInputFormatter>[ThousandsInputFormatter()] : null, // v112: مبلغ با جداکنندهٔ سه‌رقمی
          decoration: dec(l, suffix: suffix),
          onChanged: (_) => onChanged(),
        );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          Row(children: <Widget>[
            const Expanded(child: Text('درصدها (مثل اتاق انس)', style: TextStyle(fontWeight: FontWeight.bold))),
            Text('جمع: ${_plain(double.parse(sum.toStringAsFixed(2)))}٪', style: TextStyle(color: sum > 100.0001 ? Colors.red : null, fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 8),
          for (int i = 0; i < ctl.rows.length; i++) _row(context, ctl.rows[i], i, res, price, num, dec),
          if (!readOnly)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: () {
                  ctl.rows.add(PurchasePctRow());
                  onChanged();
                },
                icon: const Icon(Icons.add),
                label: const Text('افزودن درصد'),
              ),
            ),
          if (price) ...<Widget>[
            const Divider(),
            // v85: روش خرید پستهٔ اصلی (فیلد «فی» فرم خرید طبق همین روش خوانده می‌شود)
            BuyModeChips(
              label: ctl.sale ? 'روش فروش پستهٔ اصلی:' : 'روش خرید پستهٔ اصلی:',
              labels: ctl.sale ? kSellModeLabels : kBuyModeLabels, // v95
              value: ctl.baseMode,
              enabled: !readOnly,
              onChanged: (BuyMode m) {
                ctl.baseMode = m;
                onChanged();
              },
            ),
            if (priceField != null) Padding(padding: const EdgeInsets.only(top: 6), child: priceField!),
            // v87: گرم پستهٔ اصلی همان «گرم» فرم خرید/فروش است (دوباره پرسیده نمی‌شود)
            if (ctl.baseGram) ...<Widget>[
              Text(ctl.gramSource?.call() == null ? '«گرم» را در همین فرم وارد کنید تا فی مؤثر حساب شود' : 'گرم پستهٔ اصلی (از فرم): ${_plain(ctl.gramSource!.call()!)}',
                  style: TextStyle(color: ctl.gramSource?.call() == null ? Colors.red : Colors.black54)),
              buyModeInfo(context, ctl.baseMode, input: basePrice?.toDouble(), gram: ctl.baseGram0, ref: ctl.refGram, fmt: ctl.fx ? ctl.money : null),
            ],
            if (ctl.pricing)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(8)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                  const Text('نتیجهٔ قیمت‌گذاری', style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('وزن خالص: ${Fmt.kg(netKg)}  •  روش ${ctl._verb} پستهٔ اصلی: ${(ctl.sale ? kSellModeLabels : kBuyModeLabels)[ctl.baseMode]}'),
                  if (res == null)
                    const Text('قیمت پایه و وزن را وارد کنید', style: TextStyle(color: Colors.black54))
                  else if (!res.ok)
                    Text('محاسبه ممکن نیست (${res.error})', style: const TextStyle(color: Colors.red))
                  else ...<Widget>[
                    Text('میانگین هر کیلو (فی ${ctl._verb}): ${ctl.money(res.avgPerKg)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('مبلغ کل: ${ctl.money(res.total)}'),
                  ],
                ]),
              ),
          ],
        ]),
      ),
    );
  }

  Widget _row(BuildContext context, PurchasePctRow r, int i, PctBlend? res, bool price,
      TextField Function(TextEditingController, String, {String? suffix, double? width, bool money}) num, InputDecoration Function(String, {String? suffix, String? helper}) dec) {
    double? eff;
    if (res != null && res.ok && i < res.lines.length) eff = res.lines[i].effQ;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
          SizedBox(
            width: 180,
            child: DropdownButtonFormField<String>(
              initialValue: ctl.defs.any((Map<String, dynamic> d) => d['key'] == r.defKey) ? r.defKey : null,
              isExpanded: true,
              decoration: dec('نوع درصد'),
              items: <DropdownMenuItem<String>>[
                for (final Map<String, dynamic> d in ctl.defs) DropdownMenuItem<String>(value: '${d['key']}', child: Text('${d['label'] ?? d['key']}')),
              ],
              onChanged: readOnly
                  ? null
                  : (String? v) {
                      r.defKey = v;
                      onChanged();
                    },
            ),
          ),
          SizedBox(width: 110, child: num(r.pct, 'درصد', suffix: '٪')),
          SizedBox(width: 150, child: num(r.kernel, 'گرم مغز (اختیاری)', suffix: 'g')),
          if (!readOnly)
            IconButton(
              tooltip: 'حذف ردیف',
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                ctl.rows.remove(r);
                r.dispose();
                onChanged();
              },
            ),
        ]),
        if (price) ...<Widget>[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('قیمت جدا'),
            value: r.separate,
            onChanged: readOnly
                ? null
                : (bool? v) {
                    r.separate = v == true;
                    if (!r.separate) r.mode = BuyMode.fixed;
                    final double? k = _num(r.kernel.text);
                    if (r.separate && k != null) {
                      r.mode = BuyMode.base50; // مثل اتاق انس: گرم ثبت‌شده خودکار اعمال می‌شود
                      if (r.g.text.trim().isEmpty) r.g.text = _plain(k);
                    }
                    onChanged();
                  },
          ),
          if (r.separate) ...<Widget>[
            // v85: سه روش خرید برای هر درصد
            BuyModeChips(
              value: r.mode,
              labels: ctl.sale ? kSellModeLabels : kBuyModeLabels, // v95
              enabled: !readOnly,
              onChanged: (BuyMode m) {
                r.mode = m;
                final double? k = _num(r.kernel.text);
                if (m != BuyMode.fixed && r.g.text.trim().isEmpty && k != null) r.g.text = _plain(k);
                onChanged();
              },
            ),
            if (ctl.fx) // v91: قیمت جدای درصد به ارز سند (اعشاری)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: num(r.q, '${buyModeInputLabel(r.mode, of: ctl.labelOf(r.defKey), ref: ctl.refGram)} — ارزی', suffix: ctl.fxCcy, money: true),
              )
            else
              MoneyField(controller: r.q, label: buyModeInputLabel(r.mode, of: ctl.labelOf(r.defKey), ref: ctl.refGram), onChanged: onChanged),
            if (r.gram) num(r.g, 'گرم مغز در ۱۰۰ گرم'),
            if (r.gram)
              buyModeInfo(context, r.mode, input: ctl.qOf(r), gram: _num(r.g.text) ?? _num(r.kernel.text), ref: ctl.refGram, effective: eff, fmt: ctl.fx ? ctl.money : null)
            else if (eff != null)
              Text('فی مؤثر کیلویی: ${ctl.fx ? ctl.money(eff) : Fmt.money(eff.round())}', style: const TextStyle(color: Colors.black54)),
          ],
        ],
      ]),
    );
  }
}
