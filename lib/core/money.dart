import 'package:intl/intl.dart';

/// All money in the app is stored and calculated as integer **paise**
/// (1 rupee = 100 paise) so billing totals never suffer floating-point drift.
abstract final class Money {
  static final _currency = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  static final _amount = RegExp(r'^(-)?(\d+)(?:\.(\d{1,2}))?$');

  /// 125050 -> "₹1,250.50"
  static String format(int paise) => _currency.format(paise / 100);

  /// Formats a nullable amount, showing [fallback] when absent.
  static String formatOrDash(int? paise, {String fallback = '—'}) =>
      paise == null ? fallback : format(paise);

  /// Parses user input such as "1,250.5" or "₹ 12" into paise.
  /// Returns null for empty or malformed input, or more than 2 decimals.
  static int? parse(String input, {bool allowNegative = false}) {
    final cleaned = input.replaceAll(RegExp(r'[₹,\s]'), '');
    final m = _amount.firstMatch(cleaned);
    if (m == null) return null;
    if (m.group(1) != null && !allowNegative) return null;
    final whole = int.parse(m.group(2)!);
    final frac = int.parse((m.group(3) ?? '').padRight(2, '0'));
    final value = whole * 100 + frac;
    return m.group(1) != null ? -value : value;
  }

  /// 125050 -> "1250.50", 120000 -> "1200" (for pre-filling text fields).
  static String toInput(int paise) {
    final sign = paise < 0 ? '-' : '';
    final abs = paise.abs();
    final whole = abs ~/ 100;
    final frac = abs % 100;
    return frac == 0 ? '$sign$whole' : '$sign$whole.${frac.toString().padLeft(2, '0')}';
  }

  /// Applies a percentage change (e.g. 5 or -2.5) and rounds to the nearest
  /// [roundTo] paise (100 = nearest rupee).
  static int adjustByPercent(int paise, double percent, {int roundTo = 1}) {
    final raw = paise * (100 + percent) / 100;
    final rounded = (raw / roundTo).round() * roundTo;
    return rounded < 0 ? 0 : rounded;
  }
}
