import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/fmt.dart';
import 'package:pesteh_bazar/ledger_labels.dart';
import 'package:pesteh_bazar/ledger_reports_ui.dart';
import 'package:pesteh_bazar/trial_balance_ui.dart';

// v107 — دفاتر روزنامه / کل / معین و تراز: مبالغ سرور همیشه ریال‌اند و باید با from: 'rial' به واحد نمایش تبدیل شوند (مثل v105)،
// وضعیت و مبدأ سند فارسی، سرستون‌ها با واحد، و مانده به‌صورت مبلغ مثبت + تشخیص (بد/بس).

Map<String, dynamic> _journal() => <String, dynamic>{
      'unit': 'rial',
      'items': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 4, 'number': 4, 'date': '2026-03-21', 'status': 'final', 'source_type': 'fy_open', 'description': 'سند افتتاحیه',
          'lines': <Map<String, dynamic>>[
            <String, dynamic>{'line_no': 1, 'account_code': '1101', 'account_name': 'صندوق', 'debit': 1000000, 'credit': 0, 'description': ''},
            <String, dynamic>{'line_no': 2, 'account_code': '3101', 'account_name': 'سرمایه', 'debit': 0, 'credit': 1000000, 'description': ''},
          ],
        },
        <String, dynamic>{
          'id': 7, 'number': 7, 'date': '2026-04-05', 'status': 'temporary', 'source_type': 'sale', 'description': 'فروش',
          'lines': <Map<String, dynamic>>[
            <String, dynamic>{'line_no': 1, 'account_code': '1105', 'account_name': 'دریافتنی', 'tafsili_code': '1001', 'tafsili_name': 'علی', 'debit': 50000, 'credit': 0, 'description': ''},
            <String, dynamic>{'line_no': 2, 'account_code': '4101', 'account_name': 'فروش', 'debit': 0, 'credit': 50000, 'description': ''},
          ],
        },
      ],
      'totals': <String, dynamic>{'debit': 1050000, 'credit': 1050000, 'balanced': true},
    };

Map<String, dynamic> _ledger() => <String, dynamic>{
      'unit': 'rial',
      'opening': <String, dynamic>{'debit': 300000, 'credit': 0, 'balance': 300000, 'side': 'debit', 'amount': 300000},
      'period': <String, dynamic>{'debit': 50000, 'credit': 400000, 'balance': -350000, 'side': 'credit', 'amount': 350000},
      'closing': <String, dynamic>{'debit': 350000, 'credit': 400000, 'balance': -50000, 'side': 'credit', 'amount': 50000},
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'number': 7, 'date': '2026-04-05', 'source_type': 'sale', 'account_code': '1105', 'account_name': 'دریافتنی', 'description': '', 'voucher_description': 'فروش',
          'debit': 50000, 'credit': 0, 'balance': 350000, 'side': 'debit'},
        // balance as a string (some PHP/MySQL setups) must not crash the PDF/Excel export
        <String, dynamic>{'number': null, 'date': '2026-04-10', 'source_type': 'manual', 'account_code': '1105', 'account_name': 'دریافتنی', 'description': 'دریافت',
          'debit': 0, 'credit': 400000, 'balance': '-50000', 'side': 'credit'},
      ],
    };

void main() {
  test('برچسب فارسی وضعیت و مبدأ سند', () {
    expect(voucherStatusFa('temporary'), 'موقت');
    expect(voucherStatusFa('final'), 'قطعی');
    expect(voucherStatusFa('draft'), 'پیش‌نویس');
    expect(voucherSourceFa('manual'), 'دستی');
    expect(voucherSourceFa('purchase'), 'خرید');
    expect(voucherSourceFa('sale'), 'فروش');
    expect(voucherSourceFa('fy_open'), 'افتتاحیه');
    expect(voucherSourceFa('fy_close'), 'اختتامیه');
    expect(voucherSourceFa('brand_new_type'), 'خودکار');
    expect(voucherSourceFa('sale', row: <String, dynamic>{'source_fa': 'فروش (سرور)'}), 'فروش (سرور)');
    expect(sideFa('debit'), 'بد');
    expect(sideFa('credit'), 'بس');
    for (final String v in kVoucherSourceFa.values) {
      expect(RegExp(r'[a-z_]').hasMatch(v), isFalse, reason: v);
    }
  });

  test('روزنامه — مشتری تومانی: مبالغ ریالی تقسیم بر ۱۰، وضعیت و مبدأ فارسی', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    expect(LedgerTables.journalHeaders, contains('بدهکار (تومان)'));
    final List<List<String>> rows = LedgerTables.journalRows(_journal());
    expect(rows.length, 5); // 4 lines + total
    expect(rows[0][2], 'قطعی');
    expect(rows[0][3], 'افتتاحیه');
    expect(rows[0][8], '100,000');
    expect(rows[2][2], 'موقت');
    expect(rows[2][3], 'فروش');
    expect(rows[2][6], '1001 علی');
    expect(rows.last.sublist(7), <String>['جمع کل', '105,000', '105,000']);
    for (final List<String> r in rows) {
      expect(r.join(' '), isNot(contains('temporary')));
      expect(r.join(' '), isNot(contains('fy_open')));
    }
  });

  test('روزنامه دفاتر الکترونیک: ریال بدون تبدیل', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    expect(LedgerTables.journalHeadersIn('ریال').last, 'بستانکار (ریال)');
    final List<List<String>> rows = LedgerTables.journalRows(_journal(), money: (dynamic v) => '$v');
    expect(rows[0][8], '1000000');
  });

  test('دفتر کل/معین — مانده اول دوره، ردیف‌ها، جمع گردش و مانده پایان', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    final List<String> h = LedgerTables.lineHeaders;
    expect(h.length, 10);
    expect(h, containsAll(<String>['مبدأ', 'مانده (تومان)', 'تشخیص']));
    final List<List<String>> rows = LedgerTables.lineRows(_ledger());
    expect(rows.length, 5);
    expect(rows.first.sublist(5), <String>['مانده اول دوره', '30,000', '0', '30,000', 'بد']);
    expect(rows[1][0], '۷');
    expect(rows[1][2], 'فروش');
    expect(rows[1].sublist(6), <String>['5,000', '0', '35,000', 'بد']);
    expect(rows[2][0], 'پیش‌نویس');
    expect(rows[2][2], 'دستی');
    expect(rows[2][5], 'دریافت');
    expect(rows[2].sublist(8), <String>['5,000', 'بس']); // positive amount + side
    expect(rows[3].sublist(5), <String>['جمع گردش', '5,000', '40,000', '35,000', 'بس']);
    expect(rows.last.sublist(5), <String>['مانده پایان', '35,000', '40,000', '5,000', 'بس']);
    for (final List<String> r in rows) {
      expect(r.length, h.length);
    }
  });

  test('نمایش ریالی برای مشتری تومانی: ریال بدون تغییر', () {
    Fmt.configure(stored: 'toman', display: 'rial', digitMode: 'en');
    expect(voucherMoney(1234560), '1,234,560');
    expect(voucherMoneyLabel(1234560), '1,234,560 ریال');
    final List<List<String>> rows = LedgerTables.lineRows(_ledger());
    expect(rows.last[8], '50,000');
  });

  test('مشتری ریالی با نمایش تومان', () {
    Fmt.configure(stored: 'rial', display: 'toman', digitMode: 'en');
    expect(voucherMoney(1234560), '123,456');
    expect(withUnit('بدهکار'), 'بدهکار (تومان)');
  });

  test('تراز آزمایشی: سرستون فارسی با واحد و مبالغ از ریال', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    final Map<String, dynamic> rep = <String, dynamic>{
      'columns': 6,
      'level': '2',
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'code': '11', 'name': 'دارایی‌های جاری', 'open_debit': 1300000, 'open_credit': 0, 'period_debit': 250000, 'period_credit': 200000, 'close_debit': 1350000, 'close_credit': 0},
      ],
      'totals': <String, dynamic>{'open_debit': 1300000, 'open_credit': 0, 'period_debit': 250000, 'period_credit': 200000, 'close_debit': 1350000, 'close_credit': 0},
    };
    expect(TrialTable.headers(rep), <String>['کد', 'نام حساب', 'اول دوره بدهکار (تومان)', 'اول دوره بستانکار (تومان)', 'گردش بدهکار (تومان)', 'گردش بستانکار (تومان)',
      'مانده بدهکار (تومان)', 'مانده بستانکار (تومان)']);
    final List<List<String>> rows = TrialTable.rows(rep);
    expect(rows.first.sublist(2), <String>['130,000', '0', '25,000', '20,000', '135,000', '0']);
    expect(rows.last[1], 'جمع');
  });
}
