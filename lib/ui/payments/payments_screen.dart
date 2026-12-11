import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';
import 'payment_dialog.dart';

class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key, this.openReceipt});

  /// Payment id to open on arrival (links from invoices).
  final String? openReceipt;

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  String _q = '';
  PaymentMethod? _method;
  bool _showVoid = false;

  @override
  void initState() {
    super.initState();
    final id = widget.openReceipt;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final p = await context.read<BillingService>().getPayment(id).catchError((_) => null);
        if (p != null && mounted) await showPaymentDetail(context, p);
        if (mounted) context.go('/payments');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final provider = context.watch<PaymentsProvider>();
    final all = provider.items;
    final rows = all.where((p) => p.matches(_q) && (_method == null || p.method == _method) && (_showVoid || !p.voided)).toList();
    final now = DateTime.now();
    final today = all.where((p) => !p.voided && DateUtils.isSameDay(p.date.toLocal(), now)).fold<int>(0, (s, p) => s + p.amountPaise);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return PageScaffold(
      title: admin ? 'Payments' : 'My collections',
      subtitle: 'Collected today: ${Money.format(today)}',
      actions: [
        FilledButton.icon(
          onPressed: () => showRecordPayment(context),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Record payment'),
        ),
      ],
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Receipt no., shop, invoice or reference', onChanged: (v) => setState(() => _q = v)),
        FilterDropdown<PaymentMethod>(
          label: 'Method',
          value: _method,
          items: [
            const DropdownMenuItem(value: null, child: Text('All methods')),
            for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(m.label)),
          ],
          onChanged: (v) => setState(() => _method = v),
        ),
        FilterChip(label: const Text('Show voided'), selected: _showVoid, onSelected: (v) => setState(() => _showVoid = v)),
      ]),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.payments_outlined,
                title: all.isEmpty ? 'No payments yet' : 'No payments match',
                message: all.isEmpty ? 'Payments received against invoices or on account appear here.' : null,
              )
            : DataList<Payment>(
                rows: rows,
                onTap: (p) => showPaymentDetail(context, p),
                columns: [
                  ColumnSpec('Receipt', flex: 2, (p) => TwoLine(p.number, fmtDate(p.date), strike: p.voided)),
                  ColumnSpec('Shop', flex: 3, (p) => TwoLine(p.customerName, '${p.customerCode} · ${p.customerPlace}')),
                  ColumnSpec('Against', flex: 2, (p) => Text(p.invoiceNumber ?? 'On account', overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Method', flex: 2, (p) => TwoLine(p.method.label, p.reference.isEmpty ? ' ' : p.reference)),
                  if (admin) ColumnSpec('Collected by', flex: 2, (p) => Text(p.collectedByName, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Amount', flex: 2, numeric: true, (p) => Text(Money.format(p.amountPaise),
                      style: TextStyle(fontWeight: FontWeight.w600, decoration: p.voided ? TextDecoration.lineThrough : null))),
                ],
                mobileCard: (p) => Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TwoLine(p.customerName, '${p.number} · ${fmtDate(p.date)}', strike: p.voided),
                      const SizedBox(height: 4),
                      Text('${p.method.label} · ${p.invoiceNumber ?? 'On account'}${p.voided ? ' · VOID' : ''}',
                          style: TextStyle(color: muted)),
                    ]),
                  ),
                  Text(Money.format(p.amountPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
      ),
    );
  }
}

Future<void> showPaymentDetail(BuildContext context, Payment p) {
  final admin = context.read<SessionProvider>().isAdmin;
  final cs = Theme.of(context).colorScheme;
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Row(children: [
        Expanded(child: Text('Receipt ${p.number}')),
        if (p.voided) Pill('Void', cs.error),
      ]),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(Money.format(p.amountPaise), style: Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          InfoLine('Shop', '${p.customerName} (${p.customerCode})'),
          InfoLine('Date', fmtDateTime(p.date)),
          InfoLine('Method', p.method.label),
          if (p.reference.isNotEmpty) InfoLine('Reference', p.reference),
          InfoLine('Against', p.invoiceNumber ?? 'On account'),
          InfoLine('Collected by', p.collectedByName),
          if (p.remarks.isNotEmpty) InfoLine('Remarks', p.remarks),
          if (p.voided) InfoLine('Void reason', p.voidReason),
        ]),
      ),
      actions: [
        if (admin && !p.voided)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: cs.error),
            onPressed: () async {
              final reason = await askReason(c,
                  title: 'Void ${p.number}?',
                  message: 'The receipt is kept but marked void, and ${Money.format(p.amountPaise)} is added back to '
                      '${p.invoiceNumber ?? 'the shop balance'}.',
                  confirm: 'Void receipt');
              if (reason == null || !c.mounted) return;
              final ok = await runGuarded(c, () => c.read<BillingService>().voidPayment(p.id, reason), success: 'Receipt voided');
              if (ok && c.mounted) Navigator.pop(c);
            },
            child: const Text('Void'),
          ),
        if (p.invoiceId != null)
          TextButton(
            onPressed: () {
              Navigator.pop(c);
              context.go('/invoices/${p.invoiceId}');
            },
            child: const Text('Open invoice'),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print'),
          onPressed: () => receiptAction(c, p, share: false),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.share_outlined, size: 18),
          label: const Text('Share'),
          onPressed: () => receiptAction(c, p, share: true),
        ),
      ],
    ),
  );
}
