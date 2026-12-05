// v104 — مرکز سود و زیان: مدل خالص (بدون رابط کاربری) برای پاسخ سرور `reports.pnl_suite`
// و حالت سازگاری با سرور قدیمی (ساختن همان گزارش از reports.income / reports.balance / reports.cc_pnl / reports.fx).
// همهٔ مبالغ ریال صحیح‌اند و از اسناد حسابداری ثبت‌شده می‌آیند (سرور). اینجا فقط خوانده، دوباره کنترل و جدول می‌شوند.
// آزمون: test/pnl_model_test.dart

int pInt(dynamic v) => v is num ? v.round() : (num.tryParse('${v ?? ''}')?.round() ?? 0);
double? pDbl(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));
Map<String, dynamic> pMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
List<Map<String, dynamic>> pList(dynamic v) => <Map<String, dynamic>>[for (final dynamic e in (v is List ? v : const <dynamic>[])) if (e is Map) Map<String, dynamic>.from(e)];

/// کد حساب‌های ارزی درخت پیش‌فرض (فقط برای حالت سرور قدیمی که نقش حساب را نمی‌فرستد).
const String kFxRealizedCode = '5207', kFxUnrealizedCode = '5209';

const List<String> kPnlGroups = <String>['sales', 'cogs', 'opex', 'other_income', 'other_expense', 'fx_realized', 'fx_unrealized'];
const Map<String, String> kPnlGroupFa = <String, String>{
  'sales': 'فروش خالص',
  'cogs': 'بهای تمام‌شدهٔ کالای فروش‌رفته',
  'opex': 'هزینه‌های عملیاتی',
  'other_income': 'سایر درآمدها',
  'other_expense': 'سایر هزینه‌ها',
  'fx_realized': 'سود (زیان) ارزی تحقق‌یافته',
  'fx_unrealized': 'سود (زیان) تسعیر ارز (تحقق‌نیافته)',
};

class PnlCheck {
  const PnlCheck({required this.key, required this.label, required this.ok, required this.severity, this.diff = 0, this.hint = ''});
  final String key, label, severity, hint; // severity: ok | info | warn | error
  final bool ok;
  final int diff;

  factory PnlCheck.fromJson(Map<String, dynamic> j) => PnlCheck(
        key: '${j['key'] ?? ''}',
        label: '${j['label'] ?? ''}',
        ok: j['ok'] == true,
        severity: '${j['severity'] ?? (j['ok'] == true ? 'ok' : 'error')}',
        diff: pInt(j['diff']),
        hint: '${j['hint'] ?? ''}',
      );

  bool get isError => !ok && severity == 'error';
  bool get isWarn => !ok && severity == 'warn';
}

/// خلاصهٔ سود و زیان یک دوره (علامت طبیعی؛ گروه‌های ارزی با علامت سود: سود +، زیان −).
class PnlSummary {
  const PnlSummary({
    this.sales = 0,
    this.cogs = 0,
    this.opex = 0,
    this.otherIncome = 0,
    this.otherExpense = 0,
    this.fxRealized = 0,
    this.fxUnrealized = 0,
  });
  final int sales, cogs, opex, otherIncome, otherExpense, fxRealized, fxUnrealized;

  int get grossProfit => sales - cogs;
  int get operatingProfit => grossProfit - opex;
  int get fxTotal => fxRealized + fxUnrealized;
  int get netProfit => operatingProfit + otherIncome - otherExpense + fxRealized + fxUnrealized;
  int get netBeforeUnrealized => netProfit - fxUnrealized;
  double? pctOfSales(int v) => sales == 0 ? null : v * 100 / sales;

  factory PnlSummary.fromJson(Map<String, dynamic> j) => PnlSummary(
        sales: pInt(j['sales']),
        cogs: pInt(j['cogs']),
        opex: pInt(j['opex']),
        otherIncome: pInt(j['other_income']),
        otherExpense: pInt(j['other_expense']),
        fxRealized: pInt(j['fx_realized']),
        fxUnrealized: pInt(j['fx_unrealized']),
      );

  int group(String g) => switch (g) {
        'sales' => sales,
        'cogs' => cogs,
        'opex' => opex,
        'other_income' => otherIncome,
        'other_expense' => otherExpense,
        'fx_realized' => fxRealized,
        'fx_unrealized' => fxUnrealized,
        _ => 0,
      };

  static PnlSummary fromGroups(Map<String, int> g) => PnlSummary(
        sales: g['sales'] ?? 0,
        cogs: g['cogs'] ?? 0,
        opex: g['opex'] ?? 0,
        otherIncome: g['other_income'] ?? 0,
        otherExpense: g['other_expense'] ?? 0,
        fxRealized: g['fx_realized'] ?? 0,
        fxUnrealized: g['fx_unrealized'] ?? 0,
      );
}

class PnlMonth {
  const PnlMonth(this.jmonth, this.pnl, {this.receivables = 0, this.payables = 0, this.inventory = 0, this.cash = 0});
  final String jmonth; // ۱۴۰۵/۰۱
  final PnlSummary pnl;
  final int receivables, payables, inventory, cash;

  factory PnlMonth.fromJson(Map<String, dynamic> j) => PnlMonth('${j['jmonth'] ?? ''}', PnlSummary.fromJson(j),
      receivables: pInt(j['receivables']), payables: pInt(j['payables']), inventory: pInt(j['inventory']), cash: pInt(j['cash']));
}

/// کل بستهٔ گزارش. [legacy] = از اکشن‌های قدیمی سرور ساخته شده (سرور هنوز v104 نیست).
class PnlSuite {
  PnlSuite({
    required this.from,
    required this.to,
    required this.fyName,
    required this.pnl,
    required this.pnlRows,
    required this.balance,
    required this.equity,
    required this.ccRows,
    required this.ccTotals,
    required this.fx,
    required this.exposure,
    required this.kg,
    required this.monthly,
    required this.indicators,
    required this.compare,
    required this.serverChecks,
    this.legacy = false,
  });

  final String from, to, fyName;
  final PnlSummary pnl;
  final List<Map<String, dynamic>> pnlRows; // {group, code, name, debit, credit, amount}
  final Map<String, dynamic> balance; // {lines, assets, liabilities, equity, prior_years_result, current_year_result, liab_equity_result, balanced}
  final Map<String, dynamic>? equity; // {opening, net_income, owner_moves, closing, expected_closing, ...}
  final List<Map<String, dynamic>> ccRows;
  final Map<String, dynamic> ccTotals;
  final Map<String, dynamic>? fx; // {by_ccy, months, total_realized, total_unrealized}
  final List<Map<String, dynamic>> exposure;
  final Map<String, dynamic>? kg;
  final List<PnlMonth> monthly;
  final Map<String, dynamic> indicators;
  final Map<String, PnlSummary> compare; // prev / yoy
  final Map<String, (String, String)> compareRange = <String, (String, String)>{};
  final List<PnlCheck> serverChecks;
  final bool legacy;

  factory PnlSuite.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> p = pMap(j['pnl']);
    final Map<String, PnlSummary> cmp = <String, PnlSummary>{};
    final Map<String, (String, String)> rng = <String, (String, String)>{};
    pMap(j['compare']).forEach((String k, dynamic v) {
      final Map<String, dynamic> m = pMap(v);
      cmp[k] = PnlSummary.fromJson(m);
      rng[k] = ('${m['from'] ?? ''}', '${m['to'] ?? ''}');
    });
    final PnlSuite s = PnlSuite(
      from: '${j['from'] ?? ''}',
      to: '${j['to'] ?? ''}',
      fyName: '${pMap(j['fiscal_year'])['name'] ?? ''}',
      pnl: PnlSummary.fromJson(p),
      pnlRows: pList(p['rows']),
      balance: pMap(j['balance']),
      equity: j['equity'] is Map ? pMap(j['equity']) : null,
      ccRows: pList(pMap(j['cc'])['rows']),
      ccTotals: pMap(pMap(j['cc'])['totals']),
      fx: j['fx'] is Map ? pMap(j['fx']) : null,
      exposure: pList(j['exposure']),
      kg: j['kg'] is Map ? pMap(j['kg']) : null,
      monthly: <PnlMonth>[for (final Map<String, dynamic> m in pList(j['monthly'])) PnlMonth.fromJson(m)],
      indicators: pMap(j['indicators']),
      compare: cmp,
      serverChecks: <PnlCheck>[for (final Map<String, dynamic> c in pList(j['checks'])) PnlCheck.fromJson(c)],
    );
    s.compareRange.addAll(rng);
    return s;
  }

  /// سرور قدیمی: ساختن همان گزارش از پاسخ‌های reports.income / reports.balance / reports.cc_pnl (و reports.fx kind=diff اگر بود).
  /// حساب‌های ارزی با کد پیش‌فرض (5207/5209) جدا می‌شوند. روند ماهانه، سرمایهٔ در گردش و کنترل «سود = تغییر حقوق صاحبان سرمایه» در این حالت نیست.
  factory PnlSuite.fromLegacy({required Map<String, dynamic> income, required Map<String, dynamic> balance, required Map<String, dynamic> cc, Map<String, dynamic>? fxDiff}) {
    final Map<String, int> g = <String, int>{for (final String k in kPnlGroups) k: 0};
    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
    for (final Map<String, dynamic> l in pList(income['lines'])) {
      final String kind = '${l['kind']}', section = '${l['section']}';
      final String base = kind == 'revenue' ? (section == 'gross' ? 'sales' : 'other_income') : (section == 'gross' ? 'cogs' : (section == 'other' ? 'other_expense' : 'opex'));
      for (final Map<String, dynamic> a in pList(l['accounts'])) {
        final String code = '${a['code']}';
        final int amt = pInt(a['amount']); // طبیعی برای نوع سطر
        String grp = base;
        int v = amt;
        if (code == kFxRealizedCode || code == kFxUnrealizedCode) {
          grp = code == kFxRealizedCode ? 'fx_realized' : 'fx_unrealized';
          v = kind == 'revenue' ? amt : -amt; // علامت سود
        }
        g[grp] = (g[grp] ?? 0) + v;
        rows.add(<String, dynamic>{'group': grp, 'code': code, 'name': '${a['name']}', 'amount': v});
      }
    }
    rows.sort((Map<String, dynamic> x, Map<String, dynamic> y) {
      final int o = kPnlGroups.indexOf('${x['group']}').compareTo(kPnlGroups.indexOf('${y['group']}'));
      return o != 0 ? o : '${x['code']}'.compareTo('${y['code']}');
    });
    final Map<String, dynamic> t = pMap(balance['totals']);
    final Map<String, dynamic> bal = <String, dynamic>{
      'as_of': balance['as_of'],
      'lines': balance['lines'],
      for (final String k in <String>['assets', 'liabilities', 'equity', 'prior_years_result', 'current_year_result', 'liab_equity_result']) k: pInt(t[k]),
      'balanced': pMap(balance['check'])['balanced'] == true,
    };
    Map<String, dynamic>? fx;
    if (fxDiff != null) {
      final Map<String, Map<String, int>> by = <String, Map<String, int>>{};
      for (final Map<String, dynamic> x in pList(fxDiff['rows'])) {
        final Map<String, int> b = by.putIfAbsent('${x['ccy'] ?? ''}', () => <String, int>{});
        for (final String f in <String>['realized_gain', 'realized_loss', 'realized', 'unrealized_gain', 'unrealized_loss', 'unrealized', 'total']) {
          b[f] = (b[f] ?? 0) + pInt(x[f]);
        }
      }
      fx = <String, dynamic>{
        'by_ccy': <Map<String, dynamic>>[for (final MapEntry<String, Map<String, int>> e in (by.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) <String, dynamic>{'ccy': e.key, ...e.value}],
        'months': pList(fxDiff['rows']),
        'total_realized': pInt(fxDiff['total_realized'] ?? fxDiff['net']),
        'total_unrealized': pInt(fxDiff['total_unrealized']),
      };
    }
    final PnlSummary s = PnlSummary.fromGroups(g);
    final List<PnlCheck> checks = <PnlCheck>[
      PnlCheck(key: 'bs_balanced', label: 'ترازنامه تراز است (دارایی = بدهی + سرمایه + نتیجهٔ سال‌ها)', ok: bal['balanced'] == true, severity: 'error', diff: pInt(bal['assets']) - pInt(bal['liab_equity_result'])),
      const PnlCheck(key: 'ni_equity', label: 'سود خالص = تغییر حقوق صاحبان سرمایه', ok: false, severity: 'info', hint: 'برای این کنترل، فایل‌های سرور v104 را بارگذاری کنید'),
    ];
    return PnlSuite(
      from: '${income['from'] ?? ''}',
      to: '${income['to'] ?? ''}',
      fyName: '${pMap(income['fiscal_year'])['name'] ?? ''}',
      pnl: s,
      pnlRows: rows,
      balance: bal,
      equity: null,
      ccRows: pList(cc['rows']),
      ccTotals: pMap(cc['totals']),
      fx: fx,
      exposure: const <Map<String, dynamic>>[],
      kg: null,
      monthly: const <PnlMonth>[],
      indicators: const <String, dynamic>{},
      compare: const <String, PnlSummary>{},
      serverChecks: checks,
      legacy: true,
    );
  }

  /// کنترل‌های سرور + کنترل‌های دوبارهٔ برنامه (هر کدام که شکست بخورد و سرور نداشته باشد) — اعداد هر بخش باید با هم بخوانند.
  List<PnlCheck> get checks {
    final List<PnlCheck> out = List<PnlCheck>.of(serverChecks);
    for (final PnlCheck c in PnlVerify.verify(this)) {
      if (!c.ok) out.add(c);
    }
    return out;
  }

  int get errorCount => checks.where((PnlCheck c) => c.isError).length;
  int get warnCount => checks.where((PnlCheck c) => c.isWarn).length;

  /// سود و زیان ارزی هر ارز: [{ccy, realized, unrealized, total, ...}]
  List<Map<String, dynamic>> get fxByCcy => pList(fx?['by_ccy']);
}

/// کنترل‌های مستقلِ سمت برنامه روی اعداد رسیده (کلید با پیشوند app_).
class PnlVerify {
  static List<PnlCheck> verify(PnlSuite s) {
    final List<PnlCheck> c = <PnlCheck>[];
    final int ccNet = pInt(s.ccTotals['net']);
    c.add(PnlCheck(key: 'app_cc_equals_pnl', label: 'جمع مراکز هزینه = سود خالص (کنترل برنامه)', ok: ccNet == s.pnl.netProfit, severity: 'error', diff: ccNet - s.pnl.netProfit));
    final int le = pInt(s.balance['liab_equity_result']);
    final int a = pInt(s.balance['assets']);
    c.add(PnlCheck(key: 'app_bs_balanced', label: 'دارایی = بدهی + حقوق صاحبان سرمایه (کنترل برنامه)', ok: a == le, severity: 'error', diff: a - le));
    final int l = pInt(s.balance['liabilities']) + pInt(s.balance['equity']) + pInt(s.balance['prior_years_result']) + pInt(s.balance['current_year_result']);
    c.add(PnlCheck(key: 'app_bs_sum', label: 'جمع طرف بدهی ترازنامه درست جمع خورده است (کنترل برنامه)', ok: l == le, severity: 'error', diff: l - le));
    if (s.fx != null) {
      int r = 0, u = 0;
      for (final Map<String, dynamic> x in s.fxByCcy) {
        r += pInt(x['realized']);
        u += pInt(x['unrealized']);
      }
      c.add(PnlCheck(key: 'app_fx_by_ccy', label: 'جمع ارزها = سود و زیان ارزی صورت سود و زیان (کنترل برنامه)', ok: r == s.pnl.fxRealized && u == s.pnl.fxUnrealized, severity: 'error', diff: (r - s.pnl.fxRealized) + (u - s.pnl.fxUnrealized)));
    }
    final Map<String, dynamic>? e = s.equity;
    if (e != null) {
      final int exp = pInt(e['opening']) + pInt(e['net_income']) + pInt(e['owner_moves']);
      c.add(PnlCheck(key: 'app_equity_roll', label: 'حقوق صاحبان سرمایه: ابتدا + سود + آورده/برداشت = پایان (کنترل برنامه)', ok: exp == pInt(e['closing']), severity: 'error', diff: pInt(e['closing']) - exp));
      c.add(PnlCheck(key: 'app_ni_equity', label: 'سود خالص گزارش = سود به‌کاررفته در حقوق صاحبان سرمایه (کنترل برنامه)', ok: pInt(e['net_income']) == s.pnl.netProfit, severity: 'error', diff: pInt(e['net_income']) - s.pnl.netProfit));
    }
    if (s.monthly.isNotEmpty) {
      final int m = s.monthly.fold<int>(0, (int t, PnlMonth x) => t + x.pnl.netProfit);
      c.add(PnlCheck(key: 'app_monthly', label: 'جمع ماه‌ها = سود خالص دوره (کنترل برنامه)', ok: m == s.pnl.netProfit, severity: 'error', diff: m - s.pnl.netProfit));
    }
    final int rowsSum = s.pnlRows.fold<int>(0, (int t, Map<String, dynamic> r) {
      final String g = '${r['group']}';
      final int v = pInt(r['amount']);
      return t + ((g == 'cogs' || g == 'opex' || g == 'other_expense') ? -v : v);
    });
    if (s.pnlRows.isNotEmpty) {
      c.add(PnlCheck(key: 'app_rows', label: 'جمع ردیف‌های تفصیلی = سود خالص (کنترل برنامه)', ok: rowsSum == s.pnl.netProfit, severity: 'error', diff: rowsSum - s.pnl.netProfit));
    }
    return c;
  }
}

/// درصد تغییر نسبت به مقدار پایه (پایهٔ صفر ⇒ null). برای پایهٔ منفی، جهت با قدر مطلق پایه سنجیده می‌شود.
double? pctChange(num current, num base) => base == 0 ? null : (current - base) * 100 / base.abs();

typedef PnlMoney = String Function(num rial);
typedef PnlPct = String Function(num? v);

/// جدول‌های مشترک صفحه، PDF و اکسل (ترتیب ستون‌ها = ترتیب خواندن راست‌به‌چپ؛ برای PDF برعکس می‌شود).
class PnlTables {
  PnlTables(this.s, {required this.money, required this.pct, String Function(num n)? count}) : count = count ?? ((num n) => '$n');
  static const Set<String> countChecks = <String>{'drafts', 'mapped', 'vouchers_balanced'}; // اختلافِ این کنترل‌ها «تعداد» است نه مبلغ
  final PnlSuite s;
  final PnlMoney money;
  final PnlPct pct;
  final String Function(num n) count;

  static const List<(String, String)> _summaryLines = <(String, String)>[
    ('sales', 'فروش خالص'),
    ('cogs', 'بهای تمام‌شدهٔ کالای فروش‌رفته'),
    ('=gross', 'سود (زیان) ناخالص'),
    ('opex', 'هزینه‌های عملیاتی'),
    ('=op', 'سود (زیان) عملیاتی — واقعی'),
    ('other_income', 'سایر درآمدها'),
    ('other_expense', 'سایر هزینه‌ها'),
    ('fx_realized', 'سود (زیان) ارزی تحقق‌یافته'),
    ('=before', 'سود خالص پیش از تسعیر'),
    ('fx_unrealized', 'سود (زیان) تسعیر ارز — تحقق‌نیافته'),
    ('=net', 'سود (زیان) خالص'),
  ];

  static int lineValue(PnlSummary p, String k) => switch (k) {
        '=gross' => p.grossProfit,
        '=op' => p.operatingProfit,
        '=before' => p.netBeforeUnrealized,
        '=net' => p.netProfit,
        _ => p.group(k),
      };

  List<String> get pnlSummaryHeaders => <String>[
        'سرفصل',
        'این دوره',
        '٪ از فروش',
        if (s.compare['prev'] != null) ...<String>['دورهٔ قبل', 'تغییر'],
        if (s.compare['yoy'] != null) ...<String>['سال قبل', 'تغییر'],
      ];

  List<List<String>> pnlSummary() => <List<String>>[
        for (final (String k, String t) in _summaryLines)
          <String>[
            t,
            money(lineValue(s.pnl, k)),
            pct(s.pnl.pctOfSales(lineValue(s.pnl, k))),
            for (final String c in <String>['prev', 'yoy'])
              if (s.compare[c] != null) ...<String>[money(lineValue(s.compare[c]!, k)), pct(pctChange(lineValue(s.pnl, k), lineValue(s.compare[c]!, k)))],
          ],
      ];

  static const List<String> pnlDetailHeaders = <String>['گروه', 'کد حساب', 'نام حساب', 'مبلغ'];

  List<List<String>> pnlDetail() {
    final List<List<String>> rows = <List<String>>[];
    for (final String g in kPnlGroups) {
      final List<Map<String, dynamic>> rs = s.pnlRows.where((Map<String, dynamic> r) => r['group'] == g).toList();
      if (rs.isEmpty && s.pnl.group(g) == 0) continue;
      for (final Map<String, dynamic> r in rs) {
        rows.add(<String>[kPnlGroupFa[g] ?? g, '${r['code']}', '${r['name']}', money(pInt(r['amount']))]);
      }
      rows.add(<String>['جمع ${kPnlGroupFa[g] ?? g}', '', '', money(s.pnl.group(g))]);
    }
    rows.add(<String>['سود (زیان) خالص', '', '', money(s.pnl.netProfit)]);
    return rows;
  }

  static const List<String> fxSummaryHeaders = <String>['ارز', 'سود تحقق‌یافته', 'زیان تحقق‌یافته', 'خالص تحقق‌یافته', 'خالص تسعیر (تحقق‌نیافته)', 'جمع'];

  List<List<String>> fxSummary() {
    final List<List<String>> rows = <List<String>>[
      for (final Map<String, dynamic> x in s.fxByCcy)
        <String>['${x['ccy']}'.isEmpty ? 'نامشخص' : '${x['ccy']}', money(pInt(x['realized_gain'])), money(pInt(x['realized_loss'])), money(pInt(x['realized'])), money(pInt(x['unrealized'])), money(pInt(x['total']))],
    ];
    rows.add(<String>['جمع (ریالی)', '', '', money(s.pnl.fxRealized), money(s.pnl.fxUnrealized), money(s.pnl.fxTotal)]);
    return rows;
  }

  static const List<String> fxDetailHeaders = <String>['ماه', 'ارز', 'تحقق‌یافته', 'تسعیر (تحقق‌نیافته)', 'جمع'];

  List<List<String>> fxDetail() => <List<String>>[
        for (final Map<String, dynamic> x in pList(s.fx?['months']))
          <String>['${x['jmonth'] ?? x['month'] ?? ''}', '${x['ccy']}'.isEmpty ? 'نامشخص' : '${x['ccy']}', money(pInt(x['realized'])), money(pInt(x['unrealized'])), money(pInt(x['total']))],
      ];

  static const List<String> exposureHeaders = <String>['ارز', 'موقعیت باز (ارزی)', 'نرخ روز', 'ارزش روز', 'ارزش دفتری (نرخ تاریخی)', 'اثر ۱٪ نوسان'];

  List<List<String>> exposureRows(String Function(num v) num4) => <List<String>>[
        for (final Map<String, dynamic> x in s.exposure)
          <String>[
            '${x['ccy']}',
            num4(pDbl(x['position']) ?? 0),
            x['rate'] == null ? 'نرخ ثبت نشده' : num4(pDbl(x['rate'])!),
            x['market'] == null ? '—' : money(pInt(x['market'])),
            money(pInt(x['book'])),
            x['sens_1pct'] == null ? '—' : money(pInt(x['sens_1pct'])),
          ],
      ];

  static const List<String> bsHeaders = <String>['سرفصل', 'مبلغ'];

  List<List<String>> balance({required bool detail}) {
    final List<List<String>> rows = <List<String>>[];
    final List<Map<String, dynamic>> lines = pList(s.balance['lines']);
    void part(String kind, String title, String totalKey) {
      rows.add(<String>[title, '']);
      for (final Map<String, dynamic> l in lines) {
        if (l['kind'] != kind || (pInt(l['amount']) == 0 && l['synthetic'] == true)) continue;
        rows.add(<String>['   ${l['label']}', money(pInt(l['amount']))]);
        if (detail) {
          for (final Map<String, dynamic> a in pList(l['accounts'])) {
            if (pInt(a['amount']) != 0) rows.add(<String>['      ${a['code']} ${a['name']}', money(pInt(a['amount']))]);
          }
        }
      }
      if (kind == 'equity') {
        rows.add(<String>['   سود (زیان) سال‌های قبل', money(pInt(s.balance['prior_years_result']))]);
        rows.add(<String>['   سود (زیان) سال جاری', money(pInt(s.balance['current_year_result']))]);
        rows.add(<String>['جمع $title', money(pInt(s.balance['equity']) + pInt(s.balance['prior_years_result']) + pInt(s.balance['current_year_result']))]);
      } else {
        rows.add(<String>['جمع $title', money(pInt(s.balance[totalKey]))]);
      }
    }

    part('asset', 'دارایی‌ها', 'assets');
    part('liability', 'بدهی‌ها', 'liabilities');
    part('equity', 'حقوق صاحبان سرمایه', 'equity');
    rows.add(<String>['جمع بدهی‌ها و حقوق صاحبان سرمایه', money(pInt(s.balance['liab_equity_result']))]);
    return rows;
  }

  List<List<String>> equityRoll() {
    final Map<String, dynamic>? e = s.equity;
    if (e == null) return <List<String>>[];
    return <List<String>>[
      <String>['حقوق صاحبان سرمایه ابتدای دوره', money(pInt(e['opening']))],
      <String>['+ سود (زیان) خالص دوره', money(pInt(e['net_income']))],
      <String>['+ آورده / − برداشت مالک', money(pInt(e['owner_moves']))],
      <String>['حقوق صاحبان سرمایه پایان دوره', money(pInt(e['closing']))],
    ];
  }

  static const List<String> ccSummaryHeaders = <String>['مرکز هزینه', 'درآمد', 'هزینه', 'خالص', 'سهم از هزینه'];

  List<List<String>> ccSummary() {
    final List<List<String>> rows = <List<String>>[
      for (final Map<String, dynamic> x in s.ccRows) <String>['${x['name']}', money(pInt(x['revenue'])), money(pInt(x['expense'])), money(pInt(x['net'])), pct(pDbl(x['expense_share']))],
    ];
    rows.add(<String>['جمع', money(pInt(s.ccTotals['revenue'])), money(pInt(s.ccTotals['expense'])), money(pInt(s.ccTotals['net'])), pct(s.ccRows.isEmpty ? null : 100)]);
    return rows;
  }

  static const List<String> ccDetailHeaders = <String>['مرکز هزینه', 'حساب', 'گروه', 'مبلغ'];

  List<List<String>> ccDetail() {
    final List<List<String>> rows = <List<String>>[];
    for (final Map<String, dynamic> x in s.ccRows) {
      for (final Map<String, dynamic> a in pList(x['accounts'])) {
        rows.add(<String>['${x['name']}', '${a['code']} ${a['name']}', kPnlGroupFa['${a['group']}'] ?? '${a['group']}', money(pInt(a['amount']))]);
      }
      rows.add(<String>['خالص ${x['name']}', '', '', money(pInt(x['net']))]);
    }
    return rows;
  }

  static const List<String> checkHeaders = <String>['کنترل', 'وضعیت', 'اختلاف', 'توضیح'];

  List<List<String>> checkRows() => <List<String>>[
        for (final PnlCheck c in s.checks)
          <String>[
            c.label,
            c.ok ? 'درست' : (c.severity == 'error' ? 'خطا' : (c.severity == 'warn' ? 'هشدار' : 'اطلاع')),
            c.diff == 0 ? '' : (countChecks.contains(c.key) ? count(c.diff) : money(c.diff)),
            c.hint,
          ],
      ];
}
