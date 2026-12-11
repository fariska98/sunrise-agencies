import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show CalcError, formatQty;
import '../../core/money.dart';
import '../../core/stock_calc.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../../services/pdf_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

// Returns & credit notes (FRD §4.12).

const _credit = Color(0xFF8A5CF6);

/// Admin: record goods returned against [inv]. Returns the credit note number.
Future<String?> showReturnDialog(BuildContext context, Invoice inv) =>
    showAppDialog<String>(context, _ReturnForm(inv: inv), maxWidth: 720);

class _ReturnForm extends StatefulWidget {
  const _ReturnForm({required this.inv});
  final Invoice inv;

  @override
  State<_ReturnForm> createState() => _ReturnFormState();
}

class _ReturnFormState extends State<_ReturnForm> {
  late final _qty = [for (final _ in widget.inv.items) TextEditingController()];
  final _reason = TextEditingController();
  bool _restock = true;
  bool _busy = false;

  Invoice get inv => widget.inv;

  @override
  void dispose() {
    for (final c in [..._qty, _reason]) {
      c.dispose();
    }
    super.dispose();
  }

  num _left(int i) => roundQty(inv.items[i].qty - inv.returnedOf(i));

  List<ReturnInput> get _inputs => [
        for (var i = 0; i < _qty.length; i++)
          if (_qty[i].text.trim().isNotEmpty) ReturnInput(line: i, qty: num.tryParse(_qty[i].text.trim()) ?? double.nan),
      ];

  /// The priced return, or the reason it can't be priced yet.
  ({int total, String? error}) _preview() {
    final inputs = _inputs;
    if (inputs.isEmpty) return (total: 0, error: null);
    try {
      final r = computeReturn(
        items: inv.items,
        extraDiscountPaise: inv.extraDiscountPaise,
        returned: inv.returnedQty,
        creditedPaise: inv.creditedPaise,
        inputs: inputs,
      );
      return (total: r.totalPaise, error: null);
    } on CalcError catch (e) {
      return (total: 0, error: e.message);
    }
  }

  Future<void> _save() async {
    final p = _preview();
    if (_inputs.isEmpty) return showMessage(context, 'Enter the quantity returned for at least one item.', error: true);
    if (p.error != null) return showMessage(context, p.error!, error: true);
    if (_reason.text.trim().isEmpty) return showMessage(context, 'Enter the reason for the return.', error: true);
    setState(() => _busy = true);
    String? number;
    final ok = await runGuarded(context, () async {
      final r = await context.read<BillingService>().createCreditNote(
            invoiceId: inv.id,
            returns: _inputs,
            reason: _reason.text,
            restock: _restock,
          );
      number = r.number;
    }, success: 'Return recorded');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, number);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inventoryOn = context.watch<SystemProvider>().inventoryOn;
    final p = _preview();
    return DialogFrame(
      title: 'Return items · ${inv.number}',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy || p.total <= 0 ? null : _save,
          child: Text(_busy ? 'Saving…' : 'Create credit note${p.total > 0 ? ' · ${Money.format(p.total)}' : ''}'),
        ),
      ],
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${inv.customer.name} · invoiced ${fmtDate(inv.date)}', style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Text(
          'Enter how much of each item came back. The credit is worked out at the rate the shop paid '
          '(after discounts) and taken off the shop balance.',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < inv.items.length; i++) _lineRow(i, cs),
        const SizedBox(height: 14),
        TextField(
          controller: _reason,
          maxLength: 300,
          decoration: const InputDecoration(labelText: 'Reason *', hintText: 'e.g. Damaged in transit, wrong size'),
        ),
        if (inventoryOn)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _restock,
            onChanged: (v) => setState(() => _restock = v ?? true),
            title: const Text('Put the returned goods back into stock'),
            subtitle: const Text('Untick for damaged goods that cannot be sold again'),
          ),
        if (p.error != null) Text(p.error!, style: TextStyle(color: cs.error)),
        const Divider(height: 24),
        TotalRow('Credit to shop', Money.format(p.total), bold: true, big: true, color: _credit),
      ]),
    );
  }

  Widget _lineRow(int i, ColorScheme cs) {
    final l = inv.items[i];
    final left = _left(i);
    final done = inv.returnedOf(i);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              '${l.code} · sold ${formatQty(l.qty)} ${l.unit}'
              '${done > 0 ? ' · ${formatQty(done)} already returned' : ''}',
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
          ]),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 130,
          child: TextField(
            controller: _qty[i],
            enabled: left > 0,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.right,
            decoration: InputDecoration(
              isDense: true,
              labelText: left > 0 ? 'Qty (max ${formatQty(left)})' : 'All returned',
              suffixText: l.unit,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        IconButton(
          tooltip: 'Return all ${formatQty(left)}',
          onPressed: left > 0 ? () => setState(() => _qty[i].text = formatQty(left)) : null,
          icon: const Icon(Icons.keyboard_return, size: 18),
        ),
      ]),
    );
  }
}

/// Credit notes on one invoice, for the invoice screen.
class InvoiceReturnsCard extends StatelessWidget {
  const InvoiceReturnsCard({super.key, required this.inv});
  final Invoice inv;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<List<CreditNote>>(
      stream: context.read<BillingService>().creditNotesForInvoice(user, inv.id),
      builder: (context, snap) {
        final list = snap.data ?? const <CreditNote>[];
        if (list.isEmpty && !inv.hasReturns) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: SectionCard(
            title: 'Returns',
            child: Column(children: [
              for (final cn in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${cn.number} · ${cn.lines.length} item${cn.lines.length == 1 ? '' : 's'}',
                      style: TextStyle(fontWeight: FontWeight.w600, decoration: cn.cancelled ? TextDecoration.lineThrough : null)),
                  subtitle: Text('${fmtDate(cn.date)} · ${cn.reason}${cn.cancelled ? ' · CANCELLED' : ''}'),
                  trailing: Text('− ${Money.format(cn.totalPaise)}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: cn.cancelled ? cs.outline : _credit)),
                  onTap: () => showCreditNoteDetail(context, cn),
                ),
            ]),
          ),
        );
      },
    );
  }
}

Future<void> creditNoteAction(BuildContext context, CreditNote cn, String action) async {
  final settings = context.read<SettingsProvider>().value;
  final shop = context.read<CustomersProvider>().byId(cn.customerId);
  await runGuarded(context, () async {
    final bytes = await PdfService.instance.creditNote(settings, cn, shopBalancePaise: cn.cancelled ? null : shop?.outstanding);
    switch (action) {
      case 'print':
        await PdfService.instance.printPdf(bytes, PdfService.fileName(cn.number));
      case 'download':
        PdfService.instance.download(bytes, cn.number);
      default:
        await PdfService.instance.share(
          bytes,
          cn.number,
          phone: shop?.phone ?? cn.customer.phone,
          message: 'Credit note ${cn.number} from ${settings.name}\n'
              'Returned goods against invoice ${cn.invoiceNumber}: ${Money.format(cn.totalPaise)} credited to your account.'
              '${shop == null ? '' : '\nBalance due now: ${Money.format(shop.outstanding)}'}\nThank you!',
        );
    }
  });
}

Future<void> showCreditNoteDetail(BuildContext context, CreditNote cn) {
  final admin = context.read<SessionProvider>().isAdmin;
  final cs = Theme.of(context).colorScheme;
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Row(children: [
        Expanded(child: Text('Credit note ${cn.number}')),
        if (cn.cancelled) Pill('Cancelled', cs.error),
      ]),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(Money.format(cn.totalPaise), style: Theme.of(c).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            InfoLine('Shop', '${cn.customer.name} (${cn.customer.code})'),
            InfoLine('Invoice', cn.invoiceNumber),
            InfoLine('Date', fmtDateTime(cn.date)),
            InfoLine('Reason', cn.reason),
            InfoLine('Stock', cn.restocked ? 'Put back into stock' : 'Not put back'),
            if (cn.createdByName.isNotEmpty) InfoLine('Recorded by', cn.createdByName),
            if (cn.cancelled) InfoLine('Cancel reason', cn.cancelReason),
            const Divider(height: 20),
            for (final l in cn.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text('${l.name} × ${formatQty(l.qty)} ${l.unit}')),
                  Text(Money.format(l.amountPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
              ),
          ]),
        ),
      ),
      actions: [
        if (admin && !cn.cancelled)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: cs.error),
            onPressed: () async {
              final reason = await askReason(c,
                  title: 'Cancel ${cn.number}?',
                  message: 'The credit note is kept but marked cancelled. ${Money.format(cn.totalPaise)} is added back to the '
                      'shop balance${cn.restocked ? ' and the goods are taken out of stock again' : ''}.',
                  confirm: 'Cancel credit note');
              if (reason == null || !c.mounted) return;
              final ok =
                  await runGuarded(c, () => c.read<BillingService>().cancelCreditNote(cn.id, reason), success: 'Credit note cancelled');
              if (ok && c.mounted) Navigator.pop(c);
            },
            child: const Text('Cancel note'),
          ),
        TextButton(
          onPressed: () {
            Navigator.pop(c);
            context.go('/invoices/${cn.invoiceId}');
          },
          child: const Text('Open invoice'),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print'),
          onPressed: () => creditNoteAction(c, cn, 'print'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.share_outlined, size: 18),
          label: const Text('Share'),
          onPressed: () => creditNoteAction(c, cn, 'share'),
        ),
      ],
    ),
  );
}

/// All credit notes (admin: Returns).
class CreditNotesScreen extends StatefulWidget {
  const CreditNotesScreen({super.key});

  @override
  State<CreditNotesScreen> createState() => _CreditNotesScreenState();
}

class _CreditNotesScreenState extends State<CreditNotesScreen> {
  String _q = '';
  bool _showCancelled = false;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CreditNotesProvider>();
    final all = provider.items;
    final rows = all.where((n) => n.matches(_q) && (_showCancelled || !n.cancelled)).toList();
    final now = DateTime.now();
    final month = all
        .where((n) => !n.cancelled && n.date.toLocal().year == now.year && n.date.toLocal().month == now.month)
        .fold<int>(0, (s, n) => s + n.totalPaise);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return PageScaffold(
      title: 'Returns & credit notes',
      subtitle: 'Credited this month: ${Money.format(month)}',
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Credit note, invoice, shop or reason', onChanged: (v) => setState(() => _q = v)),
        FilterChip(
            label: const Text('Show cancelled'), selected: _showCancelled, onSelected: (v) => setState(() => _showCancelled = v)),
      ]),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.assignment_return_outlined,
                title: all.isEmpty ? 'No returns yet' : 'No credit notes match',
                message: all.isEmpty
                    ? 'To record a return, open the invoice and choose More → Return items. A credit note is created and the shop balance goes down.'
                    : null,
                action: all.isEmpty
                    ? OutlinedButton.icon(
                        onPressed: () => context.go('/invoices'),
                        icon: const Icon(Icons.request_quote_outlined, size: 18),
                        label: const Text('Go to invoices'),
                      )
                    : null,
              )
            : DataList<CreditNote>(
                rows: rows,
                onTap: (n) => showCreditNoteDetail(context, n),
                columns: [
                  ColumnSpec('Credit note', flex: 2, (n) => TwoLine(n.number, fmtDate(n.date), strike: n.cancelled)),
                  ColumnSpec('Shop', flex: 3, (n) => TwoLine(n.customer.name, '${n.customer.code} · ${n.customer.place}')),
                  ColumnSpec('Invoice', flex: 2, (n) => Text(n.invoiceNumber, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Reason', flex: 3, (n) => Text(n.reason, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Credit', flex: 2, numeric: true, (n) => Text(Money.format(n.totalPaise),
                      style: TextStyle(fontWeight: FontWeight.w600, decoration: n.cancelled ? TextDecoration.lineThrough : null))),
                ],
                mobileCard: (n) => Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TwoLine(n.customer.name, '${n.number} · ${fmtDate(n.date)}', strike: n.cancelled),
                      const SizedBox(height: 4),
                      Text('${n.invoiceNumber} · ${n.reason}${n.cancelled ? ' · CANCELLED' : ''}',
                          style: TextStyle(color: muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                  Text(Money.format(n.totalPaise), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
      ),
    );
  }
}
