import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/adjustments_ui.dart';
import 'package:pesteh_bazar/fmt.dart';

// v125 — سندهای تعدیلی: مبالغ سرور ریال‌اند؛ در فرم به واحد نمایش شرکت نوشته و خوانده می‌شوند.
void main() {
  test('rial amounts shown and typed in toman', () {
    Fmt.configure(stored: 'toman', display: 'toman', digitMode: 'en');
    expect(rialText(1234560), '123,456');
    expect(rialOf('123,456'), 1234560);
    expect(rialText(null), '');
    expect(rialOf(''), null);
  });

  test('rial amounts shown and typed in rial', () {
    Fmt.configure(stored: 'toman', display: 'rial', digitMode: 'en');
    expect(rialText(1234560), '1,234,560');
    expect(rialOf('1,234,560'), 1234560);
  });

  test('every year-end voucher type has a Persian title', () {
    expect(kAdjVoucherFa.keys, <String>['adj_dep', 'adj_prepaid', 'adj_accrual', 'adj_doubtful']);
  });
}
