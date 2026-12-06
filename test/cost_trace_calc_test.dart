// v122: آزمون مدل‌های رهگیری بهای تمام‌شده (reports.cost_trace).
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/cost_trace_calc.dart';

void main() {
  final Map<String, dynamic> listJson = <String, dynamic>{
    'range': <String, dynamic>{
      'from': '2026-07-01',
      'to': '2027-06-30',
      'label': '۱۴۰۵-۱۴۰۶',
      'year_start': 1405,
      'years': <dynamic>[
        <String, dynamic>{'year_start': 1405, 'label': '۱۴۰۵-۱۴۰۶'},
        <String, dynamic>{'year_start': 1404, 'label': '۱۴۰۴-۱۴۰۵'},
      ],
    },
    'can_profit': true,
    'items': <dynamic>[
      <String, dynamic>{
        'id': 7, 'code': 'M1', 'name': 'کوت ۱', 'ounce': 28, 'gram': '1.2', 'net_kg': 900, 'remaining_kg': 0, 'unit_cost': 1250.5,
        'final': true, 'pending': <dynamic>[], 'sold_kg': 900, 'profit': 45000, 'profit_per_kg': 50,
        'tags': <dynamic>[<String, dynamic>{'key': 'mix_out', 'label': 'کوت‌ریزی شده'}, <String, dynamic>{'key': 'sold', 'label': 'فروخته شده'}],
      },
      <String, dynamic>{
        'id': 9, 'code': 'A12', 'name': 'حسینی', 'seller': 'حسینی', 'ounce': null, 'net_kg': 500, 'remaining_kg': 500, 'unit_cost': 1000,
        'final': false, 'pending': <dynamic>['در فراوری (کارگاه)'], 'sold_kg': 0,
        'tags': <dynamic>[<String, dynamic>{'key': 'not_final', 'label': 'بها نهایی نشده'}, <String, dynamic>{'key': 'pending', 'label': 'در فراوری'}],
      },
    ],
  };

  test('parses list, range and years', () {
    final CtList r = CtList.fromJson(listJson);
    expect(r.yearStart, 1405);
    expect(r.years.length, 2);
    expect(r.canProfit, isTrue);
    expect(r.items.length, 2);
    expect(r.items[0].gram, 1.2);
    expect(r.items[1].ounce, isNull);
    expect(r.items[1].isFinal, isFalse);
    expect(r.items[1].pending.single, contains('فراوری'));
  });

  test('filters by tag and query (Persian digits, Arabic yeh)', () {
    final List<CtLot> it = CtList.fromJson(listJson).items;
    expect(ctFilter(it, tag: 'not_final').map((CtLot l) => l.id), <int>[9]);
    expect(ctFilter(it, tag: 'mix').map((CtLot l) => l.id), <int>[7]);
    expect(ctFilter(it, tag: 'sold').map((CtLot l) => l.id), <int>[7]);
    expect(ctFilter(it, query: 'حسيني').map((CtLot l) => l.id), <int>[9]);
    expect(ctFilter(it, query: '۲۸').map((CtLot l) => l.id), <int>[7]);
    expect(ctFilter(it, query: 'a12').map((CtLot l) => l.id), <int>[9]);
  });

  test('totals', () {
    final t = ctTotals(CtList.fromJson(listJson).items);
    expect(t.count, 2);
    expect(t.remainingKg, 500);
    expect(t.remainingValue, 500000);
    expect(t.profit, 45000);
    expect(t.notFinal, 1);
  });

  test('parses detail steps, nav and cost history', () {
    final CtDetail d = CtDetail.fromJson(<String, dynamic>{
      'lot': listJson['items'][0],
      'can_profit': true,
      'steps': <dynamic>[
        <String, dynamic>{'key': 'lot:1', 'kind': 'purchase', 'title': 'خرید', 'nav': <String, dynamic>{'type': 'purchase', 'id': 1, 'code': 'A1'}, 'unit_after': 1000},
        <String, dynamic>{
          'key': 'mix:7', 'kind': 'mix', 'title': 'کوت‌ریزی', 'nav': <String, dynamic>{'type': 'cartex_mix', 'id': 7},
          'inputs': <dynamic>[<String, dynamic>{'lot_id': 1, 'kg': 500, 'unit_cost': 1000, 'value': 500000, 'on_path': true}],
          'in_kg': 1000, 'in_value': 1200000, 'waste_kg': 100, 'out_kg': 900,
          'costs': <dynamic>[<String, dynamic>{'label': 'کارگری', 'amount': 25000, 'per_kg': null}],
          'unit_after': 1250.5,
        },
        <String, dynamic>{'key': 'pending', 'kind': 'pending', 'title': 'فراوری', 'pending': 'در فراوری', 'unit_after': null},
      ],
      'sales': <dynamic>[<String, dynamic>{'sale_id': 3, 'date': '2026-09-01', 'buyer': 'رضایی', 'kg': 900, 'price': 1300, 'profit': 45000}],
    });
    expect(d.steps.length, 3);
    expect(d.steps[0].nav!.code, 'A1');
    expect(d.steps[1].nav!.type, 'cartex_mix');
    expect(d.steps[1].inputs.single.onPath, isTrue);
    expect(d.steps[1].costs.single.perKg, isNull);
    expect(d.steps[2].isPending, isTrue);
    expect(d.steps[2].unitAfter, isNull);
    final h = ctCostHistory(d.steps);
    expect(h[0].before, isNull);
    expect(h[1].before, 1200);
    expect(h[1].after, 1250.5);
    expect(h[2].pending, isTrue);
    expect(d.sales.single.buyer, 'رضایی');
  });
}
