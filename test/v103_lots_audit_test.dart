// v103: پستهٔ هر عملیات، جست‌وجوی لات و جزء «کدام پسته» در گزارش ممیزی.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/audit_text.dart';
import 'package:pesteh_bazar/lot_search_picker.dart';
import 'package:pesteh_bazar/proc_lots_line.dart';

void main() {
  test('procLotText: purchase shows seller · type · category, in-house lots show the lot name', () {
    expect(procLotText(<String, dynamic>{'code': 'KH-10', 'seller': 'علی', 'type_name': 'اکبری', 'category': 'خندان', 'is_mix': 0}), 'علی · اکبری · خندان');
    expect(procLotText(<String, dynamic>{'code': 'M-12', 'seller': '', 'type_name': 'کوت', 'is_mix': 1}), 'لات M-12');
    expect(procLotText(<String, dynamic>{'code': 'K-10-1', 'is_mix': 2}), 'لات K-10-1');
    expect(procLotsOf(<String, dynamic>{'id': 1}), isEmpty); // old server: no `lots` key
  });

  test('lotSearchMatch: lot code, seller, Persian/Arabic letters and digits', () {
    const String h = 'KH-12 علی رضایی اکبری خندان';
    expect(lotSearchMatch('kh-12', h), isTrue);
    expect(lotSearchMatch('علي', h), isTrue); // Arabic ي
    expect(lotSearchMatch('رضایی اکبری', h), isTrue);
    expect(lotSearchMatch('۱۲', h), isTrue); // Persian digits
    expect(lotSearchMatch('فندقی', h), isFalse);
    expect(lotSearchMatch('  ', h), isTrue);
  });

  test('audit: the server detail after « — » becomes the subject; the verb sentence stays', () {
    final Map<String, dynamic> row = <String, dynamic>{
      'action': 'update',
      'entity': 'workshop',
      'summary': 'ثبت خروجی عملیات کارگاه — (شکست #5) علی · اکبری · خندان (لات KH-10)',
    };
    expect(auditSubject(row), contains('شکست شمارهٔ ۵'));
    expect(auditSubject(row), contains('لات KH-10'));
    expect(auditWhat(row), startsWith('خروجی عملیات کارگاه را ثبت کرد — '));
    final Map<String, dynamic> old = <String, dynamic>{'action': 'create', 'entity': 'purchase', 'summary': 'ثبت خرید'};
    expect(auditSubject(old), '');
    expect(auditWhat(old), 'خرید را ثبت کرد');
    expect(auditWhat(<String, dynamic>{'action': 'update', 'entity': 'processing', 'summary': 'دریافت خروجی فراوری'}), 'خروجی فراوری را دریافت کرد');
  });
}
