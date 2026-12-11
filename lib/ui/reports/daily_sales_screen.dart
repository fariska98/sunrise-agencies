import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../core/money.dart';
import '../../core/reports.dart';
import '../../core/theme.dart';
import '../widgets/common.dart';
import 'report_widgets.dart';

/// Salesman: one day's own sales — bills, collections, orders and items sold.
class DailySalesScreen extends StatefulWidget {
  const DailySalesScreen({super.key});

  @override
  State<DailySalesScreen> createState() => _DailySalesScreenState();
}

class _DailySalesScreenState extends State<DailySalesScreen> {
  DateTime _day = DateUtils.dateOnly(DateTime.now());

  bool get _isToday => DateUtils.isSameDay(_day, DateTime.now());

  void _shift(int days) => setState(() => _day = DateTime(_day.year, _day.month, _day.day + days));

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(now.year - 3), lastDate: now);
    if (d != null) setState(() => _day = DateUtils.dateOnly(d));
  }

  @override
  Widget build(BuildContext context) {
    final day = DateSpan.day(_day);
    final key = DateFormat('yyyy-MM-dd').format(_day);
    return PageScaffold(
      title: 'Daily Sales',
      subtitle: 'Your bills, collections and orders for one day.',
      toolbar: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        IconButton.outlined(tooltip: 'Previous day', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left)),
        OutlinedButton.icon(
          onPressed: _pick,
          icon: const Icon(Icons.event_outlined, size: 18),
          label: Text(_isToday ? 'Today · ${DateFormat('EEE, d MMM yyyy').format(_day)}' : DateFormat('EEE, d MMM yyyy').format(_day)),
        ),
        IconButton.outlined(tooltip: 'Next day', onPressed: _isToday ? null : () => _shift(1), icon: const Icon(Icons.chevron_right)),
        if (!_isToday) TextButton(onPressed: () => setState(() => _day = DateUtils.dateOnly(DateTime.now())), child: const Text('Today')),
      ]),
      body: ListView(padding: const EdgeInsets.only(bottom: 28), children: [
        ReportBuilder(
          span: day,
          builder: (context, data, refreshing) {
            final s = summarize(data.invoices, data.payments, data.orders);
            final methods = byMethod(data.payments);
            final products = byProduct(data.invoices);
            final pays = livePayments(data.payments).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (refreshing) const LinearProgressIndicator(minHeight: 2),
              StatGrid([
                StatCard(
                  label: 'Sales',
                  value: Money.format(s.salesPaise),
                  icon: Icons.today_outlined,
                  caption: '${s.invoiceCount} ${s.invoiceCount == 1 ? 'invoice' : 'invoices'}',
                ),
                StatCard(
                  label: 'Collected',
                  value: Money.format(s.collectedPaise),
                  icon: Icons.payments_outlined,
                  color: const Color(0xFF1E9E61),
                  caption: methods.isEmpty
                      ? 'No payments'
                      : methods.map((m) => '${m.$1.label} ${Money.format(m.$3)}').join(' · '),
                ),
                StatCard(
                  label: 'Still due on these bills',
                  value: Money.format(s.balanceDuePaise),
                  icon: Icons.account_balance_wallet_outlined,
                  color: Brand.orange,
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
              ReportTable(
                title: 'Invoices',
                fileName: 'my-invoices_$key',
                empty: 'No invoices on this day.',
                columns: const [
                  ReportColumn('Invoice'),
                  ReportColumn('Shop'),
                  ReportColumn('Status'),
                  ReportColumn('Total', numeric: true),
                  ReportColumn('Paid', numeric: true),
                  ReportColumn('Balance', numeric: true),
                ],
                rows: [
                  for (final i in data.invoices)
                    ReportRow(
                      [
                        i.number,
                        i.customer.name,
                        i.cancelled ? 'Cancelled' : i.paymentStatus.label,
                        Money.format(i.grandTotalPaise),
                        Money.format(i.amountPaidPaise),
                        Money.format(i.cancelled ? 0 : i.balanceDuePaise),
                      ],
                      csv: [
                        i.number, i.customer.name, i.cancelled ? 'Cancelled' : i.paymentStatus.label,
                        i.grandTotalPaise / 100, i.amountPaidPaise / 100, (i.cancelled ? 0 : i.balanceDuePaise) / 100,
                      ],
                      onTap: () => context.go('/invoices/${i.id}'),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              ReportTable(
                title: 'Payments collected',
                fileName: 'my-collections_$key',
                empty: 'No payments collected on this day.',
                columns: const [
                  ReportColumn('Receipt'),
                  ReportColumn('Shop'),
                  ReportColumn('Method'),
                  ReportColumn('For'),
                  ReportColumn('Amount', numeric: true),
                ],
                rows: [
                  for (final p in pays)
                    ReportRow(
                      [p.number, p.customerName, p.method.label, p.invoiceNumber ?? 'On account', Money.format(p.amountPaise)],
                      csv: [p.number, p.customerName, p.method.label, p.invoiceNumber ?? 'On account', p.amountPaise / 100],
                      onTap: () => context.go('/payments?receipt=${p.id}'),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              ReportTable(
                title: 'Items sold',
                fileName: 'my-items-sold_$key',
                empty: 'No items sold on this day.',
                columns: const [
                  ReportColumn('Product'),
                  ReportColumn('Quantity', numeric: true),
                  ReportColumn('Value', numeric: true),
                ],
                rows: [
                  for (final p in products)
                    ReportRow(['${p.name} (${p.code})', '${formatQty(p.qty)} ${p.unit}', Money.format(p.valuePaise)],
                        csv: [p.name, p.qty, p.valuePaise / 100]),
                ],
              ),
              const SizedBox(height: 16),
              ReportTable(
                title: 'Orders',
                fileName: 'my-orders_$key',
                empty: 'No orders on this day.',
                columns: const [
                  ReportColumn('Order'),
                  ReportColumn('Shop'),
                  ReportColumn('Status'),
                  ReportColumn('Total', numeric: true),
                ],
                rows: [
                  for (final o in data.orders)
                    ReportRow([o.number, o.customer.name, o.status.label, Money.format(o.totalPaise)],
                        csv: [o.number, o.customer.name, o.status.label, o.totalPaise / 100],
                        onTap: () => context.go('/orders/${o.id}')),
                ],
              ),
            ]);
          },
        ),
      ]),
    );
  }
}
