// v103: «این عملیات کدام پسته‌ها را دارد» در فهرست فراوری و کارگاه.
// سرور (processing.list) برای هر سفارش کلید `lots` می‌فرستد: [{lot_id, code, seller, type_name, category, is_mix, kg}].
// سرور قدیمی این کلید را ندارد ⇒ چیزی نشان داده نمی‌شود (سازگار).
import 'package:flutter/material.dart';

import 'utils.dart';

/// لات تولید خود انبار (کوت = ۱، خروجی فراوری/کارگاه = ۲) ⇒ «لات کد»؛ خرید/امانی ⇒ «فروشنده · نوع · دسته».
String procLotText(Map<String, dynamic> l) {
  final String code = '${l['code'] ?? ''}'.trim();
  final int mix = int.tryParse('${l['is_mix'] ?? 0}') ?? 0;
  if (mix == 1 || mix == 2) return 'لات ${code.isEmpty ? '#${l['lot_id'] ?? ''}' : code}';
  final List<String> parts = <String>[
    '${l['seller'] ?? ''}'.trim(),
    '${l['type_name'] ?? ''}'.trim(),
    '${l['category'] ?? ''}'.trim(),
  ].where((String s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return code.isEmpty ? 'لات' : 'لات $code';
  return parts.join(' · ');
}

List<Map<String, dynamic>> procLotsOf(Map<String, dynamic> o) {
  final Object? v = o['lots'];
  if (v is! List) return const <Map<String, dynamic>>[];
  return v.whereType<Map>().map((Map m) => Map<String, dynamic>.from(m)).toList();
}

/// یک خط زیر عنوان عملیات: پستهٔ اول (+ تعداد بقیه). لمس ⇒ فهرست همهٔ لات‌ها.
Widget procLotsLine(BuildContext context, Map<String, dynamic> o) {
  final List<Map<String, dynamic>> lots = procLotsOf(o);
  if (lots.isEmpty) return const SizedBox.shrink();
  final String first = procLotText(lots.first);
  final int more = lots.length - 1;
  final Color c = Theme.of(context).colorScheme.primary;
  return InkWell(
    onTap: more > 0 ? () => showProcLotsDialog(context, lots) : null,
    child: Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: <Widget>[
        Icon(Icons.grain, size: 15, color: c),
        const SizedBox(width: 4),
        Expanded(
          child: Text(first, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontWeight: FontWeight.w600)),
        ),
        if (more > 0)
          Container(
            margin: const EdgeInsetsDirectional.only(start: 6),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Text(toFaDigits('+$more لات'), style: TextStyle(fontSize: 12, color: c)),
          ),
      ]),
    ),
  );
}

Future<void> showProcLotsDialog(BuildContext context, List<Map<String, dynamic>> lots) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(toFaDigits('پسته‌های این عملیات (${lots.length} لات)')),
      content: SizedBox(
        width: 420,
        child: ListView(shrinkWrap: true, children: <Widget>[
          for (final Map<String, dynamic> l in lots)
            ListTile(
              dense: true,
              leading: const Icon(Icons.grain),
              title: Text(procLotText(l)),
              subtitle: Text(<String>[
                if ('${l['code'] ?? ''}'.isNotEmpty) 'لات ${l['code']}',
                if (l['kg'] != null) '${faNum(double.tryParse('${l['kg']}') ?? 0, dec: 3)} کیلو',
              ].join(' · ')),
            ),
        ]),
      ),
      actions: <Widget>[TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن'))],
    ),
  );
}
