// v98: سررسید فاکتور (نشستن پرداخت روی قدیمی‌ترین سررسید)، پیشنهاد نزدیک‌ترین نام، شناسهٔ ثابت برنامه و برگشت مانده با نرخ جدید.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/doc_schedule.dart';
import 'package:pesteh_bazar/payment_batches_ui.dart' show nearestNames;
import 'package:pesteh_bazar/settle_calc.dart' show StlDoc;
import 'package:pesteh_bazar/xch_calc.dart';

SchedPay _pay(String date, double amount, {String? legacy}) =>
    SchedPay(date: date, q4: (amount * 10000).round(), source: legacy == null ? 'stl' : 'legacy', title: 'پ', legacy: legacy);

void main() {
  test('70M due on the 10th, 50M paid ⇒ 20M left on the same due; next payment closes it then moves on', () {
    const List<SchedItem> items = <SchedItem>[
      SchedItem(id: 'b', date: '2026-12-20', amount: 30000000),
      SchedItem(id: 'a', date: '2026-12-10', amount: 70000000),
    ];
    var (List<SchedItemState> st, List<SchedPiece> over) = schedAttach(items, <SchedPay>[_pay('2026-12-09', 50000000)]);
    expect(st.first.item.id, 'a');
    expect(st.first.open4, 20000000 * 10000);
    expect(st[1].open4, 30000000 * 10000, reason: 'later dues stay untouched (v97 dropped them)');
    expect(over, isEmpty);

    (st, over) = schedAttach(items, <SchedPay>[_pay('2026-12-09', 50000000), _pay('2026-12-15', 30000000)]);
    expect(st[0].open4, 0);
    expect(st[0].pieces.length, 2, reason: 'both payments are shown on the first due');
    expect(st[1].pieces.single.q4, 10000000 * 10000, reason: 'the second payment is shown on both dues');
    expect(st[1].open4, 20000000 * 10000);
  });

  test('paid legacy row sits on its own migrated due first; overflow is kept apart', () {
    const List<SchedItem> items = <SchedItem>[
      SchedItem(id: 'x', date: '2026-01-01', amount: 100),
      SchedItem(id: 'y', date: '2026-02-01', amount: 100, legacy: 'credit_inst:7'),
    ];
    final (List<SchedItemState> st, List<SchedPiece> over) =
        schedAttach(items, <SchedPay>[_pay('2026-01-20', 100, legacy: 'credit_inst:7'), _pay('2026-03-01', 150)]);
    expect(st[1].pieces.first.pay.legacy, 'credit_inst:7');
    expect(st[0].open4, 0);
    expect(st[1].open4, 0);
    expect(over.single.q4, 50 * 10000);
  });

  test('schedule uid matches the server (pb_stl_sched_uid)', () {
    expect(schedUid('purchase', 888), '22f0b994-2f70-4cfe-a08d-3c98a2541bd3');
    expect(schedUid('sale', 888), isNot(schedUid('purchase', 888)));
  });

  test('nearest party names: exact, prefix, contains, then small typos', () {
    const List<String> names = <String>['محمد رضایی', 'علی رضایی', 'شرکت پسته طلایی', 'رضا محمدی'];
    expect(nearestNames('رضایی', names), containsAll(<String>['محمد رضایی', 'علی رضایی']));
    expect(nearestNames('علی رضائی', names).first, 'علی رضایی'); // ئ/ی typo
    expect(nearestNames('پسته', names), <String>['شرکت پسته طلایی']);
    expect(nearestNames('', names), isEmpty);
  });

  group('v99: payment lands on the nearest due across invoices', () {
    StlDoc doc(int id, String date) =>
        StlDoc(t: 'purchase', id: id, party: 'ف', ccy: 'IRR', rate: 1, date: date, total4: 0, book: 0);
    DueSlot slot(StlDoc d, String date, int amount) => DueSlot(d, date, 'i$date', amount * 10000);
    final StlDoc a = doc(1, '2026-01-01'), b = doc(2, '2026-02-01'), c = doc(3, '2026-02-01');

    test('nearest due date first, even if it belongs to a newer purchase; a due three months away is left alone', () {
      final List<DueSlot> s = <DueSlot>[slot(a, '2026-06-01', 100), slot(b, '2026-03-01', 70)];
      final DueAlloc r = dueAllocate(s, 50 * 10000);
      expect(r.tie, isNull);
      expect(r.alloc, <(String, int)>[('p2', 50 * 10000)]);
    });

    test('overflow moves on to the next due', () {
      final DueAlloc r = dueAllocate(<DueSlot>[slot(a, '2026-06-01', 100), slot(b, '2026-03-01', 70)], 100 * 10000);
      expect(r.alloc, <(String, int)>[('p2', 70 * 10000), ('p1', 30 * 10000)]);
    });

    test('same due date ⇒ older pistachio purchase first', () {
      final DueAlloc r = dueAllocate(<DueSlot>[slot(b, '2026-03-01', 70), slot(a, '2026-03-01', 70)], 50 * 10000);
      expect(r.tie, isNull);
      expect(r.alloc, <(String, int)>[('p1', 50 * 10000)]);
    });

    test('same due date and same purchase date ⇒ the accountant chooses; covering both needs no choice', () {
      final List<DueSlot> s = <DueSlot>[slot(b, '2026-03-01', 70), slot(c, '2026-03-01', 40)];
      final DueAlloc ask = dueAllocate(s, 50 * 10000);
      expect(ask.tie!.map((DueSlot x) => x.docKey).toSet(), <String>{'p2', 'p3'});
      final DueAlloc picked = dueAllocate(s, 50 * 10000, first: <String>['p3']);
      expect(picked.tie, isNull);
      expect(picked.alloc, <(String, int)>[('p3', 40 * 10000), ('p2', 10 * 10000)]);
      expect(dueAllocate(s, 110 * 10000).tie, isNull);
    });
  });

  test('rate-back of a 20M remainder (250,000 ⇒ 270,000) matches the server numbers', () {
    final XchRun run = xchRun(<XchMove>[
      XchMove.fromRow(<String, dynamic>{'uid': 'a', 'kind': 'we_paid_xch', 'exchanger': 'ص', 'ccy': 'AED', 'amount_ccy': 1000,
          'pay_ccy': 'IRR', 'pay_amount': 240000000, 'date': '2026-11-01'}),
      XchMove.fromRow(<String, dynamic>{'uid': 'b', 'kind': 'xch_adjust', 'exchanger': 'ص', 'ccy': 'AED', 'pay_ccy': 'IRR',
          'pay_amount': 20000000, 'doc_rate': 250000, 'pay_rate': 270000, 'date': '2026-11-20'}),
    ]);
    final XchResult r = run.results[1];
    expect(r.dq4, -59259);
    expect(r.db, -1422216);
    expect(r.realized, r.db);
  });
}
