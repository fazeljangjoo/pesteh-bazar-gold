import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/fmt.dart';
import 'package:pesteh_bazar/statements_ui.dart';

// v105 — صورت‌های مالی قدیمی: مبالغ اسناد از سرور همیشه ریال‌اند (reports.income/balance/cc_pnl با unit: 'rial')
// و باید مثل مرکز سود و زیان (pnlMoney) به واحد نمایش تبدیل شوند؛ قبلاً برای مشتری تومانی ده برابر نشان داده می‌شد.

Map<String, dynamic> _income() => <String, dynamic>{
      'unit': 'rial',
      'lines': <Map<String, dynamic>>[
        <String, dynamic>{'label': 'فروش', 'kind': 'revenue', 'section': 'gross', 'amount': 5000000},
      ],
      'gross_profit': 1230000,
      'operating_profit': -40,
      'net_profit': 1000000,
    };

List<String> _amounts(List<List<String>> rows) => <String>[for (final List<String> r in rows) r.last];

void main() {
  test('مشتری تومانی: مبالغ ریالی سند تقسیم بر ۱۰ نمایش داده می‌شوند', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    final List<String> a = _amounts(StatementTables.income(_income()));
    expect(a, contains('100,000')); // سود خالص ۱٬۰۰۰٬۰۰۰ ریال
    expect(a, contains('123,000'));
    expect(a, contains('-4'));
    expect(a, isNot(contains('1,000,000')));
  });

  test('نمایش ریالی: مبلغ سند بدون تغییر', () {
    Fmt.configure(stored: 'toman', display: 'rial', digitMode: 'en');
    final List<String> a = _amounts(StatementTables.income(_income()));
    expect(a, contains('1,000,000'));
    expect(a, contains('1,230,000'));
  });

  test('مرکز هزینه: هر سه ستون تبدیل می‌شوند', () {
    Fmt.configure(stored: 'rial', display: 'toman', digitMode: 'en');
    final List<List<String>> rows = StatementTables.cc(<String, dynamic>{
      'rows': <Map<String, dynamic>>[
        <String, dynamic>{'name': 'کارگاه', 'revenue': 200000, 'expense': 50000, 'net': 150000},
      ],
      'totals': <String, dynamic>{'revenue': 200000, 'expense': 50000, 'net': 150000},
    });
    expect(rows.first.sublist(1), <String>['20,000', '5,000', '15,000']);
  });
}
