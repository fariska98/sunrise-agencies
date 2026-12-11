import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/billing.dart';
import '../../models/customer.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../../services/pdf_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

/// Records a payment. With [invoice] the shop and invoice are fixed; with
/// [customer] the user picks one of the shop's open invoices or "on account";
/// with neither, the shop is picked first.
Future<void> showRecordPayment(BuildContext context, {Customer? customer, Invoice? invoice}) async {
  var shop = customer ?? (invoice == null ? null : context.read<CustomersProvider>().byId(invoice.customerId));
  if (shop == null && invoice == null) shop = await pickShop(context);
  if (shop == null || !context.mounted) return;
  final id = await showAppDialog<String>(context, _PaymentForm(customer: shop, invoice: invoice), maxWidth: 520);
  if (id == null || !context.mounted) return;
  await showReceiptActions(context, id);
}

/// After a payment is saved: offer to share or print the receipt.
Future<void> showReceiptActions(BuildContext context, String paymentId) async {
  final service = context.read<BillingService>();
  final payment = await service.getPayment(paymentId);
  if (payment == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.check_circle, color: Color(0xFF1E9E61), size: 40),
      title: Text('Receipt ${payment.number}'),
      content: Text('${Money.format(payment.amountPaise)} received from ${payment.customerName} by ${payment.method.label}.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        OutlinedButton.icon(
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print'),
          onPressed: () => receiptAction(c, payment, share: false),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.share_outlined, size: 18),
          label: const Text('Share'),
          onPressed: () => receiptAction(c, payment, share: true),
        ),
      ],
    ),
  );
}

Future<void> receiptAction(BuildContext context, Payment p, {required bool share}) async {
  final settings = context.read<SettingsProvider>().value;
  final shop = context.read<CustomersProvider>().byId(p.customerId);
  await runGuarded(context, () async {
    final bytes = await PdfService.instance.receipt(settings, p, shopBalancePaise: p.voided ? null : shop?.outstanding);
    if (share) {
      await PdfService.instance.share(
        bytes,
        p.number,
        phone: shop?.phone,
        message: 'Payment receipt ${p.number} from ${settings.name}\n'
            'Received ${Money.format(p.amountPaise)} (${p.method.label})'
            '${p.invoiceNumber == null ? '' : ' against invoice ${p.invoiceNumber}'}.'
            '${shop == null ? '' : '\nBalance due: ${Money.format(shop.outstanding)}'}\nThank you!',
      );
    } else {
      await PdfService.instance.printPdf(bytes, PdfService.fileName(p.number));
    }
  });
}

class _PaymentForm extends StatefulWidget {
  const _PaymentForm({required this.customer, this.invoice});
  final Customer customer;
  final Invoice? invoice;

  @override
  State<_PaymentForm> createState() => _PaymentFormState();
}

class _PaymentFormState extends State<_PaymentForm> {
  final _form = GlobalKey<FormState>();
  late String? _invoiceId = widget.invoice?.id;
  late final _amount = TextEditingController(text: widget.invoice == null ? '' : Money.toInput(widget.invoice!.balanceDuePaise));
  final _reference = TextEditingController();
  final _remarks = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  DateTime? _date;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _remarks.dispose();
    super.dispose();
  }

  List<Invoice> _openInvoices(BuildContext context) {
    final user = context.read<SessionProvider>().user!;
    return context
        .watch<InvoicesProvider>()
        .items
        .where((i) =>
            i.customerId == widget.customer.id &&
            !i.cancelled &&
            i.balanceDuePaise > 0 &&
            (user.isAdmin || i.salesmanId == user.uid))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    String? id;
    final ok = await runGuarded(context, () async {
      final r = await context.read<BillingService>().recordPayment(
            customerId: widget.customer.id,
            invoiceId: _invoiceId,
            amountPaise: Money.parse(_amount.text)!,
            method: _method,
            reference: _reference.text.trim(),
            remarks: _remarks.text.trim(),
            date: _date,
          );
      id = r.id;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final c = widget.customer;
    final cs = Theme.of(context).colorScheme;
    final open = widget.invoice == null ? _openInvoices(context) : <Invoice>[widget.invoice!];
    final selected = open.where((i) => i.id == _invoiceId).firstOrNull;

    return DialogFrame(
      title: 'Record payment',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save payment')),
      ],
      body: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Expanded(child: TwoLine(c.shopName, '${c.code} · ${c.place}')),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('Outstanding', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                Text(Money.format(c.outstanding), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ]),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String?>(
            initialValue: _invoiceId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Against'),
            items: [
              if (widget.invoice == null)
                const DropdownMenuItem(value: null, child: Text('On account (reduces the shop balance)')),
              for (final i in open)
                DropdownMenuItem(
                  value: i.id,
                  child: Text('${i.number} · ${fmtDate(i.date)} · due ${Money.format(i.balanceDuePaise)}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: widget.invoice != null
                ? null
                : (v) => setState(() {
                      _invoiceId = v;
                      final inv = open.where((i) => i.id == v).firstOrNull;
                      if (inv != null) _amount.text = Money.toInput(inv.balanceDuePaise);
                    }),
          ),
          if (widget.invoice == null && open.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                admin ? 'This shop has no unpaid invoices.' : 'No unpaid invoices of yours for this shop; the payment goes to the shop balance.',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Amount *', prefixText: '₹ '),
              validator: (v) {
                final p = Money.parse(v ?? '');
                if (p == null || p <= 0) return 'Enter the amount received';
                if (selected != null && p > selected.balanceDuePaise) {
                  return 'More than the balance (${Money.format(selected.balanceDuePaise)})';
                }
                return null;
              },
            ),
            DropdownButtonFormField<PaymentMethod>(
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Method'),
              items: [for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(m.label))],
              onChanged: (v) => setState(() => _method = v!),
            ),
          ]),
          if (_method != PaymentMethod.cash) ...[
            const SizedBox(height: 14),
            TextFormField(
              controller: _reference,
              decoration: InputDecoration(labelText: _method.needsReference ? 'Cheque no. / transaction ref. *' : 'Reference'),
              validator: (v) => _method.needsReference && (v ?? '').trim().isEmpty ? 'Enter the reference' : null,
            ),
          ],
          const SizedBox(height: 14),
          TextFormField(controller: _remarks, maxLength: 300, decoration: const InputDecoration(labelText: 'Remarks', counterText: '')),
          if (admin) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(_date == null ? 'Date: today' : 'Date: ${fmtDate(_date!)}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(context: context, initialDate: _date ?? now, firstDate: DateTime(now.year - 2), lastDate: now);
                  if (d != null) setState(() => _date = DateUtils.isSameDay(d, now) ? null : DateTime(d.year, d.month, d.day, 12));
                },
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
