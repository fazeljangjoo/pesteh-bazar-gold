import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/ledger.dart' show PartyAccount;
import 'package:pesteh_bazar/reports_hub_calc.dart';
import 'package:pesteh_bazar/reports_hub_ui.dart';

/// v96: هر چهار تب «گزارشات» با دادهٔ نمونه بدون خطای چیدمان ساخته می‌شوند (صفحهٔ خاکستری = خطای build).
Future<void> _pump(WidgetTester t, Widget tab, {Size size = const Size(1400, 1000)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: tab))));
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

final List<Map<String, dynamic>> _purchases = <Map<String, dynamic>>[
  <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'seller': 'حسن', 'net_weight': 1000, 'price': 100000, 'remaining': 400, 'date': '2026-11-01', 'is_mix': 0},
  <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'seller': 'علی', 'net_weight': 300, 'price': 90000, 'remaining': 0, 'date': '2026-11-02', 'is_mix': 0},
];

final List<Map<String, dynamic>> _sales = <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 1, 'date': '2026-11-05', 'price': 150000, 'net_weight': 100, 'labor_cost': 0, 'transport_cost': 0,
    'items': <Map<String, dynamic>>[
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'weight': 60, 'cost_price': 100000, 'p_net_weight': 1000},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'weight': 40, 'cost_price': 160000, 'p_net_weight': 300},
    ],
  },
  <String, dynamic>{ // v96: فروش ارزی
    'id': 2, 'date': '2026-11-06', 'ccy': 'USD', 'fx_rate': 1200000, 'price': 1440000, 'net_weight': 100, 'total_ccy': 1200, 'labor_cost': 0, 'transport_cost': 0,
    'items': <Map<String, dynamic>>[
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'weight': 100, 'cost_price': 1000000, 'p_net_weight': 100, 'p_ccy': 'USD', 'p_price_ccy': 10, 'p_fx_rate': 1000000},
    ],
  },
];

RepProc _proc() => RepProc(<Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1, 'date': '2026-11-01', 'direction': 'internal', 'op_type': 'crack', 'op_label': 'شکست', 'party': 'کارگاه', 'pistachio_type': 'اکبری', 'line': 'خط ۱',
        'input_kg': 1000, 'output_kg': 880, 'waste_pct': 12.0, 'sold_kg': 500, 'remaining_kg': 380, 'input_cost': 100000000, 'output_cost': 120000000,
        'process_cost': 20000000, 'revenue': 76000000, 'cogs': 68000000, 'profit': 8000000,
        'inputs': <Map<String, dynamic>>[<String, dynamic>{'code': 'A1', 'type': 'اکبری', 'kg': 1000, 'quality': <String, dynamic>{'gram': 30, 'dombest': 80}, 'unit_cost': 100000, 'cost': 100000000}],
        'outputs': <Map<String, dynamic>>[
          <String, dynamic>{'code': 'C1', 'type': 'شکسته', 'grade': 'A', 'kg': 880, 'quality': <String, dynamic>{'khandan': 95}, 'unit_cost': 136363, 'sold_kg': 500, 'remaining_kg': 380, 'avg_sale_price': 152000, 'profit': 8000000},
        ],
      },
      <String, dynamic>{
        'id': 2, 'date': '2026-11-03', 'direction': 'received', 'op_type': 'abkhandan', 'op_label': 'آبخندان', 'party': 'آقای الف', 'input_kg': 500, 'output_kg': 0,
        'waste_pct': null, 'income': 2500000, 'profit': 2500000, 'inputs': <Map<String, dynamic>>[], 'outputs': <Map<String, dynamic>>[],
      },
    ], money: true);

RepBalances _balances() => repBalances(<PartyAccount>[
      PartyAccount('علی')
        ..addCcy('IRR', 5000000)
        ..addCcy('USD', -120.5),
      PartyAccount('رضا')..addCcy('IRR', -2000000),
    ]);

List<RepKout> _kouts() => <RepKout>[
      RepKout(id: 9, code: 'M9', name: 'کوت اکبری', date: '2026-11-20', finalKg: 1900, costPerKg: 105000, ounce: '28-30', inputs: <RepLotIn>[
        RepLotIn(code: 'A1', type: 'اکبری', seller: 'حسن', kg: 1000, price: 100000, gram: 30, ounce: '28'),
        RepLotIn(code: 'A2', type: 'اکبری', seller: 'علی', kg: 1000, price: 110000, gram: 34, ounce: '30'),
      ]),
    ];
List<RepSep> _seps() => <RepSep>[RepSep(<String, dynamic>{'id': 3, 'date': '2026-11-10', 'note': 'غربال آبان', 'input_kg': 500, 'output_kg': 480, 'waste_kg': 20})];

void main() {
  for (final Size s in <Size>[const Size(1400, 1000), const Size(420, 900)]) {
    final String w = '${s.width.toInt()}px';
    testWidgets('processing tab renders ($w)', (WidgetTester t) async {
      await _pump(t, reportsTabForTest(proc: _proc()), size: s);
      expect(find.text('سورت (تولید)'), findsWidgets);
      final Finder tile = find.textContaining('شکست — اکبری');
      await t.scrollUntilVisible(tile, 300, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      await t.tap(tile.first);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('پسته ورودی'), findsOneWidget);
    });
    testWidgets('purchases tab renders ($w)', (WidgetTester t) async {
      await _pump(t, reportsTabForTest(purchases: _purchases), size: s);
      expect(find.text('خریدها به تفکیک نوع پسته'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'حسن');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('کار با «حسن»'), findsOneWidget);
      expect(find.text('فندقی'), findsNothing);
      await t.tap(find.text('به تفکیک فروشنده'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('خریدها به تفکیک فروشنده'), findsOneWidget);
    });
    // v117: ردیف‌های گزارش خرید همان ردیف فشردهٔ فهرست خرید با برچسب‌ها
    testWidgets('purchase report rows carry list tags ($w)', (WidgetTester t) async {
      await _pump(
          t,
          reportsTabForTest(purchases: <Map<String, dynamic>>[
            <String, dynamic>{..._purchases[0], 'code': 'A1', 'kout_kg': 300.0, 'mix_group': 4, 'processed': true, 'sold_kg': 0.0},
          ]),
          size: s);
      await t.scrollUntilVisible(find.text('کوت ریزی شده'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('کوت ریزی شده'), findsOneWidget);
      expect(find.text('فراوری شده'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
    testWidgets('sales tab renders ($w)', (WidgetTester t) async {
      await _pump(t, reportsTabForTest(sales: _sales), size: s);
      expect(find.text('فروش‌ها به تفکیک نوع پسته با سود و زیان'), findsOneWidget);
      expect(find.text('سود/زیان نوسان ارز'), findsOneWidget);
      await t.scrollUntilVisible(find.text('فروش‌های USD (به ارز خودش)'), 300, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('فروش‌های USD (به ارز خودش)'), findsOneWidget);
    });
    testWidgets('kout/separation tab renders, filters and opens a kout ($w)', (WidgetTester t) async {
      await _pump(t, reportsTabForTest(kouts: _kouts(), seps: _seps()), size: s);
      expect(find.textContaining('کوت اکبری'), findsWidgets);
      expect(find.text('غربال آبان'), findsOneWidget);
      await t.tap(find.text('فقط کوت‌ها'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('غربال آبان'), findsNothing);
      await t.tap(find.textContaining('کوت اکبری  (M9)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('پسته‌های داخل کوت'), findsOneWidget);
      expect(find.text('حسن'), findsOneWidget);
      expect(find.text('میانگین گرم'), findsOneWidget);
    });
    testWidgets('stock overview tab renders lots with operations ($w)', (WidgetTester t) async {
      await _pump(
          t,
          stockTabForTest(<Map<String, dynamic>>[
            <String, dynamic>{'id': 1, 'code': 'A1', 'category_name': 'خشک', 'type_name': 'اکبری', 'seller': 'حسن', 'date': '2026-11-01', 'net_weight': 1000, 'remaining': 400, 'price': 100000, 'gram': 30, 'is_mix': 0},
            <String, dynamic>{'id': 2, 'code': 'M2', 'category_name': 'خشک', 'type_name': 'اکبری', 'date': '2026-11-05', 'net_weight': 600, 'remaining': 600, 'price': 110000, 'is_mix': 1},
          ], koutUse: <int, (double, String)>{1: (300, 'M2')}),
          size: s);
      expect(find.text('دید کلی موجودی انبار'), findsOneWidget);
      await t.scrollUntilVisible(find.textContaining('رفته در کوت M2'), 300, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('رفته در کوت M2'), findsOneWidget);
    });
    testWidgets('balances tab renders ($w)', (WidgetTester t) async {
      await _pump(t, reportsTabForTest(balances: _balances()), size: s);
      expect(find.text('علی'), findsWidgets);
      await t.tap(find.text('فقط بستانکاران'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('بدهکاران (به ما بدهکارند)'), findsNothing);
      expect(find.text('بستانکاران (ما بدهکاریم)'), findsOneWidget);
      await t.tap(find.text('فقط صرافان'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('رضا'), findsNothing);
    });
  }
}
