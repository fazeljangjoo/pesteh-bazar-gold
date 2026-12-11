import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/fmt.dart';
import 'package:pesteh_bazar/ledger_reports_ui.dart';
import 'package:pesteh_bazar/utils.dart';

// v124 — تحریر دفتر به روش کتاب (اصول حسابداری ۱)، فهرست مانده تفصیلی‌ها، و بهای لات با تخفیف و باسکول.

Map<String, dynamic> _ledger() => <String, dynamic>{
      'unit': 'rial',
      'account': <String, dynamic>{'id': 9, 'code': '1301', 'name': 'حساب‌های دریافتنی', 'level': 3, 'is_leaf': true},
      'opening': <String, dynamic>{'debit': 500000, 'credit': 0, 'amount': 500000, 'side': 'debit'},
      'period': <String, dynamic>{'debit': 300000, 'credit': 1000000, 'amount': 700000, 'side': 'credit'},
      'closing': <String, dynamic>{'debit': 800000, 'credit': 1000000, 'amount': 200000, 'side': 'credit'},
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'voucher_id': 1, 'number': 12, 'date': '2026-05-01', 'description': 'فروش', 'account_name': 'حساب‌های دریافتنی',
          'debit': 300000, 'credit': 0, 'balance': 800000, 'side': 'debit'},
        <String, dynamic>{'voucher_id': 2, 'number': null, 'date': '2026-05-03', 'description': '', 'voucher_description': 'وصول', 'account_name': 'حساب‌های دریافتنی',
          'debit': 0, 'credit': 800000, 'balance': 0, 'side': 'zero'},
        <String, dynamic>{'voucher_id': 3, 'number': 15, 'date': '2026-05-04', 'description': 'پیش‌دریافت', 'account_name': 'حساب‌های دریافتنی',
          'debit': 0, 'credit': 200000, 'balance': -200000, 'side': 'credit'},
      ],
    };

void main() {
  setUp(() => Fmt.configure(stored: 'toman', display: 'rial', digitMode: 'en'));

  test('book headers: date, description, folio, debit, credit, debit balance, credit balance', () {
    expect(LedgerTables.bookHeadersIn('ریال'),
        <String>['تاریخ', 'شرح', 'عطف (ش. سند)', 'بدهکار (ریال)', 'بستانکار (ریال)', 'مانده بدهکار (ریال)', 'مانده بستانکار (ریال)']);
  });

  test('book rows: opening, one balance column per row, period total and closing', () {
    final List<List<String>> r = LedgerTables.bookRows(_ledger());
    expect(r.length, 6);
    expect(r.first.sublist(1), <String>['مانده از قبل', '', '', '', '500,000', '']);
    expect(r[1].sublist(1), <String>['فروش', faNum(12, dec: 0), '300,000', '', '800,000', '']);
    expect(r[2][1], 'وصول'); // voucher description when the line has none
    expect(r[2][2], 'پیش‌نویس');
    expect(r[2].sublist(5), <String>['-', '']); // zero balance
    expect(r[3].sublist(3), <String>['', '200,000', '', '200,000']); // credit balance in its own column
    expect(r[4].sublist(1), <String>['جمع گردش دوره', '', '300,000', '1,000,000', '', '']);
    expect(r[5].sublist(5), <String>['', '200,000']);
    for (final List<String> row in r) {
      expect(row.length, LedgerTables.bookHeadersIn('').length);
    }
  });

  test('book head: account name and number; tafsili statement keeps the account in the description', () {
    expect(LedgerTables.bookHead(_ledger()), <List<String>>[
      <String>['نام حساب', 'حساب‌های دریافتنی'],
      <String>['شماره حساب', toFaDigits('1301')],
    ]);
    final Map<String, dynamic> t = <String, dynamic>{..._ledger(), 'tafsili': <String, dynamic>{'code': '1001', 'name': 'شرکت الف'}};
    expect(LedgerTables.bookHead(t).first, <String>['نام حساب', 'شرکت الف']);
    expect(LedgerTables.bookRows(t)[1][1], 'حساب‌های دریافتنی · فروش');
  });

  test('subsidiary schedule: one row per party, untagged row named, total', () {
    final List<List<String>> s = LedgerTables.scheduleRows(<String, dynamic>{
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'tafsili_id': 4, 'tafsili_code': '1001', 'tafsili_name': 'شرکت الف', 'close_debit': 700000, 'close_credit': 0},
        <String, dynamic>{'tafsili_id': null, 'close_debit': 0, 'close_credit': 900000},
      ],
      'totals': <String, dynamic>{'close_debit': 700000, 'close_credit': 900000},
    });
    expect(s.length, 3);
    expect(s[0].sublist(1), <String>['شرکت الف', '700,000', '']);
    expect(s[1][1], 'بدون تفصیلی');
    expect(s[2], <String>['', 'جمع', '700,000', '900,000']);
  });

  test('lot side cost by the book: + weighbridge we pay − purchase discount; mixes have none', () {
    final Map<String, dynamic> it = <String, dynamic>{
      'p_net_weight': 1000, 'p_labor_cost': 500000, 'p_transport_cost': 300000, 'p_weighbridge_cost': 200000, 'p_discount_amount': 2000000,
      'p_broker_payer': 'party', 'p_broker_amount': 0,
    };
    expect(lotSideCost(it), -1000000);
    expect(purchaseExtraPerKg(it), -1000);
    expect(lotSideCost(<String, dynamic>{...it, 'p_side_cost_payer': 'party'}), -1200000);
    expect(lotSideCost(<String, dynamic>{...it, 'p_is_mix': 1}), 0);
  });
}
