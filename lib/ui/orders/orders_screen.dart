import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _q = '';
  OrderStatus? _status;
  String? _salesman;
  bool _openOnly = true;

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final provider = context.watch<OrdersProvider>();
    final salesmen = admin ? context.watch<UsersProvider>().salesmen : const [];
    final all = provider.items;
    final rows = all
        .where((o) =>
            o.matches(_q) &&
            (_status == null ? (!_openOnly || o.status.isOpen) : o.status == _status) &&
            (_salesman == null || o.salesmanId == _salesman))
        .toList();
    final openValue = all.where((o) => o.status.isOpen && o.status != OrderStatus.draft).fold<int>(0, (s, o) => s + o.totalPaise);

    return PageScaffold(
      title: admin ? 'Orders' : 'My orders',
      subtitle: '${all.where((o) => o.status.isOpen).length} open · ${Money.format(openValue)} to invoice',
      actions: [
        FilledButton.icon(
          onPressed: () => context.go('/orders/new'),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('New order'),
        ),
      ],
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Order no., shop or salesman', onChanged: (v) => setState(() => _q = v)),
        FilterDropdown<OrderStatus>(
          label: 'Status',
          value: _status,
          items: [
            DropdownMenuItem(value: null, child: Text(_openOnly ? 'Open orders' : 'All statuses')),
            for (final s in OrderStatus.values) DropdownMenuItem(value: s, child: Text(s.label)),
          ],
          onChanged: (v) => setState(() => _status = v),
        ),
        if (admin)
          FilterDropdown<String>(
            label: 'Salesman',
            value: _salesman,
            items: [
              const DropdownMenuItem(value: null, child: Text('All salesmen')),
              for (final s in salesmen) DropdownMenuItem(value: s.uid, child: Text(s.name)),
            ],
            onChanged: (v) => setState(() => _salesman = v),
          ),
        if (_status == null)
          FilterChip(
            label: const Text('Hide completed & cancelled'),
            selected: _openOnly,
            onSelected: (v) => setState(() => _openOnly = v),
          ),
      ]),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.receipt_long_outlined,
                title: all.isEmpty ? 'No orders yet' : 'No orders match',
                message: all.isEmpty ? 'Orders you take from shops appear here.' : null,
                action: all.isEmpty
                    ? FilledButton.icon(
                        onPressed: () => context.go('/orders/new'),
                        icon: const Icon(Icons.add),
                        label: const Text('Create the first order'),
                      )
                    : null,
              )
            : DataList<SalesOrder>(
                rows: rows,
                onTap: (o) => context.go('/orders/${o.id}'),
                columns: [
                  ColumnSpec('Order', flex: 2, (o) => TwoLine(o.number, fmtDate(o.date))),
                  ColumnSpec('Shop', flex: 3, (o) => TwoLine(o.customer.name, '${o.customer.code} · ${o.customer.place}')),
                  if (admin) ColumnSpec('Salesman', flex: 2, (o) => Text(o.salesmanName, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Items', flex: 1, numeric: true, (o) => Text('${o.items.length}')),
                  ColumnSpec('Total', flex: 2, numeric: true,
                      (o) => Text(Money.format(o.totalPaise), style: const TextStyle(fontWeight: FontWeight.w600))),
                  ColumnSpec('Status', flex: 2, (o) => OrderStatusChip(o.status)),
                ],
                mobileCard: (o) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: TwoLine(o.customer.name, '${o.number} · ${fmtDate(o.date)}')),
                    OrderStatusChip(o.status),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: Text('${o.items.length} items${admin ? ' · ${o.salesmanName}' : ''}',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ),
                    Text(Money.format(o.totalPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ]),
              ),
      ),
    );
  }
}
