import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/ledger.dart' show PartyAccount;
import 'package:pesteh_bazar/reports_hub_calc.dart';

/// v96: بخش «گزارشات» — محاسبه‌های خرید، فروش، بدهکار/بستانکار و فراوری.
void main() {
  test('purchases grouped by category and type, mixes and old dates excluded', () {
    final List<Map<String, dynamic>> p = <Map<String, dynamic>>[
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'net_weight': 1000, 'price': 100, 'remaining': 400, 'date': '2026-11-01', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'net_weight': 500, 'price': 130, 'remaining': 500, 'date': '2026-11-10', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'net_weight': 300, 'price': 90, 'remaining': 0, 'date': '2025-01-01', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'net_weight': 999, 'price': 1, 'remaining': 0, 'date': '2026-11-10', 'is_mix': 1},
    ];
    final List<RepGroup> all = repPurchasesByType(p);
    expect(all.length, 2);
    final RepGroup a = all.first;
    expect(a.type, 'اکبری');
    expect(a.count, 2);
    expect(a.kg, 1500);
    expect(a.amount, 1000 * 100 + 500 * 130);
    expect(a.avgPrice, closeTo(110, 1e-9));
    expect(a.remainingKg, 900);
    // v96: هر خرید یک خط جدا زیر نوع خودش (تازه‌ترها اول)
    expect(a.lines.length, 2);
    expect(a.lines.first.date, '2026-11-10');
    expect(a.lines.first.price, 130);
    expect(a.lines.last.kg, 1000);
    expect(repPurchasesByType(p, from: DateTime(2026, 1, 1)).length, 1);
  });

  test('sales profit per type: item price, purchase extras and sale extras', () {
    final List<Map<String, dynamic>> s = <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 1, 'date': '2026-11-05', 'price': 200, 'net_weight': 100, 'labor_cost': 300, 'transport_cost': 100,
        'items': <Map<String, dynamic>>[
          <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'weight': 60, 'item_price': null, 'cost_price': 120, 'p_net_weight': 1000, 'p_labor_cost': 2000, 'p_transport_cost': 0},
          <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'weight': 40, 'item_price': 150, 'cost_price': 100, 'p_net_weight': 0},
        ],
      },
    ];
    final List<RepGroup> g = repSalesByType(s);
    final RepGroup ak = g.firstWhere((RepGroup x) => x.type == 'اکبری');
    final RepGroup fa = g.firstWhere((RepGroup x) => x.type == 'فندقی');
    expect(ak.amount, 60 * 200);
    expect(ak.cost, 60 * (120 + 2)); // ۲ = هزینهٔ جانبی خرید هر کیلو
    expect(ak.extra, closeTo(400 * 0.6, 1e-9));
    expect(ak.profit, closeTo(12000 - 7320 - 240, 1e-9));
    expect(fa.amount, 40 * 150);
    expect(fa.count, 1);
    expect(ak.lines.single.kg, 60);
    expect(ak.lines.single.profit, closeTo(ak.profit, 1e-9));
  });

  test('debtors and creditors keep their own currency', () {
    final PartyAccount a = PartyAccount('علی')
      ..addCcy('IRR', 5000)
      ..addCcy('USD', -120.5);
    final PartyAccount b = PartyAccount('رضا')..addCcy('IRR', -2000);
    final PartyAccount z = PartyAccount('صفر')..addCcy('IRR', 0.1);
    final RepBalances r = repBalances(<PartyAccount>[a, b, z]);
    expect(r.debtors.map((RepBalance x) => '${x.party}:${x.ccy}:${x.amount}'), <String>['علی:IRR:5000.0']);
    expect(r.creditors.map((RepBalance x) => '${x.party}:${x.ccy}'), <String>['رضا:IRR', 'علی:USD']);
    expect(r.creditTotal['USD'], 120.5);
    expect(r.debtTotal.containsKey('USD'), isFalse);
  });

  // v96: فروش ارزی — خرید ۱۰ دلار با نرخ ۱٬۰۰۰٬۰۰۰ ریال، فروش ۱۲ دلار با نرخ ۱٬۲۰۰٬۰۰۰ ریال (واحد ذخیره = تومان)
  Map<String, dynamic> fxSale({double rate = 1200000, double usdPrice = 12, Map<String, dynamic>? item}) => <String, dynamic>{
        'id': rate, 'date': '2026-11-10', 'ccy': 'USD', 'fx_rate': rate, 'net_weight': 1000, 'price': usdPrice * rate / 10, 'total_ccy': usdPrice * 1000,
        'labor_cost': 0, 'transport_cost': 0,
        'items': <Map<String, dynamic>>[
          item ?? <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'weight': 1000, 'cost_price': 1000000, 'p_net_weight': 1000,
            'p_ccy': 'USD', 'p_price_ccy': 10, 'p_fx_rate': 1000000, 'purchase_date': '2026-10-01'},
        ],
      };

  test('fx sale in its own currency + gain from the rate change', () {
    final RepFxLine l = repFxSale(fxSale(), rialPerStored: 10)!;
    expect(l.ccy, 'USD');
    expect(l.revenue, closeTo(12000, 1e-6));
    expect(l.cost, closeTo(10000, 1e-6));
    expect(l.profit, closeTo(2000, 1e-6));
    expect(l.profitStored, closeTo(440000000, 1e-3)); // سود ریالی (تومان)
    expect(l.fxGain, closeTo(200000000, 1e-3)); // ۱۰٬۰۰۰ دلار بها × (۱۲۰٬۰۰۰ − ۱۰۰٬۰۰۰)
    expect(repFxSale(<String, dynamic>{'ccy': 'IRR', 'fx_rate': 1}, rialPerStored: 10), isNull);
  });

  test('fx sale of a rial lot uses the purchase-day rate, else the sale rate', () {
    final Map<String, dynamic> rialLot = <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'weight': 1000, 'cost_price': 1100000, 'p_net_weight': 1000, 'purchase_date': '2026-10-01'};
    final RepFxLine a = repFxSale(fxSale(item: rialLot), rialPerStored: 10, rateOf: (String c, String d) => 110000)!;
    expect(a.cost, closeTo(10000, 1e-6));
    expect(a.fxGain, closeTo(10000 * (120000 - 110000), 1e-3));
    final RepFxLine b = repFxSale(fxSale(item: rialLot), rialPerStored: 10)!; // نرخ خرید نیست ⇒ نرخ فروش ⇒ نوسان صفر
    expect(b.fxGain, closeTo(0, 1e-3));
  });

  test('fx totals across sales at different rates sum each sale''s own gain; sales report groups per currency', () {
    final List<Map<String, dynamic>> sales = <Map<String, dynamic>>[fxSale(), fxSale(rate: 1300000)];
    final RepFxLine t = RepFxLine('USD', 0);
    for (final Map<String, dynamic> s in sales) {
      t.addAll(repFxSale(s, rialPerStored: 10)!);
    }
    expect(t.fxGain, closeTo(200000000 + 300000000, 1e-3));
    final List<RepGroup> g = repSalesByType(sales, rialPerStored: 10);
    expect(g.single.isFx, isTrue);
    expect(g.single.label, contains('USD'));
    expect(g.single.amount, closeTo(24000, 1e-6));
    expect(g.single.profit, closeTo(4000, 1e-6));
    expect(g.single.fxGain, closeTo(500000000, 1e-3));
  });

  test('purchases and sales by party, and party names per type', () {
    final List<Map<String, dynamic>> p = <Map<String, dynamic>>[
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'seller': 'حسن', 'net_weight': 100, 'price': 10, 'date': '2026-11-01', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'اکبری', 'seller': 'علی', 'net_weight': 300, 'price': 10, 'date': '2026-11-01', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'seller': 'علی', 'net_weight': 50, 'price': 10, 'date': '2026-11-01', 'is_mix': 0},
      <String, dynamic>{'category_name': 'خشک', 'type_name': 'فندقی', 'seller': null, 'net_weight': 10, 'price': 10, 'date': '2026-11-01', 'is_mix': 0},
    ];
    final RepGroup ak = repPurchasesByType(p).firstWhere((RepGroup x) => x.type == 'اکبری');
    expect(ak.partyNames(), 'علی، حسن'); // پرحجم‌تر اول
    final List<RepGroup> bp = repPurchasesByType(p, byParty: true);
    expect(bp.map((RepGroup x) => x.type), <String>['علی', 'حسن', 'بدون نام']);
    expect(bp.first.kg, 350);
    expect(bp.first.partyNames(), 'اکبری، فندقی'); // نوع‌های خریده‌شده از او
    final RepGroup many = RepGroup('', 'x');
    for (final String n in <String>['a', 'b', 'c', 'd', 'e']) {
      many.addParty(n, 1);
    }
    expect(many.partyNames(), allOf(startsWith('a، b، c و '), endsWith('نفر دیگر')));

    final List<Map<String, dynamic>> s = <Map<String, dynamic>>[
      <String, dynamic>{'id': 1, 'date': '2026-11-05', 'buyer': 'رضا', 'price': 20, 'net_weight': 10, 'items': <Map<String, dynamic>>[<String, dynamic>{'type_name': 'اکبری', 'weight': 10, 'cost_price': 10}]},
      <String, dynamic>{'id': 2, 'date': '2026-11-06', 'buyer': 'رضا', 'price': 30, 'net_weight': 5, 'items': <Map<String, dynamic>>[<String, dynamic>{'type_name': 'فندقی', 'weight': 5, 'cost_price': 10}]},
    ];
    final List<RepGroup> sp = repSalesByType(s, byParty: true);
    expect(sp.single.type, 'رضا');
    expect(sp.single.count, 2);
    expect(sp.single.amount, 10 * 20 + 5 * 30);
    expect(repSalesByType(s).first.partyNames(), 'رضا');
  });

  test('date range (inclusive end) and party filter', () {
    final List<Map<String, dynamic>> p = <Map<String, dynamic>>[
      <String, dynamic>{'type_name': 'اکبری', 'seller': 'حسن', 'net_weight': 100, 'price': 10, 'date': '2026-11-01', 'is_mix': 0},
      <String, dynamic>{'type_name': 'اکبری', 'seller': 'حسن', 'net_weight': 200, 'price': 10, 'date': '2026-11-15', 'is_mix': 0},
      <String, dynamic>{'type_name': 'اکبری', 'seller': 'علی', 'net_weight': 400, 'price': 10, 'date': '2026-11-10', 'is_mix': 0},
    ];
    expect(repInRange('2026-11-15', DateTime(2026, 11, 1), DateTime(2026, 11, 15)), isTrue); // روز آخر هم شامل
    expect(repInRange('2026-11-16', null, DateTime(2026, 11, 15)), isFalse);
    expect(repPartyNames(p, 'seller'), <String>['حسن', 'علی']);
    final List<RepGroup> h = repPurchasesByType(p, party: 'حسن');
    expect(h.single.kg, 300);
    expect(h.single.count, 2);
    final List<RepGroup> hr = repPurchasesByType(p, party: 'حسن', from: DateTime(2026, 11, 2), to: DateTime(2026, 11, 30));
    expect(hr.single.kg, 200);
    final List<Map<String, dynamic>> s = <Map<String, dynamic>>[
      <String, dynamic>{'id': 1, 'date': '2026-11-05', 'buyer': 'رضا', 'price': 20, 'net_weight': 10, 'items': <Map<String, dynamic>>[<String, dynamic>{'type_name': 'اکبری', 'weight': 10, 'cost_price': 10}]},
      <String, dynamic>{'id': 2, 'date': '2026-11-06', 'buyer': 'سارا', 'price': 30, 'net_weight': 5, 'items': <Map<String, dynamic>>[<String, dynamic>{'type_name': 'اکبری', 'weight': 5, 'cost_price': 10}]},
    ];
    final List<RepGroup> r = repSalesByType(s, party: 'رضا');
    expect(r.single.amount, 200);
    expect(r.single.profit, 100);
  });

  test('kout: input lots with seller, weighted average gram/ounce, final weight and cost price', () {
    final List<Map<String, dynamic>> mixes = <Map<String, dynamic>>[
      <String, dynamic>{'id': 9, 'code': 'M9', 'type_name': 'کوت اکبری', 'date': '2026-11-20', 'net_weight': 1900, 'price': 105000, 'gram': null, 'ounce': null, 'ounce_uid': 'u1', 'mix_status': null},
      <String, dynamic>{'id': 8, 'code': 'M8', 'type_name': 'قدیمی', 'date': '2025-01-01', 'net_weight': 10, 'price': 1},
    ];
    final List<Map<String, dynamic>> src = <Map<String, dynamic>>[
      <String, dynamic>{'mix_purchase_id': 9, 'weight': 1000, 'code': 'A1', 'type_name': 'اکبری', 'seller': 'حسن', 'price': 100000, 'gram': 30, 'ounce': 28},
      <String, dynamic>{'mix_purchase_id': 9, 'weight': 1000, 'code': 'A2', 'type_name': 'اکبری', 'seller': 'علی', 'price': 110000, 'gram': 34, 'ounce': 30},
    ];
    final List<RepKout> k = repKouts(mixes, src, ounceCodes: <String, String>{'u1': '28-30'}, from: DateTime(2026, 1, 1));
    expect(k.single.code, 'M9');
    final RepKout x = k.single;
    expect(x.inputs.map((RepLotIn i) => i.seller), <String>['حسن', 'علی']);
    expect(x.inputKg, 2000);
    expect(x.avgGram, closeTo(32, 1e-9));
    expect(x.avgOunce, closeTo(29, 1e-9));
    expect(x.ounce, '28-30'); // کد درجه‌بندی خود کوت
    expect(x.finalKg, 1900);
    expect(x.wastePct, closeTo(5, 1e-9));
    expect(x.totalCost, 1900 * 105000);
    expect(x.unitCost, 105000);
    expect(x.inputCost, 1000 * 100000 + 1000 * 110000);
  });

  test('separations: date filter and title', () {
    final List<RepSep> s = repSeps(<Map<String, dynamic>>[
      <String, dynamic>{'id': 3, 'date': '2026-11-10', 'note': '', 'input_kg': 500, 'output_kg': 480, 'waste_kg': 20, 'cost_per_kg': 99000},
      <String, dynamic>{'id': 2, 'date': '2026-10-01', 'note': 'غربال آبان', 'input_kg': 100, 'output_kg': 90},
    ], from: DateTime(2026, 11, 1));
    expect(s.single.title, 'جداسازی شمارهٔ 3');
    expect(s.single.outputKg, 480);
  });

  test('stock overview: lots in stock grouped by type with operations', () {
    final List<Map<String, dynamic>> lots = <Map<String, dynamic>>[
      <String, dynamic>{'id': 1, 'code': 'A1', 'category_name': 'خشک', 'type_name': 'اکبری', 'seller': 'حسن', 'date': '2026-11-01', 'net_weight': 1000, 'remaining': 400, 'price': 100, 'gram': 30, 'is_mix': 0},
      <String, dynamic>{'id': 2, 'code': 'M2', 'category_name': 'خشک', 'type_name': 'اکبری', 'date': '2026-11-05', 'net_weight': 600, 'remaining': 600, 'price': 110, 'gram': 34, 'is_mix': 1, 'mix_status': 'open'},
      <String, dynamic>{'id': 3, 'code': 'B3', 'category_name': 'خشک', 'type_name': 'شکسته', 'net_weight': 200, 'remaining': 200, 'price': 150, 'is_mix': 2},
      <String, dynamic>{'id': 4, 'code': 'R4', 'category_name': 'خشک', 'type_name': 'فندقی', 'seller': 'رضا', 'net_weight': 50, 'remaining': 50, 'price': 0, 'is_mix': 3},
      <String, dynamic>{'id': 5, 'code': 'A5', 'category_name': 'خشک', 'type_name': 'اکبری', 'net_weight': 100, 'remaining': 0, 'price': 100, 'is_mix': 0},
    ];
    final List<RepStockGroup> g = repStock(lots, koutUse: <int, (double, String)>{1: (300, 'M2')}, koutInputs: <int, int>{2: 3}, sold: <int, double>{1: 300});
    final RepStockGroup ak = g.firstWhere((RepStockGroup x) => x.type == 'اکبری');
    expect(ak.lots.map((RepStockLot l) => l.code), <String>['M2', 'A1']); // مانده صفر نمی‌آید؛ تازه‌ترها اول
    expect(ak.remainingKg, 1000);
    expect(ak.value, 400 * 100 + 600 * 110);
    expect(ak.avgGram, closeTo((400 * 30 + 600 * 34) / 1000, 1e-9));
    final RepStockLot a1 = ak.lots.last;
    expect(a1.ops.map((RepStockOp o) => o.text), <String>['رفته در کوت M2', 'فروش']);
    expect(ak.lots.first.ops.single.text, allOf(startsWith('کوت از '), endsWith('لات — در جریان')));
    expect(g.firstWhere((RepStockGroup x) => x.type == 'شکسته').lots.single.ops.single.text, 'خروجی فراوری');
    final RepStockGroup fa = g.firstWhere((RepStockGroup x) => x.type == 'فندقی');
    expect(fa.lots.single.consigned, isTrue);
    expect(fa.value, 0); // امانی در ارزش موجودی نیست
    expect(repStock(lots, includeConsigned: false).any((RepStockGroup x) => x.type == 'فندقی'), isFalse);
    expect(repStock(lots, query: 'حسن').single.lots.single.code, 'A1');
  });

  test('balances: exchangers-only filter and print rows (name first, then amount)', () {
    final PartyAccount x = PartyAccount('صرافی الف')
      ..types.add('exchanger')
      ..addCcy('USD', -500);
    final PartyAccount a = PartyAccount('علی')..addCcy('IRR', 5000);
    final RepBalances r = repBalances(<PartyAccount>[x, a]);
    final RepBalances only = r.exchangersOnly();
    expect(only.debtors, isEmpty);
    expect(only.creditors.single.party, 'صرافی الف');
    expect(only.creditTotal, <String, double>{'USD': 500});
    String f(String c, double v) => '$v $c';
    expect(repBalancePrintRows(r, 'debt', f), <List<String>>[<String>['علی', '5000.0 IRR']]);
    expect(repBalancePrintRows(r, 'credit', f), <List<String>>[<String>['صرافی الف', '500.0 USD']]);
    expect(repBalancePrintRows(r, 'all', f), <List<String>>[
      <String>['علی', '5000.0 IRR', 'بدهکار'],
      <String>['صرافی الف', '500.0 USD', 'بستانکار'],
    ]);
  });

  test('processing matrix, per-type profit and crack waste', () {
    final RepProc p = RepProc(<Map<String, dynamic>>[
      <String, dynamic>{'op_type': 'crack', 'direction': 'internal', 'pistachio_type': 'اکبری', 'input_kg': 1000, 'output_kg': 880, 'waste_pct': 12.0, 'profit': 500, 'remaining_kg': 380},
      <String, dynamic>{'op_type': 'crack', 'direction': 'internal', 'pistachio_type': 'اکبری', 'input_kg': 1000, 'output_kg': 900, 'waste_pct': 10.0, 'profit': -100, 'remaining_kg': 0},
      <String, dynamic>{'op_type': 'abkhandan', 'direction': 'received', 'inputs': <Map<String, dynamic>>[<String, dynamic>{'type': 'فندقی'}], 'input_kg': 500, 'output_kg': 450, 'waste_pct': 10.0, 'profit': 250, 'remaining_kg': 450},
      <String, dynamic>{'op_type': 'production', 'direction': 'paid', 'pistachio_type': 'اکبری', 'input_kg': 300, 'output_kg': 0, 'waste_pct': null, 'profit': 0},
    ], money: true);
    final RepProcCell c = p.matrix['crack']!['internal']!;
    expect(c.count, 2);
    expect(c.wastePct, closeTo(11, 1e-9));
    expect(p.matrix['production']!['paid']!.wastePct, isNull); // در جریان
    final RepProcType ak = p.byType.firstWhere((RepProcType t) => t.type == 'اکبری');
    expect(ak.profit, 400);
    expect(ak.crackWastePct, closeTo(11, 1e-9));
    expect(p.byType.any((RepProcType t) => t.type == 'فندقی'), isTrue); // نوع از اولین ورودی
    expect(p.totalProfit, 650);
    expect(p.totalRemainingKg, 380); // امانی مال ما نیست
  });

  // v117: درصد پرت = فرمول خودمان (افت گرم ارسالی و دریافتی)، فقط شکستِ بسته‌شده، میانگین ساده
  test('gram waste of closed cracks, simple average', () {
    Map<String, dynamic> crack(String status, {Object? gram, Object? sent, double kernel = 250, List<Map<String, dynamic>>? inputs, Object? server}) => <String, dynamic>{
          'op_type': 'crack', 'direction': 'internal', 'status': status, 'pistachio_type': 'اکبری', 'input_kg': 1000, 'output_kg': 950, 'waste_pct': 5.0,
          if (gram != null || sent != null) 'input_gram': gram,
          if (sent != null) 'sent_gram_pct': sent,
          if (server != null) 'crack_waste_pct': server,
          'outputs': <Map<String, dynamic>>[<String, dynamic>{'grade': 'kernel', 'kg': kernel}, <String, dynamic>{'grade': 'hull', 'kg': 700}],
          'inputs': inputs ?? <Map<String, dynamic>>[],
        };
    // گرم ۳۰، مغز ۲۵۰ از ۱۰۰۰ ⇒ گرم دریافتی ۲۵ ⇒ (۳۰ − ۲۵) × ۱۰۰ ÷ ۳۰
    expect(RepProc.gramWastePct(crack('done', gram: 30)), closeTo(500 / 30, 1e-9));
    expect(RepProc.gramWastePct(crack('closed', sent: 32, kernel: 288)), closeTo(10, 1e-9)); // sent_gram_pct
    // سرور قدیمی (بدون input_gram) ⇒ میانگین وزنی گرم ورودی‌ها
    expect(
        RepProc.gramWastePct(crack('done', inputs: <Map<String, dynamic>>[
          <String, dynamic>{'kg': 500, 'quality': <String, dynamic>{'gram': 28}},
          <String, dynamic>{'kg': 500, 'quality': <String, dynamic>{'gram': 32}},
        ])),
        closeTo(500 / 30, 1e-9));
    expect(RepProc.gramWastePct(crack('done', server: 12.5)), 12.5); // سرور v117
    expect(RepProc.gramWastePct(crack('in_progress', gram: 30)), isNull);
    expect(RepProc.gramWastePct(<String, dynamic>{'op_type': 'production', 'status': 'done', 'input_kg': 1000, 'output_kg': 900}), isNull); // وزنی حساب نمی‌شود
    final RepProc p = RepProc(<Map<String, dynamic>>[crack('done', gram: 30), crack('closed', sent: 32, kernel: 288), crack('in_progress', gram: 30)], money: false);
    expect(p.gramWasteCount, 2);
    expect(p.avgGramWastePct, closeTo((500 / 30 + 10) / 2, 1e-9)); // میانگین ساده، نه وزنی
    expect(p.matrix['crack']!['internal']!.avgGramWastePct, closeTo((500 / 30 + 10) / 2, 1e-9));
    expect(p.byType.single.avgGramWastePct, closeTo((500 / 30 + 10) / 2, 1e-9));
  });

  test('quality text', () {
    String fa(num v, {int dec = 2}) => v.toStringAsFixed(dec);
    expect(repQuality(<String, dynamic>{'gram': 30, 'khandan': 95, 'ounce': '28-30'}, fa), 'گرم 30.0 · خندان 95.0٪ · اونس 28-30');
    expect(repQuality(null, fa), '');
  });
}
