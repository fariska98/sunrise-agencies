import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../models/customer.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../billing/bill_widgets.dart';
import '../payments/payment_dialog.dart';
import '../payments/payments_screen.dart';
import '../widgets/common.dart';
import 'customer_form.dart';

class CustomerDetailScreen extends StatelessWidget {
  const CustomerDetailScreen({super.key, required this.customerId});
  final String customerId;

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final provider = context.watch<CustomersProvider>();
    final c = provider.byId(customerId);
    final back = IconButton(
      tooltip: 'Back to shops',
      icon: const Icon(Icons.arrow_back),
      onPressed: () => context.go('/shops'),
    );

    if (c == null) {
      return PageScaffold(
        title: 'Shop',
        leading: back,
        body: provider.loading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(icon: Icons.storefront_outlined, title: 'Shop not found'),
      );
    }

    final cs = Theme.of(context).colorScheme;
    final outstanding = c.outstanding;
    final overLimit = c.overCreditLimit;

    return PageScaffold(
      title: c.shopName,
      subtitle: '${c.code} · ${c.place}',
      leading: back,
      actions: [
        if (!c.active) const StatusChip(active: false),
        OutlinedButton.icon(
          icon: const Icon(Icons.call_outlined, size: 18),
          label: const Text('Call'),
          onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone)),
        ),
        if (c.active) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.payments_outlined, size: 18),
            label: const Text('Record payment'),
            onPressed: () => showRecordPayment(context, customer: c),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.request_quote_outlined, size: 18),
            label: const Text('New invoice'),
            onPressed: () => context.go('/invoices/new?shop=${c.id}'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
            label: const Text('New order'),
            onPressed: () => context.go('/orders/new?shop=${c.id}'),
          ),
        ],
        if (admin)
          OutlinedButton.icon(
            icon: const Icon(Icons.menu_book_outlined, size: 18),
            label: const Text('Ledger'),
            onPressed: () => context.go('/ledger/${c.id}'),
          ),
        if (admin)
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Edit'),
            onPressed: () => showAppDialog(context, CustomerForm(customer: c), maxWidth: 720),
          ),
      ],
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          LayoutBuilder(builder: (context, box) {
            final cols = box.maxWidth >= 900 ? 3 : (box.maxWidth >= 520 ? 2 : 1);
            const gap = 16.0;
            final w = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              SizedBox(
                width: w,
                child: StatCard(
                  label: 'Outstanding balance',
                  value: Money.format(outstanding),
                  icon: Icons.account_balance_wallet_outlined,
                  color: overLimit ? cs.error : cs.secondary,
                  caption: overLimit
                      ? 'Over credit limit'
                      : outstanding < 0
                          ? 'Advance / credit with us'
                          : 'Opening ${Money.format(c.openingBalance)} + invoices − payments',
                ),
              ),
              SizedBox(
                width: w,
                child: StatCard(
                  label: 'Credit limit',
                  value: Money.formatOrDash(c.creditLimit, fallback: 'No limit'),
                  icon: Icons.speed_outlined,
                ),
              ),
              SizedBox(
                width: w,
                child: StatCard(
                  label: 'Payment terms',
                  value: paymentTermsLabel(c.paymentTermsDays),
                  icon: Icons.event_available_outlined,
                  color: const Color(0xFF1E9E61),
                ),
              ),
            ]);
          }),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Shop details', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 12),
                _Detail('Owner', c.ownerName),
                _Detail('Contact number', c.phone),
                if (c.altPhone.isNotEmpty) _Detail('Alternative number', c.altPhone),
                _Detail('Address', c.address.isEmpty ? '—' : c.address),
                _Detail('Place', c.place),
                _Detail('Price list', c.priceLevel == RateType.wholesale ? 'Wholesale rate' : 'Retail (selling rate)'),
                _Detail('Opening balance', Money.format(c.openingBalance)),
                if (c.createdAt != null)
                  _Detail('Added on', MaterialLocalizations.of(context).formatMediumDate(c.createdAt!)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          _History(customer: c, admin: admin),
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final compact = Breakpoints.isCompact(context);
    final l = Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant));
    final v = Text(value, style: const TextStyle(fontWeight: FontWeight.w500));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: compact
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [l, const SizedBox(height: 2), v])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 200, child: l), Expanded(child: v)]),
    );
  }
}

/// Invoices, payments and orders for one shop. A salesman sees only their own.
class _History extends StatelessWidget {
  const _History({required this.customer, required this.admin});
  final Customer customer;
  final bool admin;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final service = context.read<BillingService>();
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget empty(String s) => Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(s, style: muted)));
    Widget list<T>(Stream<List<T>> stream, String none, Widget Function(T) tile) => StreamBuilder<List<T>>(
          stream: stream,
          builder: (context, snap) {
            if (snap.hasError) return empty(friendlyError(snap.error!));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            final items = snap.data!;
            if (items.isEmpty) return empty(none);
            return Column(children: [
              for (var i = 0; i < items.length; i++) ...[if (i > 0) const Divider(), tile(items[i])],
            ]);
          },
        );

    return Card(
      child: DefaultTabController(
        length: 3,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: admin ? 'Invoices' : 'My invoices'),
              Tab(text: admin ? 'Payments' : 'My collections'),
              Tab(text: admin ? 'Orders' : 'My orders'),
            ],
          ),
          const Divider(),
          Builder(builder: (context) {
            final tab = DefaultTabController.of(context);
            return AnimatedBuilder(
              animation: tab,
              builder: (context, _) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: switch (tab.index) {
                  0 => list<Invoice>(service.invoicesForCustomer(user, customer.id), 'No invoices yet.', (i) => ListTile(
                        onTap: () => context.go('/invoices/${i.id}'),
                        title: TwoLine(i.number, '${fmtDate(i.date)} · ${i.items.length} items', strike: i.cancelled),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text(Money.format(i.grandTotalPaise), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                            if (!i.cancelled && i.balanceDuePaise > 0)
                              Text('due ${Money.format(i.balanceDuePaise)}', style: muted.copyWith(fontSize: 12)),
                          ]),
                          const SizedBox(width: 12),
                          PaymentStatusChip(i),
                        ]),
                      )),
                  1 => list<Payment>(service.paymentsForCustomer(user, customer.id), 'No payments yet.', (p) => ListTile(
                        onTap: () => showPaymentDetail(context, p),
                        title: TwoLine(p.number, '${fmtDate(p.date)} · ${p.method.label} · ${p.invoiceNumber ?? 'On account'}', strike: p.voided),
                        trailing: Text(Money.format(p.amountPaise), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      )),
                  _ => list<SalesOrder>(service.ordersForCustomer(user, customer.id), 'No orders yet.', (o) => ListTile(
                        onTap: () => context.go('/orders/${o.id}'),
                        title: TwoLine(o.number, '${fmtDate(o.date)} · ${o.items.length} items'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(Money.format(o.totalPaise), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                          const SizedBox(width: 12),
                          OrderStatusChip(o.status),
                        ]),
                      )),
                },
              ),
            );
          }),
        ]),
      ),
    );
  }
}
