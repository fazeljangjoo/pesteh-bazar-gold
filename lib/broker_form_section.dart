import 'package:flutter/material.dart';

import 'broker_cost_calc.dart';
import 'fmt.dart' show Fmt, MoneyField;
import 'party_field.dart';
import 'utils.dart';
import 'widgets.dart' show infoRow;

/// v110: بخش اختیاری «دلال و کمیسیون» فرم خرید و فروش (مشترک).
///
/// * کلید روشن ⇒ نام دلال و کمیسیون هر کیلو. کمیسیون فی خرید/فروش را عوض نمی‌کند؛ به بهای تمام‌شدهٔ ما اضافه می‌شود.
/// * فقط وقتی کاربر این بخش را تغییر داده باشد ([dirty]) کلیدهای دلال ارسال می‌شود؛ وگرنه دلالِ ذخیره‌شده روی سرور
///   (مثلاً ثبت‌شده با «دلال» کارهای سند، با مبنای درصد) دست‌نخورده می‌ماند.
/// * فرم این بخش را فقط برای مالک و کارکنِ دارای دسترسی قیمت همان بخش نشان می‌دهد (سرور هم برای بقیه کلیدها را دور می‌ریزد).
class BrokerFormCtl {
  bool on = false;
  bool dirty = false;
  final TextEditingController name = TextEditingController();
  final TextEditingController perKg = TextEditingController();
  String? _otherBasis; // مبنای دلال ذخیره‌شده وقتی «هر کیلو» نیست (برای پیام)

  BrokerFormCtl() {
    name.addListener(_touch);
  }

  String _lastName = '';
  void _touch() {
    if (name.text != _lastName) {
      _lastName = name.text;
      dirty = true;
    }
  }

  /// پر کردن از ردیف ذخیره‌شدهٔ خرید/فروش (ویرایش).
  void loadFrom(Map<String, dynamic> row) {
    if (!BrokerCost.has(row)) return;
    on = true;
    name.text = '${row['broker_name'] ?? ''}';
    _lastName = name.text;
    final String basis = '${row['broker_basis'] ?? 'per_kg'}';
    _otherBasis = basis == 'per_kg' ? null : basis;
    final double pk = BrokerCost.perKgOf(row);
    if (pk > 0) MoneyField.setStored(perKg, pk);
    dirty = false;
  }

  double get perKgVal => (MoneyField.stored(perKg) ?? 0).toDouble();

  /// کمیسیون هر کیلو برای محاسبهٔ بها (روشن و نام‌دار)
  double get activePerKg => on && name.text.trim().isNotEmpty ? perKgVal : 0;

  /// خطای اعتبارسنجی (null = درست)
  String? validate() {
    if (!on || !dirty) return null;
    if (name.text.trim().isEmpty) return 'نام دلال را وارد کنید (یا کلید «دلال و کمیسیون» را خاموش کنید)';
    if (perKgVal <= 0) return 'کمیسیون هر کیلو را وارد کنید';
    return null;
  }

  /// کلیدهای ذخیره (خالی وقتی دست نخورده)
  Map<String, dynamic> fields() {
    if (!dirty) return const <String, dynamic>{};
    if (!on || name.text.trim().isEmpty) return <String, dynamic>{'broker_name': ''};
    return <String, dynamic>{'broker_name': name.text.trim(), 'broker_basis': 'per_kg', 'broker_value': perKgVal, 'broker_payer': 'us'};
  }

  /// وضعیت فعلی برای پیش‌نویس (مستقل از dirty)
  Map<String, dynamic> snapshot() => on && name.text.trim().isNotEmpty
      ? <String, dynamic>{'broker_name': name.text.trim(), 'broker_basis': 'per_kg', 'broker_value': perKgVal, 'broker_payer': 'us'}
      : const <String, dynamic>{};

  void dispose() {
    name.removeListener(_touch);
    name.dispose();
    perKg.dispose();
  }
}

class BrokerFormSection extends StatelessWidget {
  final BrokerFormCtl ctl;
  final double netKg;
  final bool isSale;
  final VoidCallback onChanged;
  const BrokerFormSection({super.key, required this.ctl, required this.netKg, required this.isSale, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final double total = ctl.activePerKg * netKg;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('دلال و کمیسیون'),
        subtitle: Text(isSale ? 'کمیسیون به هزینهٔ این فروش اضافه می‌شود (فی فروش تغییر نمی‌کند)' : 'کمیسیون به بهای تمام‌شدهٔ این خرید اضافه می‌شود (فی خرید تغییر نمی‌کند)',
            style: Theme.of(context).textTheme.bodySmall),
        value: ctl.on,
        onChanged: (bool v) {
          ctl.on = v;
          ctl.dirty = true;
          onChanged();
        },
      ),
      if (ctl.on) ...<Widget>[
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Expanded(child: PartyField(controller: ctl.name, label: 'نام دلال')),
          const SizedBox(width: 8),
          Expanded(
              child: MoneyField(
                  controller: ctl.perKg,
                  label: 'کمیسیون هر کیلو',
                  onChanged: () {
                    ctl.dirty = true;
                    onChanged();
                  })),
        ]),
        if (ctl._otherBasis != null && !ctl.dirty)
          Text('کمیسیون این سند قبلاً با مبنای «${ctl._otherBasis == 'percent' ? 'درصد' : 'مبلغ ثابت'}» ثبت شده؛ معادل هر کیلو نشان داده شده است و فقط با تغییر، «هر کیلو» ذخیره می‌شود.',
              style: Theme.of(context).textTheme.bodySmall),
        if (total > 0) infoRow('کمیسیون کل (${faNum(netKg)} کیلو)', Fmt.money(total)),
      ],
    ]);
  }
}
