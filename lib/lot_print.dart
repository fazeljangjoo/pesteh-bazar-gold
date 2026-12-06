// v100 — چاپ مشخصات هر لات (فایل مشترک اندروید و ویندوز).
// لات کوت (کوت یک‌مرحله‌ای یا خروجی کوت مرحله‌ای): همهٔ لات‌های ورودی با فروشنده (یا نام لات)، نوع و دسته، وزن، عدل،
// گرم، انس و فی هر کیلو؛ و مشخصات خود لات نهایی. فی‌ها فقط برای کاربر دارای مجوز قیمت.
import 'dart:io';

import 'package:flutter/material.dart';

import 'broker_cost_calc.dart' show BrokerCost; // v123
import 'db.dart';
import 'fmt.dart' show Fmt; // v123
import 'pdf_output.dart' show PdfOutput;
import 'pdf_service.dart' show PdfService;
import 'perms.dart' show StaffPerms;
import 'utils.dart';
import 'widgets.dart' show snack;

/// یک ردیف لات ورودی در چاپ.
class LotPrintInput {
  final String code, who, type;
  final double kg, small, large;
  final double? ounce, gram, price;
  const LotPrintInput({this.code = '', required this.who, this.type = '', required this.kg, this.small = 0, this.large = 0, this.ounce, this.gram, this.price});
}

double? _nn(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
double _n(Object? v) => _nn(v) ?? 0;
String _t(Object? v) => '${v ?? ''}'.trim();

/// فروشنده؛ بی‌فروشنده ⇒ نام لات (کوت: «کوت: نام»).
String lotWho(Map<String, dynamic> l, {String isMixKey = 'is_mix'}) {
  final String seller = _t(l['seller']);
  if (seller.isNotEmpty) return seller;
  if (_n(l[isMixKey]) == 1) return 'کوت: ${_t(l['type_name'])}';
  return _t(l['type_name']);
}

String _num(double? v, {int dec = 2}) => v == null ? '—' : faNum(v, dec: dec);

/// PDF مشخصات لات. [kv] مشخصات خود لات؛ [inputs] لات‌های ورودی کوت (خالی ⇒ لات ساده).
Future<File> buildLotDetailsPdf({required String title, String subtitle = '', required List<List<String>> kv, List<LotPrintInput> inputs = const <LotPrintInput>[], bool blend = true, required bool showPrice, List<String> signatures = const <String>[]}) {
  final List<String> headers = <String>['کد', 'فروشنده / نام لات', 'نوع و دسته', 'وزن (کیلو)', 'عدل کوچک/بزرگ', 'گرم', 'انس', if (showPrice) 'بهای هر کیلو'];
  return PdfService.buildTableReport(
    title: title,
    subtitle: subtitle,
    kv: kv,
    headers: headers,
    rows: <List<String>>[
      for (final LotPrintInput x in inputs)
        <String>[
          x.code.isEmpty ? '—' : x.code, x.who, x.type, faNum(x.kg), '${faNum(x.small, dec: 0)}/${faNum(x.large, dec: 0)}',
          _num(x.gram), _num(x.ounce), if (showPrice) x.price == null || x.price! <= 0 ? '—' : Fmt.money(x.price!, label: false), // v123: واحد نمایش
        ],
    ],
    footnote: !blend || inputs.isEmpty ? '' :'جدول بالا: لات‌های ورودی این کوت (${faNum(inputs.length, dec: 0)} لات، جمع ${faNum(inputs.fold<double>(0, (double s, LotPrintInput x) => s + x.kg))} کیلو).',
    filePrefix: 'lot_details',
    signatures: signatures,
  );
}

/// چاپ مشخصات یک لات از انبار (ردیف inventoryAll یا هر ردیف purchases با category_name).
Future<void> printLotDetails(BuildContext context, Map<String, dynamic> lot) async {
  try {
    final bool price = StaffPerms.I.canPriceIn('stock');
    final int id = _n(lot['id']).toInt();
    final int isMix = _n(lot['is_mix']).toInt();
    final int parent = _n(lot['mix_parent_id']).toInt();
    // کوت یک‌مرحله‌ای ⇒ ورودی‌های خودش؛ خروجی کوت مرحله‌ای ⇒ ورودی‌های ظرف
    final int srcOf = isMix == 1 ? id : (parent > 0 ? parent : 0);
    final List<Map<String, dynamic>> src = srcOf == 0 ? const <Map<String, dynamic>>[] : await AppDb.I.mixSourcesOf(srcOf);
    final List<LotPrintInput> inputs = <LotPrintInput>[
      for (final Map<String, dynamic> s in src)
        LotPrintInput(
          code: _t(s['code']),
          who: lotWho(s, isMixKey: 'source_is_mix'),
          type: '${_t(s['type_name'])} — ${_t(s['category_name'])}',
          kg: _n(s['weight']),
          small: _n(s['small_sacks']),
          large: _n(s['large_sacks']),
          ounce: _nn(s['ounce']),
          gram: _nn(s['gram']),
          price: _nn(s['unit_cost'] ?? s['price']), // v123: بهای تمام‌شدهٔ ورودی
        ),
    ];
    final double net = _n(lot['net_weight']), waste = _n(lot['waste']);
    final List<List<String>> kv = <List<String>>[
      <String>['کد لات', _t(lot['code']).isEmpty ? '—' : _t(lot['code']), 'b'],
      <String>[isMix == 0 ? 'فروشنده' : 'نام لات', lotWho(lot)],
      <String>['دسته / نوع', '${_t(lot['category_name'])} — ${_t(lot['base_type']).isNotEmpty ? '${_t(lot['base_type'])} — ' : ''}${_t(lot['type_name'])}'],
      <String>[isMix == 0 ? 'تاریخ خرید' : 'تاریخ', jalaliDate(_t(lot['date']))],
      <String>['وزن خالص', '${faNum(net)} کیلو', 'b'],
      <String>['مانده', '${faNum(_n(lot['remaining']))} کیلو'],
      <String>['عدل کوچک / بزرگ', '${faNum(_n(lot['small_sack_count']), dec: 0)} / ${faNum(_n(lot['large_sack_count']), dec: 0)}'],
      <String>['انس', _num(_nn(lot['ounce']))],
      <String>['گرم', _num(_nn(lot['gram']))],
      if (waste > 0.0005) <String>['کم‌بود وزن', '${faNum(waste)} کیلو'],
      if (waste < -0.0005) <String>['زیادبود وزن', '${faNum(-waste)} کیلو'],
      if (price && BrokerCost.lotCostPerKg(lot) != null) <String>['بهای تمام‌شدهٔ هر کیلو', Fmt.money(BrokerCost.lotCostPerKg(lot)!), 'b'], // v123: + دلالی و کارگری/حمل
      if (_t(lot['note']).isNotEmpty) <String>['توضیحات', _t(lot['note'])],
    ];
    final bool blend = inputs.isNotEmpty;
    final File f = await buildLotDetailsPdf(
      title: '${blend ? 'مشخصات لات کوت' : 'مشخصات لات'} — ${_t(lot['code'])}',
      kv: kv,
      // لات ساده ⇒ جدول یک‌ردیفهٔ خود لات
      inputs: blend
          ? inputs
          : <LotPrintInput>[
              LotPrintInput(
                code: _t(lot['code']), who: lotWho(lot), type: '${_t(lot['type_name'])} — ${_t(lot['category_name'])}', kg: net,
                small: _n(lot['small_sack_count']), large: _n(lot['large_sack_count']), ounce: _nn(lot['ounce']), gram: _nn(lot['gram']), price: _nn(lot['price']),
              ),
            ],
      blend: blend,
      showPrice: price,
    );
    if (context.mounted) await PdfOutput.show(context, f);
  } catch (e) {
    if (context.mounted) snack(context, 'چاپ مشخصات لات انجام نشد: $e');
  }
}
