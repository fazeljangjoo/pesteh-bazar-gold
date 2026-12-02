import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'official_invoice.dart' show amountInWords;
import 'proforma_model.dart';
import 'utils.dart' show faNum, jalaliDateFromDt;

/// v96 — پیش‌فاکتور فارسی: ساده، بی‌رنگ و راست‌چین (مثل فاکتورهای فارسی) با همان بخش‌های قالب انگلیسی.
/// عنوان‌ها و متن‌های پیش‌فرضِ قالب (انگلیسی) اگر کاربر عوضشان نکرده باشد خودکار به فارسی برگردانده می‌شوند.

const Map<String, String> _kFa = <String, String>{
  // شرایط پرداخت / بسته‌بندی / تحویل
  'Deposit': 'پیش‌پرداخت', 'Upon Preparation': 'هنگام آماده‌سازی بار', 'Balance': 'باقی‌مانده', 'Advance Payment': 'پیش‌پرداخت',
  'Packing': 'بسته‌بندی', '50-kg plastic bags': 'کیسهٔ پلاستیکی ۵۰ کیلویی', 'HS Code': 'کد تعرفه (HS)', 'Delivery Terms': 'شرایط تحویل',
  'FCA Rafsanjan Customs': 'تحویل در گمرک رفسنجان (FCA)', 'FCA Rafsanjan Custom': 'تحویل در گمرک رفسنجان (FCA)',
  // بانک
  'Bank Name': 'نام بانک', 'Swift Code (BIC)': 'کد سوئیفت', 'Branch Name': 'نام شعبه', 'USD Account': 'شمارهٔ حساب دلاری', 'EUR Account': 'شمارهٔ حساب یورویی',
  'Account Holder': 'صاحب حساب', 'IBAN': 'شمارهٔ شبا (IBAN)',
  // مشخصات کیفی
  'Natural Open': 'خندان طبیعی', 'Closed-Shell': 'دهن‌بست', 'Foreign Materials': 'مواد خارجی', 'Shell Pieces': 'تکه‌پوست', 'Dark Stains': 'لک تیره',
  'Insect Damage': 'آفت‌زدگی', 'Crinkled Shells': 'پوست چروک', 'Adhering Hulls': 'پوست سبز چسبیده', 'Moisture Content': 'رطوبت', 'Kernel Yield': 'بازده مغز',
  // مدارک
  'Certificate of Origin': 'گواهی مبدأ', 'Phytosanitary Certificate': 'گواهی بهداشت گیاهی (قرنطینه)', 'Aflatoxin Test Report': 'گزارش آزمون آفلاتوکسین',
  'Health Certificate': 'گواهی بهداشت', 'Microbiology Test Report': 'گزارش آزمون میکروبی', 'Export customs declaration and related documents': 'اظهارنامهٔ صادراتی گمرک و مدارک مربوط',
  'Commercial Invoice and packing list': 'فاکتور تجاری و فهرست بسته‌بندی', 'Shipping document (Original BL or ...)': 'سند حمل (بارنامهٔ اصلی یا ...)',
  'Certificate of analysis': 'گواهی آنالیز',
  // شرایط نمونهٔ قالب
  'If the prepayment is not received within a maximum of ... working days of the issuance date, this Proforma Invoice will be automatically cancelled.':
      'اگر پیش‌پرداخت حداکثر ظرف ... روز کاری از تاریخ صدور واریز نشود، این پیش‌فاکتور خودبه‌خود باطل است.',
  'The goods shall be delivered within a maximum of ten (10) working days from the date of receipt of the advance payment.':
      'کالا حداکثر ظرف ده (۱۰) روز کاری از تاریخ دریافت پیش‌پرداخت تحویل می‌شود.',
  "The goods shall be handed over to the Buyer's nominated carrier only after receipt of the full outstanding balance in cleared funds.":
      'کالا فقط پس از دریافت کامل باقی‌ماندهٔ مبلغ به حمل‌کنندهٔ معرفی‌شدهٔ خریدار تحویل می‌شود.',
  // نوع پسته
  'Akbari': 'اکبری', 'Ahmad Aghaei': 'احمدآقایی', 'Fandoghi': 'فندقی', 'Kalleh Ghouchi': 'کله‌قوچی', 'Badami': 'بادامی', 'Owhadi': 'اوحدی',
};

const String _kFaDigits = '۰۱۲۳۴۵۶۷۸۹';
String _faDigits(String s) => s.replaceAllMapped(RegExp(r'[0-9]'), (Match m) => _kFaDigits[int.parse(m[0]!)]);

/// متن پیش‌فرض انگلیسی ⇒ فارسی؛ «Min 85%» ⇒ «حداقل ۸۵٪»؛ بقیه همان‌طور که کاربر نوشته
String pfFa(String s) {
  final String t = s.trim();
  if (t.isEmpty) return t;
  final String? hit = _kFa[t];
  if (hit != null) return hit;
  final RegExpMatch? lim = RegExp(r'^(Min|Max)\s+(.+)$', caseSensitive: false).firstMatch(t);
  if (lim != null) return '${lim[1]!.toLowerCase() == 'min' ? 'حداقل' : 'حداکثر'} ${_faDigits(lim[2]!.replaceAll('%', '٪'))}';
  if (RegExp(r'^[\d.,\s%±grkgMT-]+$').hasMatch(t)) {
    return _faDigits(t.replaceAll('%', '٪').replaceAll('gr', 'گرم').replaceAll('MT', 'تن').replaceAll('kg', 'کیلو'));
  }
  return t;
}

String pfFaCcy(String ccy) =>
    switch (ccy.toUpperCase()) { 'USD' => 'دلار', 'EUR' => 'یورو', 'AED' => 'درهم', 'CNY' => 'یوان', 'GBP' => 'پوند', 'IRR' => 'ریال', 'TRY' => 'لیر', _ => ccy.toUpperCase() };

String pfFaMoney(double v, String ccy) => '${faNum(v, dec: v == v.roundToDouble() ? 0 : 2)} ${pfFaCcy(ccy)}';

String pfFaDate(String iso) {
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? iso : jalaliDateFromDt(d);
}

String pfFaUnit(String u) => u == 'kg' ? 'کیلوگرم' : 'تن';

/// مبلغ پرداخت: عدد ⇒ با ارز؛ متن ⇒ ترجمه/همان
String pfFaPay(String v, String ccy) {
  final double? n = double.tryParse(v.replaceAll(',', '').trim());
  return n == null ? pfFa(v) : pfFaMoney(n, ccy);
}

String pfFaWords(double total, String ccy) => '${amountInWords(total.round())} ${pfFaCcy(ccy)}';

/// pdf نیم‌فاصله را درست نمی‌کشد ⇒ فاصله (مثل pdfText بقیهٔ برنامه)
String _z(String s) => s.replaceAll('\u200c', ' ');

bool _has(PfPair e) => e.label.trim().isNotEmpty || e.value.trim().isNotEmpty;

class PfExportFa {
  PfExportFa._();

  // ============================== PDF ==============================

  static Future<Uint8List> pdfBytes(PfData d, {pw.ThemeData? theme}) async {
    const PdfColor line = PdfColor.fromInt(0xFF555555), headBg = PdfColor.fromInt(0xFFEDEDED);
    final pw.TableBorder border = pw.TableBorder.all(color: line, width: 0.6);
    final String c = d.ccy.toUpperCase();
    final Uint8List? logo = d.logoBytes;
    final pw.Document doc = pw.Document(theme: theme);

    pw.Widget cell(String t, {bool bold = false, bool head = false, pw.TextAlign align = pw.TextAlign.right, double size = 9.5}) => pw.Container(
        color: head ? headBg : null,
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: pw.Text(_z(t), textAlign: align, textDirection: pw.TextDirection.rtl, style: pw.TextStyle(fontSize: size, fontWeight: bold || head ? pw.FontWeight.bold : pw.FontWeight.normal)));
    // جدول pdf ستون‌ها را چپ‌به‌راست می‌چیند ⇒ ستون‌ها برعکس داده می‌شوند تا ستون اول سمت راست باشد
    pw.TableRow row(List<pw.Widget> cells) => pw.TableRow(children: cells.reversed.toList());
    Map<int, pw.TableColumnWidth> widths(List<double> flex) => <int, pw.TableColumnWidth>{
          for (int i = 0; i < flex.length; i++) flex.length - 1 - i: pw.FlexColumnWidth(flex[i]),
        };
    pw.Widget heading(String t) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 10, bottom: 4),
        child: pw.Text(_z(t), textDirection: pw.TextDirection.rtl, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)));
    pw.Widget pairs(List<PfPair> l) => pw.Table(border: border, defaultVerticalAlignment: pw.TableCellVerticalAlignment.full, columnWidths: widths(<double>[1, 2.6]), children: <pw.TableRow>[
          for (final PfPair e in l) row(<pw.Widget>[cell(pfFa(e.label), head: true), cell(pfFa(e.value))]),
        ]);
    pw.Widget numbered(List<String> l) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: <pw.Widget>[
          for (int i = 0, n = 0; i < l.length; i++)
            if (l[i].trim().isNotEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 3),
                child: pw.Text(_z('${faNum(++n, dec: 0)}- ${pfFa(l[i])}'), textDirection: pw.TextDirection.rtl, textAlign: pw.TextAlign.right, style: const pw.TextStyle(fontSize: 9.5)),
              ),
        ]);

    final List<PfItem> items = d.items.where((PfItem i) => i.type.trim().isNotEmpty || i.qty > 0 || i.price > 0).toList();
    final List<PfPair> pay = d.payment.where(_has).toList(), info = d.info.where(_has).toList(), bank = d.bank.where(_has).toList(), qual = d.quality.where(_has).toList();

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.fromLTRB(30, 26, 30, 24),
      footer: (pw.Context ctx) => d.footer.trim().isEmpty
          ? pw.SizedBox()
          : pw.Container(
              alignment: pw.Alignment.center,
              padding: const pw.EdgeInsets.only(top: 6),
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: line, width: 0.5))),
              child: pw.Text(_z(d.footer), textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8.5))),
      build: (pw.Context ctx) => <pw.Widget>[
        // ---- سربرگ: نام شرکت | عنوان | شماره و تاریخ ----
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: <pw.Widget>[
          pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: <pw.Widget>[
            pw.Text(_z(d.company), style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            if (d.tagline.trim().isNotEmpty) pw.Text(_z(d.tagline), style: const pw.TextStyle(fontSize: 8.5)),
          ])),
          pw.Text(_z('پیش‌فاکتور'), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
          pw.Expanded(
              child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: <pw.Widget>[
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: <pw.Widget>[
              pw.Text('شماره: ${_faDigits(d.number)}', style: const pw.TextStyle(fontSize: 10)),
              pw.Text('تاریخ: ${pfFaDate(d.date)}', style: const pw.TextStyle(fontSize: 10)),
            ]),
            if (logo != null) pw.Container(width: 44, height: 44, margin: const pw.EdgeInsets.only(right: 8), child: pw.Image(pw.MemoryImage(logo), fit: pw.BoxFit.contain)),
          ])),
        ]),
        pw.SizedBox(height: 8),
        // ---- فروشنده / خریدار ----
        pw.Table(border: border, defaultVerticalAlignment: pw.TableCellVerticalAlignment.full, columnWidths: widths(<double>[1, 4]), children: <pw.TableRow>[
          if (d.seller.trim().isNotEmpty) row(<pw.Widget>[cell('فروشنده', head: true), cell(d.seller)]),
          if (d.buyer.trim().isNotEmpty) row(<pw.Widget>[cell('خریدار', head: true), cell(d.buyer)]),
        ]),
        // ---- شرح کالا ----
        if (items.isNotEmpty) ...<pw.Widget>[
          heading('شرح کالا'),
          pw.Table(border: border, columnWidths: widths(<double>[0.7, 2, 1, 1, 1.2, 1.6, 2]), children: <pw.TableRow>[
            row(<pw.Widget>[
              cell('ردیف', head: true, align: pw.TextAlign.center), cell('نوع پسته', head: true), cell('درجه', head: true, align: pw.TextAlign.center),
              cell('اونس', head: true, align: pw.TextAlign.center), cell('مقدار', head: true, align: pw.TextAlign.center),
              cell('فی هر کیلو (${pfFaCcy(c)})', head: true, align: pw.TextAlign.center), cell('مبلغ کل (${pfFaCcy(c)})', head: true, align: pw.TextAlign.center),
            ]),
            for (int i = 0; i < items.length; i++)
              row(<pw.Widget>[
                cell(faNum(i + 1, dec: 0), align: pw.TextAlign.center), cell(pfFa(items[i].type), bold: true), cell(_faDigits(items[i].grade), align: pw.TextAlign.center),
                cell(_faDigits(items[i].ounce), align: pw.TextAlign.center), cell('${faNum(items[i].qty, dec: 3)} ${pfFaUnit(items[i].unit)}', align: pw.TextAlign.center),
                cell(faNum(items[i].price, dec: 2), align: pw.TextAlign.center), cell(faNum(items[i].total, dec: 2), align: pw.TextAlign.center),
              ]),
            row(<pw.Widget>[
              cell(''), cell('جمع کل', bold: true), cell(''), cell(''),
              cell('${faNum(items.fold<double>(0, (double s, PfItem i) => s + i.kg) / 1000, dec: 3)} تن', bold: true, align: pw.TextAlign.center),
              cell(''), cell(faNum(d.total, dec: 2), bold: true, align: pw.TextAlign.center),
            ]),
          ]),
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(_z('مبلغ کل به حروف: ${pfFaWords(d.total, c)}'), textDirection: pw.TextDirection.rtl, style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold)),
          ),
        ],
        if (pay.isNotEmpty) ...<pw.Widget>[
          heading('شرایط پرداخت'),
          pw.Table(border: border, defaultVerticalAlignment: pw.TableCellVerticalAlignment.full, columnWidths: widths(<double>[1, 2.6]), children: <pw.TableRow>[
            for (final PfPair e in pay) row(<pw.Widget>[cell(pfFa(e.label), head: true), cell(pfFaPay(e.value, c))]),
          ]),
        ],
        if (info.isNotEmpty) ...<pw.Widget>[heading('بسته‌بندی و تحویل'), pairs(info)],
        if (bank.isNotEmpty) ...<pw.Widget>[heading('اطلاعات بانکی'), pairs(bank)],
        if (qual.isNotEmpty) ...<pw.Widget>[
          heading('مشخصات کیفی'),
          pw.Table(border: border, columnWidths: widths(<double>[1.4, 1, 1.4, 1]), children: <pw.TableRow>[
            row(<pw.Widget>[cell('شاخص', head: true), cell('حد مجاز', head: true), cell('شاخص', head: true), cell('حد مجاز', head: true)]),
            for (int r = 0; r < qual.length; r += 2)
              row(<pw.Widget>[
                cell(pfFa(qual[r].label)), cell(pfFa(qual[r].value)),
                cell(r + 1 < qual.length ? pfFa(qual[r + 1].label) : ''), cell(r + 1 < qual.length ? pfFa(qual[r + 1].value) : ''),
              ]),
          ]),
        ],
        if (d.conditions.any((String s) => s.trim().isNotEmpty)) ...<pw.Widget>[heading('شرایط مهم'), numbered(d.conditions)],
        if (d.documents.any((String s) => s.trim().isNotEmpty)) ...<pw.Widget>[heading('مدارک'), numbered(d.documents)],
        pw.SizedBox(height: 36),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceAround, children: <pw.Widget>[
          pw.Text(_z('مهر و امضای فروشنده'), style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
          pw.Text(_z('مهر و امضای خریدار'), style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold)),
        ]),
      ],
    ));
    return doc.save();
  }

  // ============================== Word (.docx) ==============================

  static String _x(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static String _r(String t, {bool b = false, int sz = 20}) {
    final String pr = '<w:rPr><w:rFonts w:ascii="Tahoma" w:hAnsi="Tahoma" w:cs="Tahoma"/>${b ? '<w:b/><w:bCs/>' : ''}<w:sz w:val="$sz"/><w:szCs w:val="$sz"/><w:rtl/></w:rPr>';
    final List<String> lines = t.split('\n');
    final StringBuffer o = StringBuffer('<w:r>$pr');
    for (int i = 0; i < lines.length; i++) {
      if (i > 0) o.write('<w:br/>');
      o.write('<w:t xml:space="preserve">${_x(lines[i])}</w:t>');
    }
    o.write('</w:r>');
    return o.toString();
  }

  /// align: both = راست در راست‌چین (start)، center
  static String _p(String runs, {String align = 'start', int before = 0, int after = 0}) =>
      '<w:p><w:pPr><w:bidi/><w:spacing w:before="$before" w:after="$after"/><w:jc w:val="${align == 'center' ? 'center' : 'right'}"/></w:pPr>$runs</w:p>';

  static String _tc(String content, int w, {bool head = false}) => '<w:tc><w:tcPr><w:tcW w:w="$w" w:type="dxa"/>'
      '${head ? '<w:shd w:val="clear" w:color="auto" w:fill="EDEDED"/>' : ''}<w:tcMar><w:top w:w="50" w:type="dxa"/><w:bottom w:w="50" w:type="dxa"/></w:tcMar></w:tcPr>$content</w:tc>';

  static String _tbl(List<int> widths, List<String> rows, {bool borders = true}) {
    final String b = borders ? 'single" w:sz="4" w:space="0" w:color="555555' : 'nil';
    return '<w:tbl><w:tblPr><w:bidiVisual/><w:tblW w:w="${widths.fold<int>(0, (int s, int w) => s + w)}" w:type="dxa"/><w:tblLayout w:type="fixed"/>'
        '<w:tblBorders><w:top w:val="$b"/><w:left w:val="$b"/><w:bottom w:val="$b"/><w:right w:val="$b"/><w:insideH w:val="$b"/><w:insideV w:val="$b"/></w:tblBorders>'
        '<w:tblCellMar><w:left w:w="80" w:type="dxa"/><w:right w:w="80" w:type="dxa"/></w:tblCellMar></w:tblPr>'
        '<w:tblGrid>${widths.map((int w) => '<w:gridCol w:w="$w"/>').join()}</w:tblGrid>${rows.join()}</w:tbl>';
  }

  static String _tr(List<String> cells) => '<w:tr><w:trPr><w:cantSplit/></w:trPr>${cells.join()}</w:tr>';

  static Uint8List docxBytes(PfData d) {
    const int full = 10466;
    final String c = d.ccy.toUpperCase();
    String h(String t, int w, {String align = 'start'}) => _tc(_p(_r(t, b: true), align: align), w, head: true);
    String v(String t, int w, {bool b = false, String align = 'start'}) => _tc(_p(_r(t, b: b), align: align), w);
    String heading(String t) => _p(_r(t, b: true, sz: 23), before: 200, after: 80);
    String numbered(List<String> l) {
      final StringBuffer o = StringBuffer();
      int n = 0;
      for (final String s in l) {
        if (s.trim().isEmpty) continue;
        o.write(_p(_r('${faNum(++n, dec: 0)}- ${pfFa(s)}'), after: 50));
      }
      return o.toString();
    }

    String pairs(List<PfPair> l, {bool pay = false}) =>
        _tbl(<int>[2900, full - 2900], <String>[for (final PfPair e in l) _tr(<String>[h(pfFa(e.label), 2900), v(pay ? pfFaPay(e.value, c) : pfFa(e.value), full - 2900)])]);

    final StringBuffer body = StringBuffer();
    // سربرگ (بی‌حاشیه): شرکت | عنوان | شماره و تاریخ
    body.write(_tbl(<int>[3800, 2866, 3800], <String>[
      _tr(<String>[
        _tc('${_p(_r(d.company, b: true, sz: 28))}${d.tagline.trim().isEmpty ? '' : _p(_r(d.tagline, sz: 17))}', 3800),
        _tc(_p(_r('پیش‌فاکتور', b: true, sz: 36), align: 'center'), 2866),
        _tc('${_p(_r('شماره: ${_faDigits(d.number)}'))}${_p(_r('تاریخ: ${pfFaDate(d.date)}'))}', 3800),
      ]),
    ], borders: false));
    body.write(_p('', after: 100));
    body.write(_tbl(<int>[1900, full - 1900], <String>[
      if (d.seller.trim().isNotEmpty) _tr(<String>[h('فروشنده', 1900), v(d.seller, full - 1900)]),
      if (d.buyer.trim().isNotEmpty) _tr(<String>[h('خریدار', 1900), v(d.buyer, full - 1900)]),
    ]));
    final List<PfItem> items = d.items.where((PfItem i) => i.type.trim().isNotEmpty || i.qty > 0 || i.price > 0).toList();
    if (items.isNotEmpty) {
      const List<int> w = <int>[700, 2400, 1000, 1000, 1500, 1866, 2000];
      body.write(heading('شرح کالا'));
      body.write(_tbl(w, <String>[
        _tr(<String>[
          h('ردیف', w[0], align: 'center'), h('نوع پسته', w[1]), h('درجه', w[2], align: 'center'), h('اونس', w[3], align: 'center'), h('مقدار', w[4], align: 'center'),
          h('فی هر کیلو (${pfFaCcy(c)})', w[5], align: 'center'), h('مبلغ کل (${pfFaCcy(c)})', w[6], align: 'center'),
        ]),
        for (int i = 0; i < items.length; i++)
          _tr(<String>[
            v(faNum(i + 1, dec: 0), w[0], align: 'center'), v(pfFa(items[i].type), w[1], b: true), v(_faDigits(items[i].grade), w[2], align: 'center'),
            v(_faDigits(items[i].ounce), w[3], align: 'center'), v('${faNum(items[i].qty, dec: 3)} ${pfFaUnit(items[i].unit)}', w[4], align: 'center'),
            v(faNum(items[i].price, dec: 2), w[5], align: 'center'), v(faNum(items[i].total, dec: 2), w[6], align: 'center'),
          ]),
        _tr(<String>[
          v('', w[0]), v('جمع کل', w[1], b: true), v('', w[2]), v('', w[3]),
          v('${faNum(items.fold<double>(0, (double s, PfItem i) => s + i.kg) / 1000, dec: 3)} تن', w[4], b: true, align: 'center'), v('', w[5]),
          v(faNum(d.total, dec: 2), w[6], b: true, align: 'center'),
        ]),
      ]));
      body.write(_p(_r('مبلغ کل به حروف: ${pfFaWords(d.total, c)}', b: true), before: 60));
    }
    final List<PfPair> pay = d.payment.where(_has).toList(), info = d.info.where(_has).toList(), bank = d.bank.where(_has).toList(), q = d.quality.where(_has).toList();
    if (pay.isNotEmpty) body.write('${heading('شرایط پرداخت')}${pairs(pay, pay: true)}');
    if (info.isNotEmpty) body.write('${heading('بسته‌بندی و تحویل')}${pairs(info)}');
    if (bank.isNotEmpty) body.write('${heading('اطلاعات بانکی')}${pairs(bank)}');
    if (q.isNotEmpty) {
      const List<int> w = <int>[3033, 2200, 3033, 2200];
      body.write(heading('مشخصات کیفی'));
      body.write(_tbl(w, <String>[
        _tr(<String>[h('شاخص', w[0]), h('حد مجاز', w[1]), h('شاخص', w[2]), h('حد مجاز', w[3])]),
        for (int r = 0; r < q.length; r += 2)
          _tr(<String>[
            v(pfFa(q[r].label), w[0]), v(pfFa(q[r].value), w[1]),
            v(r + 1 < q.length ? pfFa(q[r + 1].label) : '', w[2]), v(r + 1 < q.length ? pfFa(q[r + 1].value) : '', w[3]),
          ]),
      ]));
    }
    if (d.conditions.any((String s) => s.trim().isNotEmpty)) body.write('${heading('شرایط مهم')}${numbered(d.conditions)}');
    if (d.documents.any((String s) => s.trim().isNotEmpty)) body.write('${heading('مدارک')}${numbered(d.documents)}');
    body.write(_p('', after: 500));
    body.write(_tbl(<int>[5233, 5233], <String>[
      _tr(<String>[_tc(_p(_r('مهر و امضای فروشنده', b: true, sz: 22), align: 'center'), 5233), _tc(_p(_r('مهر و امضای خریدار', b: true, sz: 22), align: 'center'), 5233)]),
    ], borders: false));

    const String ns = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
    final bool hasFooter = d.footer.trim().isNotEmpty;
    final String document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document $ns><w:body>$body'
        '<w:sectPr>${hasFooter ? '<w:footerReference w:type="default" r:id="rIdFooter"/>' : ''}'
        '<w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="720" w:right="720" w:bottom="720" w:left="720" w:header="360" w:footer="360" w:gutter="0"/><w:bidi/></w:sectPr>'
        '</w:body></w:document>';
    final String footer = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:ftr $ns>${_p(_r(d.footer, sz: 16), align: 'center')}</w:ftr>';
    final String rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '${hasFooter ? '<Relationship Id="rIdFooter" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>' : ''}'
        '</Relationships>';
    const String styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Tahoma" w:hAnsi="Tahoma" w:cs="Tahoma" w:eastAsia="Tahoma"/><w:sz w:val="20"/><w:szCs w:val="20"/>'
        '<w:lang w:val="fa-IR" w:bidi="fa-IR"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:bidi/><w:spacing w:after="0" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style></w:styles>';
    final String types = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '${hasFooter ? '<Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>' : ''}'
        '</Types>';
    const String rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>';
    final Archive a = Archive();
    void add(String path, List<int> bytes) => a.addFile(ArchiveFile(path, bytes.length, bytes));
    add('[Content_Types].xml', utf8.encode(types));
    add('_rels/.rels', utf8.encode(rootRels));
    add('word/document.xml', utf8.encode(document));
    add('word/styles.xml', utf8.encode(styles));
    add('word/_rels/document.xml.rels', utf8.encode(rels));
    if (hasFooter) add('word/footer1.xml', utf8.encode(footer));
    final List<int>? out = ZipEncoder().encode(a);
    return Uint8List.fromList(out ?? <int>[]);
  }
}
