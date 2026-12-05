import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/fixed_asset_calc.dart';
import 'package:pesteh_bazar/utils.dart';

/// v108 — ریاضی استهلاک اموال غیرنقدی. اعداد با backend/api/fixed_assets_selftest.php یکی‌اند.
void main() {
  DateTime j(int y, int m, int d) => jalaliToGregorian(y, m, d);

  test('jalali anchors and month ends', () {
    expect(j(1405, 1, 1), DateTime(2026, 3, 21));
    expect(j(1405, 1, 31), DateTime(2026, 4, 20));
    expect(faIsMonthEnd(j(1405, 1, 31)), isTrue);
    expect(faIsMonthEnd(j(1405, 1, 30)), isFalse);
    expect(faIsMonthEnd(j(1405, 7, 30)), isTrue);
    expect(faIsMonthEnd(faJYearEnd(1405)), isTrue);
    expect(faJMonthEnd(j(1405, 2, 10)), j(1405, 2, 31));
  });

  test('completed Jalali months', () {
    expect(faMonths(j(1405, 1, 1), j(1405, 1, 30)), 0);
    expect(faMonths(j(1405, 1, 1), j(1405, 1, 31)), 1);
    expect(faMonths(j(1405, 1, 15), j(1405, 1, 31)), 1, reason: 'start month counts in full');
    expect(faMonths(j(1405, 1, 1), faJYearEnd(1405)), 12);
    expect(faMonths(j(1405, 7, 10), j(1406, 2, 15)), 7);
    expect(faMonths(j(1405, 5, 1), j(1405, 4, 31)), 0);
  });

  test('straight line, rounding without drift, cap, land', () {
    expect(faSchedAccum(120000000, 0, 60, 12), 24000000);
    expect(faSchedAccum(100000000, 1, 7, 3), 42857142);
    expect(<int>[faSchedAccum(10, 0, 4, 1), faSchedAccum(10, 0, 4, 2), faSchedAccum(10, 0, 4, 3)], <int>[3, 5, 8]);
    expect(faSchedAccum(50000000, 5000000, 36, 36), 45000000);
    expect(faSchedAccum(50000000, 5000000, 36, 80), 45000000);
    expect(faSchedAccum(50000000, 0, 0, 10), 0);
    expect(faMonthly(900000000, 90000000, 72), 11250000);
  });

  test('disposal gain and loss', () {
    expect(faDisposalResult(120000000, 30000000, 100000000), <int>[90000000, 10000000, 0]);
    expect(faDisposalResult(120000000, 30000000, 70000000), <int>[90000000, 0, 20000000]);
    expect(faDisposalResult(900000000, 225000000, 500000000), <int>[675000000, 0, 175000000]);
  });

  test('yearly schedule: van bought mid-year 1404, 72 months', () {
    final List<FaScheduleRow> s = faSchedule(cost: 900000000, salvage: 90000000, life: 72, start: j(1404, 7, 10));
    expect(s.first.jy, 1404);
    expect(s.first.months, 6); // Mehr..Esfand
    expect(s.first.dep, 67500000);
    expect(s[1].accum, 202500000); // = server run for 1405 (catch-up of 18 months)
    expect(s.last.accum, 810000000);
    expect(s.last.bookValue, 90000000); // salvage stays
    expect(s.fold<int>(0, (int a, FaScheduleRow r) => a + r.months), 72);
    expect(s.fold<int>(0, (int a, FaScheduleRow r) => a + r.dep), 810000000);
    expect(s.length, 7); // 1404..1410
  });

  test('schedule of an odd amount sums exactly to the depreciable base', () {
    final List<FaScheduleRow> s = faSchedule(cost: 100000001, salvage: 0, life: 7, start: j(1405, 3, 20));
    expect(s.fold<int>(0, (int a, FaScheduleRow r) => a + r.dep), 100000001);
    expect(faSchedule(cost: 5000000000, salvage: 0, life: 0, start: j(1400, 1, 1)), isEmpty);
  });

  test('report tables (no amounts for staff without price access)', () {
    final List<FixedAsset> items = <FixedAsset>[
      FixedAsset(<String, dynamic>{'id': 1, 'name': 'وانت', 'category': 'vehicle', 'purchase_date': '2025-10-02', 'life_months': 72, 'status': 'active',
        'cost_rial': 900000000, 'monthly_rial': 11250000, 'booked_dep_rial': 202500000, 'book_value_rial': 697500000}),
      FixedAsset(<String, dynamic>{'id': 2, 'name': 'سورتینگ', 'category': 'equipment', 'purchase_date': '2026-03-21', 'life_months': 60, 'status': 'sold',
        'cost_rial': 120000000, 'monthly_rial': 2000000, 'booked_dep_rial': 28000000, 'book_value_rial': 0}),
    ];
    String m(num v) => '$v';
    final List<List<String>> r = FaReportTable.rows(items, m);
    expect(r.length, 3);
    expect(r[0][2], 'وسایل نقلیه');
    expect(r[1][6], 'فروخته‌شده');
    expect(r[1].last, '-');
    expect(r.last.sublist(7), <String>['900000000', '', '202500000', '697500000']);
    expect(FaReportTable.headers('تومان').last, 'ارزش دفتری (تومان)');
    final List<FixedAsset> noMoney = <FixedAsset>[FixedAsset(<String, dynamic>{'id': 1, 'name': 'وانت', 'category': 'vehicle', 'life_months': 72, 'status': 'active'})];
    expect(noMoney.first.hasMoney, isFalse);
    expect(FaReportTable.rows(noMoney, m, withMoney: false).single.length, FaReportTable.headers('ریال', withMoney: false).length);
    expect(faLifeFa(60), '${toFaDigits('5')} سال');
    expect(faLifeFa(0), 'مستهلک نمی‌شود');
  });
}
