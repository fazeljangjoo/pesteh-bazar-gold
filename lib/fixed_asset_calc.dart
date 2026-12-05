import 'utils.dart';

/// v108 — اموال غیرنقدی: ریاضی استهلاک (آینهٔ backend/api/fixed_assets.php) و جدول‌های گزارش.
/// خط مستقیم، ماهانه بر پایهٔ ماه شمسی:
///   مبنا = بها − اسقاط؛ n = ماه‌های شمسیِ کامل‌شده از ماه شروع (کامل) تا تاریخ (ماهِ تاریخ فقط اگر روز آخر ماه باشد)؛
///   انباشتهٔ برنامه = round(مبنا × min(n, عمر) / عمر) — بدون انباشت خطای گرد کردن. عمر ۰ = مستهلک نمی‌شود.
/// همهٔ مبالغ ریال صحیح‌اند (سرور هم ریال می‌دهد)؛ نمایش با `from: 'rial'`.

const Map<String, String> kFaCategoryFa = <String, String>{
  'building': 'ساختمان و زمین',
  'vehicle': 'وسایل نقلیه',
  'equipment': 'ماشین‌آلات و تجهیزات',
  'furniture': 'اثاثه و منصوبات',
  'other': 'سایر',
};
const Map<String, String> kFaStatusFa = <String, String>{'active': 'در استفاده', 'sold': 'فروخته‌شده', 'scrapped': 'کنارگذاشته‌شده'};
const Map<String, String> kFaPayerFa = <String, String>{'cash': 'صندوق', 'bank': 'بانک', 'credit': 'نسیه (طرف‌حساب)', 'none': 'بدون سند (قبلاً در دفاتر)'};
const Map<String, String> kFaPeriodFa = <String, String>{'month': 'ماهانه', 'year': 'سالانه', 'disposal': 'تا تاریخ فروش'};

String faCategoryFa(Object? c) => kFaCategoryFa['${c ?? ''}'] ?? '${c ?? ''}';
String faStatusFa(Object? s) => kFaStatusFa['${s ?? ''}'] ?? '${s ?? ''}';

int _i(Object? v) => v is num ? v.round() : (num.tryParse('${v ?? ''}')?.round() ?? 0);
DateTime? _d(Object? v) => DateTime.tryParse('${v ?? ''}');

/// Jalali month index (jy*12 + jm-1).
int faMonthIndex(DateTime d) {
  final List<int> j = gregorianToJalali(d.year, d.month, d.day);
  return j[0] * 12 + j[1] - 1;
}

/// True when [d] is the last day of its Jalali month.
bool faIsMonthEnd(DateTime d) {
  final DateTime n = DateTime(d.year, d.month, d.day + 1);
  return gregorianToJalali(n.year, n.month, n.day)[2] == 1;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Completed Jalali months of depreciation from [start] (its month counts in full) through [to].
int faMonths(DateTime start, DateTime to) {
  if (_day(to).isBefore(_day(start))) return 0;
  final int n = faMonthIndex(to) - faMonthIndex(start) + (faIsMonthEnd(to) ? 1 : 0);
  return n < 0 ? 0 : n;
}

/// Scheduled accumulated depreciation after [n] months (integer rial, round half up, capped at cost − salvage).
int faSchedAccum(int cost, int salvage, int life, int n) {
  final int base = cost - salvage > 0 ? cost - salvage : 0;
  if (life <= 0 || n <= 0 || base == 0) return 0;
  if (n >= life) return base;
  return (base * n * 2 + life) ~/ (life * 2);
}

/// Monthly straight-line amount (display only; the schedule uses [faSchedAccum]).
int faMonthly(int cost, int salvage, int life) => life <= 0 ? 0 : ((cost - salvage > 0 ? cost - salvage : 0) * 2 + life) ~/ (life * 2);

/// [bookValue, gain, loss] of a sale/disposal.
List<int> faDisposalResult(int cost, int accum, int proceeds) {
  final int bv = cost - accum;
  return <int>[bv, proceeds > bv ? proceeds - bv : 0, bv > proceeds ? bv - proceeds : 0];
}

/// Last Gregorian day of Jalali year [jy].
DateTime faJYearEnd(int jy) => jalaliToGregorian(jy + 1, 1, 1).subtract(const Duration(days: 1));

/// Last Gregorian day of the Jalali month containing [d].
DateTime faJMonthEnd(DateTime d) {
  final List<int> j = gregorianToJalali(d.year, d.month, d.day);
  return jalaliToGregorian(j[0], j[1], daysInJalaliMonth(j[0], j[1]));
}

/// One row of the yearly depreciation schedule.
class FaScheduleRow {
  final int jy;
  final int months;
  final int dep;
  final int accum;
  final int bookValue;
  const FaScheduleRow(this.jy, this.months, this.dep, this.accum, this.bookValue);
}

/// Yearly schedule (Jalali years) from the start year until fully depreciated (plan, not what is booked).
List<FaScheduleRow> faSchedule({required int cost, required int salvage, required int life, required DateTime start}) {
  final List<FaScheduleRow> out = <FaScheduleRow>[];
  if (life <= 0 || cost <= 0) return out;
  int jy = gregorianToJalali(start.year, start.month, start.day)[0];
  int prevN = 0;
  int prevAcc = 0;
  for (int guard = 0; guard < 120; guard++, jy++) {
    int n = faMonths(start, faJYearEnd(jy));
    if (n > life) n = life;
    final int acc = faSchedAccum(cost, salvage, life, n);
    out.add(FaScheduleRow(jy, n - prevN, acc - prevAcc, acc, cost - acc));
    prevN = n;
    prevAcc = acc;
    if (n >= life) break;
  }
  return out;
}

/// Asset as returned by `fixed_assets.list|get` (amount keys are absent for staff without price access).
class FixedAsset {
  final Map<String, dynamic> raw;
  FixedAsset(this.raw);

  int get id => _i(raw['id']);
  String get uid => '${raw['uid'] ?? ''}';
  String get name => '${raw['name'] ?? ''}';
  String get category => '${raw['category'] ?? 'equipment'}';
  String get tagNo => '${raw['tag_no'] ?? ''}';
  String get status => '${raw['status'] ?? 'active'}';
  bool get active => status == 'active';
  DateTime? get purchaseDate => _d(raw['purchase_date']);
  DateTime? get depStart => _d(raw['dep_start']) ?? purchaseDate;
  DateTime? get disposalDate => _d(raw['disposal_date']);
  int get lifeMonths => _i(raw['life_months']);
  bool get hasMoney => raw.containsKey('cost_rial');
  int get cost => _i(raw['cost_rial']);
  int get salvage => _i(raw['salvage_rial']);
  int get priorDep => _i(raw['prior_dep_rial']);
  int get disposalAmount => _i(raw['disposal_rial']);
  int get bookedDep => _i(raw['booked_dep_rial']);
  int get bookValue => _i(raw['book_value_rial']);
  int get due => _i(raw['due_rial']);
  int get monthly => _i(raw['monthly_rial']);

  List<FaScheduleRow> schedule() {
    final DateTime? s = depStart;
    return s == null ? const <FaScheduleRow>[] : faSchedule(cost: cost, salvage: salvage, life: lifeMonths, start: s);
  }
}

String _lifeFa(int m) {
  if (m <= 0) return 'مستهلک نمی‌شود';
  if (m % 12 == 0) return '${faNum(m ~/ 12, dec: 0)} سال';
  return '${faNum(m, dec: 0)} ماه';
}

String faLifeFa(int months) => _lifeFa(months);

/// Table form of the register / book-value report, shared by screen, PDF and Excel. [money] formats integer rial.
class FaReportTable {
  static List<String> headers(String unit, {bool withMoney = true}) => <String>[
        'ردیف',
        'نام دارایی',
        'دسته',
        'شماره اموال',
        'تاریخ خرید',
        'عمر مفید',
        'وضعیت',
        if (withMoney) ...<String>['بهای تمام‌شده ($unit)', 'استهلاک ماهانه ($unit)', 'استهلاک انباشته ($unit)', 'ارزش دفتری ($unit)'],
      ];

  static List<List<String>> rows(List<FixedAsset> items, String Function(num rial) money, {bool withMoney = true}) {
    final List<List<String>> out = <List<String>>[];
    int c = 0, acc = 0, bv = 0;
    for (int i = 0; i < items.length; i++) {
      final FixedAsset a = items[i];
      out.add(<String>[
        faNum(i + 1, dec: 0),
        a.name,
        faCategoryFa(a.category),
        a.tagNo,
        a.purchaseDate == null ? '' : jalaliDateFromDt(a.purchaseDate!),
        _lifeFa(a.lifeMonths),
        faStatusFa(a.status),
        if (withMoney) ...<String>[money(a.cost), money(a.monthly), money(a.bookedDep), a.active ? money(a.bookValue) : '-'],
      ]);
      if (a.active) {
        c += a.cost;
        acc += a.bookedDep;
        bv += a.bookValue;
      }
    }
    if (withMoney && items.isNotEmpty) out.add(<String>['', 'جمع دارایی‌های در استفاده', '', '', '', '', '', money(c), '', money(acc), money(bv)]);
    return out;
  }
}

/// Table form of one asset's yearly schedule.
class FaScheduleTable {
  static List<String> headers(String unit) => <String>['سال', 'ماه‌های استهلاک', 'استهلاک سال ($unit)', 'استهلاک انباشته پایان سال ($unit)', 'ارزش دفتری پایان سال ($unit)'];

  static List<List<String>> rows(List<FaScheduleRow> s, String Function(num rial) money) => <List<String>>[
        for (final FaScheduleRow r in s) <String>[toFaDigits('${r.jy}'), faNum(r.months, dec: 0), money(r.dep), money(r.accum), money(r.bookValue)],
      ];
}
