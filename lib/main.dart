import 'broker_ui.dart';
import 'cheque_ui.dart';
import 'payroll_ui.dart'; // T11.4
import 'dart:async';
import 'perms.dart'; // T02.2
import 'cost_trace_ui.dart' show CostTraceScreen; // v122
import 'user_badge.dart'; // v89
import 'marketing_ui.dart' show MarketingHomeScreen; // v90
import 'menu_layout.dart';
import 'menu_search.dart'; // v129 // v91: پین و پوشهٔ «سایر» در منوی کناری
import 'cartex_shell.dart' show CartexShell; // نقش «کارتکس»
import 'fx_reval_ui.dart'; // FXREVAL step 13 (FxRevalScreen + FxRevalPerms)
import 'workshop_operator_shell.dart'; // کارگاه ۳-ب
import 'access_ui.dart' show AccessHomeScreen; // v87
import 'audit_screen.dart'; // T02.3
import 'data_health_screen.dart'; // T23.2
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'app_lock.dart';
import 'backup_screen.dart';
import 'db.dart' show AppDb; // v94
import 'widgets.dart' show confirm; // v94
import 'due_alert.dart';
import 'pay_approval_ui.dart' show PayApprovalNoticeHost; // S31.T31.3b
import 'desktop_shell.dart';
import 'edition.dart';
import 'entity_screens.dart';
import 'entity_store.dart';
import 'warehouse_ui.dart';
import 'company_profile.dart';
import 'company_settings_ui.dart';
import 'accounts_ui.dart';
import 'vouchers_ui.dart';
import 'fx_currencies_ui.dart'; // S26.T26.2
import 'fx_rates_ui.dart'; // S26.T26.2
import 'form_settings.dart' show FormSettingsScreen; // S35.T35.1
import 'tech_menu.dart' show techMenuTiles; // قابلیت‌های فناورانه (پرچم‌ها + ورودی‌های منو؛ پیش‌فرض خاموش)
import 'fx_mismatch_ui.dart'; // S27c.T27b.8
import 'fiscal_ui.dart';
import 'integrity_ui.dart'; // S16.T16.6b
import 'vat_report_ui.dart'; // S17.T17.2b
import 'ebooks_ui.dart';
import 'adjustments_ui.dart';
import 'book_statements_ui.dart';
import 'fy_close_ui.dart';
import 'fy_wizard_ui.dart';
import 'upgrade_ui.dart';
import 'stock_count_ui.dart';
import 'ledger_reports_ui.dart'; // S18.T18.1
import 'trial_balance_ui.dart'; // S18.T18.2
import 'bank_recon_ui.dart'; // S31.T31.1b
import 'period_lock_ui.dart'; // S31.T31.2b
import 'daily_recon_ui.dart'; // S31.T31.4b
import 'lc_ui.dart'; // S31.T31.12b
import 'kpi_ui.dart'; // S31.T31.13b
import 'treasury_balances_ui.dart'; // S28.T28.1
import 'pnl_analysis_ui.dart' show PnlAnalysisScreen; // v104
import 'pnl_center_ui.dart' show PnlCenterScreen, pnlCanView; // v104
import 'official_invoice.dart'; // S17.T17.3
import 'pos_screen.dart';
import 'import_screen.dart';
import 'print_service.dart';
import 'returns_ui.dart';
import 'processing_ui.dart';
import 'proforma_ui.dart';
import 'reports_hub_ui.dart' show ReportsHubScreen;
import 'db_crypto.dart';
import 'dues_screen.dart';
import 'home_screen.dart';
import 'inventory_screen.dart';
import 'consignment_ui.dart' show ConsignmentsScreen; // v101: امانی در منوی کناری
import 'crack_ui.dart' show CrackListScreen; // v101: گزارش‌های خط شکست در منوی کناری
import 'license_gate_screen.dart';
import 'live_query.dart';
import 'notify_service.dart';
import 'parties_screen.dart';
import 'purchases_screen.dart';
import 'renew_banner.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'subscription_screen.dart';
import 'sync_service.dart';
import 'sync_status_ui.dart'; // S7
import 'error_monitor.dart';
import 'guide.dart'; // v127

void main() {
  // چترِ ایمنیِ سراسری: اگر جایی خطایی بدون try/catch رها شود (مثلاً یک استثنای
  // پیش‌بینی‌نشده‌ی دیتابیس)، به‌جای گم‌شدنِ بی‌صدا یا کرش کل اپ، حداقل لاگ می‌شود
  // و در حالت دیباگ روی کنسول دیده می‌شود.
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await EditionService.I.load(); // آخرین نسخهٔ ذخیره‌شده (آفلاین هم همان می‌ماند)
    await StaffPerms.I.loadSaved(); // T02.2: مجوزهای کارکن (اگر وارد شده باشد)

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      debugPrint('FlutterError: ${details.exceptionAsString()}');
      ErrorMonitor.I.record(details.exception, details.stack); // S31.T31.18
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      ErrorMonitor.I.record(error, stack); // S31.T31.18
      return true;
    };

    if (Platform.isWindows || Platform.isLinux) {
      // دسکتاپ: دیتابیس SQLite از طریق FFI، و فایل‌ها در پوشهٔ داده‌های کاربر (نه کنار برنامه)
      databaseFactory = databaseFactoryFfi;
      final support = await getApplicationSupportDirectory();
      final dbDir = Directory(p.join(support.path, 'databases'));
      if (!await dbDir.exists()) await dbDir.create(recursive: true);
      await databaseFactory.setDatabasesPath(dbDir.path);
    }
    await DbCrypto.init();
    if (DbCrypto.initError != null) {
      runApp(_FatalApp(DbCrypto.initError!));
      return;
    }

    if (Platform.isWindows) await DeskPrefs.load();
    await AppLock.I.load();
    await NotifyService.I.init();
    // همگام‌سازی خودکار با سرور (ارسال تغییرات آفلاین + دریافت تغییرات سایر دستگاه‌ها)
    // نکته: یادآوری‌های سررسید بعد از ورود/باز شدن دیتابیس حساب در LicenseGate زمان‌بندی می‌شود.
    SyncService.I.start();
    ErrorMonitor.I.start(); // S31.T31.18: batched error reports (fire and forget)
    runApp(const PestehApp());
  }, (error, stack) {
    debugPrint('Uncaught zone error: $error\n$stack');
    ErrorMonitor.I.record(error, stack); // S31.T31.18
  });
}

/// خطای راه‌اندازیِ غیرقابل‌ادامه (مثلاً نبودن کلید رمزگشایی) — به‌جای ساختن دیتابیس خالی
class _FatalApp extends StatelessWidget {
  final String message;
  const _FatalApp(this.message);
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text('پسته بازار\n\n$message', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, height: 1.8)),
              ),
            ),
          ),
        ),
      );
}

class PestehApp extends StatelessWidget {
  const PestehApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'پسته بازار',
      debugShowCheckedModeBanner: false,
      theme: Platform.isWindows ? buildDeskTheme() : ThemeData(colorSchemeSeed: const Color(0xFF5B7F2A), useMaterial3: true),
      builder: (context, child) {
        final body = Directionality(
          textDirection: TextDirection.rtl,
          child: Stack(children: <Widget>[
            Positioned.fill(child: child!),
            const Positioned(left: 0, right: 0, bottom: 72, child: Center(child: RemoteUpdateBanner())), // S7
          ]),
        );
        if (!Platform.isWindows) return body;
        // ویندوز: تمام‌صفحه؛ فقط اندازهٔ متن با Ctrl + / - قابل تنظیم است
        return ValueListenableBuilder<double>(
          valueListenable: DeskPrefs.zoom,
          builder: (BuildContext c, double z, Widget? _) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(z)),
            child: body,
          ),
        );
      },
      home: const LicenseGate(child: PayApprovalNoticeHost(child: RenewBannerHost(child: DueAlertHost(child: AppLockHost(child: HomeShell()))))),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _i = activeTab.value;
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  static const List<NavigationDestination> _kDest = <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'خانه'),
          NavigationDestination(icon: Icon(Icons.shopping_cart_outlined), label: 'خرید'),
          NavigationDestination(icon: Icon(Icons.sell_outlined), label: 'فروش'),
          NavigationDestination(icon: Icon(Icons.warehouse_outlined), label: 'انبار'),
  ];

  static const _pages = [
    HomeScreen(),
    PurchasesScreen(),
    SalesScreen(),
    InventoryScreen(),
  ];

  // ---- ویندوز: منوی کناری ثابت + Navigator داخلی (منو همیشه دیده می‌شود) ----
  final GlobalKey<NavigatorState> _deskNav = GlobalKey<NavigatorState>();

  final DeskSectionObserver _sections = DeskSectionObserver();

  /// گزینهٔ منو را طوری می‌سازد که وقتی صفحه‌اش باز است سبز شود
  Widget _markSection(Widget w, String? current) {
    if (w is FeatureGate) {
      return FeatureGate(key: w.key, feature: w.feature, lockedHint: w.lockedHint, child: _markSection(w.child, current));
    }
    if (w is! ListTile || w.title is! Text || w.onTap == null) return w;
    final String? title = (w.title! as Text).data;
    return ListTile(
      key: w.key,
      leading: w.leading,
      title: w.title,
      subtitle: w.subtitle,
      trailing: w.trailing,
      contentPadding: w.contentPadding,
      enabled: w.enabled,
      selected: title != null && title == current,
      selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
      onTap: () {
        _sections.opening = title;
        w.onTap!();
        _sections.opening = null;
      },
    );
  }

  void _closeMenu(BuildContext c) {
    if (Platform.isWindows) {
      _deskNav.currentState?.popUntil((Route<dynamic> r) => r.isFirst);
    } else {
      Navigator.pop(c);
    }
  }

  Future<T?> _push<T extends Object?>(BuildContext c, Route<T> r) async {
    final NavigatorState? nav = Platform.isWindows ? _deskNav.currentState : null;
    if (nav != null) {
      // v94: صفحهٔ تازه روی یک فرم باز ⇒ فرم زیرِ آن باز می‌ماند و همگام‌سازی خودکار تا بسته‌شدنش متوقف بود (تغییر دستگاه‌های دیگر نمی‌آمد).
      if (nav.canPop() && AppDb.I.isEditing) {
        final bool close = await confirm(nav.context,
            'یک فرم باز است و تا بسته نشود تغییرات دستگاه‌های دیگر اینجا نمی‌آید.\nفرم بسته شود؟ (خرید و فروش نیمه‌کاره به‌صورت پیش‌نویس ذخیره می‌شوند)');
        if (close && nav.mounted) nav.popUntil((Route<dynamic> x) => x.isFirst);
      }
      return nav.push<T>(r);
    }
    return Navigator.push<T>(c, r);
  }

  /// v96: بخش «گزارشات»
  void _openReports(BuildContext c) {
    _closeMenu(c);
    _sections.opening = 'گزارشات';
    _push(c, MaterialPageRoute<void>(builder: (_) => const ReportsHubScreen()));
    _sections.opening = null;
  }

  void _deskTab(int v) {
    if (!StaffPerms.I.tabAllowed(v)) return; // v89
    activeTab.value = v;
    _deskNav.currentState?.popUntil((Route<dynamic> r) => r.isFirst);
  }

  /// v129: بخش‌های اصلی (که در خود منو نیستند) برای نتیجهٔ جستجو
  List<Widget> _searchTabs(BuildContext context) => <Widget>[
        for (final int v in StaffPerms.I.allowedTabs)
          ListTile(
            leading: _kDest[v].icon,
            title: Text(_kDest[v].label),
            subtitle: const Text('بخش اصلی', style: TextStyle(fontSize: 11.5)),
            onTap: () {
              if (Platform.isWindows) return _deskTab(v);
              Navigator.pop(context);
              activeTab.value = v;
              setState(() => _i = v);
            },
          ),
        if (Platform.isWindows && StaffPerms.I.can('reports.view'))
          ListTile(leading: const Icon(Icons.insights_outlined), title: const Text('گزارشات'), onTap: () => _openReports(context)),
      ];

  /// فهرست منو (در سیستم داخل Drawer، در ویندوز داخل منوی کناری ثابت)
  Widget _menuList(BuildContext context, {bool autofocus = false}) {
    // v91: چیدمان قابل تنظیم هر کاربر (پین / «سایر»)؛ فهرست پیش‌فرض همان قبلی است و قبلاً با مجوزها فیلتر شده
    MenuLayoutStore.I.ensureLoaded();
    return ValueListenableBuilder<MenuLayout>(
      valueListenable: MenuLayoutStore.I.layout,
      builder: (BuildContext c, MenuLayout l, Widget? _) => ValueListenableBuilder<String?>(
        valueListenable: deskSection,
        builder: (BuildContext c, String? section, Widget? _) {
        final List<Widget> items = <Widget>[for (final Widget w in _menuItems(context)) _markSection(w, section)];
        void open(Widget screen) {
          _closeMenu(context);
          _push(context, MaterialPageRoute<void>(builder: (_) => screen));
        }

        // v129: جستجو بالای منو
        return SearchableMenu(
          autofocus: autofocus,
          items: items,
          tabs: _searchTabs(context),
          open: open,
          menu: () => arrangeMenu(context, items, l, onEdit: () => open(MenuEditScreen(items: menuEditableItems(items)))),
        );
      },
      ),
    );
  }

  List<Widget> _menuItems(BuildContext context) {
    return <Widget>[
              if (!Platform.isWindows) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text('پسته بازار', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Align(alignment: AlignmentDirectional.centerStart, child: EditionBadge()),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Align(alignment: AlignmentDirectional.centerStart, child: UserRoleLine()), // v89: نام و نقش
                ),
                const Divider(height: 1),
              ],
              // v127: راهنمای تصویری همهٔ بخش‌ها
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('راهنمای برنامه'),
                subtitle: const Text('آموزش تصویری و گام‌به‌گام همهٔ بخش‌ها', style: TextStyle(fontSize: 11.5)),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const GuideCenterScreen()));
                },
              ),
              // v96: «گزارشات» (در ویندوز درست زیر «خانه» در منوی کناری است)
              if (!Platform.isWindows && StaffPerms.I.can('reports.view'))
                ListTile(
                  leading: const Icon(Icons.insights_outlined),
                  title: const Text('گزارشات'),
                  subtitle: const Text('فراوری، خرید، فروش، بدهکار و بستانکار', style: TextStyle(fontSize: 11.5)),
                  onTap: () => _openReports(context),
                ),
              // فراوری: بخش مستقل منو (قبلاً آیکن کوچک بالای صفحهٔ انبار بود)
              if (StaffPerms.I.canAny(const <String>['processing.create', 'processing.manage', 'workshop.view', 'workshop.operate', 'workshop.manage', 'workshop.crack'])) // v89
              ListTile(
                leading: const Icon(Icons.precision_manufacturing_outlined),
                title: const Text('فراوری'),
                subtitle: const Text('برون‌سپاری، امانی و کارگاه داخلی', style: TextStyle(fontSize: 11.5)),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const ProcessingScreen()));
                },
              ),
              // کارگاه داخلی: تعریف خطوط شکست (نام خط + گرم پرتی) برای عملیات «شکست»
              if (StaffPerms.I.can('workshop.view') || StaffPerms.I.can('workshop.manage'))
                ListTile(
                  leading: const Icon(Icons.linear_scale),
                  title: const Text('خطوط شکست'),
                  subtitle: const Text('نام خط و گرم پرتی', style: TextStyle(fontSize: 11.5)),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const EntityListScreen(entity: 'crack_lines')));
                  },
                ),
              // v101: «گزارش‌های خط شکست» از بالای صفحهٔ انبار به اینجا (زیر «خطوط شکست») آمد؛ همان مجوز قبلی (مدیر کارگاه)
              if (StaffPerms.I.can('workshop.manage'))
                ListTile(
                  contentPadding: const EdgeInsetsDirectional.only(start: 36, end: 16),
                  leading: const Icon(Icons.factory_outlined),
                  title: const Text('گزارش‌های خط شکست'),
                  subtitle: const Text('ثبت گزارش روزانه و فهرست گزارش‌ها', style: TextStyle(fontSize: 11.5)),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const CrackListScreen(pushed: true)));
                  },
                ),
              // v101: «امانی» از بالای صفحهٔ انبار به منوی کناری آمد
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('امانی'),
                subtitle: const Text('امانی دریافتی و ارسالی', style: TextStyle(fontSize: 11.5)),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const ConsignmentsScreen()));
                },
              ),
              const Divider(height: 1),
              if (StaffPerms.I.can('settings.manage'))
                ListTile( // S35.T35.1
                  leading: const Icon(Icons.tune_outlined),
                  title: const Text('تنظیمات فرم‌ها'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const FormSettingsScreen()));
                  },
                ),
              ...techMenuTiles(context, (Widget screen) { // قابلیت‌های فناورانه
                _closeMenu(context);
                _push(context, MaterialPageRoute<void>(builder: (_) => screen));
              }),
              if (StaffPerms.I.can('users.manage'))
                ListTile(
                  leading: const Icon(Icons.manage_accounts_outlined),
                  title: const Text('کارمندان، نقش‌ها و دسترسی‌ها'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute(builder: (_) => const AccessHomeScreen())); // v87: دسترسی بخش‌محور
                  },
                ),
              if (StaffPerms.I.can('audit.view'))
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('گزارش ممیزی'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute(builder: (_) => const AuditLogScreen()));
                  },
                ),
              if (StaffPerms.I.can('audit.view'))
                ListTile(
                  leading: const Icon(Icons.health_and_safety_outlined),
                  title: const Text('سلامت داده‌ها'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute(builder: (_) => const DataHealthScreen()));
                  },
                ),
              if (StaffPerms.I.can('dues.view')) // v89
              ListTile(
                leading: const Icon(Icons.event_note_outlined),
                title: const Text('سررسیدها'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute(builder: (_) => const DuesScreen()));
                },
              ),
              if (StaffPerms.I.can('payroll.view'))
                ListTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: const Text('حقوق و دستمزد'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const PayrollHomeScreen()));
                  },
                ),
              if (StaffPerms.I.canAny(const <String>['marketing.entry', 'marketing.manage', 'marketing.reports'])) // v90
                ListTile(
                  leading: const Icon(Icons.travel_explore_outlined),
                  title: const Text('بازاریابی بین‌المللی'),
                  subtitle: const Text('مشتری‌ها، پیگیری، فروش و داشبورد گزارش', style: TextStyle(fontSize: 11.5)),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const MarketingHomeScreen()));
                  },
                ),
              if (StaffPerms.I.canAny(const <String>['parties.view', 'parties.create'])) // v89
              ListTile(
                leading: const Icon(Icons.people_alt_outlined),
                title: const Text('طرف‌حساب‌ها'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute(builder: (_) => const PartiesScreen()));
                },
              ),
              // S00.T00.4 scaffold: generic entities the server exposes to this account (none for normal accounts)
              FutureBuilder<List<String>>(
                future: EntityStore.I.visibleNames(),
                builder: (BuildContext ctx, AsyncSnapshot<List<String>> snap) {
                  final names = snap.data ?? const <String>[];
                  return Column(
                    children: [
                      for (final n in names)
                        if (!kHiddenEntityMenu.contains(n) && (!StaffPerms.I.isStaff || StaffPerms.I.canAny(<String>[if (kEntityRegistry[n]?.permCreate != null) kEntityRegistry[n]!.permCreate!, if (kEntityRegistry[n]?.permEdit != null) kEntityRegistry[n]!.permEdit!]))) // v89
                        ListTile(
                          leading: const Icon(Icons.list_alt_outlined),
                          title: Text(kEntityRegistry[n]?.label ?? n),
                          onTap: () {
                            _closeMenu(ctx);
                            _push(ctx, MaterialPageRoute<void>(builder: (_) => EntityListScreen(entity: n)));
                          },
                        ),
                    ],
                  );
                },
              ),
              if (StaffPerms.I.can('pos.use') && StaffPerms.I.can('sales.create'))
                ListTile(
                  leading: const Icon(Icons.point_of_sale),
                  title: const Text('صندوق فروش (POS)'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const PosScreen()));
                  },
                ),
              if (StaffPerms.I.can('parties.create'))
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('ورود اطلاعات از اکسل'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const ImportScreen()));
                  },
                ),
              if (StaffPerms.I.can('settings.manage')) // v89
              ListTile(
                leading: const Icon(Icons.print_outlined),
                title: const Text('تنظیمات چاپ'),
                onTap: () {
                  _closeMenu(context);
                  showPrintSettings(context);
                },
              ),
              if (StaffPerms.I.can('settings.manage')) // v89
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: const Text('مشخصات شرکت و قالب فاکتور'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const CompanySettingsScreen()));
                },
              ),
              if (StaffPerms.I.canAny(const <String>['sales.create', 'sales.update'])) // v89
              ListTile(
                leading: const Icon(Icons.request_quote_outlined),
                title: const Text('پیش‌فاکتورها'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const ProformaListScreen()));
                },
              ),
              if (StaffPerms.I.canAny(const <String>['dues.view', 'dues.mark_paid'])) // v89
              ListTile(
                leading: const Icon(Icons.receipt_outlined),
                title: const Text('مدیریت چک'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const ChequeListScreen()));
                },
              ),
              if ((StaffPerms.I.canPriceIn('purchases') || StaffPerms.I.canPriceIn('sales')) && StaffPerms.I.canAny(const <String>['purchases.create', 'sales.create'])) // v89
              ListTile(
                leading: const Icon(Icons.handshake_outlined),
                title: const Text('دلال‌ها و کمیسیون'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const BrokerScreen()));
                },
              ),
              if (StaffPerms.I.canAny(const <String>['purchases.return', 'sales.return'])) // v89
              ListTile(
                leading: const Icon(Icons.assignment_return_outlined),
                title: const Text('برگشت‌ها'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const ReturnsListScreen()));
                },
              ),
              if (StaffPerms.I.can('stock.view'))
                ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('انبارگردانی'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const StockCountListScreen()));
                  },
                ),
              if (StaffPerms.I.can('stock.transfer')) // v89
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('انتقال بین انبارها'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const StockTransferScreen()));
                },
              ),
              if (StaffPerms.I.canPriceIn('stock')) // v122: رهگیری بهای تمام‌شده
              ListTile(
                leading: const Icon(Icons.timeline),
                title: const Text('رهگیری بها تمام شده'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute<void>(builder: (_) => const CostTraceScreen()));
                },
              ),
              if (StaffPerms.I.can('profit.view')) // v89
              ListTile(
                leading: const Icon(Icons.assessment_outlined),
                title: const Text('گزارش سود و زیان'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute(builder: (_) => const ReportsScreen()));
                },
              ),
              if (Platform.isWindows) ...[
                const Divider(height: 1),
                if (!StaffPerms.I.isStaff) // v89: پشتیبان‌گیری فقط مالک
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('پشتیبان‌گیری'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute(builder: (_) => const BackupScreen()));
                  },
                ),
                if (StaffPerms.I.can('settings.manage')) // v91: قفل برنامه = تنظیم دستگاه؛ مالک یا مدیر تنظیمات
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: const Text('قفل برنامه'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute(builder: (_) => const SecurityScreen()));
                  },
                ),
              ],
              if (StaffPerms.I.canAny(const <String>['accounting.view', 'settings.manage'])) // v89
              FeatureGate(
                feature: 'fx.rates',
                child: ListTile(
                  leading: const Icon(Icons.currency_exchange_outlined),
                  title: const Text('ارزها'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const FxCurrenciesScreen()));
                  },
                ),
              ),
              if (StaffPerms.I.canAny(const <String>['accounting.view', 'settings.manage'])) // v89
              FeatureGate(
                feature: 'fx.rates',
                child: ListTile(
                  leading: const Icon(Icons.trending_up_outlined),
                  title: const Text('نرخ روزانه ارز'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const FxRatesScreen()));
                  },
                ),
              ),
              if (StaffPerms.I.can('accounting.view')) // v89
              FeatureGate(
                feature: 'fx.documents',
                child: ListTile(
                  leading: const Icon(Icons.compare_arrows_outlined),
                  title: const Text('مغایرت نرخ اسناد ارزی'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const FxMismatchScreen()));
                  },
                ),
              ),
              if (FxRevalPerms.canView)
                FeatureGate(
                  feature: 'fx.reval',
                  child: ListTile(
                    leading: const Icon(Icons.currency_exchange_outlined),
                    title: const Text('تسعیر ارز'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const FxRevalScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view')) // v89
              FeatureGate(
                feature: 'gold.coa',
                child: ListTile(
                  leading: const Icon(Icons.account_tree_outlined),
                  title: const Text('سرفصل حساب‌ها'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const AccountsScreen()));
                  },
                ),
              ),
              if (StaffPerms.I.can('accounting.view')) // v89
              FeatureGate(
                feature: 'gold.vouchers',
                child: ListTile(
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: const Text('اسناد حسابداری'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const VouchersScreen()));
                  },
                ),
              ),
              if (pnlCanView()) // v104: یک بخش یکپارچه به‌جای «سود و زیان، ترازنامه، مراکز هزینه»
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.assessment_outlined),
                    title: const Text('مرکز سود و زیان'),
                    subtitle: const Text('سود و زیان، ارز، ترازنامه، مراکز هزینه، کنترل‌ها', style: TextStyle(fontSize: 11)),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const PnlCenterScreen()));
                    },
                  ),
                ),
              if (pnlCanView())
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.insights_outlined),
                    title: const Text('تحلیل سود و زیان'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const PnlAnalysisScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.balance_outlined),
                    title: const Text('تراز آزمایشی'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const TrialBalanceScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('صورت‌های مالی و کاربرگ'), // v126
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const BookStatementsScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.treasury',
                  child: ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: const Text('داشبورد تطبیق روزانه'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const DailyReconScreen()));
                    },
                  ),
                ),
              if (EditionService.I.edition.isFx && StaffPerms.I.can('sales.view'))
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('اعتبارات اسنادی'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const LcListScreen()));
                  },
                ),
              if (StaffPerms.I.can('reports.view'))
                ListTile(
                  leading: const Icon(Icons.speed_outlined),
                  title: const Text('داشبورد KPI'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const KpiDashboardScreen()));
                  },
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.treasury',
                  child: ListTile(
                    leading: const Icon(Icons.account_balance_outlined),
                    title: const Text('مغایرت‌گیری بانکی'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const BankReconScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.lock_clock_outlined),
                    title: const Text('قفل دوره ماهانه'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const PeriodLockScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.account_balance_wallet_outlined),
                    title: const Text('موجودی صندوق و بانک'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const TreasuryBalancesScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('روزنامه، کل، معین و تفصیلی'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const LedgerReportsScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.tune),
                    title: const Text('سندهای تعدیلی پایان دوره'), // v125: استهلاک، پیش‌پرداخت، هزینهٔ پرداختنی، ذخیره مطالبات
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const AdjustmentsScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.close'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.event_available_outlined),
                    title: const Text('پایان سال مالی'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const FyCloseScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.close'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.checklist_rtl),
                    title: const Text('ویزارد پایان سال'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const FyWizardScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('settings.manage'))
                ValueListenableBuilder<Edition>(
                  valueListenable: EditionService.I.current,
                  builder: (BuildContext _, Edition ed, Widget? __) => FutureBuilder<bool>(
                    future: upgradePending(),
                    builder: (BuildContext _, AsyncSnapshot<bool> snap) {
                      if (ed.isGold && snap.data != true) return const SizedBox.shrink();
                      return ListTile(
                        leading: const Icon(Icons.workspace_premium_outlined),
                        title: Text(ed.isGold ? 'گزارش ارتقا به طلایی' : 'ارتقا به نسخهٔ طلایی'),
                        onTap: () {
                          _closeMenu(context);
                          _push(context, MaterialPageRoute<void>(builder: (_) => const UpgradeScreen()));
                        },
                      );
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view'))
                FeatureGate(
                  feature: 'gold.vouchers',
                  child: ListTile(
                    leading: const Icon(Icons.import_contacts_outlined),
                    title: const Text('دفاتر الکترونیک'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const EBooksScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('accounting.view')) // v89
              FeatureGate(
                feature: 'gold.vouchers',
                child: ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('کنترل صحت حسابداری'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const IntegrityScreen()));
                  },
                ),
              ),
              if (StaffPerms.I.can('tax.view'))
                FeatureGate(
                  feature: 'gold.vat',
                  child: ListTile(
                    leading: const Icon(Icons.percent),
                    title: const Text('گزارش مالیات بر ارزش افزوده'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const VatReportScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('tax.view'))
                FeatureGate(
                  feature: 'gold.invoices',
                  child: ListTile(
                    leading: const Icon(Icons.request_quote_outlined),
                    title: const Text('فاکتور رسمی فروش'),
                    onTap: () {
                      _closeMenu(context);
                      _push(context, MaterialPageRoute<void>(builder: (_) => const OfficialInvoicesScreen()));
                    },
                  ),
                ),
              if (StaffPerms.I.can('fy.manage')) // v89
              FeatureGate(
                feature: 'gold.fiscal_years',
                child: ListTile(
                  leading: const Icon(Icons.calendar_month),
                  title: const Text('سال مالی و مالیات'),
                  onTap: () {
                    _closeMenu(context);
                    _push(context, MaterialPageRoute<void>(builder: (_) => const FiscalSettingsScreen()));
                  },
                ),
              ),
              const Divider(height: 1),
              if (StaffPerms.I.isStaff) // v89: خروج کارکن («اشتراک من» برایش پنهان است)
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('خروج از حساب'),
                  onTap: () {
                    _closeMenu(context);
                    staffLogout(context);
                  },
                ),
              if (!StaffPerms.I.isStaff) // v89: فقط مالک
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('اشتراک من'),
                onTap: () {
                  _closeMenu(context);
                  _push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
                },
              ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // S5.T4: کارکن فقط «اتاق انس» → پوستهٔ پذیرش (بقیهٔ تب‌ها پنهان)
    return ValueListenableBuilder<Map<String, dynamic>?>(
      valueListenable: StaffPerms.I.current,
      builder: (BuildContext c, Map<String, dynamic>? _, Widget? __) {
        // v89: پوستهٔ پذیرش اتاق انس حذف شد؛ اتاق انس با فهرست خرید (دسترسی‌های خودش) کار می‌کند
        if (StaffPerms.I.isWorkshopOperatorOnly) return const WorkshopOperatorShell();
        if (StaffPerms.I.isCartexOnly) return const CartexShell();
        // v91: بازاریاب / مدیر بازاریابی ⇒ از ابتدا فقط بخش بازاریابی (خانه، خرید، فروش، انبار و منوی اصلی برایشان وجود ندارد)
        if (StaffPerms.I.isMarketingOnly) return const MarketingHomeScreen(shell: true);
        return _buildHome(context);
      },
    );
  }

  bool _searchOpen = false;

  /// Ctrl+K (ویندوز): همان منوی قابل جستجو در یک پنجره. داخل Navigator محتوا باز می‌شود،
  /// پس انتخاب هر گزینه (که صفحه‌ها را تا اول می‌بندد) خود پنجره را هم می‌بندد.
  Future<void> _openMenuSearch(BuildContext context) async {
    final BuildContext? host = _deskNav.currentState?.overlay?.context;
    if (host == null || _searchOpen) return;
    _searchOpen = true;
    await showDialog<void>(
      context: host,
      useRootNavigator: false,
      builder: (BuildContext c) => CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(c)},
        child: Dialog(
          clipBehavior: Clip.antiAlias,
          child: SizedBox(width: 420, height: 520, child: Material(type: MaterialType.transparency, child: _menuList(context, autofocus: true))),
        ),
      ),
    );
    _searchOpen = false;
  }

  Widget _buildHome(BuildContext context) {
    if (!Platform.isWindows) return _buildMobile(context);
    return DeskShell(
      navKey: _deskNav,
      menu: _menuList(context),
      onTab: _deskTab,
      onReports: StaffPerms.I.can('reports.view') ? () => _openReports(context) : null, // v96
      onSearch: () => _openMenuSearch(context),
      content: Navigator(
        key: _deskNav,
        observers: <NavigatorObserver>[_sections],
        onGenerateRoute: (RouteSettings st) => MaterialPageRoute<void>(
          settings: st,
          builder: (_) => ValueListenableBuilder<int>(
            valueListenable: activeTab,
            builder: (BuildContext c, int v, Widget? _) => IndexedStack(index: StaffPerms.I.tabAllowed(v) ? v : 0, children: _pages),
          ),
        ),
      ),
    );
  }

  Widget _buildMobile(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      body: IndexedStack(index: StaffPerms.I.tabAllowed(_i) ? _i : 0, children: _pages),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      floatingActionButton: FloatingActionButton.small(
        heroTag: 'moreMenu',
        tooltip: 'بیشتر (سررسید، طرف‌حساب، گزارش، اشتراک)',
        onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        child: const Icon(Icons.menu),
      ),
      drawer: Drawer(
        child: SafeArea(
          child: _menuList(context),
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: StaffPerms.I.allowedTabs.indexOf(_i) < 0 ? 0 : StaffPerms.I.allowedTabs.indexOf(_i), // v89: فقط تب‌های مجاز
        onDestinationSelected: (int p) {
          final int v = StaffPerms.I.allowedTabs[p];
          activeTab.value = v; // تب جدید در صورت نیاز داده‌هایش را تازه می‌کند
          setState(() => _i = v);
        },
        destinations: <NavigationDestination>[for (final int k in StaffPerms.I.allowedTabs) _kDest[k]],
      ),
    );
  }
}
