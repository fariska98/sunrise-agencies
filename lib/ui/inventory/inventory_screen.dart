import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../core/reports.dart';
import '../../core/stock_calc.dart';
import '../../models/inventory.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/inventory_service.dart';
import '../billing/bill_widgets.dart';
import '../reports/report_widgets.dart';
import '../widgets/common.dart';

// Inventory (FRD §4.13): opening stock, stock in / out, adjustments, current
// stock, low-stock alerts and the stock history.

const _green = Color(0xFF1E9E61);
const _amber = Color(0xFFD98A00);

({String label, Color color}) stockLook(BuildContext context, StockLevel l) => switch (l) {
      StockLevel.out => (label: 'Out of stock', color: Theme.of(context).colorScheme.error),
      StockLevel.low => (label: 'Low stock', color: _amber),
      StockLevel.ok => (label: 'In stock', color: _green),
      StockLevel.untracked => (label: 'Not tracked', color: Theme.of(context).colorScheme.outline),
    };

/// "12 Box" plus a coloured level pill.
class StockBadge extends StatelessWidget {
  const StockBadge(this.product, {super.key, this.showQty = true});
  final Product product;
  final bool showQty;

  @override
  Widget build(BuildContext context) {
    final sys = context.watch<SystemProvider>();
    final level = stockLevel(product.stockQty, sys.levelFor(product));
    final look = stockLook(context, level);
    final q = product.stockQty;
    return Pill(
      showQty && q != null ? '${formatQty(q)} ${product.unit}' : look.label,
      look.color,
    );
  }
}

enum _View { stock, history }

enum _Filter {
  all('All products'),
  attention('Low or out of stock'),
  out('Out of stock'),
  tracked('Tracked'),
  untracked('Not tracked');

  const _Filter(this.label);
  final String label;
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  _View _view = _View.stock;
  _Filter _filter = _Filter.all;
  String _q = '';
  Period? _period = Period.thisMonth;
  DateSpan? _span = spanFor(Period.thisMonth, DateTime.now());

  Future<void> _turnOn(bool on) async {
    if (!on) {
      final ok = await confirmAction(context,
          title: 'Turn off inventory?',
          message: 'Bills stop taking stock out and returns stop putting it back. Current stock figures and history are kept.',
          confirm: 'Turn off');
      if (!ok || !mounted) return;
    }
    await runGuarded(
      context,
      () => context.read<InventoryService>().setEnabled(context.read<SessionProvider>().user!, on),
      success: on ? 'Inventory is on' : 'Inventory is off',
    );
  }

  Future<void> _settings() async {
    final sys = context.read<SystemProvider>().value;
    final ctrl = TextEditingController(text: formatQty(sys.lowStockLevel));
    final level = await showDialog<num>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Low-stock alert'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('A product counts as low when its stock falls to this level or below. '
                'Set a different level for a single product in its product form.'),
            const SizedBox(height: 14),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Default low-stock level'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = num.tryParse(ctrl.text.trim());
              if (v == null || v < 0) return showMessage(c, 'Enter a level of 0 or more.', error: true);
              Navigator.pop(c, v);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (level == null || !mounted) return;
    await runGuarded(
      context,
      () => context.read<InventoryService>().setLowStockLevel(context.read<SessionProvider>().user!, sys.lowStockLevel, level),
      success: 'Low-stock level saved',
    );
  }

  @override
  Widget build(BuildContext context) {
    final sys = context.watch<SystemProvider>();
    if (sys.loading) return const Center(child: CircularProgressIndicator());
    if (!sys.inventoryOn) {
      return PageScaffold(
        title: 'Inventory',
        body: EmptyState(
          icon: Icons.warehouse_outlined,
          title: 'Inventory is off',
          message: 'Turn it on to keep stock for your products. Each invoice then takes stock out, returns put it back, '
              'and you get low-stock alerts. You can add opening stock, stock received and adjustments here.\n\n'
              'Only products with a stock figure are tracked, so you can start with the items that matter most.',
          action: FilledButton.icon(
            onPressed: () => _turnOn(true),
            icon: const Icon(Icons.power_settings_new, size: 18),
            label: const Text('Turn on inventory'),
          ),
        ),
      );
    }

    final products = context.watch<ProductsProvider>();
    final all = products.items;
    StockLevel lvl(Product p) => stockLevel(p.stockQty, sys.levelFor(p));
    final tracked = all.where((p) => p.stockQty != null).toList();
    final low = tracked.where((p) => lvl(p) == StockLevel.low).length;
    final out = tracked.where((p) => lvl(p) == StockLevel.out).length;

    return PageScaffold(
      title: 'Inventory',
      subtitle: '${tracked.length} of ${all.length} products tracked',
      actions: [
        SegmentedButton<_View>(
          segments: const [
            ButtonSegment(value: _View.stock, icon: Icon(Icons.inventory_2_outlined, size: 18), label: Text('Stock')),
            ButtonSegment(value: _View.history, icon: Icon(Icons.history, size: 18), label: Text('History')),
          ],
          selected: {_view},
          onSelectionChanged: (s) => setState(() => _view = s.first),
        ),
        PopupMenuButton<String>(
          tooltip: 'Inventory settings',
          icon: const Icon(Icons.tune),
          onSelected: (v) => v == 'level' ? _settings() : _turnOn(false),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'level', child: Text('Low-stock level (${formatQty(sys.value.lowStockLevel)})')),
            const PopupMenuItem(value: 'off', child: Text('Turn off inventory')),
          ],
        ),
      ],
      toolbar: _view == _View.stock
          ? Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SearchField(hint: 'Product name or code', onChanged: (v) => setState(() => _q = v)),
              FilterDropdown<_Filter>(
                label: 'Show',
                value: _filter,
                width: 220,
                items: [for (final f in _Filter.values) DropdownMenuItem(value: f, child: Text(f.label))],
                onChanged: (v) => setState(() => _filter = v ?? _Filter.all),
              ),
              if (low + out > 0)
                ActionChip(
                  avatar: const Icon(Icons.warning_amber_rounded, size: 18, color: _amber),
                  label: Text([if (out > 0) '$out out of stock', if (low > 0) '$low low'].join(' · ')),
                  onPressed: () => setState(() => _filter = _Filter.attention),
                ),
            ])
          : PeriodPicker(
              period: _period,
              span: _span,
              onChanged: (p, s) => setState(() {
                _period = p;
                _span = s;
              }),
            ),
      body: _view == _View.history
          ? _History(span: _span!)
          : LiveListGate(
              loading: products.loading,
              error: products.error,
              child: _StockList(
                rows: all.where((p) {
                  if (!p.matches(_q)) return false;
                  final l = lvl(p);
                  return switch (_filter) {
                    _Filter.all => true,
                    _Filter.attention => l == StockLevel.low || l == StockLevel.out,
                    _Filter.out => l == StockLevel.out,
                    _Filter.tracked => l != StockLevel.untracked,
                    _Filter.untracked => l == StockLevel.untracked,
                  };
                }).toList()
                  ..sort((a, b) {
                    // Problems first, then by name.
                    final r = lvl(a).index.compareTo(lvl(b).index);
                    return r != 0 && (_filter == _Filter.attention) ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
                  }),
                total: all.length,
              ),
            ),
    );
  }
}

class _StockList extends StatelessWidget {
  const _StockList({required this.rows, required this.total});
  final List<Product> rows;
  final int total;

  @override
  Widget build(BuildContext context) {
    final categories = context.watch<CategoriesProvider>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    if (rows.isEmpty) {
      return EmptyState(
        icon: Icons.inventory_2_outlined,
        title: total == 0 ? 'No products yet' : 'No products match',
        message: total == 0 ? 'Add products first, then set their opening stock here.' : null,
      );
    }
    return DataList<Product>(
      rows: rows,
      onTap: (p) => showStockHistory(context, p),
      trailing: (p) => _StockMenu(product: p),
      columns: [
        ColumnSpec('Product', flex: 4, (p) => TwoLine(p.name, p.code)),
        ColumnSpec('Category', flex: 2, (p) => Text(categories.nameOf(p.categoryId), overflow: TextOverflow.ellipsis)),
        ColumnSpec('Low at', flex: 1, numeric: true,
            (p) => Text(p.stockQty == null ? '—' : formatQty(context.read<SystemProvider>().levelFor(p)))),
        ColumnSpec('Stock', flex: 2, numeric: true, (p) => StockBadge(p)),
      ],
      mobileCard: (p) => Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TwoLine(p.name, p.code),
            const SizedBox(height: 6),
            Text(categories.nameOf(p.categoryId), style: TextStyle(color: muted, fontSize: 12.5)),
          ]),
        ),
        StockBadge(p),
        _StockMenu(product: p),
      ]),
    );
  }
}

class _StockMenu extends StatelessWidget {
  const _StockMenu({required this.product});
  final Product product;

  @override
  Widget build(BuildContext context) {
    final tracked = product.stockQty != null;
    return PopupMenuButton<String>(
      tooltip: 'Stock actions',
      onSelected: (v) async {
        switch (v) {
          case 'history':
            await showStockHistory(context, product);
          case 'untrack':
            final ok = await confirmAction(context,
                title: 'Stop tracking ${product.name}?',
                message: 'Its stock figure is cleared and bills no longer change it. The history is kept.',
                confirm: 'Stop tracking');
            if (ok && context.mounted) {
              await runGuarded(context,
                  () => context.read<InventoryService>().stopTracking(context.read<SessionProvider>().user!, product),
                  success: 'Stopped tracking');
            }
          default:
            await showStockEntry(context, product, StockMoveType.fromName(v));
        }
      },
      itemBuilder: (_) => [
        if (!tracked) const PopupMenuItem(value: 'opening', child: Text('Set opening stock')),
        if (tracked) const PopupMenuItem(value: 'stockIn', child: Text('Stock in (received)')),
        if (tracked) const PopupMenuItem(value: 'stockOut', child: Text('Stock out (damaged, own use…)')),
        if (tracked) const PopupMenuItem(value: 'adjust', child: Text('Adjust to counted stock')),
        const PopupMenuItem(value: 'history', child: Text('Stock history')),
        if (tracked) const PopupMenuItem(value: 'untrack', child: Text('Stop tracking')),
      ],
    );
  }
}

/// Opening / stock in / stock out / adjustment for one product.
Future<void> showStockEntry(BuildContext context, Product p, StockMoveType type) =>
    showAppDialog<void>(context, _StockEntry(product: p, type: type), maxWidth: 460);

class _StockEntry extends StatefulWidget {
  const _StockEntry({required this.product, required this.type});
  final Product product;
  final StockMoveType type;

  @override
  State<_StockEntry> createState() => _StockEntryState();
}

class _StockEntryState extends State<_StockEntry> {
  final _qty = TextEditingController();
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  Product get p => widget.product;
  StockMoveType get type => widget.type;

  num? get _after {
    final q = num.tryParse(_qty.text.trim());
    if (q == null) return null;
    final cur = p.stockQty ?? 0;
    return roundQty(switch (type) {
      StockMoveType.stockIn => cur + q,
      StockMoveType.stockOut => cur - q,
      _ => q,
    });
  }

  Future<void> _save() async {
    final q = num.tryParse(_qty.text.trim());
    if (q == null || q < 0 || (!type.setsCount && q == 0)) return showMessage(context, 'Enter a valid quantity.', error: true);
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => context.read<InventoryService>().record(context.read<SessionProvider>().user!, p, type, qty: q, note: _note.text),
      success: '${type.label} saved',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final after = _after;
    final title = switch (type) {
      StockMoveType.opening => 'Opening stock',
      StockMoveType.stockIn => 'Stock in',
      StockMoveType.stockOut => 'Stock out',
      _ => 'Adjust stock',
    };
    return DialogFrame(
      title: '$title · ${p.name}',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
      ],
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${p.code} · current stock: ${p.stockQty == null ? 'not tracked' : '${formatQty(p.stockQty!)} ${p.unit}'}',
            style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        TextField(
          controller: _qty,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: type.setsCount ? 'Counted stock *' : 'Quantity *',
            suffixText: p.unit,
            helperText: switch (type) {
              StockMoveType.opening => 'Stock on hand when you start tracking',
              StockMoveType.stockIn => 'Goods received from the supplier',
              StockMoveType.stockOut => 'Damaged, expired, own use — not a sale',
              _ => 'What you counted on the shelf; the difference is recorded',
            },
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          maxLength: 300,
          decoration: InputDecoration(
            labelText: type == StockMoveType.adjust ? 'Reason *' : 'Note',
            hintText: type == StockMoveType.stockIn ? 'e.g. Supplier bill no.' : null,
          ),
        ),
        if (after != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(10)),
            child: Text('Stock after this: ${formatQty(after)} ${p.unit}',
                style: TextStyle(fontWeight: FontWeight.w600, color: after < 0 ? cs.error : null)),
          ),
      ]),
    );
  }
}

String _signed(num q) => '${q > 0 ? '+' : ''}${formatQty(q)}';

/// Movements of one product.
Future<void> showStockHistory(BuildContext context, Product p) => showAppDialog<void>(
      context,
      DialogFrame(
        title: 'Stock history · ${p.name}',
        actions: [
          Builder(builder: (c) => TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))),
        ],
        body: StreamBuilder<List<StockMove>>(
          stream: context.read<InventoryService>().forProduct(p.id),
          builder: (c, snap) {
            if (snap.hasError) return Text(friendlyError(snap.error!));
            if (!snap.hasData) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            final moves = snap.data!;
            final muted = Theme.of(c).colorScheme.onSurfaceVariant;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('Current stock', style: TextStyle(color: muted))),
                StockBadge(p),
              ]),
              const Divider(height: 24),
              if (moves.isEmpty) Text('No stock movements yet.', style: TextStyle(color: muted)),
              for (final m in moves)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${m.type.label}${m.refNumber == null ? '' : ' · ${m.refNumber}'}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${fmtDateTime(m.date)} · ${m.userName}${m.note.isEmpty ? '' : ' · ${m.note}'}'),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(_signed(m.qty),
                        style: TextStyle(fontWeight: FontWeight.w700, color: m.qty < 0 ? Theme.of(c).colorScheme.error : _green)),
                    Text('→ ${formatQty(m.balanceAfter)}', style: TextStyle(fontSize: 12, color: muted)),
                  ]),
                  onTap: _refRoute(m) == null
                      ? null
                      : () {
                          Navigator.pop(c);
                          context.go(_refRoute(m)!);
                        },
                ),
            ]);
          },
        ),
      ),
      maxWidth: 560,
    );

String? _refRoute(StockMove m) => switch (m.refType) {
      'invoice' => '/invoices/${m.refId}',
      'credit_note' => '/credit-notes',
      _ => null,
    };

/// All movements in a period, with totals and export.
class _History extends StatelessWidget {
  const _History({required this.span});
  final DateSpan span;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<StockMove>>(
      key: ValueKey(span.label),
      stream: context.read<InventoryService>().between(span.from, span.to),
      builder: (context, snap) {
        if (snap.hasError) {
          return EmptyState(icon: Icons.cloud_off_outlined, title: 'Could not load history', message: friendlyError(snap.error!));
        }
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final moves = snap.data!;
        final byType = <StockMoveType, int>{};
        for (final m in moves) {
          byType[m.type] = (byType[m.type] ?? 0) + 1;
        }
        return ListView(padding: const EdgeInsets.only(bottom: 28), children: [
          if (byType.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in byType.entries) Chip(label: Text('${e.key.label}: ${e.value}')),
              ]),
            ),
          ReportTable(
            title: 'Stock movements',
            subtitle: span.label,
            fileName: 'stock-movements-${span.from.toIso8601String().substring(0, 10)}',
            empty: 'No stock movements in this period.',
            columns: const [
              ReportColumn('Date'),
              ReportColumn('Product'),
              ReportColumn('Type'),
              ReportColumn('Reference'),
              ReportColumn('Qty', numeric: true),
              ReportColumn('Stock after', numeric: true),
              ReportColumn('By'),
              ReportColumn('Note'),
            ],
            rows: [
              for (final m in moves)
                ReportRow(
                  [
                    fmtDateTime(m.date),
                    '${m.productName} (${m.productCode})',
                    m.type.label,
                    m.refNumber ?? '',
                    '${_signed(m.qty)} ${m.unit}',
                    formatQty(m.balanceAfter),
                    m.userName,
                    m.note,
                  ],
                  csv: [
                    fmtDateTime(m.date),
                    '${m.productName} (${m.productCode})',
                    m.type.label,
                    m.refNumber ?? '',
                    m.qty,
                    m.balanceAfter,
                    m.userName,
                    m.note,
                  ],
                  highlight: m.balanceAfter < 0,
                  onTap: _refRoute(m) == null ? null : () => context.go(_refRoute(m)!),
                ),
            ],
          ),
        ]);
      },
    );
  }
}
