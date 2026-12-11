import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart';
import '../../core/money.dart';
import '../../models/billing.dart';
import '../../models/customer.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../widgets/common.dart';

final _date = DateFormat('d MMM yyyy');
final _dateTime = DateFormat('d MMM yyyy, h:mm a');
String fmtDate(DateTime d) => _date.format(d.toLocal());
String fmtDateTime(DateTime d) => _dateTime.format(d.toLocal());

const _green = Color(0xFF1E9E61);
const _amber = Color(0xFFD98A00);
const _blue = Color(0xFF2F6FDE);
const _purple = Color(0xFF8A5CF6);

class Pill extends StatelessWidget {
  const Pill(this.label, this.color, {super.key});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}

class OrderStatusChip extends StatelessWidget {
  const OrderStatusChip(this.status, {super.key});
  final OrderStatus status;

  @override
  Widget build(BuildContext context) => Pill(status.label, switch (status) {
        OrderStatus.draft => Theme.of(context).colorScheme.outline,
        OrderStatus.pending => _amber,
        OrderStatus.confirmed => _blue,
        OrderStatus.processing => _purple,
        OrderStatus.completed => _green,
        OrderStatus.cancelled => Theme.of(context).colorScheme.error,
      });
}

class PaymentStatusChip extends StatelessWidget {
  const PaymentStatusChip(this.invoice, {super.key});
  final Invoice invoice;

  @override
  Widget build(BuildContext context) {
    if (invoice.cancelled) return Pill('Cancelled', Theme.of(context).colorScheme.error);
    return Pill(invoice.paymentStatus.label, switch (invoice.paymentStatus) {
      PaymentStatus.paid => _green,
      PaymentStatus.partial => _amber,
      PaymentStatus.unpaid => Theme.of(context).colorScheme.error,
    });
  }
}

/// Two-line cell: bold title with a muted caption.
class TwoLine extends StatelessWidget {
  const TwoLine(this.title, this.caption, {super.key, this.strike = false});
  final String title;
  final String caption;
  final bool strike;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, decoration: strike ? TextDecoration.lineThrough : null)),
          Text(caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );
}

/// Text sent with an invoice PDF (share sheet or WhatsApp).
String invoiceShareMessage(CompanySettings co, Invoice inv) =>
    'Invoice ${inv.number} from ${co.name}\n'
    'Date: ${fmtDate(inv.date)}\n'
    'Amount: ${Money.format(inv.grandTotalPaise)}'
    '${inv.balanceDuePaise > 0 && !inv.cancelled ? '\nBalance due: ${Money.format(inv.balanceDuePaise)}' : ''}'
    '${co.upiId.isEmpty ? '' : '\nUPI: ${co.upiId}'}\nThank you!';

PricedProduct pricedOf(Product p) => PricedProduct(
      id: p.id,
      code: p.code,
      name: p.name,
      unit: p.unit,
      sellingRatePaise: p.sellingRate,
      wholesaleRatePaise: p.wholesaleRate,
      minSellingRatePaise: p.minSellingRate,
      active: p.active,
    );

// ---------------------------------------------------------------- Shop picker

Future<Customer?> pickShop(BuildContext context) =>
    showAppDialog<Customer>(context, const _ShopPicker(), maxWidth: 560);

class _ShopPicker extends StatefulWidget {
  const _ShopPicker();
  @override
  State<_ShopPicker> createState() => _ShopPickerState();
}

class _ShopPickerState extends State<_ShopPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final shops = context.watch<CustomersProvider>().items.where((c) => c.active && c.matches(_q)).toList();
    final cs = Theme.of(context).colorScheme;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
        child: Row(children: [
          Expanded(child: Text('Select shop', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
          IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => Navigator.pop(context)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: TextField(
          autofocus: true,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 20), hintText: 'Shop, owner, place, code or phone'),
          onChanged: (v) => setState(() => _q = v),
        ),
      ),
      const SizedBox(height: 8),
      Flexible(
        child: shops.isEmpty
            ? const SizedBox(height: 200, child: EmptyState(icon: Icons.storefront_outlined, title: 'No matching active shops'))
            : ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: shops.length,
                separatorBuilder: (_, _) => const Divider(indent: 24, endIndent: 24),
                itemBuilder: (_, i) {
                  final c = shops[i];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(c.shopName, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${c.code} · ${c.place} · ${c.ownerName}'),
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(Money.format(c.outstanding),
                          style: TextStyle(fontWeight: FontWeight.w600, color: c.overCreditLimit ? cs.error : null)),
                      Text(c.priceLevel == RateType.wholesale ? 'Wholesale' : 'due',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                    ]),
                    onTap: () => Navigator.pop(context, c),
                  );
                },
              ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- Product picker

/// Lets the user tap several products in a row; [onPick] is called for each.
Future<void> pickProducts(
  BuildContext context, {
  required RateType rateType,
  required Set<String> alreadyAdded,
  required void Function(Product p) onPick,
}) =>
    showAppDialog<void>(context, _ProductPicker(rateType, alreadyAdded, onPick), maxWidth: 640);

class _ProductPicker extends StatefulWidget {
  const _ProductPicker(this.rateType, this.added, this.onPick);
  final RateType rateType;
  final Set<String> added;
  final void Function(Product p) onPick;

  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  String _q = '';
  late final Set<String> _added = {...widget.added};

  @override
  Widget build(BuildContext context) {
    final products = context.watch<ProductsProvider>().items.where((p) => p.active && p.matches(_q)).toList();
    final cs = Theme.of(context).colorScheme;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
        child: Row(children: [
          Expanded(child: Text('Add products', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
          IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => Navigator.pop(context)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: TextField(
          autofocus: true,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 20), hintText: 'Product name or code'),
          onChanged: (v) => setState(() => _q = v),
        ),
      ),
      const SizedBox(height: 8),
      Flexible(
        child: products.isEmpty
            ? const SizedBox(height: 200, child: EmptyState(icon: Icons.inventory_2_outlined, title: 'No matching active products'))
            : ListView.separated(
                shrinkWrap: true,
                itemCount: products.length,
                separatorBuilder: (_, _) => const Divider(indent: 24, endIndent: 24),
                itemBuilder: (_, i) {
                  final p = products[i];
                  final added = _added.contains(p.id);
                  final rate = widget.rateType == RateType.wholesale ? p.wholesaleRate : p.sellingRate;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${p.code} · per ${p.unit}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(rate == 0 ? 'No price' : Money.format(rate),
                          style: TextStyle(fontWeight: FontWeight.w600, color: rate == 0 ? cs.error : null)),
                      const SizedBox(width: 12),
                      Icon(added ? Icons.check_circle : Icons.add_circle_outline, color: added ? _green : cs.primary),
                    ]),
                    onTap: () {
                      widget.onPick(p);
                      setState(() => _added.add(p.id));
                    },
                  );
                },
              ),
      ),
      const Divider(),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 10, 24, 14),
        child: Row(children: [
          Expanded(
            child: Text('${_added.length - widget.added.length} added',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ]),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- Read-only bill display

class LinesTable extends StatelessWidget {
  const LinesTable(this.items, {super.key});
  final List<LineItem> items;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    if (Breakpoints.isCompact(context)) {
      return Column(children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(items[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    '${formatQty(items[i].qty)} ${items[i].unit} × ${Money.format(items[i].ratePaise)}'
                    '${items[i].discountPercent > 0 ? '  −${formatQty(items[i].discountPercent)}%' : ''}',
                    style: muted,
                  ),
                ]),
              ),
              Text(Money.format(items[i].lineTotalPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ),
        ],
      ]);
    }
    final head = TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant);
    TableRow row(List<Widget> cells, {Decoration? deco}) => TableRow(decoration: deco, children: [
          for (final c in cells) Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: c),
        ]);
    Widget r(String s, {TextStyle? style}) => Align(alignment: Alignment.centerRight, child: Text(s, style: style));
    return Table(
      columnWidths: const {
        0: FixedColumnWidth(36),
        1: FlexColumnWidth(4),
        2: FlexColumnWidth(1.4),
        3: FlexColumnWidth(1.6),
        4: FlexColumnWidth(1.2),
        5: FlexColumnWidth(1.8),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        row([
          Text('#', style: head),
          Text('PRODUCT', style: head),
          r('QTY', style: head),
          r('RATE', style: head),
          r('DISC.', style: head),
          r('AMOUNT', style: head),
        ], deco: BoxDecoration(color: cs.surfaceContainerLow)),
        for (var i = 0; i < items.length; i++)
          row([
            Text('${i + 1}', style: muted),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(items[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(items[i].code, style: muted),
            ]),
            r('${formatQty(items[i].qty)} ${items[i].unit}'),
            r(Money.format(items[i].ratePaise)),
            r(items[i].discountPercent > 0 ? '${formatQty(items[i].discountPercent)}%' : '—'),
            r(Money.format(items[i].lineTotalPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
          ], deco: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant)))),
      ],
    );
  }
}

class TotalRow extends StatelessWidget {
  const TotalRow(this.label, this.value, {super.key, this.bold = false, this.color, this.big = false});
  final String label;
  final String value;
  final bool bold;
  final bool big;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      fontSize: big ? 18 : 14,
      color: color,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label, style: style.copyWith(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
        Text(value, style: style),
      ]),
    );
  }
}

/// Subtotal / discount / charges / grand total block.
class TotalsBlock extends StatelessWidget {
  const TotalsBlock(this.t, {super.key, this.chargesNote = ''});
  final Totals t;
  final String chargesNote;

  @override
  Widget build(BuildContext context) => Column(children: [
        TotalRow('Subtotal', Money.format(t.subtotalPaise)),
        if (t.itemDiscountPaise > 0) TotalRow('Item discounts', '− ${Money.format(t.itemDiscountPaise)}'),
        if (t.extraDiscountPaise > 0) TotalRow('Bill discount', '− ${Money.format(t.extraDiscountPaise)}'),
        if (t.additionalChargesPaise > 0)
          TotalRow(chargesNote.isEmpty ? 'Additional charges' : chargesNote, '+ ${Money.format(t.additionalChargesPaise)}'),
        const Divider(height: 18),
        TotalRow('Grand total', Money.format(t.grandTotalPaise), bold: true, big: true),
      ]);
}

Totals invoiceTotals(Invoice i) => Totals(
      subtotalPaise: i.subtotalPaise,
      itemDiscountPaise: i.itemDiscountPaise,
      extraDiscountPaise: i.extraDiscountPaise,
      discountPaise: i.discountPaise,
      additionalChargesPaise: i.additionalChargesPaise,
      grandTotalPaise: i.grandTotalPaise,
    );

/// A titled card section.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.child, this.trailing, this.padding = const EdgeInsets.all(20)});
  final String title;
  final Widget child;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: padding,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
              ?trailing,
            ]),
            const SizedBox(height: 12),
            child,
          ]),
        ),
      );
}

/// Label/value line used on detail screens.
class InfoLine extends StatelessWidget {
  const InfoLine(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 130,
            child: Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
      );
}

/// Asks for a reason (cancel invoice / void payment). Returns null if dismissed.
Future<String?> askReason(BuildContext context, {required String title, required String message, required String confirm}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(message),
            const SizedBox(height: 14),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 300,
              decoration: const InputDecoration(labelText: 'Reason *'),
              onChanged: (_) => set(() {}),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
            onPressed: ctrl.text.trim().isEmpty ? null : () => Navigator.pop(c, ctrl.text.trim()),
            child: Text(confirm),
          ),
        ],
      ),
    ),
  );
}
