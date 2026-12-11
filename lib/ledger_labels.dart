import 'fmt.dart' show Fmt;

/// v107: shared labels/formatting for the accounting books (journal, general/subsidiary ledger, tafsili statement, trial balance, vouchers, VAT).
/// Voucher amounts from the server are ALWAYS integer rial (`unit: 'rial'`), whatever the tenant's stored money unit is, so they are
/// converted with `from: 'rial'` (same fix as v105 in statements_ui.dart). The source-type list mirrors pb_lr_source_fa() in
/// backend/api/ledger_reports.php; new servers also send `source_fa`, which wins.

/// Integer rial → display unit, no label (column headers carry the unit).
String voucherMoney(dynamic v) => Fmt.money(((v is num) ? v : num.tryParse('${v ?? 0}') ?? 0).toDouble(), label: false, from: 'rial');

/// Same, with the unit label (e.g. «۱۲٬۰۰۰ تومان»).
String voucherMoneyLabel(dynamic v) => Fmt.money(((v is num) ? v : num.tryParse('${v ?? 0}') ?? 0).toDouble(), from: 'rial');

/// Header suffix with the display unit, e.g. «بدهکار (تومان)».
String withUnit(String header) => '$header (${Fmt.unitLabel()})';

const Map<String, String> kVoucherStatusFa = <String, String>{'draft': 'پیش‌نویس', 'temporary': 'موقت', 'final': 'قطعی'};

String voucherStatusFa(dynamic s) => kVoucherStatusFa['${s ?? ''}'] ?? '${s ?? ''}';

const Map<String, String> kVoucherSourceFa = <String, String>{
  'manual': 'دستی',
  'purchase': 'خرید',
  'sale': 'فروش',
  'sreturn': 'برگشت از فروش',
  'preturn': 'برگشت از خرید',
  'cheque_ev': 'چک',
  'inst_pay': 'پرداخت قسط',
  'inst_recv': 'دریافت قسط',
  'loan': 'قرض',
  'expense': 'هزینه',
  'bpay': 'پرداخت به دلال',
  'owner_draw': 'برداشت/آوردهٔ مالک',
  'sep': 'جداسازی',
  'mix_staged': 'کوت‌ریزی/جداسازی',
  'proc_send': 'ارسال به فرآوری',
  'proc_recv': 'دریافت از فرآوری',
  'proc_toll': 'فرآوری کارمزدی',
  'cons_in': 'دریافت کالای امانی',
  'cons_sale': 'فروش کالای امانی',
  'cons_pay': 'پرداخت به امانت‌گذار',
  'cons_out': 'ارسال کالای امانی',
  'cons_out_sold': 'فروش امانی نزد دیگران',
  'cons_out_ret': 'برگشت کالای امانی',
  'orch_cost': 'هزینهٔ باغ',
  'orch_alloc': 'تسهیم هزینهٔ باغ',
  'payroll': 'حقوق و دستمزد',
  'payroll_adv': 'مساعده',
  'payroll_pay': 'پرداخت حقوق',
  'fx_settle_recv': 'تفاوت ارز دریافت',
  'fx_settle_pay': 'تفاوت ارز پرداخت',
  'fx_adjust': 'تعدیل نرخ ارز',
  'fx_reval': 'تسعیر ارز',
  'fx_reval_rev': 'برگشت تسعیر ارز',
  'count_adj': 'اختلاف انبارگردانی',
  'xch_move': 'صرافی',
  'settlement': 'تسویه',
  'stl_adv_s': 'تهاتر پیش‌دریافت',
  'stl_adv_p': 'تهاتر پیش‌پرداخت',
  'fy_open': 'افتتاحیه',
  'fy_close': 'اختتامیه',
  'upg_open': 'مانده‌های اول دوره',
  'workshop': 'کارگاه', // v124
  'reversal': 'سند معکوس (اصلاحی)', // v124: cancels a final voucher whose source document changed
  'asset': 'خرید دارایی ثابت', // v125
  'asset_disp': 'فروش دارایی ثابت',
  'adj_dep': 'تعدیلی: استهلاک',
  'adj_prepaid': 'تعدیلی: پیش‌پرداخت هزینه',
  'adj_accrual': 'تعدیلی: هزینهٔ پرداختنی',
  'adj_doubtful': 'تعدیلی: ذخیره مطالبات مشکوک‌الوصول',
};

/// Persian label of a voucher's source type. [row] may carry the server's `source_fa` (v107+); unknown codes → «خودکار».
String voucherSourceFa(dynamic sourceType, {Map<String, dynamic>? row}) {
  final String fa = '${row?['source_fa'] ?? ''}';
  if (fa.isNotEmpty) return fa;
  final String s = '${sourceType ?? ''}';
  if (s.isEmpty) return 'دستی';
  return kVoucherSourceFa[s] ?? 'خودکار';
}

/// Balance side → «بد» / «بس» / «-».
String sideFa(dynamic s) => s == 'debit' ? 'بد' : (s == 'credit' ? 'بس' : '-');
