// v100 — محاسبهٔ خودکار لات جدید کوت‌ریزی از لات‌های ورودی (فایل مشترک اندروید و ویندوز؛ بدون وابستگی به Flutter تا تست شود).
//
// ۱) وزن لات جدید = جمع وزن ورودی‌ها؛ عدل کوچک/بزرگ = جمع عدل‌های برداشتی؛ انس/گرم = میانگین وزنی ورودی‌ها.
// ۲) فی (بهای هر کیلو) = میانگین وزنی فی ورودی‌ها (C).
// ۳) کم‌بود / زیادبود (فقط یکی): وزن خالص لات جدید = جمع ورودی ∓ مقدار، و
//      کم‌بود:  بهای هر کیلو = C + (کم‌بود × C ÷ وزن کوت)
//      زیادبود: بهای هر کیلو = C − (زیادبود × C ÷ وزن کوت)
//    «وزن کوت» = وزن خالص نهایی لات جدید؛ پس ارزش کل ورودی‌ها حفظ می‌شود (= C × جمع ورودی ÷ وزن نهایی)
//    و همان قاعدهٔ فعلی سرور است (mixes.create: فی = ارزش کل ÷ وزن خالص).
//    در دیتابیس: کم‌بود ⇒ waste = +مقدار، زیادبود ⇒ waste = −مقدار.

/// یک لات ورودی برای محاسبه: وزن برداشتی، عدل‌ها و مشخصات خود لات.
class MixBlendInput {
  final double kg, small, large;
  final double? ounce, gram, price;
  final String name;
  const MixBlendInput({required this.kg, this.small = 0, this.large = 0, this.ounce, this.gram, this.price, this.name = ''});
}

/// نتیجهٔ پرکردن خودکار. null ⇒ «قابل محاسبه نیست» (ورودی بدون مقدار).
class MixBlendFill {
  final double kg, small, large;
  final double? ounce, gram, price;
  final List<String> noOunce, noGram, noPrice;
  const MixBlendFill(this.kg, this.small, this.large, this.ounce, this.gram, this.price, this.noOunce, this.noGram, this.noPrice);
}

MixBlendFill mixBlendFill(Iterable<MixBlendInput> inputs) {
  double w = 0, sm = 0, lg = 0, o = 0, g = 0, p = 0;
  final List<String> noO = <String>[], noG = <String>[], noP = <String>[];
  for (final MixBlendInput x in inputs) {
    if (x.kg <= 0) continue;
    w += x.kg;
    sm += x.small;
    lg += x.large;
    if (x.ounce == null || x.ounce! <= 0) {
      noO.add(x.name);
    } else {
      o += x.ounce! * x.kg;
    }
    if (x.gram == null) {
      noG.add(x.name);
    } else {
      g += x.gram! * x.kg;
    }
    if (x.price == null || x.price! <= 0) {
      noP.add(x.name);
    } else {
      p += x.price! * x.kg;
    }
  }
  return MixBlendFill(
    w,
    sm,
    lg,
    w > 0 && noO.isEmpty ? o / w : null,
    w > 0 && noG.isEmpty ? g / w : null,
    w > 0 && noP.isEmpty ? p / w : null,
    noO,
    noG,
    noP,
  );
}

/// کم‌بود / زیادبود وزن کوت (فقط یکی).
enum MixAdj { none, shortage, surplus }

/// waste ذخیره‌شده ⇒ [نوع، مقدار]. (waste مثبت = کم‌بود، منفی = زیادبود)
(MixAdj, double) mixAdjFromWaste(num? waste) {
  final double w = (waste ?? 0).toDouble();
  if (w > 0.0005) return (MixAdj.shortage, w);
  if (w < -0.0005) return (MixAdj.surplus, -w);
  return (MixAdj.none, 0);
}

/// مقدار waste برای ذخیره (مثبت کم‌بود، منفی زیادبود).
double mixAdjWaste(MixAdj adj, double kg) => adj == MixAdj.shortage ? kg : (adj == MixAdj.surplus ? -kg : 0);

/// وزن خالص لات جدید = جمع ورودی ∓ کم‌بود/زیادبود (۳ رقم اعشار).
double mixBlendNet(double inputKg, MixAdj adj, double adjKg) {
  final double a = adj == MixAdj.none || adjKg <= 0 ? 0 : adjKg;
  final double n = adj == MixAdj.shortage ? inputKg - a : inputKg + a;
  return double.parse(n.toStringAsFixed(3));
}

/// بهای تمام‌شدهٔ هر کیلو لات جدید (بخش ۳ بالا). [avgPrice] = میانگین وزنی فی ورودی‌ها.
double mixBlendCost(double avgPrice, double inputKg, MixAdj adj, double adjKg) {
  final double net = mixBlendNet(inputKg, adj, adjKg);
  if (net <= 0 || adj == MixAdj.none || adjKg <= 0) return avgPrice;
  final double share = adjKg * avgPrice / net;
  return adj == MixAdj.shortage ? avgPrice + share : avgPrice - share;
}
