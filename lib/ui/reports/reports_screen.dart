import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../core/money.dart';
import '../../core/reports.dart';
import '../../core/theme.dart';
import '../../models/billing.dart';
import '../../providers/data_providers.dart';
import '../../services/report_service.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';
import 'report_widgets.dart';

enum _Report {
  trend('Day by day'),
  salesmen('Salesman-wise'),
  shops('Shop-wise'),
  products('Product-wise'),
  collections('Payment collection'),
  returns('Returns'),
  outstanding('Outstanding'),
  unpaid('Unpaid & partly paid');

  const _Report(this.label);
  final String label;

  /// Reports about money owed now, not about the selected period.
  bool get allTime => this == outstanding || this == unpaid;
}

/// Admin statistics: sales, collections and dues for any period, broken down
/// by salesman, shop and product, plus who owes what. Every table exports CSV.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  Period _period = Period.thisMonth;
  DateSpan _span = spanFor(Period.thisMonth, DateTime.now());
  _Report _report = _Report.trend;

  String get _fileSuffix =>
      '${_span.from.toIso8601String().substring(0, 10)}_to_${_span.lastDay.toIso8601String().substring(0, 10)}';

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Reports & Statistics',
      subtitle: 'Sales, collections and dues. Tap a row to open it; export any table to Excel or CSV.',
      toolbar: PeriodPicker(
        period: _period,
        span: _span,
        onChanged: (p, s) => setState(() {
          _period = p!;
          _span = s!;
        }),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        ReportBuilder(
          span: _span,
          builder: (context, data, refreshing) {
            final s = summarize(data.invoices, data.payments, data.orders);
            final points = trend(data.span, data.invoices, data.payments);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (refreshing) const LinearProgressIndicator(minHeight: 2),
              StatGrid([
                StatCard(
                  label: 'Sales',
                  value: Money.format(s.salesPaise),
                  icon: Icons.trending_up,
                  caption: '${s.invoiceCount} ${s.invoiceCount == 1 ? 'invoice' : 'invoices'}'
                      '${s.invoiceCount > 0 ? ' · avg ${Money.format(s.averageBillPaise)}' : ''}'
                      '${data.returnsPaise > 0 ? ' · returns − ${Money.format(data.returnsPaise)}' : ''}',
                ),
                StatCard(
                  label: 'Collected',
                  value: Money.format(s.collectedPaise),
                  icon: Icons.payments_outlined,
                  color: const Color(0xFF1E9E61),
                  caption: '${s.paymentCount} ${s.paymentCount == 1 ? 'payment' : 'payments'}',
                ),
                StatCard(
                  label: 'Still due on these bills',
                  value: Money.format(s.balanceDuePaise),
                  icon: Icons.account_balance_wallet_outlined,
                  color: Brand.orange,
                  caption: 'Discounts given ${Money.format(s.discountPaise)}',
                ),
                StatCard(
                  label: 'Orders placed',
                  value: '${s.orderCount}',
                  icon: Icons.receipt_long_outlined,
                  color: const Color(0xFF8A5CF6),
                  caption: 'Worth ${Money.format(s.orderValuePaise)}',
                ),
              ]),
              const SizedBox(height: 16),
              SectionCard(
                title: points.length == data.span.days ? 'Sales by day' : 'Sales by month',
                child: SalesTrendChart(points),
              ),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final r in _Report.values)
                  ChoiceChip(
                    label: Text(r.allTime ? '${r.label} (now)' : r.label),
                    selected: _report == r,
                    onSelected: (_) => setState(() => _report = r),
                  ),
              ]),
              const SizedBox(height: 12),
              _table(data, points),
            ]);
          },
        ),
      ]),
    );
  }

  Widget _table(ReportData data, List<TrendPoint> points) {
    String m(int p) => Money.format(p);
    final period = _span.label;
    switch (_report) {
      case _Report.trend:
        final daily = points.length == data.span.days;
        return ReportTable(
          title: daily ? 'Daily sales' : 'Monthly sales',
          subtitle: period,
          fileName: '${daily ? 'daily' : 'monthly'}-sales_$_fileSuffix',
          columns: const [
            ReportColumn('Date'),
            ReportColumn('Invoices', numeric: true),
            ReportColumn('Sales', numeric: true),
            ReportColumn('Collected', numeric: true),
          ],
          rows: [
            for (final p in points.reversed.where((p) => !p.start.isAfter(DateTime.now())))
              ReportRow([p.longLabel, '${p.invoices}', m(p.salesPaise), m(p.collectedPaise)],
                  csv: [p.longLabel, p.invoices, p.salesPaise / 100, p.collectedPaise / 100]),
          ],
          footer: _totalRow(points.fold(0, (s, p) => s + p.invoices), points.fold(0, (s, p) => s + p.salesPaise),
              points.fold(0, (s, p) => s + p.collectedPaise)),
        );
      case _Report.salesmen:
        final rows = bySalesman(data.invoices, data.payments);
        return ReportTable(
          title: 'Salesman-wise sales',
          subtitle: '$period · collections are counted for whoever collected',
          fileName: 'salesman-sales_$_fileSuffix',
          columns: const [
            ReportColumn('Salesman'),
            ReportColumn('Invoices', numeric: true),
            ReportColumn('Sales', numeric: true),
            ReportColumn('Collected', numeric: true),
            ReportColumn('Due on their bills', numeric: true),
          ],
          rows: [
            for (final r in rows)
              ReportRow([r.label, '${r.invoices}', m(r.salesPaise), m(r.collectedPaise), m(r.balanceDuePaise)],
                  csv: [r.label, r.invoices, r.salesPaise / 100, r.collectedPaise / 100, r.balanceDuePaise / 100]),
          ],
          footer: _groupTotal(rows),
        );
      case _Report.shops:
        final rows = byShop(data.invoices, data.payments);
        return ReportTable(
          title: 'Shop-wise sales (top customers first)',
          subtitle: period,
          fileName: 'shop-sales_$_fileSuffix',
          columns: const [
            ReportColumn('Shop'),
            ReportColumn('Code · place'),
            ReportColumn('Invoices', numeric: true),
            ReportColumn('Sales', numeric: true),
            ReportColumn('Collected', numeric: true),
            ReportColumn('Due on these bills', numeric: true),
          ],
          rows: [
            for (final r in rows)
              ReportRow(
                [r.label, r.sub, '${r.invoices}', m(r.salesPaise), m(r.collectedPaise), m(r.balanceDuePaise)],
                csv: [r.label, r.sub, r.invoices, r.salesPaise / 100, r.collectedPaise / 100, r.balanceDuePaise / 100],
                onTap: () => context.go('/ledger/${r.key}'),
              ),
          ],
          footer: () {
            final t = _groupTotal(rows);
            return ReportRow(['Total', '', ...t.cells.skip(1)], csv: ['Total', '', ...t.csv!.skip(1)]);
          }(),
        );
      case _Report.products:
        final rows = byProduct(data.invoices);
        return ReportTable(
          title: 'Product-wise sales (top sellers first)',
          subtitle: '$period · value is line totals, before any bill discount',
          fileName: 'product-sales_$_fileSuffix',
          columns: const [
            ReportColumn('Product'),
            ReportColumn('Code'),
            ReportColumn('Quantity', numeric: true),
            ReportColumn('Invoices', numeric: true),
            ReportColumn('Value', numeric: true),
          ],
          rows: [
            for (final r in rows)
              ReportRow([r.name, r.code, '${formatQty(r.qty)} ${r.unit}', '${r.invoices}', m(r.valuePaise)],
                  csv: [r.name, r.code, r.qty, r.invoices, r.valuePaise / 100]),
          ],
        );
      case _Report.collections:
        final methods = byMethod(data.payments);
        final pays = livePayments(data.payments).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ReportTable(
            title: 'Collections by method',
            subtitle: period,
            fileName: 'collections-by-method_$_fileSuffix',
            columns: const [
              ReportColumn('Method'),
              ReportColumn('Payments', numeric: true),
              ReportColumn('Amount', numeric: true),
            ],
            rows: [
              for (final (method, n, amt) in methods)
                ReportRow([method.label, '$n', m(amt)], csv: [method.label, n, amt / 100]),
            ],
            footer: ReportRow(
              ['Total', '${pays.length}', m(pays.fold(0, (s, p) => s + p.amountPaise))],
              csv: ['Total', pays.length, pays.fold<int>(0, (s, p) => s + p.amountPaise) / 100],
            ),
          ),
          const SizedBox(height: 16),
          ReportTable(
            title: 'Payments received',
            subtitle: '$period · voided payments left out',
            fileName: 'payments_$_fileSuffix',
            columns: const [
              ReportColumn('Receipt'),
              ReportColumn('Date'),
              ReportColumn('Shop'),
              ReportColumn('Method'),
              ReportColumn('For'),
              ReportColumn('Collected by'),
              ReportColumn('Amount', numeric: true),
            ],
            rows: [
              for (final p in pays)
                ReportRow(
                  [p.number, fmtDate(p.date), p.customerName, p.method.label, p.invoiceNumber ?? 'On account', p.collectedByName, m(p.amountPaise)],
                  csv: [p.number, fmtDate(p.date), p.customerName, p.method.label, p.invoiceNumber ?? 'On account', p.collectedByName, p.amountPaise / 100],
                  onTap: () => context.go('/payments?receipt=${p.id}'),
                ),
            ],
          ),
        ]);
      case _Report.returns:
        final notes = data.creditNotes.where((n) => !n.cancelled).toList();
        return ReportTable(
          title: 'Returns (credit notes)',
          subtitle: '$period · cancelled credit notes left out',
          fileName: 'returns_$_fileSuffix',
          empty: 'No returns in this period.',
          columns: const [
            ReportColumn('Credit note'),
            ReportColumn('Date'),
            ReportColumn('Shop'),
            ReportColumn('Invoice'),
            ReportColumn('Items'),
            ReportColumn('Reason'),
            ReportColumn('Credit', numeric: true),
          ],
          rows: [
            for (final n in notes)
              ReportRow(
                [
                  n.number,
                  fmtDate(n.date),
                  n.customer.name,
                  n.invoiceNumber,
                  n.lines.map((l) => '${l.name} × ${formatQty(l.qty)}').join(', '),
                  n.reason,
                  m(n.totalPaise),
                ],
                csv: [
                  n.number,
                  fmtDate(n.date),
                  n.customer.name,
                  n.invoiceNumber,
                  n.lines.map((l) => '${l.name} × ${formatQty(l.qty)}').join(', '),
                  n.reason,
                  n.totalPaise / 100,
                ],
                onTap: () => context.go('/invoices/${n.invoiceId}'),
              ),
          ],
          footer: ReportRow(['Total', '', '', '', '', '', m(data.returnsPaise)],
              csv: ['Total', '', '', '', '', '', data.returnsPaise / 100]),
        );
      case _Report.outstanding:
        return _outstanding();
      case _Report.unpaid:
        return const _UnpaidInvoices();
    }
  }

  ReportRow _totalRow(int invoices, int sales, int collected) => ReportRow(
        ['Total', '$invoices', Money.format(sales), Money.format(collected)],
        csv: ['Total', invoices, sales / 100, collected / 100],
      );

  ReportRow _groupTotal(List<GroupRow> rows) {
    int sum(int Function(GroupRow) f) => rows.fold(0, (s, r) => s + f(r));
    final inv = sum((r) => r.invoices), sales = sum((r) => r.salesPaise);
    final col = sum((r) => r.collectedPaise), due = sum((r) => r.balanceDuePaise);
    return ReportRow(
      ['Total', '$inv', Money.format(sales), Money.format(col), Money.format(due)],
      csv: ['Total', inv, sales / 100, col / 100, due / 100],
    );
  }

  Widget _outstanding() {
    final shops = context.watch<CustomersProvider>().items.where((c) => c.outstanding != 0).toList()
      ..sort((a, b) => b.outstanding.compareTo(a.outstanding));
    final total = shops.fold<int>(0, (s, c) => s + c.outstanding);
    final over = shops.where((c) => c.overCreditLimit).length;
    return ReportTable(
      title: 'Outstanding by shop',
      subtitle: 'As of now · opening balance + invoices − payments'
          '${over == 0 ? '' : ' · $over over credit limit (highlighted)'}',
      fileName: 'outstanding_${DateTime.now().toIso8601String().substring(0, 10)}',
      empty: 'No shop owes anything.',
      columns: const [
        ReportColumn('Shop'),
        ReportColumn('Code'),
        ReportColumn('Place'),
        ReportColumn('Phone'),
        ReportColumn('Credit limit', numeric: true),
        ReportColumn('Outstanding', numeric: true),
      ],
      rows: [
        for (final c in shops)
          ReportRow(
            [c.shopName, c.code, c.place, c.phone, c.creditLimit == null ? '—' : Money.format(c.creditLimit!), Money.format(c.outstanding)],
            csv: [c.shopName, c.code, c.place, c.phone, c.creditLimit == null ? '' : c.creditLimit! / 100, c.outstanding / 100],
            highlight: c.overCreditLimit,
            onTap: () => context.go('/ledger/${c.id}'),
          ),
      ],
      footer: ReportRow(['Total', '', '', '', '', Money.format(total)], csv: ['Total', '', '', '', '', total / 100]),
    );
  }
}

/// Every invoice still waiting for money, oldest first, whatever its date.
class _UnpaidInvoices extends StatefulWidget {
  const _UnpaidInvoices();

  @override
  State<_UnpaidInvoices> createState() => _UnpaidInvoicesState();
}

class _UnpaidInvoicesState extends State<_UnpaidInvoices> {
  late final Stream<List<Invoice>> _stream = context.read<ReportService>().unpaidInvoices();
  PaymentStatus? _only;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Invoice>>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return EmptyState(icon: Icons.error_outline, title: 'Could not load', message: friendlyError(snap.error!));
        }
        if (!snap.hasData) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
        final all = snap.data!;
        final list = _only == null ? all : all.where((i) => i.paymentStatus == _only).toList();
        final today = DateTime.now();
        final due = list.fold<int>(0, (s, i) => s + i.balanceDuePaise);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, children: [
            for (final (label, s) in [('All', null), ('Unpaid', PaymentStatus.unpaid), ('Partly paid', PaymentStatus.partial)])
              FilterChip(
                label: Text('$label (${s == null ? all.length : all.where((i) => i.paymentStatus == s).length})'),
                selected: _only == s,
                onSelected: (_) => setState(() => _only = s),
              ),
          ]),
          const SizedBox(height: 10),
          ReportTable(
            title: 'Unpaid & partly paid invoices',
            subtitle: 'All dates · oldest first',
            fileName: 'unpaid-invoices_${today.toIso8601String().substring(0, 10)}',
            empty: 'Every invoice is paid.',
            columns: const [
              ReportColumn('Invoice'),
              ReportColumn('Date'),
              ReportColumn('Days', numeric: true),
              ReportColumn('Shop'),
              ReportColumn('Salesman'),
              ReportColumn('Status'),
              ReportColumn('Total', numeric: true),
              ReportColumn('Paid', numeric: true),
              ReportColumn('Balance', numeric: true),
            ],
            rows: [
              for (final i in list)
                () {
                  final age = today.difference(i.date.toLocal()).inDays;
                  return ReportRow(
                    [
                      i.number, fmtDate(i.date), '$age', i.customer.name, i.salesmanName, i.paymentStatus.label,
                      Money.format(i.grandTotalPaise), Money.format(i.amountPaidPaise), Money.format(i.balanceDuePaise),
                    ],
                    csv: [
                      i.number, fmtDate(i.date), age, i.customer.name, i.salesmanName, i.paymentStatus.label,
                      i.grandTotalPaise / 100, i.amountPaidPaise / 100, i.balanceDuePaise / 100,
                    ],
                    onTap: () => context.go('/invoices/${i.id}'),
                  );
                }(),
            ],
            footer: ReportRow(
              ['Total', '', '', '', '', '', '', '', Money.format(due)],
              csv: ['Total', '', '', '', '', '', '', '', due / 100],
            ),
          ),
        ]);
      },
    );
  }
}
