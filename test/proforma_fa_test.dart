import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/marketing_calc.dart' show kMkSourceLabels, mkSourceKey;
import 'package:pesteh_bazar/proforma_export_fa.dart';
import 'package:pesteh_bazar/proforma_model.dart';
import 'package:xml/xml.dart';

/// v96: پیش‌فاکتور فارسی (راست‌چین، ساده) + منبع «خودشان تماس گرفته‌اند».
PfData _fa() => PfData.sample()
  ..lang = 'fa'
  ..company = 'پسته مجد'
  ..number = '3126'
  ..date = '2026-11-02'
  ..buyer = 'T.M. S.R.L.'
  ..items = <PfItem>[PfItem(type: 'Akbari', grade: 'AA', ounce: '22-24', qty: 10, unit: 'MT', price: 17)]
  ..payment = <PfPair>[PfPair('Deposit', '30000'), PfPair('Upon Preparation', '140000')];

void main() {
  test('language survives save/load; default is English', () {
    expect(PfData.fromJson(jsonDecode(jsonEncode(_fa().toJson()))).lang, 'fa');
    expect(PfData.fromJson(<String, dynamic>{}).lang, 'en');
    expect(PfData.fromJson(<String, dynamic>{'lang': 'xx'}).lang, 'en');
  });

  test('default English template texts are translated; user text is kept', () {
    expect(pfFa('Packing'), 'بسته‌بندی');
    expect(pfFa('Deposit'), 'پیش‌پرداخت');
    expect(pfFa('Certificate of Origin'), 'گواهی مبدأ');
    expect(pfFa('Akbari'), 'اکبری');
    expect(pfFa('Min 85%'), 'حداقل ۸۵٪');
    expect(pfFa('Max 0.05%'), startsWith('حداکثر ۰'));
    expect(pfFa('هر متن دلخواه'), 'هر متن دلخواه');
    expect(pfFaCcy('USD'), 'دلار');
    expect(pfFaPay('30000', 'USD'), '۳۰٬۰۰۰ دلار');
    expect(pfFaDate('2026-11-02'), '۱۴۰۵/۰۸/۱۱');
    expect(pfFaWords(170000, 'USD'), 'صد و هفتاد هزار دلار');
  });

  test('Persian Word file is right-to-left with Persian labels', () {
    final Uint8List b = PfExportFa.docxBytes(_fa());
    final Archive a = ZipDecoder().decodeBytes(b);
    final String xml = utf8.decode(a.findFile('word/document.xml')!.content as List<int>);
    XmlDocument.parse(xml);
    for (final String t in <String>['پیش‌فاکتور', 'شرح کالا', 'جمع کل', 'مبلغ کل به حروف', 'شرایط پرداخت', 'پیش‌پرداخت', 'اطلاعات بانکی', 'مشخصات کیفی', 'شرایط مهم', 'مدارک', 'مهر و امضای فروشنده', '<w:bidiVisual/>', '<w:rtl/>', '<w:bidi/>']) {
      expect(xml.contains(t), isTrue, reason: t);
    }
    expect(xml.contains('2F4A2B'), isFalse); // بی‌رنگ
  });

  test('Persian PDF is produced', () async {
    final Uint8List b = await PfExportFa.pdfBytes(_fa());
    expect(String.fromCharCodes(b.take(4)), '%PDF');
  });

  test('source «خودشان تماس گرفته‌اند»', () {
    expect(kMkSourceLabels['inbound'], 'خودشان تماس گرفته‌اند');
    expect(mkSourceKey('خودشان تماس گرفته‌اند'), 'inbound');
    expect(mkSourceKey('inbound'), 'inbound');
  });
}
