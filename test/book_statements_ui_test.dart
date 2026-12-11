import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/book_statements_ui.dart';
import 'package:pesteh_bazar/fmt.dart';

// v126 — صورت‌های مالی به روش کتاب: شکل جدول‌ها (صفحه، PDF و اکسل از همین جدول‌ها ساخته می‌شوند).
Map<String, dynamic> _line(String code, String name, int amount) => <String, dynamic>{'code': code, 'name': name, 'amount': amount};

final Map<String, dynamic> _book = <String, dynamic>{
  'income': <String, dynamic>{
    'sales': <String, dynamic>{
      'lines': <dynamic>[_line('4101', 'فروش پسته', 2000000)],
      'gross': 2000000,
      'less': <dynamic>[_line('4102', 'برگشت از فروش', 100000), _line('4103', 'تخفیفات فروش', 50000)],
      'net': 1850000,
    },
    'cogs': <String, dynamic>{'lines': <dynamic>[_line('5101', 'بهای تمام‌شده', 1200000)], 'total': 1200000},
    'gross_profit': 650000,
    'opex': <String, dynamic>{'lines': <dynamic>[_line('5201', 'هزینه حقوق', 700000)], 'total': 700000},
    'operating_profit': -50000,
    'other': <String, dynamic>{'income': <dynamic>[_line('4203', 'سایر درآمدها', 30000)], 'expense': <dynamic>[], 'net': 30000},
    'net_income': -20000,
  },
  'equity': <String, dynamic>{
    'opening': 0,
    'investments': <dynamic>[_line('3101', 'سرمایه', 5000000)],
    'net_income': -20000,
    'other': <dynamic>[],
    'draws': <dynamic>[_line('3103', 'برداشت صاحب سرمایه', 80000)],
    'closing': 4900000,
  },
  'balance': <String, dynamic>{
    'assets': <dynamic>[
      <String, dynamic>{
        'code': '11',
        'name': 'دارایی‌های جاری',
        'items': <dynamic>[
          <String, dynamic>{..._line('1105', 'حساب‌های دریافتنی', 1820000), 'less': <dynamic>[_line('1111', 'ذخیره مطالبات مشکوک‌الوصول', 60000)], 'net': 1760000},
        ],
        'less': <dynamic>[],
        'total': 1760000,
      },
    ],
    'total_assets': 1760000,
    'liabilities': <dynamic>[],
    'total_liabilities': 0,
    'equity': 1760000,
    'total_liabilities_equity': 1760000,
  },
};

void main() {
  setUp(() => Fmt.configure(stored: 'toman', display: 'rial', digitMode: 'en'));

  test('income statement: sales less returns and discounts, losses in parentheses', () {
    final List<List<String>> t = BookTables.income(_book);
    expect(t.first, <String>['فروش پسته', '2,000,000', '']);
    expect(t[1], <String>['فروش', '', '2,000,000']);
    expect(t[2][0], 'کسر می‌شود:');
    expect(t.map((List<String> r) => r[0]).toList(), containsAllInOrder(<String>['    برگشت از فروش', '    تخفیفات فروش', 'فروش خالص', 'سود ناخالص', 'سود (زیان) عملیاتی']));
    expect(t.firstWhere((List<String> r) => r[0] == 'سود (زیان) عملیاتی')[2], '(50,000)');
    expect(t.last, <String>['زیان خالص', '', '(20,000)']);
  });

  test('statement of owner equity', () {
    final List<List<String>> t = BookTables.equity(_book);
    expect(t.map((List<String> r) => r[0]).toList(),
        <String>['سرمایه (حقوق صاحبان سرمایه) اول دوره', 'اضافه می‌شود: سرمایه‌گذاری طی دوره', 'کسر می‌شود: زیان خالص', 'کسر می‌شود: برداشت صاحب سرمایه', 'سرمایه (حقوق صاحبان سرمایه) پایان دوره']);
    expect(t.last[2], '4,900,000');
  });

  test('balance sheet: contra account under the account it reduces', () {
    final List<List<String>> t = BookTables.balance(_book);
    final int i = t.indexWhere((List<String> r) => r[0].trim() == 'حساب‌های دریافتنی');
    expect(t[i + 1], <String>['        کسر می‌شود: ذخیره مطالبات مشکوک‌الوصول', '(60,000)', '']);
    expect(t[i + 2][1], '1,760,000');
    expect(t.last, <String>['جمع بدهی‌ها و حقوق صاحبان سرمایه', '', '1,760,000']);
  });

  test('worksheet: ten amount columns, zero left blank, three closing rows', () {
    final Map<String, dynamic> w = <String, dynamic>{
      'rows': <dynamic>[
        <String, dynamic>{'code': '5212', 'name': 'هزینه استهلاک', 'tb_d': 0, 'tb_c': 0, 'adj_d': 100, 'adj_c': 0, 'atb_d': 100, 'atb_c': 0, 'is_d': 100, 'is_c': 0, 'bs_d': 0, 'bs_c': 0},
      ],
      'totals': <String, dynamic>{'adj_d': 100},
      'net_income': -100,
      'net_income_row': <String, dynamic>{'is_c': 100, 'bs_d': 100},
      'final_totals': <String, dynamic>{'adj_d': 100},
    };
    final List<List<String>> t = BookTables.worksheet(w);
    expect(BookTables.wsHeaders.length, 12);
    expect(t.first, <String>['5212', 'هزینه استهلاک', '', '', '100', '', '100', '', '100', '', '', '']);
    expect(t.map((List<String> r) => r[1]).skip(1).toList(), <String>['جمع', 'زیان خالص', 'جمع نهایی']);
  });
}
