import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/amount_words.dart';
import 'package:sunrise/core/billing_calc.dart';

/// Runs the same vectors as functions/test/calc.test.ts so the live preview in
/// the app always agrees with the server.
void main() {
  final v = jsonDecode(File('test/billing_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final products = {
    for (final e in (v['products'] as Map<String, dynamic>).entries)
      e.key: PricedProduct(
        id: e.value['id'],
        code: e.value['code'],
        name: e.value['name'],
        unit: e.value['unit'],
        sellingRatePaise: e.value['sellingRatePaise'],
        wholesaleRatePaise: e.value['wholesaleRatePaise'],
        minSellingRatePaise: e.value['minSellingRatePaise'],
        active: e.value['active'],
      ),
  };

  group('computeLine', () {
    for (final c in (v['lines'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final p = products[c['product']]!;
        final i = c['input'] as Map<String, dynamic>;
        final r = c['rules'] as Map<String, dynamic>;
        final input = LineInput(
          productId: p.id,
          qty: i['qty'] as num,
          discountPercent: i['discountPercent'] as num? ?? 0,
          ratePaise: i['ratePaise'] as int?,
        );
        final rules = PricingRules(
          isAdmin: r['isAdmin'] as bool,
          maxDiscountPercent: r['maxDiscountPercent'] as num,
          allowInactive: {...?(r['allowInactive'] as List?)?.cast<String>()},
        );
        final rateType = RateType.fromName(c['rateType'] as String);
        if (c['error'] != null) {
          expect(
            () => computeLine(p, input, rateType, rules),
            throwsA(isA<CalcError>().having((e) => e.message, 'message', contains(c['error']))),
          );
        } else {
          final line = computeLine(p, input, rateType, rules);
          expect(line.toMap(), {'productId': p.id, 'code': p.code, 'name': p.name, 'unit': p.unit, ...c['expect']});
        }
      });
    }
  });

  group('computeTotals', () {
    for (final c in (v['totals'] as List).cast<Map<String, dynamic>>()) {
      test(c['name'], () {
        final lines = [for (final l in (c['lines'] as List)) (grossPaise: l[0] as int, discountPaise: l[1] as int)];
        Totals run() => computeTotals(lines,
            extraDiscountPaise: c['extraDiscountPaise'] as int, additionalChargesPaise: c['additionalChargesPaise'] as int);
        if (c['error'] != null) {
          expect(run, throwsA(isA<CalcError>().having((e) => e.message, 'message', contains(c['error']))));
        } else {
          expect(run().toMap(), c['expect']);
        }
      });
    }
  });

  test('paymentStatus', () {
    for (final c in (v['paymentStatus'] as List)) {
      expect(paymentStatus(c['grand'], c['paid']).name, c['expect']);
    }
  });

  test('financialYear (IST, April start)', () {
    for (final c in (v['financialYear'] as List)) {
      expect(financialYear(DateTime.parse(c['utc'])), c['expect'], reason: c['utc']);
    }
  });

  test('documentNumber', () {
    for (final c in (v['documentNumber'] as List)) {
      expect(documentNumber(c['prefix'], c['fy'], c['seq']), c['expect']);
    }
  });

  group('maxDiscountFor', () {
    final bolt = products['bolt']!; // 12.50, min 10.00 -> 20% floor
    test('global limit when lower than the floor', () {
      expect(maxDiscountFor(bolt, 1250, const PricingRules(isAdmin: false, maxDiscountPercent: 10)), 10);
    });
    test('minimum-rate floor when lower than the limit', () {
      expect(maxDiscountFor(bolt, 1250, const PricingRules(isAdmin: false, maxDiscountPercent: 25)), 20);
    });
    test('admin is unlimited', () {
      expect(maxDiscountFor(bolt, 1250, const PricingRules(isAdmin: true, maxDiscountPercent: 0)), 100);
    });
  });

  group('amountInWords', () {
    test('rupees and paise', () {
      expect(amountInWords(125050), 'Rupees One Thousand Two Hundred Fifty and Fifty Paise Only');
    });
    test('lakh and crore', () {
      expect(amountInWords(1234567800), 'Rupees One Crore Twenty Three Lakh Forty Five Thousand Six Hundred Seventy Eight Only');
      expect(amountInWords(10000000), 'Rupees One Lakh Only');
    });
    test('zero and small', () {
      expect(amountInWords(0), 'Rupees Zero Only');
      expect(amountInWords(5), 'Rupees Zero and Five Paise Only');
      expect(amountInWords(1900), 'Rupees Nineteen Only');
    });
  });
}
