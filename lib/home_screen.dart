import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'guide.dart';
import 'fmt.dart' show Fmt;

import 'sync_screen.dart';
import 'sync_service.dart';
import 'sync_status_ui.dart'; // S7
import 'db.dart';
import 'live_query.dart';
import 'license_service.dart';
import 'perms.dart';
import 'assistant_screen.dart';
import 'messages_card.dart';
import 'crm_ui.dart';
import 'feed_ui.dart' show FeedStockHomeCard; // مرحلهٔ ۵: کارت موجودی پستهٔ خرجی
import 'dues_screen.dart';
import 'fiscal_ui.dart';
import 'ledger.dart';
import 'purchase_form.dart';
import 'purchases_screen.dart';
import 'sale_form.dart';
import 'statements_ui.dart'; // S18.T18.3
import 'scan_entry.dart';
import 'reminders_ui.dart'; // S31.T31.14b
import 'alerts_ui.dart' show LiveAlertsBell; // فاز ۲ قابلیت‌های فناورانه (پشت پرچم features.events)
import 'utils.dart';
import 'widgets.dart';

/// صفحهٔ اصلی: یک نگاه سریع به وضعیت امروز + دسترسی به کارهای پرتکرار
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('پسته بازار'), actions: const <Widget>[LiveAlertsBell(), ReminderBell(), FiscalSwitcher(), GuideButton('home')]),
      body: LiveQuery<List<Object?>>(
        tab: 0,
        load: () => Future.wait<Object?>([
          AppDb.I.lots(),
          AppDb.I.sales(),
          loadDues(),
        ]),
        builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final lots = snap.data![0] as List<Map<String, dynamic>>;
            final sales = snap.data![1] as List<Map<String, dynamic>>;
            final dues = snap.data![2] as List<DueItem>;

            // v91: هر کارمند فقط کارت‌ها و دکمه‌هایی را می‌بیند که دسترسی‌اش را دارد (مالک ⇒ همه).
            final StaffPerms p = StaffPerms.I;
            final bool canInv = p.tabAllowed(3);
            final bool canSales = p.canAny(const <String>['sales.view', 'sales.create', 'sales.update']);
            final bool canDues = p.can('dues.view');
            final bool canBuy = p.can('purchases.create');
            final bool canSell = p.can('sales.create');
            final bool canScan = p.tabAllowed(1); // اسکن ⇒ فهرست خرید

            final now = DateTime.now();
            final startOfMonth = DateTime(now.year, now.month, 1);

            double invKg = 0;
            for (final l in lots) {
              invKg += (l['remaining'] as num).toDouble();
            }

            // حریم خصوصی: در صفحهٔ اصلی فقط مقدارِ فروش (کیلوگرم) و موجودی دیده می‌شود؛ سود و زیان فقط در صفحهٔ «سود و زیان» (قابل قفل)
            double todayKg = 0, monthKg = 0;
            int todayCount = 0;
            for (final s in sales) {
              final date = DateTime.parse(s['date'] as String);
              final net = (s['net_weight'] as num).toDouble();
              if (_sameDay(date, now)) {
                todayKg += net;
                todayCount++;
              }
              if (!date.isBefore(startOfMonth)) monthKg += net;
            }

            final overdue = dues.where((d) => daysUntil(d.date) < 0).toList();
            final soon =
                dues.where((d) => daysUntil(d.date) >= 0 && daysUntil(d.date) <= 7).toList();
            double overdueAmt = overdue.fold(0.0, (s, d) => s + d.amount);
            double soonAmt = soon.fold(0.0, (s, d) => s + d.amount);

            final Widget assistant = ValueListenableBuilder<bool>(
              valueListenable: LicenseService.I.isFx,
              builder: (context, fx, _) => (!fx || StaffPerms.I.isStaff) // دستیار فقط برای مالک
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: InkWell(
                        onTap: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => const AssistantScreen())),
                        child: Card(
                          color: scheme.secondaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(children: [
                              const Icon(Icons.smart_toy_outlined),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text('دستیار پسته بازار',
                                    style: Theme.of(context).textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700)),
                              ),
                              const Icon(Icons.chevron_left),
                            ]),
                          ),
                        ),
                      ),
                    ),
            );
            final Widget invCard = Card(
              color: scheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
                child: Column(children: [
                  Text('موجودی انبار (خالص)', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text('${faNum(invKg)} کیلو',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                ]),
              ),
            );
            final Widget salesCard = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              sectionTitle(context, 'فروش'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    infoRow('فروش امروز', '${faNum(todayCount)} مورد • ${faNum(todayKg)} کیلو (خالص)'),
                    infoRow('فروش این ماه', '${faNum(monthKg)} کیلو (خالص)'),
                  ]),
                ),
              ),
            ]);
            final Widget duesCard = InkWell(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DuesScreen())),
              child: Card(
                color: overdue.isNotEmpty ? scheme.errorContainer : null,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(
                          child: Text('سررسیدها',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
                      const Icon(Icons.chevron_left),
                    ]),
                    if (overdue.isEmpty && soon.isEmpty)
                      const Text('چیزی سررسید نزدیک ندارد')
                    else ...[
                      if (overdue.isNotEmpty)
                        infoRow('عقب‌افتاده', '${faNum(overdue.length)} مورد • ${Fmt.money(overdueAmt)}',
                            valueColor: scheme.error),
                      if (soon.isNotEmpty)
                        infoRow('تا ۷ روز آینده', '${faNum(soon.length)} مورد • ${Fmt.money(soonAmt)}'),
                    ],
                  ]),
                ),
              ),
            );
            final Widget syncCard = InkWell(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen())),
              child: ValueListenableBuilder<SyncInfo>(
                valueListenable: SyncService.I.info,
                builder: (context, info, _) => Card(
                  color: info.failed > 0 ? Theme.of(context).colorScheme.errorContainer : null,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Icon(info.failed > 0
                          ? Icons.error_outline
                          : info.offline
                              ? Icons.cloud_off
                              : info.pending > 0
                                  ? Icons.cloud_sync_outlined
                                  : Icons.cloud_done_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(info.failed > 0
                            ? '⚠ ${faNum(info.failed)} مورد خطادار — تا رفع آن، تغییرات دستگاه‌های دیگر دریافت نمی‌شود. برای بررسی بزنید'
                            : info.offline
                                ? 'آفلاین — ${faNum(info.pending)} تغییر در صف ارسال'
                                : info.pending > 0
                                    ? 'همگام‌سازی: ${faNum(info.pending)} تغییر در صف ارسال'
                                    : 'همگام‌سازی خودکار فعال است'),
                      ),
                      const SizedBox(width: 8),
                      const SyncStatusChip(), // S7
                      const Icon(Icons.chevron_left),
                    ]),
                  ),
                ),
              ),
            );

            // ---- ویندوز: داشبورد دو ستونه با کاشی‌های آمار ----
            if (Platform.isWindows) {
              final bool hasOverdue = overdue.isNotEmpty;
              final List<Widget> tiles = <Widget>[
                if (canInv)
                  _statTile(context, Icons.warehouse_outlined, 'موجودی انبار (خالص)', '${faNum(invKg)} کیلو', null, scheme.primaryContainer,
                      scheme.onPrimaryContainer),
                if (canSales) _statTile(context, Icons.today_outlined, 'فروش امروز', '${faNum(todayKg)} کیلو', '${faNum(todayCount)} مورد', Colors.white, scheme.primary),
                if (canSales) _statTile(context, Icons.calendar_month_outlined, 'فروش این ماه', '${faNum(monthKg)} کیلو', null, Colors.white, scheme.primary),
                if (canDues)
                  _statTile(
                      context,
                      hasOverdue ? Icons.warning_amber_rounded : Icons.event_available_outlined,
                      'سررسیدها',
                      hasOverdue ? '${faNum(overdue.length)} عقب‌افتاده' : '${faNum(soon.length)} تا ۷ روز آینده',
                      hasOverdue ? Fmt.money(overdueAmt) : (soon.isEmpty ? 'چیزی سررسید نزدیک ندارد' : Fmt.money(soonAmt)),
                      hasOverdue ? scheme.errorContainer : Colors.white,
                      hasOverdue ? scheme.error : scheme.primary),
              ];
              final List<Widget> buttons = <Widget>[
                if (canBuy)
                  SizedBox(
                    width: 220,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseForm())),
                      icon: const Icon(Icons.shopping_cart_outlined),
                      label: const Text('خرید جدید'),
                    ),
                  ),
                if (canSell)
                  SizedBox(
                    width: 220,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SaleForm())),
                      icon: const Icon(Icons.sell_outlined),
                      label: const Text('فروش جدید'),
                    ),
                  ),
                if (canScan)
                  SizedBox(
                    width: 200,
                    child: OutlinedButton.icon(
                      onPressed: () => _scanAndOpen(context),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('اسکن بارکد'),
                    ),
                  ),
              ];
              return ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  if (tiles.isNotEmpty)
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      for (int i = 0; i < tiles.length; i++) ...<Widget>[if (i > 0) const SizedBox(width: 16), Expanded(child: tiles[i])],
                    ]),
                  if (tiles.isNotEmpty) const SizedBox(height: 18),
                  if (buttons.isNotEmpty)
                    Row(children: [
                      for (int i = 0; i < buttons.length; i++) ...<Widget>[if (i > 0) const SizedBox(width: 12), buttons[i]],
                    ]),
                  const SizedBox(height: 16),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      flex: 3,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: const [
                        MessagesCard(),
                        CrmHomeCard(),
                        FeedStockHomeCard(), // مرحلهٔ ۵
                        InstantPnlCard(),
                      ]),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (canDues) duesCard,
                        syncCard,
                        assistant,
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 24),
                ],
              );
            }

            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const MessagesCard(),
                const CrmHomeCard(),
                const FeedStockHomeCard(), // مرحلهٔ ۵
                const InstantPnlCard(),
                if (canBuy || canSell) _quickActions(context, canBuy, canSell),
                const SizedBox(height: 8),
                if (canScan)
                  OutlinedButton.icon(
                    onPressed: () => _scanAndOpen(context),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('اسکن بارکد'),
                  ),
                // دستیار: فقط برای کاربر پلن fx دیده می‌شود (isFx از ورود/بوت ذخیره می‌شود)
                assistant,
                const SizedBox(height: 16),
                // موجودی انبار: درشت و پررنگ
                if (canInv) ...<Widget>[invCard, const SizedBox(height: 12)],
                if (canSales) ...<Widget>[salesCard, const SizedBox(height: 12)],
                if (canDues) ...<Widget>[duesCard, const SizedBox(height: 12)],
                syncCard,
                const SizedBox(height: 24),
              ],
            );
          },
      ),
    );
  }

  /// کاشی آمار داشبورد ویندوز
  Widget _statTile(BuildContext context, IconData icon, String title, String value, String? sub, Color bg, Color accent) {
    return Card(
      margin: EdgeInsets.zero,
      color: bg,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: accent, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: TextStyle(fontSize: 13.5, color: accent, fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 12),
          Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 2),
          Text(sub ?? ' ', style: TextStyle(fontSize: 12.5, color: accent.withOpacity(0.8))),
        ]),
      ),
    );
  }

  /// اسکن → پیدا کردن همان پسته در حساب → باز کردن جزئیاتش در صفحهٔ خرید
  Future<void> _scanAndOpen(BuildContext context) async {
    final code = await scanBarcode(context);
    if (code == null || !context.mounted) return;
    final lot = await AppDb.I.lotByCode(code);
    if (!context.mounted) return;
    if (lot == null) {
      snack(context, 'این کد در حساب شما نیست');
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => PurchasesScreen(openCode: code)));
  }

  Widget _quickActions(BuildContext context, bool buy, bool sell) {
    return Row(children: [
      if (buy)
        Expanded(
          child: FilledButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchaseForm())),
            icon: const Icon(Icons.shopping_cart_outlined),
            label: const Text('خرید جدید'),
          ),
        ),
      if (buy && sell) const SizedBox(width: 8),
      if (sell)
        Expanded(
          child: FilledButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SaleForm())),
            icon: const Icon(Icons.sell_outlined),
            label: const Text('فروش جدید'),
          ),
        ),
    ]);
  }
}
