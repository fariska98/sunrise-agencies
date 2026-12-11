import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

enum _Filter { all, unpaid, paid, cancelled }

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});
  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  String _q = '';
  _Filter _filter = _Filter.all;
  String? _salesman;

  bool _keep(Invoice i) => switch (_filter) {
        _Filter.all => !i.cancelled,
        _Filter.unpaid => !i.cancelled && i.balanceDuePaise > 0,
        _Filter.paid => !i.cancelled && i.paymentStatus == PaymentStatus.paid,
        _Filter.cancelled => i.cancelled,
      };

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final provider = context.watch<InvoicesProvider>();
    final salesmen = admin ? context.watch<UsersProvider>().salesmen : const [];
    final all = provider.items;
    final rows = all.where((i) => i.matches(_q) && _keep(i) && (_salesman == null || i.salesmanId == _salesman)).toList();
    final active = all.where((i) => !i.cancelled);
    final due = active.fold<int>(0, (s, i) => s + i.balanceDuePaise);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return PageScaffold(
      title: admin ? 'Invoices' : 'My invoices',
      subtitle: '${active.length} invoices · ${Money.format(due)} due',
      actions: [
        FilledButton.icon(
          onPressed: () => context.go('/invoices/new'),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('New invoice'),
        ),
      ],
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Invoice no., shop, place or order', onChanged: (v) => setState(() => _q = v)),
        SegmentedButton<_Filter>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: _Filter.all, label: Text('All')),
            ButtonSegment(value: _Filter.unpaid, label: Text('Due')),
            ButtonSegment(value: _Filter.paid, label: Text('Paid')),
            ButtonSegment(value: _Filter.cancelled, label: Text('Cancelled')),
          ],
          selected: {_filter},
          onSelectionChanged: (s) => setState(() => _filter = s.first),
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
      ]),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.request_quote_outlined,
                title: all.isEmpty ? 'No invoices yet' : 'No invoices match',
                message: all.isEmpty ? 'Create an invoice directly, or convert an order into one.' : null,
              )
            : DataList<Invoice>(
                rows: rows,
                onTap: (i) => context.go('/invoices/${i.id}'),
                columns: [
                  ColumnSpec('Invoice', flex: 2, (i) => TwoLine(i.number, fmtDate(i.date), strike: i.cancelled)),
                  ColumnSpec('Shop', flex: 3, (i) => TwoLine(i.customer.name, '${i.customer.code} · ${i.customer.place}')),
                  if (admin) ColumnSpec('Salesman', flex: 2, (i) => Text(i.salesmanName, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Total', flex: 2, numeric: true,
                      (i) => Text(Money.format(i.grandTotalPaise), style: const TextStyle(fontWeight: FontWeight.w600))),
                  ColumnSpec('Balance', flex: 2, numeric: true,
                      (i) => Text(i.cancelled ? '—' : Money.format(i.balanceDuePaise))),
                  ColumnSpec('Status', flex: 2, (i) => PaymentStatusChip(i)),
                ],
                mobileCard: (i) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: TwoLine(i.customer.name, '${i.number} · ${fmtDate(i.date)}', strike: i.cancelled)),
                    PaymentStatusChip(i),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: Text(
                        i.cancelled || i.balanceDuePaise == 0 ? '${i.items.length} items' : 'Due ${Money.format(i.balanceDuePaise)}',
                        style: TextStyle(color: muted),
                      ),
                    ),
                    Text(Money.format(i.grandTotalPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                ]),
              ),
      ),
    );
  }
}
