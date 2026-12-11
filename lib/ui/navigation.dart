import 'package:flutter/material.dart';

import '../models/app_user.dart';

class NavItem {
  const NavItem(this.path, this.label, this.icon, {this.phase});
  final String path;
  final String label;
  final IconData icon;

  /// Development phase that delivers this screen, when it isn't built yet.
  final int? phase;
}

/// FRD §5 – Admin sidebar.
const adminNav = [
  NavItem('/', 'Billing', Icons.point_of_sale_outlined),
  NavItem('/dashboard', 'Dashboard', Icons.space_dashboard_outlined),
  NavItem('/products', 'Products', Icons.inventory_2_outlined),
  NavItem('/categories', 'Categories', Icons.category_outlined),
  NavItem('/shops', 'Shops / Customers', Icons.storefront_outlined),
  NavItem('/orders', 'Orders', Icons.receipt_long_outlined),
  NavItem('/invoices', 'Invoices', Icons.request_quote_outlined),
  NavItem('/payments', 'Payments', Icons.payments_outlined),
  NavItem('/credit-notes', 'Returns', Icons.assignment_return_outlined),
  NavItem('/salesmen', 'Salesmen', Icons.badge_outlined),
  NavItem('/ledger', 'Customer Ledger', Icons.menu_book_outlined),
  NavItem('/inventory', 'Inventory', Icons.warehouse_outlined),
  NavItem('/reports', 'Reports & Statistics', Icons.insights_outlined),
  NavItem('/audit-logs', 'Audit Logs', Icons.history_outlined),
  NavItem('/settings', 'Settings', Icons.settings_outlined),
];

/// FRD §5 – Salesman navigation. Salesmen start on the billing counter (shop,
/// product grid and bill on one screen), which replaces "Create Order".
const salesmanNav = [
  NavItem('/', 'Billing', Icons.point_of_sale_outlined),
  NavItem('/dashboard', 'My Summary', Icons.space_dashboard_outlined),
  NavItem('/shops', 'All Shops', Icons.storefront_outlined),
  NavItem('/products', 'Products', Icons.inventory_2_outlined),
  NavItem('/orders', 'Orders', Icons.receipt_long_outlined),
  NavItem('/invoices', 'Invoices', Icons.request_quote_outlined),
  NavItem('/payments', 'Payments', Icons.payments_outlined),
  NavItem('/daily-sales', 'Daily Sales', Icons.today_outlined),
  NavItem('/profile', 'Profile', Icons.person_outline),
];

List<NavItem> navFor(UserRole role) => role == UserRole.admin ? adminNav : salesmanNav;

/// Paths a salesman must never reach (enforced in the router; data access is
/// independently enforced by Firestore rules).
const adminOnlyPaths = [
  '/categories', '/salesmen', '/ledger', '/inventory', '/credit-notes', '/reports', '/audit-logs', '/settings',
];
const salesmanOnlyPaths = ['/daily-sales'];

bool canAccess(String location, UserRole role) {
  bool under(String p) => location == p || location.startsWith('$p/');
  if (role == UserRole.salesman && adminOnlyPaths.any(under)) return false;
  if (role == UserRole.admin && salesmanOnlyPaths.any(under)) return false;
  return true;
}

/// The nav item that should be highlighted for [location].
NavItem? activeItem(List<NavItem> items, String location) {
  NavItem? best;
  for (final i in items) {
    final match = i.path == '/' ? location == '/' : (location == i.path || location.startsWith('${i.path}/'));
    if (match && (best == null || i.path.length > best.path.length)) best = i;
  }
  return best;
}
