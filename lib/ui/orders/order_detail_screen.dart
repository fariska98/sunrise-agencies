import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

class OrderDetailScreen extends StatelessWidget {
  const OrderDetailScreen({super.key, required this.orderId});
  final String orderId;

  @override
  Widget build(BuildContext context) {
    final service = context.read<BillingService>();
    return StreamBuilder<SalesOrder?>(
      stream: service.watchOrder(orderId),
      builder: (context, snap) {
        final back = IconButton(tooltip: 'Back to orders', icon: const Icon(Icons.arrow_back), onPressed: () => context.go('/orders'));
        if (snap.hasError) {
          return PageScaffold(
            title: 'Order',
            leading: back,
            body: EmptyState(icon: Icons.lock_outline, title: 'Cannot open this order', message: friendlyError(snap.error!)),
          );
        }
        if (!snap.hasData && snap.connectionState != ConnectionState.active) {
          return const Center(child: CircularProgressIndicator());
        }
        final o = snap.data;
        if (o == null) {
          return PageScaffold(title: 'Order', leading: back, body: const EmptyState(icon: Icons.search_off, title: 'Order not found'));
        }
        return _OrderView(order: o, back: back);
      },
    );
  }
}

class _OrderView extends StatelessWidget {
  const _OrderView({required this.order, required this.back});
  final SalesOrder order;
  final Widget back;

  Future<void> _status(BuildContext context, OrderStatus s, {String? confirm}) async {
    if (confirm != null &&
        !await confirmAction(context, title: '${s == OrderStatus.cancelled ? 'Cancel' : 'Update'} ${order.number}?', message: confirm,
            confirm: s == OrderStatus.cancelled ? 'Cancel order' : 'Yes')) {
      return;
    }
    if (!context.mounted) return;
    await runGuarded(context, () => context.read<BillingService>().setOrderStatus(order.id, s), success: 'Order ${s.label.toLowerCase()}');
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final admin = user.isAdmin;
    final own = order.salesmanId == user.uid;
    final s = order.status;
    final canEdit = admin ? [OrderStatus.draft, OrderStatus.pending, OrderStatus.confirmed].contains(s) : own && [OrderStatus.draft, OrderStatus.pending].contains(s);
    final canInvoice = (admin || own) && s.isOpen;
    final canCancel = admin ? s.isOpen : own && (s == OrderStatus.draft || s == OrderStatus.pending);
    final cs = Theme.of(context).colorScheme;

    final actions = <Widget>[
      if (order.invoiceId != null)
        FilledButton.icon(
          onPressed: () => context.go('/invoices/${order.invoiceId}'),
          icon: const Icon(Icons.request_quote_outlined, size: 18),
          label: Text('Invoice ${order.invoiceNumber ?? ''}'),
        ),
      if (canInvoice)
        FilledButton.icon(
          onPressed: () => context.go('/invoices/new?order=${order.id}'),
          icon: const Icon(Icons.request_quote_outlined, size: 18),
          label: const Text('Convert to invoice'),
        ),
      if (s == OrderStatus.draft && (own || admin))
        OutlinedButton(onPressed: () => _status(context, admin ? OrderStatus.confirmed : OrderStatus.pending), child: Text(admin ? 'Confirm' : 'Place order')),
      if (admin && s == OrderStatus.pending) OutlinedButton(onPressed: () => _status(context, OrderStatus.confirmed), child: const Text('Confirm')),
      if (admin && s == OrderStatus.confirmed) OutlinedButton(onPressed: () => _status(context, OrderStatus.processing), child: const Text('Mark processing')),
      if (canEdit)
        OutlinedButton.icon(
          onPressed: () => context.go('/orders/${order.id}/edit'),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Edit'),
        ),
      PopupMenuButton<String>(
        tooltip: 'More',
        onSelected: (v) {
          if (v == 'dup') context.go('/orders/new?from=${order.id}');
          if (v == 'shop') context.go('/shops/${order.customerId}');
          if (v == 'cancel') _status(context, OrderStatus.cancelled, confirm: 'The order will be kept but marked cancelled.');
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'dup', child: Text('Duplicate order')),
          const PopupMenuItem(value: 'shop', child: Text('Open shop')),
          if (canCancel) PopupMenuItem(value: 'cancel', child: Text('Cancel order', style: TextStyle(color: cs.error))),
        ],
      ),
    ];

    final summary = SectionCard(
      title: 'Summary',
      child: Column(children: [
        TotalRow('Subtotal', Money.format(order.subtotalPaise)),
        if (order.discountPaise > 0) TotalRow('Discounts', '− ${Money.format(order.discountPaise)}'),
        const Divider(height: 18),
        TotalRow('Order total', Money.format(order.totalPaise), bold: true, big: true),
        const SizedBox(height: 14),
        InfoLine('Status', s.label),
        InfoLine('Date', fmtDateTime(order.date)),
        InfoLine('Salesman', order.salesmanName),
        InfoLine('Price list', order.rateType.label),
        if (order.notes.isNotEmpty) InfoLine('Notes', order.notes),
        if (s.isOpen && order.invoiceId == null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('Totals are final once the order is invoiced; rates come from the price list at that time.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          ),
      ]),
    );
    final shop = SectionCard(
      title: 'Shop',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(order.customer.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        Text([order.customer.code, order.customer.place, order.customer.phone].where((x) => x.isNotEmpty).join(' · '),
            style: TextStyle(color: cs.onSurfaceVariant)),
      ]),
    );
    final lines = SectionCard(title: 'Products (${order.items.length})', child: LinesTable(order.items));
    final wide = MediaQuery.sizeOf(context).width >= 1180;

    return PageScaffold(
      title: order.number,
      subtitle: '${order.customer.name} · ${fmtDate(order.date)}',
      leading: back,
      actions: [OrderStatusChip(s), ...actions],
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [shop, const SizedBox(height: 16), lines])),
              const SizedBox(width: 20),
              SizedBox(width: 360, child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [summary])),
            ])
          : ListView(padding: const EdgeInsets.only(bottom: 28), children: [
              shop,
              const SizedBox(height: 16),
              lines,
              const SizedBox(height: 16),
              summary,
            ]),
    );
  }
}
