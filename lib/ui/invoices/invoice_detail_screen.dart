import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/amount_words.dart';
import '../../core/money.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../../services/pdf_service.dart';
import '../billing/bill_widgets.dart';
import '../payments/payment_dialog.dart';
import '../returns/returns_ui.dart';
import '../widgets/common.dart';

class InvoiceDetailScreen extends StatelessWidget {
  const InvoiceDetailScreen({super.key, required this.invoiceId});
  final String invoiceId;

  @override
  Widget build(BuildContext context) {
    final service = context.read<BillingService>();
    final back = IconButton(tooltip: 'Back to invoices', icon: const Icon(Icons.arrow_back), onPressed: () => context.go('/invoices'));
    return StreamBuilder<Invoice?>(
      stream: service.watchInvoice(invoiceId),
      builder: (context, snap) {
        if (snap.hasError) {
          return PageScaffold(
            title: 'Invoice',
            leading: back,
            body: EmptyState(icon: Icons.lock_outline, title: 'Cannot open this invoice', message: friendlyError(snap.error!)),
          );
        }
        if (!snap.hasData && snap.connectionState != ConnectionState.active) {
          return const Center(child: CircularProgressIndicator());
        }
        final inv = snap.data;
        if (inv == null) {
          return PageScaffold(title: 'Invoice', leading: back, body: const EmptyState(icon: Icons.search_off, title: 'Invoice not found'));
        }
        return _InvoiceView(inv: inv, back: back);
      },
    );
  }
}

class _InvoiceView extends StatefulWidget {
  const _InvoiceView({required this.inv, required this.back});
  final Invoice inv;
  final Widget back;

  @override
  State<_InvoiceView> createState() => _InvoiceViewState();
}

class _InvoiceViewState extends State<_InvoiceView> {
  bool _pdfBusy = false;

  Invoice get inv => widget.inv;

  Future<void> _pdf(String action) async {
    final settings = context.read<SettingsProvider>().value;
    final shop = context.read<CustomersProvider>().byId(inv.customerId);
    setState(() => _pdfBusy = true);
    await runGuarded(context, () async {
      final bytes = await PdfService.instance.invoice(settings, inv);
      switch (action) {
        case 'print':
          await PdfService.instance.printPdf(bytes, PdfService.fileName(inv.number));
        case 'download':
          PdfService.instance.download(bytes, inv.number);
        case 'share':
          await PdfService.instance.share(
            bytes,
            inv.number,
            phone: shop?.phone ?? inv.customer.phone,
            message: invoiceShareMessage(settings, inv),
          );
      }
    });
    if (mounted) setState(() => _pdfBusy = false);
  }

  Future<void> _cancel() async {
    final reason = await askReason(
      context,
      title: 'Cancel ${inv.number}?',
      message: 'The invoice is kept for the record but no longer counts towards the shop balance or sales. '
          '${inv.orderId != null ? 'Its order goes back to "Confirmed". ' : ''}This cannot be undone.',
      confirm: 'Cancel invoice',
    );
    if (reason == null || !mounted) return;
    await runGuarded(context, () => context.read<BillingService>().cancelInvoice(inv.id, reason), success: 'Invoice cancelled');
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user!;
    final admin = user.isAdmin;
    final mine = admin || inv.salesmanId == user.uid;
    final service = context.read<BillingService>();
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 1180;

    final actions = <Widget>[
      PaymentStatusChip(inv),
      if (!inv.cancelled && inv.balanceDuePaise > 0 && mine)
        FilledButton.icon(
          onPressed: () => showRecordPayment(context, invoice: inv),
          icon: const Icon(Icons.payments_outlined, size: 18),
          label: const Text('Record payment'),
        ),
      FilledButton.tonalIcon(
        onPressed: _pdfBusy ? null : () => _pdf('share'),
        icon: const Icon(Icons.share_outlined, size: 18),
        label: const Text('Share'),
      ),
      OutlinedButton.icon(
        onPressed: _pdfBusy ? null : () => _pdf('print'),
        icon: const Icon(Icons.print_outlined, size: 18),
        label: const Text('Print'),
      ),
      PopupMenuButton<String>(
        tooltip: 'More',
        onSelected: (v) => switch (v) {
          'download' => _pdf('download'),
          'edit' => context.go('/invoices/${inv.id}/edit'),
          'dup' => context.go('/invoices/new?from=${inv.id}'),
          'order' => context.go('/orders/${inv.orderId}'),
          'shop' => context.go('/shops/${inv.customerId}'),
          'cancel' => _cancel(),
          'return' => showReturnDialog(context, inv),
          _ => null,
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'download', child: Text('Download PDF')),
          if (!inv.cancelled && mine && !inv.hasReturns) const PopupMenuItem(value: 'edit', child: Text('Edit invoice')),
          if (admin && !inv.cancelled) const PopupMenuItem(value: 'return', child: Text('Return items (credit note)')),
          const PopupMenuItem(value: 'dup', child: Text('Duplicate as new invoice')),
          if (inv.orderId != null) PopupMenuItem(value: 'order', child: Text('Open order ${inv.orderNumber ?? ''}')),
          const PopupMenuItem(value: 'shop', child: Text('Open shop')),
          if (admin && !inv.cancelled) PopupMenuItem(value: 'cancel', child: Text('Cancel invoice', style: TextStyle(color: cs.error))),
        ],
      ),
    ];

    final c = inv.customer;
    final billTo = SectionCard(
      title: 'Bill to',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        Text([c.owner, c.address, c.place].where((x) => x.isNotEmpty).join(', '), style: TextStyle(color: cs.onSurfaceVariant)),
        Text([c.code, c.phone].where((x) => x.isNotEmpty).join(' · '), style: TextStyle(color: cs.onSurfaceVariant)),
      ]),
    );

    final lines = SectionCard(
      title: 'Items (${inv.items.length})',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LinesTable(inv.items),
        const SizedBox(height: 14),
        Text(amountInWords(inv.grandTotalPaise), style: TextStyle(fontStyle: FontStyle.italic, color: cs.onSurfaceVariant)),
        if (inv.notes.isNotEmpty) ...[const SizedBox(height: 8), Text('Notes: ${inv.notes}')],
      ]),
    );

    final summary = SectionCard(
      title: 'Summary',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TotalsBlock(invoiceTotals(inv), chargesNote: inv.chargesNote),
        const SizedBox(height: 8),
        TotalRow('Paid', Money.format(inv.amountPaidPaise), color: const Color(0xFF1E9E61)),
        if (inv.creditedPaise > 0) TotalRow('Returns credited', '− ${Money.format(inv.creditedPaise)}', color: const Color(0xFF8A5CF6)),
        TotalRow('Balance due', Money.format(inv.cancelled ? 0 : inv.balanceDuePaise), bold: true,
            color: inv.balanceDuePaise > 0 && !inv.cancelled ? cs.error : null),
        const SizedBox(height: 12),
        InfoLine('Date', fmtDateTime(inv.date)),
        InfoLine('Salesman', inv.salesmanName),
        if (inv.createdByName.isNotEmpty && inv.createdByName != inv.salesmanName) InfoLine('Created by', inv.createdByName),
        if (inv.orderNumber != null) InfoLine('Order', inv.orderNumber!),
        InfoLine('Price list', inv.rateType.label),
        if (inv.revision > 1) InfoLine('Revision', '${inv.revision}${inv.updatedByName.isEmpty ? '' : ' · by ${inv.updatedByName}'}'),
      ]),
    );

    final payments = StreamBuilder<List<Payment>>(
      stream: service.paymentsForInvoice(user, inv.id),
      builder: (context, snap) {
        final list = snap.data ?? const <Payment>[];
        return SectionCard(
          title: 'Payments',
          child: list.isEmpty
              ? Text(snap.hasError ? friendlyError(snap.error!) : 'No payments recorded yet.', style: TextStyle(color: cs.onSurfaceVariant))
              : Column(children: [
                  for (final p in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${p.number} · ${p.method.label}',
                          style: TextStyle(fontWeight: FontWeight.w600, decoration: p.voided ? TextDecoration.lineThrough : null)),
                      subtitle: Text('${fmtDate(p.date)} · ${p.collectedByName}${p.voided ? ' · VOID: ${p.voidReason}' : ''}'),
                      trailing: Text(Money.format(p.amountPaise), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      onTap: () => context.go('/payments?receipt=${p.id}'),
                    ),
                ]),
        );
      },
    );

    final revisions = !admin || inv.revision <= 1
        ? null
        : StreamBuilder<List<InvoiceRevision>>(
            stream: service.revisions(inv.id),
            builder: (context, snap) => SectionCard(
              title: 'Earlier versions',
              child: Column(children: [
                for (final r in snap.data ?? const <InvoiceRevision>[])
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text('Revision ${r.invoice.revision} · ${Money.format(r.invoice.grandTotalPaise)}'),
                    subtitle: Text('Replaced ${r.revisedAt == null ? '' : fmtDateTime(r.revisedAt!)} by ${r.revisedByName}'),
                    children: [LinesTable(r.invoice.items), TotalsBlock(invoiceTotals(r.invoice), chargesNote: r.invoice.chargesNote)],
                  ),
              ]),
            ),
          );

    final banner = inv.cancelled
        ? Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(10)),
            child: Text('Cancelled${inv.cancelReason.isEmpty ? '' : ': ${inv.cancelReason}'}',
                style: TextStyle(color: cs.onErrorContainer, fontWeight: FontWeight.w600)),
          )
        : null;

    return PageScaffold(
      title: inv.number,
      subtitle: '${c.name} · ${fmtDate(inv.date)}',
      leading: widget.back,
      actions: actions,
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
                  ?banner,
                  billTo,
                  const SizedBox(height: 16),
                  lines,
                  if (revisions != null) ...[const SizedBox(height: 16), revisions],
                ]),
              ),
              const SizedBox(width: 20),
              SizedBox(
                width: 380,
                child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
                  summary,
                  const SizedBox(height: 16),
                  payments,
                  InvoiceReturnsCard(inv: inv),
                ]),
              ),
            ])
          : ListView(padding: const EdgeInsets.only(bottom: 28), children: [
              ?banner,
              billTo,
              const SizedBox(height: 16),
              summary,
              const SizedBox(height: 16),
              lines,
              const SizedBox(height: 16),
              payments,
              InvoiceReturnsCard(inv: inv),
              if (revisions != null) ...[const SizedBox(height: 16), revisions],
            ]),
    );
  }
}
