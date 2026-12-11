import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../core/stock_calc.dart';
import '../../core/theme.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';

// In-app notifications (FRD §10): things that need attention, worked out live
// from the data already on the device. Nothing is stored or pushed, so they
// work on the free plan and are always up to date.

enum AlertLevel { critical, warning, info }

class AppAlert {
  const AppAlert({required this.level, required this.icon, required this.title, required this.detail, required this.route});
  final AlertLevel level;
  final IconData icon;
  final String title;
  final String detail;
  final String route;
}

String _names(Iterable<String> names, {int max = 3}) {
  final l = names.toList();
  if (l.length <= max) return l.join(', ');
  return '${l.take(max).join(', ')} and ${l.length - max} more';
}

/// Invoices past their shop's payment terms (only shops with terms set).
bool _overdue(Invoice i, int termsDays, DateTime now) =>
    termsDays > 0 && !i.cancelled && i.balanceDuePaise > 0 && now.difference(i.date).inDays > termsDays;

List<AppAlert> computeAlerts(BuildContext context) {
  final user = context.watch<SessionProvider>().user;
  if (user == null) return const [];
  final sys = context.watch<SystemProvider>();
  final products = context.watch<ProductsProvider>().items;
  final customers = context.watch<CustomersProvider>();
  final orders = context.watch<OrdersProvider>().items;
  final invoices = context.watch<InvoicesProvider>().items;
  final now = DateTime.now();
  final alerts = <AppAlert>[];

  if (sys.inventoryOn) {
    final tracked = products.where((p) => p.active && p.stockQty != null);
    final out = tracked.where((p) => stockLevel(p.stockQty, sys.levelFor(p)) == StockLevel.out).toList();
    final low = tracked.where((p) => stockLevel(p.stockQty, sys.levelFor(p)) == StockLevel.low).toList();
    if (out.isNotEmpty) {
      alerts.add(AppAlert(
        level: AlertLevel.critical,
        icon: Icons.remove_shopping_cart_outlined,
        title: '${out.length} product${out.length == 1 ? '' : 's'} out of stock',
        detail: _names(out.map((p) => p.name)),
        route: user.isAdmin ? '/inventory' : '/products',
      ));
    }
    if (low.isNotEmpty && user.isAdmin) {
      alerts.add(AppAlert(
        level: AlertLevel.warning,
        icon: Icons.inventory_outlined,
        title: '${low.length} product${low.length == 1 ? '' : 's'} running low',
        detail: _names(low.map((p) => p.name)),
        route: '/inventory',
      ));
    }
  }

  final overLimit = customers.items.where((c) => c.active && c.overCreditLimit).toList()
    ..sort((a, b) => (b.outstanding - (b.creditLimit ?? 0)).compareTo(a.outstanding - (a.creditLimit ?? 0)));
  if (overLimit.isNotEmpty) {
    // A salesman sees the shops they bill.
    final mineIds = {for (final i in invoices) i.customerId};
    final relevant = user.isAdmin ? overLimit : overLimit.where((c) => mineIds.contains(c.id)).toList();
    if (relevant.isNotEmpty) {
      alerts.add(AppAlert(
        level: AlertLevel.critical,
        icon: Icons.credit_card_off_outlined,
        title: '${relevant.length} shop${relevant.length == 1 ? '' : 's'} over the credit limit',
        detail: _names(relevant.map((c) => '${c.shopName} (${Money.format(c.outstanding)})')),
        route: relevant.length == 1 ? '/shops/${relevant.first.id}' : '/shops',
      ));
    }
  }

  final terms = {for (final c in customers.items) c.id: c.paymentTermsDays};
  final overdue = invoices.where((i) => _overdue(i, terms[i.customerId] ?? 0, now)).toList();
  if (overdue.isNotEmpty) {
    final due = overdue.fold<int>(0, (s, i) => s + i.balanceDuePaise);
    alerts.add(AppAlert(
      level: AlertLevel.warning,
      icon: Icons.schedule_outlined,
      title: '${overdue.length} invoice${overdue.length == 1 ? '' : 's'} past payment terms',
      detail: '${Money.format(due)} due · ${_names({for (final i in overdue) i.customer.name})}',
      route: user.isAdmin ? '/reports' : '/invoices',
    ));
  }

  if (user.isAdmin) {
    final pending = orders.where((o) => o.status == OrderStatus.pending).toList();
    if (pending.isNotEmpty) {
      alerts.add(AppAlert(
        level: AlertLevel.info,
        icon: Icons.receipt_long_outlined,
        title: '${pending.length} order${pending.length == 1 ? '' : 's'} waiting for confirmation',
        detail: _names(pending.map((o) => '${o.number} · ${o.customer.name}')),
        route: '/orders',
      ));
    }
  } else {
    final drafts = orders.where((o) => o.status == OrderStatus.draft).toList();
    if (drafts.isNotEmpty) {
      alerts.add(AppAlert(
        level: AlertLevel.info,
        icon: Icons.edit_note_outlined,
        title: '${drafts.length} draft order${drafts.length == 1 ? '' : 's'} not sent yet',
        detail: _names(drafts.map((o) => '${o.number} · ${o.customer.name}')),
        route: '/orders',
      ));
    }
  }
  return alerts;
}

Color _color(BuildContext context, AlertLevel l) => switch (l) {
      AlertLevel.critical => Theme.of(context).colorScheme.error,
      AlertLevel.warning => const Color(0xFFD98A00),
      AlertLevel.info => const Color(0xFF2F6FDE),
    };

/// Bell with a count. [onDark] for the navy sidebar; [expanded] shows a label.
class AlertsButton extends StatelessWidget {
  const AlertsButton({super.key, this.onDark = false, this.expanded = false, this.onOpen});
  final bool onDark;
  final bool expanded;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final alerts = computeAlerts(context);
    final urgent = alerts.any((a) => a.level == AlertLevel.critical);
    final n = alerts.length;
    final fg = onDark ? Colors.white.withValues(alpha: 0.72) : Theme.of(context).colorScheme.onSurfaceVariant;
    final icon = Badge(
      isLabelVisible: n > 0,
      label: Text('$n'),
      backgroundColor: urgent ? Theme.of(context).colorScheme.error : Brand.orange,
      child: Icon(n > 0 ? Icons.notifications_active_outlined : Icons.notifications_none, size: 21, color: fg),
    );
    void open() {
      onOpen?.call();
      showAlerts(context);
    }

    final label = n == 0 ? 'Alerts: none' : 'Alerts: $n';
    if (!expanded) {
      return IconButton(tooltip: label, onPressed: open, icon: icon);
    }
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: open,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                icon,
                const SizedBox(width: 12),
                Expanded(child: Text('Alerts', style: TextStyle(color: fg, fontWeight: FontWeight.w500, fontSize: 14))),
                if (n > 0)
                  Text(urgent ? 'Needs attention' : '$n to check',
                      style: TextStyle(color: urgent ? const Color(0xFFFF8A80) : Brand.gold, fontSize: 11.5)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showAlerts(BuildContext context) => showDialog<void>(
      context: context,
      builder: (c) {
        final alerts = computeAlerts(c);
        final cs = Theme.of(c).colorScheme;
        return AlertDialog(
          title: const Text('Alerts'),
          contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
          content: SizedBox(
            width: 460,
            child: alerts.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                    child: Row(children: [
                      const Icon(Icons.check_circle_outline, color: Color(0xFF1E9E61)),
                      const SizedBox(width: 12),
                      Expanded(child: Text('All clear. Nothing needs your attention.', style: TextStyle(color: cs.onSurfaceVariant))),
                    ]),
                  )
                : ListView(shrinkWrap: true, children: [
                    for (final a in alerts)
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: _color(c, a.level).withValues(alpha: 0.12),
                          child: Icon(a.icon, color: _color(c, a.level), size: 20),
                        ),
                        title: Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(a.detail, maxLines: 2, overflow: TextOverflow.ellipsis),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          Navigator.pop(c);
                          context.go(a.route);
                        },
                      ),
                  ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        );
      },
    );
