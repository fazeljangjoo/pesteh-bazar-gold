// v115: آزمون منطق «شناسنامهٔ پسته» (لیست فروش).
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/lot_passport_calc.dart';

Map<String, dynamic> _chain() => <String, dynamic>{
      'lot': <String, dynamic>{'id': 7, 'code': 'S-7', 'category': 'اکبری', 'type_name': 'خندان', 'date': '2026-11-10', 'net_weight': 800, 'is_mix': 0},
      'up': <dynamic>[
        <String, dynamic>{
          'node': 'sep:5',
          'children': <dynamic>[
            <String, dynamic>{
              'node': 'lot:3',
              'children': <dynamic>[
                <String, dynamic>{'node': 'lot:1', 'children': <dynamic>[<String, dynamic>{'node': 'purchase:1', 'children': <dynamic>[]}]},
                <String, dynamic>{'node': 'lot:2', 'children': <dynamic>[<String, dynamic>{'node': 'purchase:2', 'children': <dynamic>[]}]},
              ],
            },
          ],
        },
      ],
      'down': <dynamic>[
        <String, dynamic>{'node': 'sale:11', 'children': <dynamic>[]},
      ],
      'nodes': <dynamic>[
        <String, dynamic>{'key': 'lot:7', 'kind': 'lot', 'label': 'خندان', 'code': 'S-7', 'date': '2026-11-10', 'kg': 800},
        <String, dynamic>{'key': 'sep:5', 'kind': 'separation', 'label': 'جداسازی #5', 'date': '2026-11-10', 'kg': 1000},
        <String, dynamic>{'key': 'lot:3', 'kind': 'mix', 'label': 'مخلوط', 'code': 'M-3', 'date': '2026-11-05', 'kg': 1000, 'meta': <String, dynamic>{'category': 'اکبری', 'type_name': 'مخلوط', 'is_mix': 1, 'seller': '—'}},
        <String, dynamic>{'key': 'lot:1', 'kind': 'lot', 'label': 'خندان', 'code': 'A-1', 'date': '2026-10-01', 'kg': 600, 'meta': <String, dynamic>{'category': 'اکبری', 'type_name': 'خندان', 'seller': 'حسن'}},
        <String, dynamic>{'key': 'lot:2', 'kind': 'lot', 'label': 'خندان', 'code': 'A-2', 'date': '2026-10-02', 'kg': 400, 'meta': <String, dynamic>{'category': 'اکبری', 'type_name': 'خندان', 'seller': 'رضا'}},
        <String, dynamic>{'key': 'purchase:1', 'kind': 'purchase', 'label': 'حسن', 'code': 'A-1', 'date': '2026-10-01', 'kg': 600, 'meta': <String, dynamic>{'seller': 'حسن'}},
        <String, dynamic>{'key': 'purchase:2', 'kind': 'purchase', 'label': 'رضا', 'code': 'A-2', 'date': '2026-10-02', 'kg': 400, 'meta': <String, dynamic>{'seller': 'رضا'}},
        <String, dynamic>{'key': 'sale:11', 'kind': 'sale', 'label': 'فروش #11', 'date': '2026-12-01', 'kg': 500},
      ],
      'edges': <dynamic>[
        <String, dynamic>{'from': 'purchase:1', 'to': 'lot:1', 'kg': 600, 'via': 'purchase'},
        <String, dynamic>{'from': 'purchase:2', 'to': 'lot:2', 'kg': 400, 'via': 'purchase'},
        <String, dynamic>{'from': 'lot:1', 'to': 'lot:3', 'kg': 600, 'via': 'mix'},
        <String, dynamic>{'from': 'lot:2', 'to': 'lot:3', 'kg': 400, 'via': 'mix'},
        <String, dynamic>{'from': 'lot:3', 'to': 'sep:5', 'kg': 1000, 'via': 'separation'},
        <String, dynamic>{'from': 'sep:5', 'to': 'lot:7', 'kg': 800, 'via': 'separation'},
        <String, dynamic>{'from': 'sep:5', 'to': 'lot:8', 'kg': 150, 'via': 'separation'}, // خواهر: در مسیر این پسته نیست
        <String, dynamic>{'from': 'lot:7', 'to': 'sale:11', 'kg': 500, 'via': 'sale'},
      ],
      'summary': <String, dynamic>{},
      'truncated': false,
    };

void main() {
  mainV120();
  test('v115: chain → steps from purchases to the sold lot, mixes merged, yield computed', () {
    final List<PassportStep> s = passportStepsFromChain(_chain());
    expect(s.map((PassportStep x) => x.kind).toList(), <String>['purchase', 'purchase', 'mix', 'separation', 'lot']);
    expect(s[0].title, 'خرید از حسن');
    expect(s[0].code, 'A-1');
    expect(s[0].kg, 600);
    expect(s[0].lotKey, 'lot:1');
    expect(s[1].title, 'خرید از رضا');
    expect(s[2].code, 'M-3');
    expect(s[2].details.last, contains('A-1'));
    expect(s[3].title, 'جداسازی #5');
    expect(s[3].kg, 1000);
    expect(s[3].yieldPct, closeTo(80, 0.001)); // فقط خروجی همین مسیر (لات ۸ نه)
    expect(s[4].code, 'S-7');
    expect(s.any((PassportStep x) => x.kind == 'sale'), isFalse); // فروش‌های دیگرِ لات در شناسنامه نیست
  });

  test('v115: online passport ends with this sale and buyer; transfers follow their lot', () {
    final LotPassport p = passportOnline(
      <String, dynamic>{'buyer': 'شرکت آلفا', 'date': '2026-12-01', 'net_weight': 500, 'price': 999999},
      <String, dynamic>{'code': 'S-7', 'weight': 500},
      _chain(),
      transfers: <Map<String, dynamic>>[
        <String, dynamic>{'lot_id': 7, 'from_warehouse_uid': 'w1', 'to_warehouse_uid': 'w2', 'kg': 800, 'date': '2026-11-12'},
        <String, dynamic>{'lot_id': 7, 'from_warehouse_uid': 'w2', 'to_warehouse_uid': 'w1', 'kg': 10, 'date': '2026-11-13', 'cancelled': true},
      ],
      warehouseNames: <String, String>{'w1': 'انبار اصلی', 'w2': 'انبار دوم'},
    );
    final List<PassportStep> s = p.steps;
    expect(s.length, 7);
    expect(s[5].kind, 'transfer');
    expect(s[5].title, 'انتقال از انبار اصلی به انبار دوم');
    expect(s.last.kind, 'sale');
    expect(s.last.title, 'فروش به شرکت آلفا');
    expect(s.last.kg, 500);
    // هیچ مبلغی وارد شناسنامه نمی‌شود
    for (final PassportStep x in s) {
      expect('${x.title} ${x.details.join(' ')}', isNot(contains('999999')));
    }
  });

  test('v115: local fallback = lot + sale', () {
    final LotPassport p = passportLocal(
      <String, dynamic>{'buyer': 'علی', 'date': '2026-12-02', 'net_weight': 300},
      <String, dynamic>{'code': 'A-1', 'weight': 300, 'category_name': 'اکبری', 'type_name': 'خندان'},
      <String, dynamic>{'seller': 'حسن', 'date': '2026-10-01', 'net_weight': 600, 'is_mix': 0},
    );
    expect(p.online, isFalse);
    expect(p.steps.map((PassportStep x) => x.title).toList(), <String>['خرید از حسن', 'فروش به علی']);
    expect(p.steps.first.details, <String>['اکبری خندان']);
  });

  test('v115: passportKg', () {
    expect(passportKg(1250), '1250 کیلو');
    expect(passportKg(12.25), '12.3 کیلو');
  });
}


// v120: کنار هر کد نام فروشنده (یا اگر نام فروشنده نیست، دسته و نوع لات) دیده شود.
void mainV120() {
  test('v120: inputs/outputs show seller or lot name next to the code', () {
    final List<PassportStep> s = passportStepsFromChain(_chain());
    expect(s[2].title, 'کوت‌ریزی (مخلوط) ⇐ لات M-3 (اکبری مخلوط)'); // مخلوط بدون فروشنده ⇒ نام لات
    expect(s[2].details.last, 'ورودی‌ها: A-1 (حسن): 600 کیلو، A-2 (رضا): 400 کیلو');
    expect(s[3].details.first, 'ورودی: M-3 (اکبری مخلوط): 1000 کیلو');
    expect(s[3].details[1], 'خروجی: S-7 (اکبری خندان): 800 کیلو');
  });
}
