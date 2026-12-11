import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../core/money.dart';
import '../../core/reports.dart';
import '../../core/theme.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../billing/bill_widgets.dart';
import '../reports/report_widgets.dart';
import '../widgets/common.dart';

/// Admin: business overview for any period (FRD 4.2).
/// Salesman: their own figures for today (FRD 4.3) — never company totals.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final title = '$greeting, ${user.name.split(' ').first}';
    return user.isAdmin ? _AdminDashboard(title: title) : _SalesmanDashboard(title: title);
  }
}

// ---------------------------------------------------------------- admin

class _AdminDashboard extends StatefulWidget {
  const _AdminDashboard({required this.title});
  final String title;

  @override
  State<_AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<_AdminDashboard> {
  Period _period = Period.today;
  DateSpan _span = spanFor(Period.today, DateTime.now());

  @override
  Widget build(BuildContext context) {
    final products = context.watch<ProductsProvider>().items;
    final shops = context.watch<CustomersProvider>().items;
    final salesmen = context.watch<UsersProvider>().salesmen;
    final owed = shops.fold<int>(0, (s, c) => s + (c.outstanding > 0 ? c.outstanding : 0));
    final overLimit = shops.where((c) => c.overCreditLimit).length;

    return PageScaffold(
      title: widget.title,
      subtitle: 'Here is an overview of Sunrise Agencies.',
      actions: [
        FilledButton.icon(
          onPressed: () => context.go('/'),
          icon: const Icon(Icons.point_of_sale_outlined, size: 18),
          label: const Text('New bill'),
        ),
        OutlinedButton.icon(
          onPressed: () => context.go('/reports'),
          icon: const Icon(Icons.insights_outlined, size: 18),
          label: const Text('Reports'),
        ),
      ],
      toolbar: PeriodPicker(
        period: _period,
        span: _span,
        onChanged: (p, s) => setState(() {
          _period = p!;
          _span = s!;
        }),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        const _TestModeNotice(),
        ReportBuilder(
          span: _span,
          builder: (context, data, refreshing) {
            final s = summarize(data.invoices, data.payments, data.orders);
            final top = byProduct(data.invoices).take(5).toList();
            final best = bySalesman(data.invoices, data.payments).where((r) => r.salesPaise > 0).take(5).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (refreshing) const LinearProgressIndicator(minHeight: 2),
              StatGrid([
                StatCard(
                  label: '${_period.label} · sales',
                  value: Money.format(s.salesPaise),
                  icon: Icons.trending_up,
                  caption: '${s.invoiceCount} ${s.invoiceCount == 1 ? 'invoice' : 'invoices'}',
                ),
                StatCard(
                  label: 'Payments received',
                  value: Money.format(s.collectedPaise),
                  icon: Icons.payments_outlined,
                  color: const Color(0xFF1E9E61),
                  caption: '${s.paymentCount} ${s.paymentCount == 1 ? 'payment' : 'payments'}',
                ),
                StatCard(
                  label: 'Orders',
                  value: '${s.orderCount}',
                  icon: Icons.receipt_long_outlined,
                  color: const Color(0xFF8A5CF6),
                  caption: 'Worth ${Money.format(s.orderValuePaise)}',
                ),
                StatCard(
                  label: 'Total outstanding',
                  value: Money.format(owed),
                  icon: Icons.account_balance_wallet_outlined,
                  color: Brand.orange,
                  caption: overLimit == 0 ? 'All shops within credit limit' : '$overLimit over credit limit',
                ),
              ]),
              const SizedBox(height: 16),
              _TwoUp(
                _RankCard(
                  title: 'Top-selling products',
                  empty: 'No sales in this period.',
                  rows: [for (final p in top) (p.name, '${formatQty(p.qty)} ${p.unit}', p.valuePaise)],
                ),
                _RankCard(
                  title: 'Best performing salesmen',
                  empty: 'No sales in this period.',
                  rows: [for (final r in best) (r.label, '${r.invoices} ${r.invoices == 1 ? 'invoice' : 'invoices'}', r.salesPaise)],
                ),
              ),
            ]);
          },
        ),
        const SizedBox(height: 16),
        StatGrid([
          StatCard(
            label: 'Shops',
            value: '${shops.length}',
            icon: Icons.storefront_outlined,
            color: Brand.orange,
            caption: '${shops.where((c) => c.active).length} active',
          ),
          StatCard(
            label: 'Products',
            value: '${products.length}',
            icon: Icons.inventory_2_outlined,
            caption: '${products.where((p) => p.active).length} active',
          ),
          StatCard(
            label: 'Salesmen',
            value: '${salesmen.length}',
            icon: Icons.badge_outlined,
            color: const Color(0xFF1E9E61),
            caption: '${salesmen.where((s) => s.active).length} active',
          ),
          StatCard(
            label: 'Categories',
            value: '${context.watch<CategoriesProvider>().items.length}',
            icon: Icons.category_outlined,
            color: const Color(0xFF8A5CF6),
          ),
        ]),
        const SizedBox(height: 16),
        const _Recent(),
      ]),
    );
  }
}

// ---------------------------------------------------------------- salesman

class _SalesmanDashboard extends StatelessWidget {
  const _SalesmanDashboard({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<CustomersProvider>().items.where((c) => c.active).length;
    final myDue = context
        .watch<InvoicesProvider>()
        .items
        .where((i) => !i.cancelled)
        .fold<int>(0, (s, i) => s + i.balanceDuePaise);
    return PageScaffold(
      title: title,
      subtitle: 'Your sales today.',
      actions: [
        FilledButton.icon(
          onPressed: () => context.go('/'),
          icon: const Icon(Icons.point_of_sale_outlined, size: 18),
          label: const Text('New bill'),
        ),
        OutlinedButton.icon(
          onPressed: () => context.go('/daily-sales'),
          icon: const Icon(Icons.today_outlined, size: 18),
          label: const Text('Daily sales'),
        ),
      ],
      body: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        ReportBuilder(
          span: DateSpan.day(DateTime.now()),
          builder: (context, data, _) {
            final s = summarize(data.invoices, data.payments, data.orders);
            return StatGrid([
              StatCard(
                label: "Today's sales",
                value: Money.format(s.salesPaise),
                icon: Icons.today_outlined,
                caption: '${s.invoiceCount} ${s.invoiceCount == 1 ? 'invoice' : 'invoices'}',
              ),
              StatCard(
                label: 'Collected today',
                value: Money.format(s.collectedPaise),
                icon: Icons.payments_outlined,
                color: const Color(0xFF1E9E61),
                caption: '${s.paymentCount} ${s.paymentCount == 1 ? 'payment' : 'payments'}',
              ),
              StatCard(
                label: "Orders today",
                value: '${s.orderCount}',
                icon: Icons.receipt_long_outlined,
                color: const Color(0xFF8A5CF6),
                caption: 'Worth ${Money.format(s.orderValuePaise)}',
              ),
              StatCard(
                label: 'Outstanding on my bills',
                value: Money.format(myDue),
                icon: Icons.account_balance_wallet_outlined,
                color: Brand.orange,
                caption: "Today's bills: ${Money.format(s.balanceDuePaise)} due",
              ),
            ]);
          },
        ),
        const SizedBox(height: 16),
        StatGrid([
          StatCard(label: 'Total available shops', value: '$shops', icon: Icons.storefront_outlined, color: Brand.orange),
        ]),
        const SizedBox(height: 16),
        const _Recent(),
      ]),
    );
  }
}

// ---------------------------------------------------------------- pieces

class _TwoUp extends StatelessWidget {
  const _TwoUp(this.a, this.b);
  final Widget a;
  final Widget b;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 860
            ? IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: a),
                  const SizedBox(width: 16),
                  Expanded(child: b),
                ]),
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 16), b]),
      );
}

/// A ranked list: name, detail, amount, with a thin bar showing each amount
/// against the leader.
class _RankCard extends StatelessWidget {
  const _RankCard({required this.title, required this.rows, required this.empty});
  final String title;
  final List<(String, String, int)> rows;
  final String empty;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bar = dark ? const Color(0xFF5A8FEA) : const Color(0xFF2F6FDE);
    final top = rows.isEmpty ? 1 : rows.first.$3;
    return SectionCard(
      title: title,
      child: rows.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(empty, style: TextStyle(color: cs.onSurfaceVariant)),
            )
          : Column(children: [
              for (var i = 0; i < rows.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      SizedBox(width: 22, child: Text('${i + 1}', style: TextStyle(color: cs.onSurfaceVariant))),
                      Expanded(
                        child: Text(rows[i].$1, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      Text(rows[i].$2, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
                      const SizedBox(width: 12),
                      Text(Money.format(rows[i].$3), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                    const SizedBox(height: 5),
                    Padding(
                      padding: const EdgeInsets.only(left: 22),
                      child: LayoutBuilder(
                        builder: (context, c) => Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: c.maxWidth * (top == 0 ? 0 : rows[i].$3 / top),
                            height: 6,
                            decoration: BoxDecoration(color: bar, borderRadius: BorderRadius.circular(3)),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
            ]),
    );
  }
}

/// Five most recent orders and invoices (all for the admin, own for a salesman).
class _Recent extends StatelessWidget {
  const _Recent();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final orders = context.watch<OrdersProvider>().items.take(5).toList();
    final invoices = context.watch<InvoicesProvider>().items.take(5).toList();
    Widget empty(String s) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text(s, style: TextStyle(color: cs.onSurfaceVariant)),
        );
    return _TwoUp(
      SectionCard(
        title: 'Recent orders',
        trailing: TextButton(onPressed: () => context.go('/orders'), child: const Text('All orders')),
        child: orders.isEmpty
            ? empty('No orders yet.')
            : Column(children: [
                for (final o in orders)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${o.number} · ${o.customer.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${fmtDate(o.date)} · ${o.salesmanName}'),
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(Money.format(o.totalPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(o.status.label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                    onTap: () => context.go('/orders/${o.id}'),
                  ),
              ]),
      ),
      SectionCard(
        title: 'Recent invoices',
        trailing: TextButton(onPressed: () => context.go('/invoices'), child: const Text('All invoices')),
        child: invoices.isEmpty
            ? empty('No invoices yet.')
            : Column(children: [
                for (final i in invoices)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${i.number} · ${i.customer.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${fmtDate(i.date)} · ${i.salesmanName}'),
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(Money.format(i.grandTotalPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(i.cancelled ? 'Cancelled' : i.paymentStatus.label,
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                    onTap: () => context.go('/invoices/${i.id}'),
                  ),
              ]),
      ),
    );
  }
}

/// Admin reminder while billing runs in test mode (free Firebase plan).
class _TestModeNotice extends StatelessWidget {
  const _TestModeNotice();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<bool>(
      stream: context.read<BillingService>().watchServerBilling(),
      builder: (context, snap) {
        if (!snap.hasData || snap.data == true) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Material(
            color: const Color(0xFFD98A00).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => context.go('/settings'),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  const Icon(Icons.science_outlined, color: Color(0xFFB57200)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Test mode – all features work on the free Firebase plan. Server-verified billing needs the '
                      'Blaze plan; switch it on in Settings after upgrading.',
                      style: TextStyle(color: cs.onSurface),
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
