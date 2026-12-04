// v100: پرکردن خودکار لات جدید کوت‌ریزی و بهای کم‌بود/زیادبود
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/mix_blend_calc.dart';

void main() {
  const List<MixBlendInput> two = <MixBlendInput>[
    MixBlendInput(kg: 600, small: 10, large: 2, ounce: 28, gram: 50, price: 2000000, name: 'الف'),
    MixBlendInput(kg: 400, small: 5, large: 3, ounce: 32, gram: 60, price: 2500000, name: 'ب'),
  ];

  test('fill: weight and sacks are summed, ounce/gram/price are weight-averaged', () {
    final MixBlendFill f = mixBlendFill(two);
    expect(f.kg, 1000);
    expect(f.small, 15);
    expect(f.large, 5);
    expect(f.ounce, closeTo(29.6, 1e-9)); // (28×600 + 32×400) ÷ 1000
    expect(f.gram, closeTo(54, 1e-9));
    expect(f.price, closeTo(2200000, 1e-6));
  });

  test('fill: an input without a value makes that average unknown and names it', () {
    final MixBlendFill f = mixBlendFill(const <MixBlendInput>[
      MixBlendInput(kg: 100, ounce: 30, gram: 50, price: 1000, name: 'الف'),
      MixBlendInput(kg: 100, name: 'ب'),
    ]);
    expect(f.ounce, isNull);
    expect(f.gram, isNull);
    expect(f.price, isNull);
    expect(f.noOunce, <String>['ب']);
    expect(f.noPrice, <String>['ب']);
  });

  test('fill: rows with zero weight are ignored', () {
    final MixBlendFill f = mixBlendFill(const <MixBlendInput>[MixBlendInput(kg: 0, small: 9, ounce: 99), MixBlendInput(kg: 50, ounce: 30, gram: 40, price: 10)]);
    expect(f.kg, 50);
    expect(f.small, 0);
    expect(f.ounce, 30);
  });

  test('no adjustment: net = input sum, cost = weighted average price', () {
    expect(mixBlendNet(1000, MixAdj.none, 0), 1000);
    expect(mixBlendCost(2200000, 1000, MixAdj.none, 0), 2200000);
    expect(mixBlendNet(1000, MixAdj.none, 25), 1000); // مقدار بدون انتخاب نوع اثری ندارد
  });

  test('shortage: net = sum − shortage, cost += shortage × cost ÷ blend weight', () {
    expect(mixBlendNet(1000, MixAdj.shortage, 50), 950);
    final double c = mixBlendCost(2200000, 1000, MixAdj.shortage, 50);
    expect(c, closeTo(2200000 + 50 * 2200000 / 950, 1e-6));
    // ارزش کل ورودی‌ها حفظ می‌شود (همان قاعدهٔ سرور: فی = ارزش کل ÷ وزن خالص)
    expect(c * 950, closeTo(2200000 * 1000, 1e-3));
  });

  test('surplus: net = sum + surplus, cost −= surplus × cost ÷ blend weight', () {
    expect(mixBlendNet(1000, MixAdj.surplus, 20), 1020);
    final double c = mixBlendCost(2200000, 1000, MixAdj.surplus, 20);
    expect(c, closeTo(2200000 - 20 * 2200000 / 1020, 1e-6));
    expect(c * 1020, closeTo(2200000 * 1000, 1e-3));
  });

  test('waste column round-trip: shortage positive, surplus negative', () {
    expect(mixAdjWaste(MixAdj.shortage, 12.5), 12.5);
    expect(mixAdjWaste(MixAdj.surplus, 12.5), -12.5);
    expect(mixAdjWaste(MixAdj.none, 12.5), 0);
    expect(mixAdjFromWaste(12.5), (MixAdj.shortage, 12.5));
    expect(mixAdjFromWaste(-3), (MixAdj.surplus, 3.0));
    expect(mixAdjFromWaste(null), (MixAdj.none, 0.0));
    expect(mixAdjFromWaste(0.0001), (MixAdj.none, 0.0));
  });
}
