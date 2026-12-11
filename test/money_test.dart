import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/money.dart';

void main() {
  group('Money.parse', () {
    test('parses whole rupees and decimals into paise', () {
      expect(Money.parse('12'), 1200);
      expect(Money.parse('12.5'), 1250);
      expect(Money.parse('12.05'), 1205);
      expect(Money.parse('0.99'), 99);
    });

    test('ignores rupee symbol, commas and spaces', () {
      expect(Money.parse('₹ 1,25,000.50'), 12500050);
      expect(Money.parse(' 1,250 '), 125000);
    });

    test('rejects malformed input and more than two decimals', () {
      expect(Money.parse(''), isNull);
      expect(Money.parse('abc'), isNull);
      expect(Money.parse('1.234'), isNull);
      expect(Money.parse('1.2.3'), isNull);
      expect(Money.parse('.5'), isNull);
    });

    test('negative only when allowed', () {
      expect(Money.parse('-50'), isNull);
      expect(Money.parse('-50.25', allowNegative: true), -5025);
    });

    test('avoids floating-point error (0.1 + 0.2 style)', () {
      expect(Money.parse('0.10')! + Money.parse('0.20')!, 30);
      expect(Money.parse('19.99')! * 3, 5997);
    });
  });

  group('Money.toInput / format', () {
    test('round-trips through toInput', () {
      for (final v in [0, 1, 99, 100, 1250, 125050, -5025]) {
        expect(Money.parse(Money.toInput(v), allowNegative: true), v);
      }
      expect(Money.toInput(120000), '1200');
      expect(Money.toInput(125050), '1250.50');
    });

    test('formats in Indian grouping with rupee symbol', () {
      expect(Money.format(12500050), '₹1,25,000.50');
      expect(Money.formatOrDash(null), '—');
    });
  });

  group('Money.adjustByPercent', () {
    test('raises and lowers with rounding', () {
      expect(Money.adjustByPercent(10000, 5), 10500);
      expect(Money.adjustByPercent(10000, -2.5), 9750);
      expect(Money.adjustByPercent(4299, 10, roundTo: 100), 4700); // 47.289 -> ₹47
      expect(Money.adjustByPercent(4299, 10, roundTo: 500), 4500); // nearest ₹5
    });

    test('never goes negative', () {
      expect(Money.adjustByPercent(100, -100), 0);
    });
  });
}
