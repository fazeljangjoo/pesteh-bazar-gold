// v110: آزمون محاسبهٔ بهای تمام‌شده با دلال/کمیسیون و کارگری/حمل (آینهٔ broker_v110_selftest.php سرور).
import 'package:flutter_test/flutter_test.dart';
import 'package:pesteh_bazar/broker_cost_calc.dart';
import 'package:pesteh_bazar/utils.dart' show purchaseExtraPerKg, saleExtraCosts;

void main() {
  group('brokerCalc', () {
    test('per_kg / percent / fixed', () {
      expect(brokerCalc('per_kg', 1000, 1000, 100000), 1000000);
      expect(brokerCalc('percent', 1, 200, 150000), 300000);
      expect(brokerCalc('fixed', 250000, 200, 150000), 250000);
    });
  });

  group('lot cost per kg', () {
    final Map<String, dynamic> lotA = <String, dynamic>{
      'is_mix': 0, 'price': 100000, 'net_weight': 1000, 'labor_cost': 2000000, 'transport_cost': 3000000,
      'broker_name': 'احمد', 'broker_basis': 'per_kg', 'broker_value': 1000, 'broker_amount': 1000000, 'broker_payer': 'us',
    };
    test('purchase lot = price + (commission + labor + transport) / kg', () {
      expect(BrokerCost.lotCostPerKg(lotA), 106000);
      expect(BrokerCost.purchasePreview(price: 100000, net: 1000, labor: 2000000, transport: 3000000, commissionPerKg: 1000), 106000);
    });
    test('counterparty-paid commission is not our cost', () {
      expect(BrokerCost.lotCostPerKg(<String, dynamic>{...lotA, 'broker_payer': 'counterparty'}), 105000);
    });
    test('blend/processing lots keep stored price; consigned is unknown', () {
      expect(BrokerCost.lotCostPerKg(<String, dynamic>{...lotA, 'is_mix': 1, 'price': 95600}), 95600);
      expect(BrokerCost.lotCostPerKg(<String, dynamic>{...lotA, 'is_mix': 2, 'price': 90000}), 90000);
      expect(BrokerCost.lotCostPerKg(<String, dynamic>{...lotA, 'is_mix': 3}), isNull);
    });
    test('blend of 300 kg A + 200 kg B at 80,000 = 95,600', () {
      final double a = BrokerCost.lotCostPerKg(lotA)!;
      expect((300 * a + 200 * 80000) / 500, 95600);
    });
    test('local report helper includes our purchase commission', () {
      final Map<String, dynamic> item = <String, dynamic>{
        'p_net_weight': 1000, 'p_labor_cost': 2000000, 'p_transport_cost': 3000000, 'p_broker_amount': '1000000', 'p_broker_payer': 'us',
      };
      expect(purchaseExtraPerKg(item), 6000);
      expect(purchaseExtraPerKg(<String, dynamic>{...item, 'p_broker_payer': 'counterparty'}), 5000);
      expect(purchaseExtraPerKg(<String, dynamic>{'p_net_weight': 1000, 'p_labor_cost': 2000000, 'p_transport_cost': 3000000}), 5000);
    });
  });

  group('sale breakdown', () {
    test('200 kg at 150,000 with commission 500/kg, labor 400k, transport 600k', () {
      final SaleCostBreakdown b = SaleCostBreakdown.compute(
          kg: 200, lotCostPerKg: 106000, salePricePerKg: 150000, commissionPerKg: 500, labor: 400000, transport: 600000);
      expect(b.laborTransportPerKg, 5000);
      expect(b.totalCostPerKg, 111500);
      expect(b.profitPerKg, 38500);
      expect(b.totalProfit, 7700000);
      expect(b.known, isTrue);
    });
    test('unknown lot cost ⇒ no profit', () {
      final SaleCostBreakdown b = SaleCostBreakdown.compute(kg: 10, lotCostPerKg: null, salePricePerKg: 1);
      expect(b.known, isFalse);
      expect(b.profitPerKg, isNull);
    });
    test('saleExtraCosts includes our sale commission', () {
      expect(saleExtraCosts(<String, dynamic>{'labor_cost': 400000, 'transport_cost': 600000, 'broker_amount': 100000.0, 'broker_payer': 'us'}), 1100000);
      expect(saleExtraCosts(<String, dynamic>{'labor_cost': 400000, 'transport_cost': 600000}), 1000000);
    });
  });

  group('form columns and payload', () {
    test('localCols computes amount like the server', () {
      final Map<String, dynamic> c = BrokerCost.localCols(<String, dynamic>{'broker_name': ' رضا ', 'broker_value': 500}, 200, 150000);
      expect(c['broker_name'], 'رضا');
      expect(c['broker_basis'], 'per_kg');
      expect(c['broker_payer'], 'us');
      expect(c['broker_amount'], 100000);
      expect(BrokerCost.perKgOf(<String, dynamic>{...c, 'net_weight': 200}), 500);
      expect(BrokerCost.payload(c), <String, dynamic>{'broker_name': 'رضا', 'broker_basis': 'per_kg', 'broker_value': 500.0, 'broker_payer': 'us'});
    });
    test('empty name clears broker', () {
      final Map<String, dynamic> c = BrokerCost.localCols(<String, dynamic>{'broker_name': ''}, 200, 150000);
      expect(c.values.every((Object? v) => v == null), isTrue);
      expect(BrokerCost.payload(c), <String, dynamic>{'broker_name': ''});
    });
    test('perKgOf for percent basis = amount / kg', () {
      expect(BrokerCost.perKgOf(<String, dynamic>{'broker_payer': 'us', 'broker_basis': 'percent', 'broker_amount': 300000, 'net_weight': 200}), 1500);
    });
  });
}
