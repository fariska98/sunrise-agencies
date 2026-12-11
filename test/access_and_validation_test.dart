import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/validators.dart';
import 'package:sunrise/models/app_user.dart';
import 'package:sunrise/services/audit_service.dart';
import 'package:sunrise/ui/navigation.dart';

void main() {
  group('route access', () {
    test('salesman is blocked from admin-only screens', () {
      for (final p in ['/categories', '/salesmen', '/reports', '/audit-logs', '/settings', '/ledger', '/inventory', '/credit-notes']) {
        expect(canAccess(p, UserRole.salesman), isFalse, reason: p);
        expect(canAccess(p, UserRole.admin), isTrue, reason: p);
      }
    });

    test('both roles reach shared screens, including shop detail', () {
      for (final p in ['/', '/billing', '/dashboard', '/products', '/shops', '/shops/abc123', '/orders', '/profile']) {
        expect(canAccess(p, UserRole.salesman), isTrue, reason: p);
        expect(canAccess(p, UserRole.admin), isTrue, reason: p);
      }
    });

    test('prefix matching does not over-match', () {
      expect(canAccess('/settingsx', UserRole.salesman), isTrue);
      expect(canAccess('/settings/company', UserRole.salesman), isFalse);
    });

    test('active nav item picks the most specific path', () {
      expect(activeItem(salesmanNav, '/orders/new')?.label, 'Orders');
      expect(activeItem(salesmanNav, '/')?.label, 'Billing');
      expect(activeItem(salesmanNav, '/dashboard')?.label, 'My Summary');
      expect(activeItem(salesmanNav, '/orders')?.label, 'Orders');
      expect(activeItem(adminNav, '/shops/xyz')?.label, 'Shops / Customers');
      expect(activeItem(adminNav, '/')?.label, 'Billing');
      expect(activeItem(adminNav, '/dashboard')?.label, 'Dashboard');
    });

    test('nav matches FRD section 5', () {
      expect(adminNav, hasLength(15)); // + Returns (phase 4)
      expect(adminNav.where((i) => i.phase != null), isEmpty); // every screen is built
      expect(salesmanNav, hasLength(9));
    });
  });

  group('validators', () {
    test('phone', () {
      expect(Validators.phone('98470 12345'), isNull);
      expect(Validators.phone('+919847012345'), isNull);
      expect(Validators.phone('12345'), isNotNull);
      expect(Validators.phone('', isRequired: false), isNull);
    });

    test('username', () {
      expect(Validators.username('ravi.k'), isNull);
      expect(Validators.username('Ravi_K'), isNull, reason: 'lower-cased before checking');
      expect(Validators.username('ra'), isNotNull);
      expect(Validators.username('ravi k'), isNotNull);
      expect(Validators.username(''), isNull);
    });

    test('money and password', () {
      expect(Validators.money('12.50'), isNull);
      expect(Validators.money('12.505'), isNotNull);
      expect(Validators.money('', isRequired: false), isNull);
      expect(Validators.money('-5', allowNegative: true, isRequired: false), isNull);
      expect(Validators.password('short'), isNotNull);
      expect(Validators.password('longenough'), isNull);
    });
  });

  test('audit diff keeps only changed keys', () {
    final (before, after) = AuditService.diff(
      {'name': 'Nail', 'sellingRatePaise': 1000, 'unit': 'Box'},
      {'name': 'Nail', 'sellingRatePaise': 1100, 'unit': 'Box', 'sku': 'X1'},
    );
    expect(before, {'sellingRatePaise': 1000, 'sku': null});
    expect(after, {'sellingRatePaise': 1100, 'sku': 'X1'});
  });
}
