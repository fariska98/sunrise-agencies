import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'providers/session_provider.dart';
import 'ui/app_shell.dart';
import 'ui/audit/audit_logs_screen.dart';
import 'ui/auth/forgot_password_screen.dart';
import 'ui/auth/login_screen.dart';
import 'ui/auth/setup_screen.dart';
import 'ui/billing/bill_editor.dart';
import 'ui/catalog/categories_screen.dart';
import 'ui/customers/customer_detail_screen.dart';
import 'ui/customers/customers_screen.dart';
import 'ui/dashboard/dashboard_screen.dart';
import 'ui/inventory/inventory_screen.dart';
import 'ui/invoices/invoice_detail_screen.dart';
import 'ui/invoices/invoices_screen.dart';
import 'ui/ledger/ledger_screen.dart';
import 'ui/navigation.dart';
import 'ui/orders/order_detail_screen.dart';
import 'ui/orders/orders_screen.dart';
import 'ui/payments/payments_screen.dart';
import 'ui/placeholder_screen.dart';
import 'ui/pos/pos_screen.dart';
import 'ui/products/products_screen.dart';
import 'ui/reports/daily_sales_screen.dart';
import 'ui/reports/reports_screen.dart';
import 'ui/returns/returns_ui.dart';
import 'ui/profile/profile_screen.dart';
import 'ui/salesmen/salesmen_screen.dart';
import 'ui/settings/settings_screen.dart';
import 'ui/widgets/brand_logo.dart';

const _publicPaths = {'/login', '/forgot-password', '/setup'};

GoRouter buildRouter(SessionProvider session) {
  Page<void> page(GoRouterState s, Widget child) => NoTransitionPage(key: s.pageKey, child: child);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: session,
    redirect: (context, state) {
      final loc = state.matchedLocation;
      final from = state.uri.queryParameters['from'];
      switch (session.status) {
        case SessionStatus.loading:
          if (loc == '/splash') return null;
          final target = _publicPaths.contains(loc) ? '/' : state.uri.toString();
          return '/splash?from=${Uri.encodeComponent(target)}';
        case SessionStatus.signedOut:
          return _publicPaths.contains(loc) ? null : '/login';
        case SessionStatus.ready:
          if (loc == '/splash' || _publicPaths.contains(loc)) {
            final dest = (from != null && from.startsWith('/')) ? from : '/';
            return canAccess(Uri.parse(dest).path, session.user!.role) ? dest : '/';
          }
          return canAccess(loc, session.user!.role) ? null : '/';
      }
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const _Splash()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(path: '/setup', builder: (_, _) => const SetupScreen()),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
        routes: [
          // Everyone lands on the billing counter; the overview is at /dashboard.
          GoRoute(path: '/', pageBuilder: (c, s) => page(s, const PosScreen())),
          GoRoute(path: '/billing', redirect: (_, _) => '/'),
          GoRoute(path: '/dashboard', pageBuilder: (c, s) => page(s, const DashboardScreen())),
          GoRoute(path: '/products', pageBuilder: (c, s) => page(s, const ProductsScreen())),
          GoRoute(path: '/categories', pageBuilder: (c, s) => page(s, const CategoriesScreen())),
          GoRoute(
            path: '/shops',
            pageBuilder: (c, s) => page(s, const CustomersScreen()),
            routes: [
              GoRoute(
                path: ':id',
                pageBuilder: (c, s) => page(s, CustomerDetailScreen(customerId: s.pathParameters['id']!)),
              ),
            ],
          ),
          GoRoute(path: '/salesmen', pageBuilder: (c, s) => page(s, const SalesmenScreen())),
          GoRoute(path: '/profile', pageBuilder: (c, s) => page(s, const ProfileScreen())),
          GoRoute(
            path: '/orders',
            pageBuilder: (c, s) => page(s, const OrdersScreen()),
            routes: [
              GoRoute(
                path: 'new',
                pageBuilder: (c, s) => page(
                  s,
                  BillEditorScreen(
                    key: ValueKey(s.uri.toString()),
                    kind: BillKind.order,
                    shopId: s.uri.queryParameters['shop'],
                    copyFrom: s.uri.queryParameters['from'],
                  ),
                ),
              ),
              GoRoute(
                path: ':id',
                pageBuilder: (c, s) => page(s, OrderDetailScreen(orderId: s.pathParameters['id']!)),
                routes: [
                  GoRoute(
                    path: 'edit',
                    pageBuilder: (c, s) =>
                        page(s, BillEditorScreen(kind: BillKind.order, editId: s.pathParameters['id'])),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/invoices',
            pageBuilder: (c, s) => page(s, const InvoicesScreen()),
            routes: [
              GoRoute(
                path: 'new',
                pageBuilder: (c, s) => page(
                  s,
                  BillEditorScreen(
                    key: ValueKey(s.uri.toString()),
                    kind: BillKind.invoice,
                    shopId: s.uri.queryParameters['shop'],
                    fromOrderId: s.uri.queryParameters['order'],
                    copyFrom: s.uri.queryParameters['from'],
                    initial: s.extra is BillSource ? s.extra as BillSource : null,
                  ),
                ),
              ),
              GoRoute(
                path: ':id',
                pageBuilder: (c, s) => page(s, InvoiceDetailScreen(invoiceId: s.pathParameters['id']!)),
                routes: [
                  GoRoute(
                    path: 'edit',
                    pageBuilder: (c, s) =>
                        page(s, BillEditorScreen(kind: BillKind.invoice, editId: s.pathParameters['id'])),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: '/payments',
            pageBuilder: (c, s) => page(s, PaymentsScreen(openReceipt: s.uri.queryParameters['receipt'])),
          ),
          GoRoute(path: '/settings', pageBuilder: (c, s) => page(s, const SettingsScreen())),
          GoRoute(
            path: '/ledger',
            pageBuilder: (c, s) => page(s, const LedgerPickerScreen()),
            routes: [
              GoRoute(
                path: ':id',
                pageBuilder: (c, s) => page(s, LedgerScreen(customerId: s.pathParameters['id']!)),
              ),
            ],
          ),
          GoRoute(path: '/inventory', pageBuilder: (c, s) => page(s, const InventoryScreen())),
          GoRoute(path: '/credit-notes', pageBuilder: (c, s) => page(s, const CreditNotesScreen())),
          GoRoute(path: '/reports', pageBuilder: (c, s) => page(s, const ReportsScreen())),
          GoRoute(path: '/audit-logs', pageBuilder: (c, s) => page(s, const AuditLogsScreen())),
          GoRoute(path: '/daily-sales', pageBuilder: (c, s) => page(s, const DailySalesScreen())),
        ],
      ),
    ],
    errorBuilder: (context, state) => const PlaceholderScreen(path: '404'),
  );
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            BrandLogo(size: 56),
            SizedBox(height: 28),
            SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
          ]),
        ),
      );
}
