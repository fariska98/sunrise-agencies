import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/money.dart';
import '../../models/customer.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';
import 'customer_form.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  String _query = '';
  String? _place;
  bool _showInactive = false;

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final provider = context.watch<CustomersProvider>();
    final all = provider.items;
    final places = {for (final c in all) if (c.place.isNotEmpty) c.place}.toList()..sort();

    final rows = all.where((c) {
      if (!c.active && !(admin && _showInactive)) return false;
      if (_place != null && c.place != _place) return false;
      return c.matches(_query);
    }).toList();

    void open(Customer c) => context.go('/shops/${c.id}');

    return PageScaffold(
      title: admin ? 'Shops / Customers' : 'All Shops',
      subtitle: '${all.where((c) => c.active).length} active shops',
      actions: [
        if (admin)
          FilledButton.icon(
            icon: const Icon(Icons.add_business_outlined, size: 18),
            label: const Text('Add shop'),
            onPressed: () => showAppDialog(context, const CustomerForm(), maxWidth: 720),
          ),
      ],
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Search shop, owner, phone, place or code', width: 380, onChanged: (v) => setState(() => _query = v)),
        FilterDropdown<String>(
          label: 'Place',
          value: _place,
          items: [
            const DropdownMenuItem(value: null, child: Text('All places')),
            for (final p in places) DropdownMenuItem(value: p, child: Text(p)),
          ],
          onChanged: (v) => setState(() => _place = v),
        ),
        if (admin)
          FilterChip(
            label: const Text('Show inactive'),
            selected: _showInactive,
            onSelected: (v) => setState(() => _showInactive = v),
          ),
      ]),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.storefront_outlined,
                title: all.isEmpty ? 'No shops yet' : 'No shops match your search',
                message: all.isEmpty && admin ? 'Add the retail shops you supply to start taking orders.' : null,
              )
            : DataList<Customer>(
                rows: rows,
                onTap: open,
                columns: [
                  ColumnSpec('Shop', flex: 4, (c) => _ShopCell(c)),
                  ColumnSpec('Owner', flex: 2, (c) => Text(c.ownerName, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Phone', flex: 2, (c) => Text(c.phone)),
                  ColumnSpec('Place', flex: 2, (c) => Text(c.place, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Outstanding', flex: 2, numeric: true, (c) => Text(Money.format(c.outstanding),
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: c.overCreditLimit ? Theme.of(context).colorScheme.error : null))),
                  if (admin) ColumnSpec('Status', flex: 2, (c) => StatusChip(active: c.active)),
                ],
                mobileCard: (c) => Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _ShopCell(c),
                      const SizedBox(height: 6),
                      Text('${c.ownerName} · ${c.place}',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ]),
                  ),
                  IconButton(
                    tooltip: 'Call ${c.phone}',
                    icon: const Icon(Icons.call_outlined),
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone)),
                  ),
                ]),
              ),
      ),
    );
  }
}

class _ShopCell extends StatelessWidget {
  const _ShopCell(this.c);
  final Customer c;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.shopName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(c.code, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );
}
