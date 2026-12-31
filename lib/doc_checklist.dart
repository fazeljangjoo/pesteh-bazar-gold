// v129 — «چک‌لیست خرید» و «چک‌لیست مدارک صادراتی»: تعریف گزینه‌ها (خالص، بدون UI و شبکه).
// کلید هر گزینه s<بخش>_<نام> است و روی سرور ذخیره می‌شود؛ کلیدهای موجود را عوض نکنید. «_price_» = فقط با دسترسی قیمت.
// گزینه‌ای که در خود فرم خرید/فروش یا «اطلاعات صادراتی» هست دوباره پرسیده نمی‌شود: از همان‌جا خوانده و فقط نمایش داده می‌شود (DclKind.auto).

enum DclKind { auto, text, note, number, date, check, choice }

class DclItem {
  final String key;
  final String label;
  final DclKind kind;
  final List<(String, String)> options; // choice: (مقدار، برچسب)
  final String? gate; // auto: قسمت فرم (StaffPerms.fieldShown)
  const DclItem(this.key, this.label, this.kind, {this.options = const <(String, String)>[], this.gate});

  bool get isPrice => key.contains('_price_');
}

class DclSection {
  final int no;
  final String title;
  final List<DclItem> items;
  const DclSection(this.no, this.title, this.items);

  String get signKey => 's${no}_sign';
  String get respKey => 's${no}_resp';
}

const List<(String, String)> _okNo = <(String, String)>[('ok', 'تأیید'), ('no', 'عدم تأیید')];

const List<DclSection> kPurchaseChecklist = <DclSection>[
  DclSection(1, 'باسکول', <DclItem>[
    DclItem('s1_load_no', 'شماره محموله', DclKind.text),
    DclItem('date', 'تاریخ ورود محموله', DclKind.auto, gate: 'purchase.base'),
    DclItem('seller', 'نام فروشنده', DclKind.auto, gate: 'purchase.seller'),
    DclItem('s1_seller_contact', 'اطلاعات تماس فروشنده', DclKind.text),
    DclItem('driver_name', 'نام راننده', DclKind.auto, gate: 'purchase.weigh'),
    DclItem('s1_driver_contact', 'اطلاعات تماس راننده', DclKind.text),
    DclItem('vehicle_plate', 'شماره پلاک خودرو', DclKind.auto, gate: 'purchase.weigh'),
    DclItem('net_weight', 'وزن خالص (کیلو)', DclKind.auto, gate: 'purchase.base'),
    DclItem('gross', 'وزن ناخالص (کیلو)', DclKind.auto, gate: 'purchase.base'),
    DclItem('weigh_ticket_no', 'شمارهٔ قبض باسکول', DclKind.auto, gate: 'purchase.weigh'),
    DclItem('s1_remit_slip', 'قبض حواله', DclKind.check),
    DclItem('s1_weigh_slip', 'قبض باسکول', DclKind.check),
    DclItem('s1_weight_match', 'تطابق با وزن اعلام‌شده', DclKind.choice, options: <(String, String)>[('yes', 'دارد'), ('no', 'ندارد')]),
    DclItem('s1_weight_diff', 'میزان تفاوت (کیلو)', DclKind.number),
  ]),
  DclSection(2, 'انبار', <DclItem>[
    DclItem('s2_uniform', 'بررسی یکنواختی بار', DclKind.choice, options: _okNo),
    DclItem('s2_packing', 'بررسی سلامت بسته‌بندی', DclKind.choice, options: _okNo),
    DclItem('s2_moisture', 'بررسی میزان رطوبت', DclKind.choice, options: _okNo),
    DclItem('s2_pest', 'بررسی عدم وجود آفت زنده یا مرده', DclKind.choice, options: _okNo),
    DclItem('s2_clean', 'بررسی تمیزی و خشکی محل انبارش', DclKind.choice, options: _okNo),
    DclItem('s2_location', 'محل انبارش (سالن، ردیف، پالت)', DclKind.text),
    DclItem('s2_form', 'ثبت اطلاعات در فرم انبار', DclKind.check),
    DclItem('s2_receipt', 'صدور قبض انبار', DclKind.check),
  ]),
  DclSection(3, 'واحد کنترل کیفیت', <DclItem>[
    DclItem('type_name', 'نوع پسته', DclKind.auto, gate: 'purchase.base'),
    DclItem('ounce', 'اونس', DclKind.auto, gate: 'purchase.quality'),
    DclItem('gram', 'گرم بار', DclKind.auto, gate: 'purchase.quality'),
    DclItem('pct_dombest', 'دهان‌بست ٪', DclKind.auto, gate: 'purchase.pct'),
    DclItem('pct_tuchin', 'توچین ٪', DclKind.auto, gate: 'purchase.pct'),
    DclItem('s3_grade', 'گرید', DclKind.text),
    DclItem('s3_form_kind', 'شکل پسته', DclKind.choice, options: <(String, String)>[('shell', 'پسته با پوست'), ('kernel', 'مغز')]),
    DclItem('s3_smell', 'بررسی بو', DclKind.choice, options: _okNo),
    DclItem('s3_moisture_ok', 'بررسی رطوبت', DclKind.choice, options: _okNo),
    DclItem('s3_natural_open', 'خندان طبیعی ٪', DclKind.number),
    DclItem('s3_mechanical', 'مکانیک ٪', DclKind.number),
    DclItem('s3_blank', 'پوک ٪', DclKind.number),
    DclItem('s3_moisture', 'رطوبت ٪', DclKind.number),
    DclItem('s3_impurity', 'ناخالصی ٪', DclKind.number),
    DclItem('s3_chaft', 'چفت ٪', DclKind.number), // دست‌نویس پایین فرم
    DclItem('s3_deformed', 'بدشکل ٪', DclKind.number), // دست‌نویس پایین فرم
    DclItem('s3_remit_match', 'بررسی تطابق با اطلاعات حواله', DclKind.choice, options: _okNo),
    DclItem('s3_form', 'ثبت اطلاعات در فرم واحد کنترل کیفیت', DclKind.check),
    DclItem('s3_sheet', 'صدور برگه آنالیز بار', DclKind.check),
    DclItem('s3_note', 'توضیحات', DclKind.note),
  ]),
  DclSection(4, 'مالی', <DclItem>[
    DclItem('s4_seller_fin', 'ثبت اطلاعات مالی فروشنده', DclKind.check),
    DclItem('s4_acc_form', 'ثبت اطلاعات در فرم حسابداری', DclKind.check),
    DclItem('s4_remit_amount', 'بررسی مغایرت با مبلغ حواله', DclKind.choice, options: _okNo),
    DclItem('s4_terms', 'شرایط خرید', DclKind.choice, options: <(String, String)>[('cash', 'نقدی'), ('credit', 'وعده')]),
    DclItem('s4_due', 'تاریخ سررسید پرداخت', DclKind.date),
    DclItem('s4_invoice', 'صدور فاکتور خرید', DclKind.check),
  ]),
];

const List<DclSection> kExportChecklist = <DclSection>[
  DclSection(1, 'مدارک بخش بازرگانی', <DclItem>[
    DclItem('s1_order_no', 'شماره سفارش', DclKind.text),
    DclItem('s1_order_date', 'تاریخ ثبت سفارش', DclKind.date),
    DclItem('buyer', 'نام خریدار', DclKind.auto, gate: 'sale.buyer'),
    DclItem('s1_country', 'کشور مقصد', DclKind.text),
    DclItem('s1_orderer', 'نام سفارش‌دهنده', DclKind.text),
    DclItem('s1_contact', 'اطلاعات تماس', DclKind.text),
    DclItem('incoterm', 'اینکوترمز مورد توافق', DclKind.auto),
    DclItem('s1_trade_card', 'مشخصات کارت بازرگانی', DclKind.text),
    DclItem('s1_price_fx_day', 'ارز روز', DclKind.number), // دست‌نویس بالای فرم
    DclItem('s1_proforma', 'پروفورما', DclKind.check),
    DclItem('s1_contract', 'قرارداد', DclKind.check),
    DclItem('s1_invoice', 'اینویس', DclKind.check),
    DclItem('s1_spec_list', 'لیست مشخصات محصول و کنترل کیفیت', DclKind.check),
    DclItem('s1_packing_list', 'پکینگ لیست', DclKind.check),
    DclItem('s1_label', 'لیبل', DclKind.check),
    DclItem('s1_cost_invoice', 'فاکتور مجموع هزینه‌ها', DclKind.check),
  ]),
  DclSection(2, 'مدارک واحد اونس', <DclItem>[
    DclItem('type_name', 'نوع پسته', DclKind.auto),
    DclItem('s2_ounce', 'اونس و تلورانس', DclKind.text),
    DclItem('s2_grade', 'گرید', DclKind.text),
    DclItem('s2_sheet_first', 'برگه آنالیز نمونه اولیه', DclKind.check),
    DclItem('s2_sheet_sent', 'برگه آنالیز نمونه محصول ارسالی', DclKind.check),
    DclItem('s2_sample', 'نمونه محصول نهایی و فیلم و عکس', DclKind.check),
    DclItem('s2_media', 'فیلم و عکس از مراحل و محصول نهایی', DclKind.check),
  ]),
  DclSection(3, 'مدارک پرداخت مشتری', <DclItem>[
    DclItem('s3_method', 'روش پرداخت (L/C، T.T، …)', DclKind.text),
    DclItem('s3_prepay_pct', 'درصد پیش‌پرداخت', DclKind.number),
    DclItem('s3_prepay_date', 'زمان پیش‌پرداخت', DclKind.date),
    DclItem('s3_settle_date', 'زمان تسویه', DclKind.date),
    DclItem('ccy_code', 'ارز مورد معامله', DclKind.auto),
    DclItem('s3_exchanger', 'صرافی کارگزار', DclKind.text),
    DclItem('s3_price_fx_proforma', 'بهای ارز در زمان پیش‌فاکتور', DclKind.number),
    DclItem('s3_price_fx_prepay', 'بهای ارز در زمان پیش‌پرداخت', DclKind.number),
    DclItem('s3_price_fx_final', 'بهای ارز در زمان پرداخت نهایی', DclKind.number),
    DclItem('s3_deposit', 'رسید واریز/واریزها', DclKind.check),
    DclItem('s3_acc_confirm', 'تأییدیه دریافت حسابداری شرکت', DclKind.check),
    DclItem('s3_exch_invoice', 'فاکتور کمیسیون صرافی', DclKind.check),
  ]),
  DclSection(4, 'مدارک لجستیک، انبار و گمرک', <DclItem>[
    DclItem('gross', 'تناژ ناخالص (کیلو)', DclKind.auto),
    DclItem('net_weight', 'تناژ خالص (کیلو)', DclKind.auto),
    DclItem('pkg_type', 'نوع بسته‌بندی', DclKind.auto),
    DclItem('s4_container', 'نوع کانتینر', DclKind.choice, options: <(String, String)>[('20', '۲۰ فوت'), ('40', '۴۰ فوت'), ('truck', 'کامیون')]),
    DclItem('s4_driver', 'نام راننده', DclKind.text),
    DclItem('s4_driver_contact', 'اطلاعات تماس راننده', DclKind.text),
    DclItem('s4_driver_nid', 'کد ملی راننده', DclKind.text),
    DclItem('s4_temp', 'دمای حمل', DclKind.text),
    DclItem('s4_load_place', 'محل بارگیری', DclKind.text),
    DclItem('s4_final_qc', 'نتیجه کنترل کیفیت نهایی', DclKind.text),
    DclItem('s4_unload_place', 'محل تخلیه', DclKind.text),
    DclItem('s4_load_date', 'تاریخ بارگیری (با ذکر تلورانس)', DclKind.text),
    DclItem('s4_delivery', 'مدت زمان تحویل (با ذکر تلورانس)', DclKind.text),
    DclItem('s4_carrier1', 'نوع حمل اولیه و مشخصات باربری', DclKind.text),
    DclItem('s4_carrier2', 'نوع حمل ثانویه و مشخصات باربری/کشتیرانی', DclKind.text),
    DclItem('s4_exit_slip', 'برگ خروج از انبار', DclKind.check),
    DclItem('s4_weigh_slip', 'برگ باسکول', DclKind.check),
    DclItem('s4_waybill', 'بارنامه', DclKind.check),
    DclItem('s4_land_ins', 'بیمه‌نامه زمینی', DclKind.check),
    DclItem('s4_origin_cert', 'گواهی مبدا', DclKind.check),
    DclItem('s4_handover', 'رسید تحویل از راننده/لاینر', DclKind.check),
    DclItem('s4_customs', 'اظهارنامه گمرک', DclKind.check),
    DclItem('s4_freight_inv', 'فاکتور باربری', DclKind.check),
    DclItem('s4_freight_paid', 'رسید پرداخت باربری', DclKind.check),
    DclItem('s4_sea_ins', 'بیمه‌نامه دریایی', DclKind.check),
    DclItem('s4_qc_form', 'فرم کنترل کیفیت نهایی', DclKind.check),
    DclItem('s4_switch_docs', 'مدارک تعویض مبدا / مالیات مرزی', DclKind.check),
    DclItem('s4_arrival', 'تأییدیه دریافت بار در مقصد', DclKind.check),
    DclItem('s4_clear_inv', 'فاکتور ترخیص‌کار', DclKind.check),
    DclItem('s4_clear_paid', 'رسید پرداخت ترخیص‌کار', DclKind.check),
    DclItem('s4_ship_rial_inv', 'فاکتور کشتیرانی ریالی', DclKind.check),
    DclItem('s4_ship_rial_paid', 'رسید پرداخت کشتیرانی ریالی', DclKind.check),
    DclItem('s4_ship_usd_inv', 'فاکتور کشتیرانی دلاری', DclKind.check),
    DclItem('s4_ship_usd_paid', 'رسید پرداخت کشتیرانی دلاری', DclKind.check),
  ]),
  DclSection(5, 'مدارک بهداشت و استانداردها', <DclItem>[
    DclItem('s5_aflatoxin', 'گواهی آفلاتوکسین', DclKind.check),
    DclItem('s5_pesticide', 'گواهی باقیمانده سموم', DclKind.check),
    DclItem('s5_standard', 'گواهی استاندارد', DclKind.check),
    DclItem('s5_health', 'گواهی بهداشت', DclKind.check),
    DclItem('s5_phyto', 'گواهی قرنطینه گیاهی', DclKind.check),
    DclItem('s5_fumigation', 'ضدعفونی کانتینر', DclKind.check),
    DclItem('s5_sgs', 'گواهی SGS', DclKind.check),
    DclItem('s5_other_cert', 'سایر گواهی‌ها', DclKind.text),
    DclItem('s5_other_docs', 'سایر مدارک', DclKind.note),
    DclItem('s5_sent_digital', 'ارسال مدارک دیجیتال به مشتری', DclKind.check),
    DclItem('s5_sent_physical', 'ارسال مدارک فیزیکی به مشتری', DclKind.check),
    DclItem('s5_send_inv', 'فاکتور هزینه‌های ارسال', DclKind.check),
    DclItem('s5_send_paid', 'رسید پرداخت هزینه‌های ارسال', DclKind.check),
  ]),
];

List<DclSection> checklistOf({required bool isSale}) => isSale ? kExportChecklist : kPurchaseChecklist;

/// (پرشده، کل) گزینه‌های قابل پرکردن؛ گزینه‌های خودکار شمرده نمی‌شوند.
(int, int) checklistProgress(List<DclItem> items, Map<String, String> values, {required bool canPrice}) {
  int done = 0, all = 0;
  for (final DclItem i in items) {
    if (i.kind == DclKind.auto || (i.isPrice && !canPrice)) continue;
    all++;
    if ((values[i.key] ?? '').isNotEmpty) done++;
  }
  return (done, all);
}
