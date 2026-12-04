// v101: نام فارسی انواع حرکت انبار و برچسب «در فرایند» لات‌ها.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/stock_inproc.dart';
import 'package:pesteh_bazar/stock_reports_screen.dart' show stockMoveLabel;

void main() {
  test('every server stock_moves kind has a Persian name', () {
    // همهٔ kindهایی که سرور در stock_moves می‌نویسد (stock.php، processing.php، consignment_out.php، stock_count.php)
    const List<String> kinds = <String>[
      'purchase', 'mix_in', 'mix_out', 'sale', 'adjust', 'transfer_in', 'transfer_out', 'sep_in', 'sep_out',
      'return_in', 'return_out', 'consign_in', 'consign_out', 'proc_in', 'proc_out', 'crack_in', 'crack_out',
      'consignee_in', 'consignee_out', 'consignee_ret_in', 'consignee_ret_out',
    ];
    for (final String k in kinds) {
      final String l = stockMoveLabel(k);
      expect(l, isNot(k), reason: k);
      expect(RegExp('[a-z]').hasMatch(l), isFalse, reason: '$k → $l');
    }
    expect(stockMoveLabel('adjust', docType: 'count'), 'اصلاح انبارگردانی');
    expect(stockMoveLabel('proc_out', procDir: 'paid'), 'ارسال برای برون‌سپاری');
    expect(stockMoveLabel('consign_in', docType: 'proc'), contains('فراوری امانی'));
  });

  test('in-process step and tag labels', () {
    expect(inProcStep(<String, dynamic>{'op_type': 'crack'}), 'شکست');
    expect(inProcStep(<String, dynamic>{'op_type': 'abkhandan'}), 'آبخندان');
    expect(inProcStep(<String, dynamic>{'op_type': 'production'}), 'سورت');
    expect(inProcStep(<String, dynamic>{'op_type': 'production', 'prod_kind': 'اکبری'}), 'سورت (اکبری)');
    expect(inProcStep(<String, dynamic>{'service': 'hulling'}), 'پوست‌گیری');
    const InProcTag internal = InProcTag(orderId: 1, direction: 'internal', step: 'شکست', kg: 10);
    expect(internal.label, 'در فرایند شکست');
    expect(internal.outsourced, isFalse);
    const InProcTag out = InProcTag(orderId: 2, direction: 'paid', step: 'آبخندان', kg: 5, party: 'x');
    expect(out.label, 'برون‌سپاری: آبخندان');
    expect(out.outsourced, isTrue);
    const InProcTag mix = InProcTag(orderId: 0, direction: 'mix', step: 'کوت‌ریزی', kg: 3);
    expect(mix.label, 'در حال کوت‌ریزی');
    const InProcData d = InProcData(<int, List<InProcTag>>{7: <InProcTag>[internal, out]});
    expect(d.kgOf(7), 15);
    expect(d.kgOf(7, outsourced: true), 5);
    expect(d.of(8), isEmpty);
  });
}
