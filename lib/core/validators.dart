import 'money.dart';

/// Form-field validators. Each returns an error message or null when valid.
abstract final class Validators {
  static final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final _username = RegExp(r'^[a-z0-9._]{3,20}$');
  static final _phone = RegExp(r'^\+?[0-9]{10,13}$');

  static String? required(String? v, [String label = 'This field']) =>
      (v == null || v.trim().isEmpty) ? '$label is required' : null;

  static String? email(String? v) {
    if (v == null || v.trim().isEmpty) return 'Email is required';
    return _email.hasMatch(v.trim()) ? null : 'Enter a valid email address';
  }

  static String? password(String? v) {
    if (v == null || v.isEmpty) return 'Password is required';
    return v.length < 8 ? 'Use at least 8 characters' : null;
  }

  /// Optional username: lowercase letters, digits, dot and underscore.
  static String? username(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    return _username.hasMatch(v.trim().toLowerCase())
        ? null
        : '3–20 characters: letters, numbers, . or _';
  }

  static String? phone(String? v, {bool isRequired = true}) {
    final s = (v ?? '').replaceAll(RegExp(r'[\s-]'), '');
    if (s.isEmpty) return isRequired ? 'Phone number is required' : null;
    return _phone.hasMatch(s) ? null : 'Enter a valid phone number';
  }

  static String? money(String? v, {bool isRequired = true, bool allowNegative = false}) {
    if (v == null || v.trim().isEmpty) return isRequired ? 'Amount is required' : null;
    return Money.parse(v, allowNegative: allowNegative) == null ? 'Enter a valid amount (max 2 decimals)' : null;
  }

  static String? quantity(String? v, {bool isRequired = false}) {
    if (v == null || v.trim().isEmpty) return isRequired ? 'Quantity is required' : null;
    final n = num.tryParse(v.trim());
    return (n == null || n < 0) ? 'Enter a valid quantity' : null;
  }
}
