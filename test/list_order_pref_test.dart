// v102: ترتیب انتخابی فهرست خرید/فروش بعد از بستن برنامه می‌ماند (فقط ترتیب؛ بازهٔ تاریخ ذخیره نمی‌شود).
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/list_filter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('بدون انتخاب قبلی ⇒ null (پیش‌فرض جدیدترین اول)', () async {
    expect(await DocListFilter.savedOrder('purchases'), isNull);
    expect(DocListFilter.defaults().newestFirst, isTrue);
  });

  test('ترتیب هر فهرست جدا ذخیره می‌شود', () async {
    await DocListFilter.saveOrder('purchases', false);
    await DocListFilter.saveOrder('sales', true);
    expect(await DocListFilter.savedOrder('purchases'), isFalse);
    expect(await DocListFilter.savedOrder('sales'), isTrue);
  });

  test('ترتیب کوت‌ها ذخیره می‌شود', () async {
    expect(await DocListFilter.savedPref('purchases', 'group'), isNull);
    await DocListFilter.savePref('purchases', 'group', 'together');
    expect(await DocListFilter.savedPref('purchases', 'group'), 'together');
  });

  test('withOrder بازه را نگه می‌دارد', () {
    final DocListFilter f = DocListFilter.forPistachioYear(1404);
    final DocListFilter g = f.withOrder(false);
    expect(g.newestFirst, isFalse);
    expect(g.pistachioYear, 1404);
  });
}
