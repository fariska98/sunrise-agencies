import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

/// Admin: company details printed on bills, numbering prefixes and the
/// salesman discount policy.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<SettingsProvider>();
    return PageScaffold(
      title: 'Settings',
      subtitle: 'Company details, bill numbering and discount policy',
      body: LiveListGate(
        loading: p.loading,
        error: p.error,
        // Key on the loaded value so the form starts from the saved settings.
        child: _SettingsForm(key: ValueKey(p.items.isEmpty ? 'empty' : 'loaded'), initial: p.value),
      ),
    );
  }
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm({super.key, required this.initial});
  final CompanySettings initial;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  final _form = GlobalKey<FormState>();
  late final CompanySettings s = widget.initial;
  late final _name = TextEditingController(text: s.name);
  late final _tagline = TextEditingController(text: s.tagline);
  late final _address = TextEditingController(text: s.address);
  late final _phone = TextEditingController(text: s.phone);
  late final _email = TextEditingController(text: s.email);
  late final _inv = TextEditingController(text: s.invoicePrefix);
  late final _ord = TextEditingController(text: s.orderPrefix);
  late final _rct = TextEditingController(text: s.receiptPrefix);
  late final _cn = TextEditingController(text: s.creditNotePrefix);
  late final _maxDisc = TextEditingController(text: formatQty(s.salesmanMaxDiscountPercent));
  late final _bank = TextEditingController(text: s.bankName);
  late final _acct = TextEditingController(text: s.bankAccount);
  late final _ifsc = TextEditingController(text: s.bankIfsc);
  late final _upi = TextEditingController(text: s.upiId);
  late final _footer = TextEditingController(text: s.invoiceFooter);
  late final _terms = TextEditingController(text: s.terms);
  bool _busy = false;

  List<TextEditingController> get _all =>
      [_name, _tagline, _address, _phone, _email, _inv, _ord, _rct, _cn, _maxDisc, _bank, _acct, _ifsc, _upi, _footer, _terms];

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  String? _prefix(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Required';
    if (!RegExp(r'^[A-Z0-9-]{1,8}$').hasMatch(t)) return 'Up to 8 capital letters, digits or -';
    return null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final next = CompanySettings(
      name: _name.text.trim(),
      tagline: _tagline.text.trim(),
      address: _address.text.trim(),
      phone: _phone.text.trim(),
      email: _email.text.trim(),
      invoicePrefix: _inv.text.trim(),
      orderPrefix: _ord.text.trim(),
      receiptPrefix: _rct.text.trim(),
      creditNotePrefix: _cn.text.trim(),
      salesmanMaxDiscountPercent: num.parse(_maxDisc.text.trim()),
      bankName: _bank.text.trim(),
      bankAccount: _acct.text.trim(),
      bankIfsc: _ifsc.text.trim().toUpperCase(),
      upiId: _upi.text.trim(),
      invoiceFooter: _footer.text.trim(),
      terms: _terms.text.trim(),
    );
    setState(() => _busy = true);
    final provider = context.read<SettingsProvider>();
    await runGuarded(
      context,
      () => provider.service.saveSettings(context.read<SessionProvider>().user!, provider.value, next),
      success: 'Settings saved',
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final upper = [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')), _UpperCase()];
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13);
    return Form(
      key: _form,
      child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const BillingEngineCard(),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Company (printed on invoices and receipts)',
              child: Column(children: [
                FieldRow(children: [
                  TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Business name *'),
                      validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null),
                  TextFormField(controller: _tagline, decoration: const InputDecoration(labelText: 'Tagline')),
                ]),
                const SizedBox(height: 14),
                TextFormField(controller: _address, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Address')),
                const SizedBox(height: 14),
                FieldRow(children: [
                  TextFormField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone')),
                  TextFormField(controller: _email, decoration: const InputDecoration(labelText: 'Email')),
                ]),
              ]),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Numbering',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Numbers restart every 1 April, e.g. ${_inv.text.isEmpty ? 'INV' : _inv.text}/26-27/0001. '
                    'A new prefix applies to bills created after saving.', style: muted),
                const SizedBox(height: 14),
                FieldRow(children: [
                  TextFormField(controller: _inv, inputFormatters: upper, decoration: const InputDecoration(labelText: 'Invoice prefix'),
                      validator: _prefix, onChanged: (_) => setState(() {})),
                  TextFormField(controller: _ord, inputFormatters: upper, decoration: const InputDecoration(labelText: 'Order prefix'), validator: _prefix),
                  TextFormField(controller: _rct, inputFormatters: upper, decoration: const InputDecoration(labelText: 'Receipt prefix'), validator: _prefix),
                ]),
                const SizedBox(height: 14),
                FieldRow(children: [
                  TextFormField(controller: _cn, inputFormatters: upper, decoration: const InputDecoration(labelText: 'Credit note prefix'), validator: _prefix),
                  const SizedBox.shrink(),
                  const SizedBox.shrink(),
                ]),
              ]),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Salesman discounts',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Rates always come from the price list. A salesman may give a line discount up to this limit, '
                    'and never below a product\'s minimum selling rate. 0 = no discounts. Admins are not limited.', style: muted),
                const SizedBox(height: 14),
                SizedBox(
                  width: 220,
                  child: TextFormField(
                    controller: _maxDisc,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Maximum discount', suffixText: '%'),
                    validator: (v) {
                      final n = num.tryParse((v ?? '').trim());
                      if (n == null || n < 0 || n > 100) return '0 to 100';
                      if ((n * 100).round() != n * 100) return 'At most 2 decimals';
                      return null;
                    },
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Payment details on invoices',
              child: Column(children: [
                FieldRow(children: [
                  TextFormField(controller: _bank, decoration: const InputDecoration(labelText: 'Bank name')),
                  TextFormField(controller: _acct, decoration: const InputDecoration(labelText: 'Account number')),
                ]),
                const SizedBox(height: 14),
                FieldRow(children: [
                  TextFormField(controller: _ifsc, decoration: const InputDecoration(labelText: 'IFSC')),
                  TextFormField(controller: _upi, decoration: const InputDecoration(labelText: 'UPI ID', hintText: 'name@bank')),
                ]),
                const SizedBox(height: 14),
                TextFormField(controller: _footer, decoration: const InputDecoration(labelText: 'Footer message')),
                const SizedBox(height: 14),
                TextFormField(controller: _terms, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Terms & conditions')),
              ]),
            ),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save settings')),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}

/// Test mode (free Spark plan) vs server-verified billing (Blaze plan).
class BillingEngineCard extends StatefulWidget {
  const BillingEngineCard({super.key});
  @override
  State<BillingEngineCard> createState() => _BillingEngineCardState();
}

class _BillingEngineCardState extends State<BillingEngineCard> {
  bool _busy = false;
  late final Stream<bool> _stream = context.read<BillingService>().watchServerBilling();

  Future<void> _switch(bool on) async {
    final service = context.read<BillingService>();
    final actor = context.read<SessionProvider>().user!;
    if (!on &&
        !await confirmAction(context,
            title: 'Switch back to test mode?',
            message: 'Bills will be calculated and saved by the app again, without server checks.',
            confirm: 'Switch')) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await service.setServerBilling(actor, on);
      if (mounted) showMessage(context, on ? 'Server-verified billing is on' : 'Billing is in test mode');
    } catch (e) {
      if (mounted) await showBlazeRequired(context, friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return StreamBuilder<bool>(
      stream: _stream,
      builder: (context, snap) {
        final server = snap.data ?? false;
        return SectionCard(
          title: 'Billing engine',
          trailing: Pill(server ? 'Server-verified' : 'Test mode', server ? const Color(0xFF1E9E61) : const Color(0xFFD98A00)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              server
                  ? 'Orders, invoices and payments are checked and saved by Cloud Functions on the server. '
                      'Totals, bill numbers and shop balances cannot be altered from a phone or browser.'
                  : 'All billing features work on the free Firebase plan: bills are calculated and saved by the app. '
                      'Use this for testing and approval.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            if (!server) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(10)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.workspace_premium_outlined, color: cs.secondary),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Needs the Firebase Blaze (billing) plan: server-verified billing – tamper-proof totals, '
                      'bill numbers and shop balances, checked on the server. Enable it after the plan is upgraded '
                      'and the Cloud Functions are deployed.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ]),
              ),
            ],
            const SizedBox(height: 14),
            if (server)
              OutlinedButton(onPressed: _busy ? null : () => _switch(false), child: const Text('Switch back to test mode'))
            else
              FilledButton.icon(
                onPressed: _busy ? null : () => _switch(true),
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.verified_user_outlined, size: 18),
                label: Text(_busy ? 'Checking server…' : 'Switch to server-verified billing'),
              ),
          ]),
        );
      },
    );
  }
}

/// Explains that a feature needs the Firebase Blaze plan.
Future<void> showBlazeRequired(BuildContext context, [String? message]) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: Icon(Icons.workspace_premium_outlined, color: Theme.of(c).colorScheme.secondary, size: 36),
        title: const Text('Available with the Blaze plan'),
        content: SizedBox(width: 420, child: Text(message ?? BillingService.blazeRequiredMessage)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
