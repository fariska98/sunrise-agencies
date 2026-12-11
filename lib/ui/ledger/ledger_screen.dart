import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../core/reports.dart';
import '../../core/theme.dart';
import '../../models/billing.dart';
import '../../models/customer.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../../services/pdf_service.dart';
import '../../services/report_service.dart';
import '../billing/bill_widgets.dart';
import '../reports/report_widgets.dart';
import '../widgets/common.dart';

String _bal(int p) => p == 0 ? Money.format(0) : '${Money.format(p.abs())} ${p < 0 ? 'Cr' : 'Dr'}';

/// Customer Ledger, step 1: choose a shop (those owing most first).
class LedgerPickerScreen extends StatefulWidget {
  const LedgerPickerScreen({super.key});

  @override
  State<LedgerPickerScreen> createState() => _LedgerPickerScreenState();
}

class _LedgerPickerScreenState extends State<LedgerPickerScreen> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CustomersProvider>();
    final cs = Theme.of(context).colorScheme;
    final shops = provider.items.where((c) => c.matches(_q)).toList()
      ..sort((a, b) {
        final c = b.outstanding.compareTo(a.outstanding);
        return c != 0 ? c : a.shopName.toLowerCase().compareTo(b.shopName.toLowerCase());
      });
    return PageScaffold(
      title: 'Customer Ledger',
      subtitle: 'Each shop\'s account: opening balance, invoices, payments and running balance.',
      toolbar: SearchField(hint: 'Shop, owner, place, code or phone', onChanged: (v) => setState(() => _q = v)),
      body: provider.loading
          ? const Center(child: CircularProgressIndicator())
          : shops.isEmpty
              ? const EmptyState(icon: Icons.storefront_outlined, title: 'No matching shops')
              : Card(
                  child: ListView.separated(
                    itemCount: shops.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = shops[i];
                      return ListTile(
                        title: Text(c.shopName, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text([c.code, c.place, if (!c.active) 'inactive'].where((s) => s.isNotEmpty).join(' · ')),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(_bal(c.outstanding),
                              style: TextStyle(fontWeight: FontWeight.w700, color: c.overCreditLimit ? cs.error : null)),
                          const SizedBox(width: 6),
                          const Icon(Icons.chevron_right),
                        ]),
                        onTap: () => context.go('/ledger/${c.id}'),
                      );
                    },
                  ),
                ),
    );
  }
}

/// Customer Ledger, step 2: one shop's account with running balance, as a
/// table, CSV or PDF statement (print / download / share on WhatsApp).
class LedgerScreen extends StatefulWidget {
  const LedgerScreen({super.key, required this.customerId});
  final String customerId;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  Period? _period;
  DateSpan? _span;
  Stream<(List<Invoice>, List<Payment>, List<CreditNote>)>? _stream;
  bool _pdfBusy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final user = context.read<SessionProvider>().user;
    if (_stream != null || user == null) return;
    final billing = context.read<BillingService>();
    _stream = combineLatest3(
      billing.invoicesForCustomer(user, widget.customerId),
      billing.paymentsForCustomer(user, widget.customerId),
      billing.creditNotesForCustomer(user, widget.customerId),
      (List<Invoice> i, List<Payment> p, List<CreditNote> n) => (i, p, n),
    );
  }

  Future<void> _pdf(String action, Customer c, Ledger l) async {
    final settings = context.read<SettingsProvider>().value;
    setState(() => _pdfBusy = true);
    await runGuarded(context, () async {
      final bytes = await PdfService.instance.statement(settings, c, l, span: _span);
      final name = 'Statement ${c.code}';
      switch (action) {
        case 'print':
          await PdfService.instance.printPdf(bytes, PdfService.fileName(name));
        case 'download':
          PdfService.instance.download(bytes, name);
        case 'share':
          await PdfService.instance.share(
            bytes,
            name,
            phone: c.phone,
            message: 'Account statement from ${settings.name}\n'
                '${c.shopName} · ${_span?.label ?? 'all dates'}\n'
                '${l.closingPaise < 0 ? 'Advance with us' : 'Balance due'}: ${Money.format(l.closingPaise.abs())}'
                '${settings.upiId.isEmpty ? '' : '\nUPI: ${settings.upiId}'}\nThank you!',
          );
      }
    });
    if (mounted) setState(() => _pdfBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final customers = context.watch<CustomersProvider>();
    final c = customers.byId(widget.customerId);
    final back = IconButton(tooltip: 'All shops', icon: const Icon(Icons.arrow_back), onPressed: () => context.go('/ledger'));
    if (c == null) {
      return PageScaffold(
        title: 'Customer Ledger',
        leading: back,
        body: customers.loading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(icon: Icons.storefront_outlined, title: 'Shop not found'),
      );
    }
    return StreamBuilder<(List<Invoice>, List<Payment>, List<CreditNote>)>(
      stream: _stream,
      builder: (context, snap) {
        final ledger = snap.hasData
            ? buildLedger(
                openingBalancePaise: c.openingBalance,
                invoices: snap.data!.$1,
                payments: snap.data!.$2,
                creditNotes: snap.data!.$3,
                span: _span)
            : null;
        return PageScaffold(
          title: c.shopName,
          subtitle: 'Ledger · ${[c.code, c.place, c.phone].where((s) => s.isNotEmpty).join(' · ')}',
          leading: back,
          actions: [
            OutlinedButton.icon(
              onPressed: () => context.go('/shops/${c.id}'),
              icon: const Icon(Icons.storefront_outlined, size: 18),
              label: const Text('Shop'),
            ),
            FilledButton.tonalIcon(
              onPressed: ledger == null || _pdfBusy ? null : () => _pdf('share', c, ledger),
              icon: const Icon(Icons.share_outlined, size: 18),
              label: const Text('Share statement'),
            ),
            OutlinedButton.icon(
              onPressed: ledger == null || _pdfBusy ? null : () => _pdf('print', c, ledger),
              icon: const Icon(Icons.print_outlined, size: 18),
              label: const Text('Print'),
            ),
            IconButton(
              tooltip: 'Download PDF',
              onPressed: ledger == null || _pdfBusy ? null : () => _pdf('download', c, ledger),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          ],
          toolbar: PeriodPicker(
            allowAllTime: true,
            period: _period,
            span: _span,
            onChanged: (p, s) => setState(() {
              _period = p;
              _span = s;
            }),
          ),
          body: snap.hasError
              ? EmptyState(icon: Icons.error_outline, title: 'Could not load', message: friendlyError(snap.error!))
              : ledger == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(padding: const EdgeInsets.only(bottom: 28), children: [
                      StatGrid([
                        StatCard(
                          label: _span == null ? 'Opening balance' : 'Brought forward',
                          value: _bal(ledger.openingPaise),
                          icon: Icons.flag_outlined,
                          color: const Color(0xFF8A5CF6),
                        ),
                        StatCard(label: 'Invoiced', value: Money.format(ledger.debitPaise), icon: Icons.request_quote_outlined),
                        StatCard(
                          label: ledger.entries.any((e) => e.kind == LedgerKind.credit) ? 'Received & returns' : 'Received',
                          value: Money.format(ledger.creditPaise),
                          icon: Icons.payments_outlined,
                          color: const Color(0xFF1E9E61),
                        ),
                        StatCard(
                          label: ledger.closingPaise < 0 ? 'Advance with us' : 'Closing balance',
                          value: _bal(ledger.closingPaise),
                          icon: Icons.account_balance_wallet_outlined,
                          color: c.overCreditLimit ? Theme.of(context).colorScheme.error : Brand.orange,
                          caption: c.creditLimit == null ? null : 'Credit limit ${Money.format(c.creditLimit!)}',
                        ),
                      ]),
                      if (_span == null && ledger.closingPaise != c.outstanding) ...[
                        const SizedBox(height: 12),
                        Text(
                          'The shop\'s stored balance is ${_bal(c.outstanding)}, which differs from this ledger. '
                          'It updates within moments of a new bill or payment; if it stays different, tell the developer.',
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ],
                      const SizedBox(height: 16),
                      ReportTable(
                        title: 'Transactions',
                        subtitle: '${_span?.label ?? 'All dates'} · cancelled invoices and voided payments are left out',
                        fileName: 'ledger_${c.code}',
                        empty: 'No invoices or payments in this period.',
                        columns: const [
                          ReportColumn('Date'),
                          ReportColumn('Particulars'),
                          ReportColumn('Ref.'),
                          ReportColumn('Debit', numeric: true),
                          ReportColumn('Credit', numeric: true),
                          ReportColumn('Balance', numeric: true),
                        ],
                        rows: [
                          for (final e in ledger.entries)
                            ReportRow(
                              [
                                e.date == null ? '' : fmtDate(e.date!),
                                e.particulars,
                                e.reference,
                                e.debitPaise == 0 ? '' : Money.format(e.debitPaise),
                                e.creditPaise == 0 ? '' : Money.format(e.creditPaise),
                                _bal(e.balancePaise),
                              ],
                              csv: [
                                e.date == null ? '' : fmtDate(e.date!),
                                e.particulars,
                                e.reference,
                                e.debitPaise == 0 ? '' : e.debitPaise / 100,
                                e.creditPaise == 0 ? '' : e.creditPaise / 100,
                                e.balancePaise / 100,
                              ],
                              onTap: switch (e.kind) {
                                LedgerKind.invoice => () => context.go('/invoices/${e.id}'),
                                LedgerKind.payment => () => context.go('/payments?receipt=${e.id}'),
                                LedgerKind.credit => () => context.go('/credit-notes'),
                                LedgerKind.opening => null,
                              },
                            ),
                        ],
                        footer: ReportRow(
                          ['', 'Closing balance', '', Money.format(ledger.debitPaise), Money.format(ledger.creditPaise), _bal(ledger.closingPaise)],
                          csv: ['', 'Closing balance', '', ledger.debitPaise / 100, ledger.creditPaise / 100, ledger.closingPaise / 100],
                        ),
                      ),
                    ]),
        );
      },
    );
  }
}
