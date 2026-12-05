// v106: حساب ارزی طرف‌حساب — کل فاکتورها، تسویه‌شده و مانده به تفکیک ارز و جهت.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/settle_calc.dart';

StlDoc _doc(String t, int id, String party, String ccy, double total, {double paid = 0}) => StlDoc(
    t: t, id: id, party: party, ccy: ccy, rate: ccy == 'IRR' ? 1 : 600000, date: '2026-11-0$id',
    total4: stlQ4(total), book: 0, pre4: stlQ4(paid));

void main() {
  test('foreign invoices per currency and side; rial, loans and other parties are left out', () {
    final StlState st = StlState.build(<String, StlDoc>{
      for (final StlDoc d in <StlDoc>[
        _doc('purchase', 1, 'علی', 'USD', 1000, paid: 300),
        _doc('purchase', 2, 'علی', 'USD', 500),
        _doc('sale', 3, 'علی', 'AED', 200, paid: 200),
        _doc('purchase', 4, 'علی', 'IRR', 9000000),
        _doc('purchase', 5, 'رضا', 'USD', 700),
        StlDoc(t: 'loan', id: 0, uid: 'x', kind: 'given', party: 'علی', ccy: 'USD', rate: 1, date: '2026-11-01', total4: stlQ4(50), book: 0),
      ])
        d.key: d,
    }, const <Settlement>[], const []);
    final List<PartyCcyDebt> r = partyCcyDebts(st, 'علی');
    expect(r.length, 2);
    final PartyCcyDebt usd = r.firstWhere((PartyCcyDebt x) => x.ccy == 'USD');
    expect(usd.side, 'purchase');
    expect(usd.docs, 2);
    expect(usd.total4, stlQ4(1500));
    expect(usd.settled4, stlQ4(300));
    expect(usd.open4, stlQ4(1200));
    final PartyCcyDebt aed = r.firstWhere((PartyCcyDebt x) => x.ccy == 'AED');
    expect(aed.side, 'sale');
    expect(aed.open4, 0);
    expect(aed.settled4, stlQ4(200));
  });
}
