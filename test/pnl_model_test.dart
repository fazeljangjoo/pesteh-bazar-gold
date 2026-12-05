import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/pnl_model.dart';

// v104 — مرکز سود و زیان. نمونهٔ پاسخ (test/fixtures/pnl_suite_sample.json) خروجی واقعی سناریوی
// backend/api/pnl_suite_selftest.php است: php backend/api/pnl_suite_selftest.php --json

Map<String, dynamic> _sample() => jsonDecode(File('test/fixtures/pnl_suite_sample.json').readAsStringSync()) as Map<String, dynamic>;
String _m(num v) => '$v';
String _p(num? v) => v == null ? '—' : v.toStringAsFixed(1);

void main() {
  test('پاسخ سرور: خلاصهٔ سود و زیان و جدا بودن ارز تحقق‌یافته/تسعیر', () {
    final PnlSuite s = PnlSuite.fromJson(_sample());
    expect(s.legacy, isFalse);
    expect(s.pnl.sales, 540000);
    expect(s.pnl.cogs, 360000);
    expect(s.pnl.grossProfit, 180000);
    expect(s.pnl.operatingProfit, 150000);
    expect(s.pnl.fxRealized, 20000);
    expect(s.pnl.fxUnrealized, -5000);
    expect(s.pnl.netProfit, 175000);
    expect(s.pnl.netBeforeUnrealized, 180000);
    expect(s.monthly.map((PnlMonth m) => m.pnl.netProfit).toList(), <int>[170000, 20000, -15000]);
    expect(s.monthly.last.receivables, 140000);
    expect(s.compare['prev']!.netProfit, 200000);
  });

  test('کنترل‌ها روی دادهٔ سالم: هیچ خطایی، فقط هشدار پیش‌نویس', () {
    final PnlSuite s = PnlSuite.fromJson(_sample());
    expect(s.errorCount, 0);
    expect(s.checks.where((PnlCheck c) => c.key.startsWith('app_')), isEmpty); // کنترل‌های برنامه فقط در صورت شکست اضافه می‌شوند
    expect(PnlVerify.verify(s).every((PnlCheck c) => c.ok), isTrue);
    expect(s.warnCount, 1);
  });

  test('دستکاری یک عدد ⇒ کنترل برنامه خطا می‌دهد (حتی اگر سرور «درست» گفته باشد)', () {
    final Map<String, dynamic> j = _sample();
    (j['cc'] as Map<String, dynamic>)['totals'] = <String, dynamic>{'revenue': 0, 'expense': 0, 'net': 174000};
    (j['balance'] as Map<String, dynamic>)['liab_equity_result'] = 1829000;
    final PnlSuite s = PnlSuite.fromJson(j);
    final Set<String> bad = s.checks.where((PnlCheck c) => c.isError).map((PnlCheck c) => c.key).toSet();
    expect(bad, containsAll(<String>['app_cc_equals_pnl', 'app_bs_balanced', 'app_bs_sum']));
    expect(s.checks.firstWhere((PnlCheck c) => c.key == 'app_cc_equals_pnl').diff, -1000);
  });

  test('جدول خلاصه با ستون مقایسه و درصد از فروش', () {
    final PnlTables t = PnlTables(PnlSuite.fromJson(_sample()), money: _m, pct: _p);
    expect(t.pnlSummaryHeaders, <String>['سرفصل', 'این دوره', '٪ از فروش', 'دورهٔ قبل', 'تغییر', 'سال قبل', 'تغییر']);
    final List<List<String>> rows = t.pnlSummary();
    expect(rows.first.sublist(0, 3), <String>['فروش خالص', '540000', '100.0']);
    final List<String> net = rows.last;
    expect(net[0], 'سود (زیان) خالص');
    expect(net[1], '175000');
    expect(net[3], '200000');
    expect(net[4], '-12.5'); // (175000-200000)/200000
    expect(net[6], '—'); // سال قبل صفر ⇒ درصد تغییر ندارد
  });

  test('جدول تفصیلی: جمع هر گروه و سود خالص', () {
    final List<List<String>> rows = PnlTables(PnlSuite.fromJson(_sample()), money: _m, pct: _p).pnlDetail();
    expect(rows.firstWhere((List<String> r) => r[0] == 'جمع فروش خالص')[3], '540000');
    expect(rows.firstWhere((List<String> r) => r[0] == 'جمع سود (زیان) تسعیر ارز (تحقق‌نیافته)')[3], '-5000');
    expect(rows.last, <String>['سود (زیان) خالص', '', '', '175000']);
  });

  test('ترازنامه، گردش حقوق صاحبان سرمایه، مراکز هزینه، ارز', () {
    final PnlTables t = PnlTables(PnlSuite.fromJson(_sample()), money: _m, pct: _p);
    expect(t.balance(detail: false).last, <String>['جمع بدهی‌ها و حقوق صاحبان سرمایه', '1830000']);
    expect(t.balance(detail: true).any((List<String> r) => r[0].contains('1101')), isTrue);
    expect(t.equityRoll().map((List<String> r) => r[1]).toList(), <String>['1200000', '175000', '-50000', '1325000']);
    expect(t.ccSummary().last.sublist(0, 4), <String>['جمع', '550000', '375000', '175000']);
    expect(t.fxSummary().last, <String>['جمع (ریالی)', '', '', '20000', '-5000', '15000']);
    expect(t.exposureRows((num v) => v.toString()).single, <String>['USD', '10.0', '65000.0', '650000', '620000', '6500']);
  });

  test('سرور قدیمی: ساختن گزارش از reports.income/balance/cc_pnl', () {
    final Map<String, dynamic> income = <String, dynamic>{
      'from': '2026-03-21',
      'to': '2026-06-21',
      'fiscal_year': <String, dynamic>{'name': '۱۴۰۵'},
      'lines': <Map<String, dynamic>>[
        <String, dynamic>{'kind': 'revenue', 'section': 'gross', 'amount': 540000, 'accounts': <Map<String, dynamic>>[<String, dynamic>{'code': '4101', 'name': 'فروش', 'amount': 600000}, <String, dynamic>{'code': '4102', 'name': 'برگشت', 'amount': -60000}]},
        <String, dynamic>{'kind': 'expense', 'section': 'gross', 'amount': 360000, 'accounts': <Map<String, dynamic>>[<String, dynamic>{'code': '5101', 'name': 'بها', 'amount': 360000}]},
        <String, dynamic>{'kind': 'expense', 'section': 'op', 'amount': 15000, 'accounts': <Map<String, dynamic>>[
          <String, dynamic>{'code': '5203', 'name': 'حمل', 'amount': 30000},
          <String, dynamic>{'code': '5207', 'name': 'ارز', 'amount': -20000},
          <String, dynamic>{'code': '5209', 'name': 'تسعیر', 'amount': 5000},
        ]},
        <String, dynamic>{'kind': 'revenue', 'section': 'other', 'amount': 10000, 'accounts': <Map<String, dynamic>>[<String, dynamic>{'code': '4203', 'name': 'سایر', 'amount': 10000}]},
      ],
      'net_profit': 175000,
    };
    final Map<String, dynamic> balance = <String, dynamic>{
      'as_of': '2026-06-21',
      'lines': <dynamic>[],
      'totals': <String, dynamic>{'assets': 1830000, 'liabilities': 505000, 'equity': 950000, 'prior_years_result': 200000, 'current_year_result': 175000, 'liab_equity_result': 1830000},
      'check': <String, dynamic>{'balanced': true},
    };
    final Map<String, dynamic> cc = <String, dynamic>{'rows': <dynamic>[], 'totals': <String, dynamic>{'revenue': 550000, 'expense': 375000, 'net': 175000}};
    final Map<String, dynamic> fx = <String, dynamic>{
      'rows': <Map<String, dynamic>>[<String, dynamic>{'month': '2026-05', 'ccy': 'USD', 'realized': 20000, 'unrealized': -5000, 'total': 15000}],
      'total_realized': 20000,
      'total_unrealized': -5000,
    };
    final PnlSuite s = PnlSuite.fromLegacy(income: income, balance: balance, cc: cc, fxDiff: fx);
    expect(s.legacy, isTrue);
    expect(s.pnl.opex, 30000); // حساب‌های ارزی از هزینهٔ عملیاتی بیرون آمدند
    expect(s.pnl.fxRealized, 20000);
    expect(s.pnl.fxUnrealized, -5000);
    expect(s.pnl.operatingProfit, 150000);
    expect(s.pnl.netProfit, 175000);
    expect(s.errorCount, 0);
    expect(s.checks.firstWhere((PnlCheck c) => c.key == 'ni_equity').severity, 'info');
  });

  test('درصد تغییر', () {
    expect(pctChange(150, 100), 50);
    expect(pctChange(-50, -100), 50); // زیان کمتر = بهبود
    expect(pctChange(10, 0), isNull);
  });
}
