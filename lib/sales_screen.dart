import 'package:flutter/material.dart';
import 'guide.dart';
import 'fmt.dart' show Fmt;

import 'db.dart';
import 'doc_drafts.dart' show DraftsScreen;
import 'form_settings.dart' show FormSettingsLocal;
import 'list_filter.dart';
import 'live_query.dart';
import 'license_service.dart';
import 'perms.dart' show StaffPerms;
import 'sale_form.dart';
import 'lot_passport_ui.dart' show openSalePassport; // v115
import 'utils.dart';

/// یکسان‌سازی «ي/ك» عربی و «ی/ک» فارسی برای جستجو
String _norm(String s) => toEnDigits(s.replaceAll('ي', 'ی').replaceAll('ك', 'ک')).trim().toLowerCase();

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});
  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  String _query = '';
  // پیش‌فرض: سال پسته‌ای جاری (۱ مهر تا ۳۱ شهریور سال بعد)، جدیدترین اول
  DocListFilter _filter = DocListFilter.defaults();
  static const String _kList = 'sales'; // v102: ترتیب انتخابی ذخیره می‌شود

  @override
  void initState() {
    super.initState();
    DocListFilter.savedOrder(_kList).then((bool? newest) {
      if (newest != null && mounted) setState(() => _filter = _filter.withOrder(newest));
    });
  }

  /// کد پسته‌ی فروش (هر فروش فقط یک قلم دارد)
  static String _codeOf(Map<String, dynamic> sale) {
    final items = sale['items'] as List;
    if (items.isEmpty) return '-';
    return (items.first['code'] as String?) ?? '-';
  }

  static bool _matches(Map<String, dynamic> sale, String q) {
    if (q.isEmpty) return true;
    final items = sale['items'] as List;
    final it = items.isEmpty ? const <String, dynamic>{} : items.first as Map;
    final hay = _norm('${it['code']} ${it['category_name']} ${it['type_name']} ${sale['buyer'] ?? ''}');
    return hay.contains(q);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('فروش'),
        actions: <Widget>[
          FutureBuilder<bool>(
            future: FormSettingsLocal.isOn('draft'), // S35.T35.9b
            builder: (BuildContext c, AsyncSnapshot<bool> s) => s.data == true
                ? IconButton(
                    tooltip: 'پیش‌نویس‌ها',
                    icon: const Icon(Icons.edit_note),
                    onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DraftsScreen(docType: 'sale'))),
                  )
                : const SizedBox.shrink(),
          ),
          const GuideButton('sales'),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => const SaleForm())),
        icon: const Icon(Icons.add),
        label: const Text('فروش جدید'),
      ),
      body: LiveQuery<List<Map<String, dynamic>>>(
        tab: 2,
        load: AppDb.I.sales,
        builder: (context, s) {
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            final all = s.data!;
            if (all.isEmpty) return const Center(child: Text('هنوز فروشی ثبت نشده'));
            final q = _norm(_query);
            final bool priced = StaffPerms.I.canPriceIn('sales'); // v102: کارمند بدون دسترسی قیمت، فی و مبلغ نمی‌بیند
            final list = _filter.apply(all.where((sale) => _matches(sale, q)).toList());
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
              itemCount: list.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(children: [
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'جستجو با کد پسته، نوع، دسته یا خریدار',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                      const SizedBox(height: 8),
                      DocListFilterBar(
                        value: _filter,
                        onChanged: (f) {
                          if (f.newestFirst != _filter.newestFirst) DocListFilter.saveOrder(_kList, f.newestFirst); // v102
                          setState(() => _filter = f);
                        },
                        shown: list.length,
                        total: all.length,
                      ),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 24),
                          child: Text('نتیجه‌ای پیدا نشد'),
                        ),
                    ]),
                  );
                }
                final sale = list[i - 1];
                final id = sale['id'] as int;
                final items = sale['items'] as List;
                final net = (sale['net_weight'] as num).toDouble();
                final price = ((sale['price'] as num?) ?? 0).toDouble();
                final revenue = net * price;
                final total = (sale['total_weight'] as num).toDouble();
                final tare = total - net < 0 ? 0.0 : total - net;
                final small = (sale['small_sack_count'] as num).toDouble();
                final large = (sale['large_sack_count'] as num).toDouble();
                final comp = items
                    .map((it) => '${it['category_name']} - ${it['type_name']}')
                    .join(' + ');
                final fx = LicenseService.I.isFx.value;
                final usd = fx && priced ? saleUsd(sale) : null;
                final rate = (sale['usd_rate'] as num?)?.toDouble();
                // v96: ردیف فشرده مثل فهرست خریدها (بارکد و جزئیات کامل در صفحهٔ همان فروش)
                final String buyer = (sale['buyer'] ?? '').toString().trim();
                final bool docCcy = (sale['ccy'] ?? '').toString().isNotEmpty && sale['ccy'] != 'IRT';
                final List<String> extra = <String>[
                  if (small + large > 0) 'گونی ${faNum(small)} کوچک / ${faNum(large)} بزرگ',
                  if (tare > 0) 'وزن گونی‌ها ${faNum(tare)} کیلو',
                  if (sale['labor_cost'] != null) 'کارگر ${Fmt.money(sale['labor_cost'] as num)}',
                  if (sale['transport_cost'] != null) 'حمل ${Fmt.money(sale['transport_cost'] as num)}',
                  if (priced && fx && usd != null) 'به دلار ${faUsd(usd.revenue)}',
                  if (priced && fx && rate != null && usd == null) 'دلار روز ${faNum(rate, dec: 0)}',
                ];
                // v102: ردیف فشرده — جزئیات پسته در همان خط خریدار؛ مبلغ‌ها و بقیه در یک خط زیر آن
                final List<String> info = <String>[
                  if (priced) 'فی ${Fmt.money(price)}',
                  if (priced) 'مبلغ ${Fmt.money(revenue)}'
                      '${docCcy ? ' [${faCcy('${sale['ccy']}', (sale['total_ccy'] as num?) ?? 0, dec: 2)} • نرخ ${faNum((sale['fx_rate'] as num?) ?? 0, dec: 0)}]' : ''}',
                  ...extra,
                ];
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  child: ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsetsDirectional.only(start: 10, end: 6),
                    minLeadingWidth: 0,
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SaleForm(editSaleId: id, locked: true, doc: sale))), // v91 p3: جزئیات = همان فرم فروش به حالت قفل
                    leading: const CircleAvatar(radius: 16, child: Icon(Icons.sell_outlined, size: 18)),
                    title: Text.rich(
                      TextSpan(children: <InlineSpan>[
                        TextSpan(text: buyer.isEmpty ? '—' : buyer, style: const TextStyle(fontWeight: FontWeight.bold)),
                        TextSpan(
                            text: '${comp.isEmpty ? '' : '  •  $comp'}  •  کد ${_codeOf(sale)}\u200F  •  ${jalaliDate(sale['date'] as String)}'
                                '  •  ${faNum(net)} کیلو'),
                      ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: info.isEmpty
                        ? null
                        : Text(info.join('  •  '), style: Theme.of(context).textTheme.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                    // v115: «شناسنامهٔ پسته» (از خرید تا همین فروش و خریدار) مستقیم از ردیف لیست
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      IconButton(
                        tooltip: 'شناسنامهٔ پسته',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.badge_outlined, size: 20),
                        onPressed: () => openSalePassport(context, sale),
                      ),
                      const Icon(Icons.chevron_left, size: 20), // کارها در پایین فرم جزئیات
                    ]),
                  ),
                );
              },
            );
          },
      ),
    );
  }
}
