import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/billing_calc.dart';
import 'package:sunrise/providers/pos_cart.dart';

const _soap = PricedProduct(
  id: 'p1',
  code: 'P001',
  name: 'Soap',
  unit: 'Piece',
  sellingRatePaise: 4000,
  wholesaleRatePaise: 3500,
  minSellingRatePaise: 3400,
  active: true,
);
const _oil = PricedProduct(
  id: 'p2',
  code: 'P002',
  name: 'Oil',
  unit: 'Litre',
  sellingRatePaise: 0,
  wholesaleRatePaise: 0,
  active: true,
);
PricedProduct? _find(String id) => {'p1': _soap, 'p2': _oil}[id];
const _salesman = PricingRules(isAdmin: false, maxDiscountPercent: 10);

void main() {
  test('tapping a product twice adds one more, stepping down to zero removes it', () {
    final cart = PosCart()..add('p1')..add('p1');
    expect(cart.qtyOf('p1'), 2);
    cart.step('p1', -1);
    expect(cart.qtyOf('p1'), 1);
    cart.step('p1', -1);
    expect(cart.hasLines, isFalse);
  });

  test('prices with the shop price list and the salesman rules', () {
    final cart = PosCart()..add('p1')..add('p1');
    expect(priceCart(cart.lines, _find, RateType.selling, _salesman).totals.grandTotalPaise, 8000);
    expect(priceCart(cart.lines, _find, RateType.wholesale, _salesman).totals.grandTotalPaise, 7000);

    // 20% would go below the ₹34 minimum selling rate (and past the 10% limit).
    cart.update('p1', qty: 2, discountPercent: 20);
    final bill = priceCart(cart.lines, _find, RateType.selling, _salesman);
    expect(bill.ok, isFalse);
    expect(bill.firstError, isNotNull);

    cart.update('p1', qty: 2, discountPercent: 5, ratePaise: 1000);
    expect(cart.lines.single.input(admin: false).ratePaise, isNull, reason: 'salesmen cannot set a rate');
    final adminBill = priceCart(cart.lines, _find, RateType.selling, const PricingRules(isAdmin: true, maxDiscountPercent: 10));
    expect(adminBill.totals.grandTotalPaise, 1900);
  });

  test('a product without a price or one that disappeared blocks the bill', () {
    final cart = PosCart()..add('p2');
    expect(priceCart(cart.lines, _find, RateType.selling, _salesman).ok, isFalse);
    final gone = PosCart()..add('zz');
    expect(priceCart(gone.lines, _find, RateType.selling, _salesman).firstError, contains('no longer available'));
  });

  test('a different user signing in starts with an empty cart', () {
    final cart = PosCart()..bind('u1');
    cart
      ..setShop('c1')
      ..add('p1');
    cart.bind('u1');
    expect(cart.hasLines, isTrue);
    cart.bind('u2');
    expect(cart.hasLines, isFalse);
    expect(cart.customerId, isNull);
  });
}
