import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';
import 'bulk_price_dialog.dart';
import 'product_form.dart';
import 'product_import_dialog.dart';

enum _StatusFilter { active, inactive, all }

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  String _query = '';
  String? _categoryId;
  String? _brandId;
  _StatusFilter _status = _StatusFilter.active;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionProvider>();
    final admin = session.isAdmin;
    final productsP = context.watch<ProductsProvider>();
    final costs = admin ? context.watch<ProductCostsProvider>() : null;
    final categories = context.watch<CategoriesProvider>();
    final brands = context.watch<BrandsProvider>();

    final status = admin ? _status : _StatusFilter.active;
    final rows = productsP.items.where((p) {
      if (status == _StatusFilter.active && !p.active) return false;
      if (status == _StatusFilter.inactive && p.active) return false;
      if (_categoryId != null && p.categoryId != _categoryId) return false;
      if (_brandId != null && p.brandId != _brandId) return false;
      return p.matches(_query);
    }).toList();

    final hiddenInactive =
        admin && status == _StatusFilter.active ? productsP.items.where((p) => !p.active).length : 0;

    void openForm([Product? p]) => showAppDialog(
          context,
          ProductForm(product: p, purchaseRate: p == null ? null : costs?.of(p.id)),
          maxWidth: 720,
        );

    String scopeLabel() {
      final parts = [
        if (_categoryId != null) categories.nameOf(_categoryId),
        if (_brandId != null) brands.nameOf(_brandId),
        if (_query.isNotEmpty) 'matching "$_query"',
      ];
      return parts.isEmpty ? 'all ${status == _StatusFilter.all ? '' : '${status.name} '}products' : parts.join(', ');
    }

    final columns = <ColumnSpec<Product>>[
      ColumnSpec('Product', flex: 4, (p) => _NameCell(p)),
      ColumnSpec('Category', (p) => Text(categories.nameOf(p.categoryId), overflow: TextOverflow.ellipsis)),
      ColumnSpec('Brand', (p) => Text(brands.nameOf(p.brandId), overflow: TextOverflow.ellipsis)),
      ColumnSpec('Unit', flex: 2, (p) => Text(p.unit, maxLines: 1, overflow: TextOverflow.ellipsis)),
      if (admin) ColumnSpec('Purchase', numeric: true, (p) => _Amount(costs!.of(p.id), muted: true)),
      ColumnSpec('Selling', numeric: true, (p) => _Amount(p.sellingRate, bold: true)),
      ColumnSpec('Wholesale', numeric: true, (p) => _Amount(p.wholesaleRate)),
      if (admin) ColumnSpec('Status', flex: 2, (p) => StatusChip(active: p.active)),
    ];

    return PageScaffold(
      title: 'Products',
      subtitle: admin ? '${productsP.items.length} products in the catalogue' : 'Current rates for all active products',
      actions: [
        if (admin) ...[
          OutlinedButton.icon(
            icon: const Icon(Icons.percent, size: 18),
            label: const Text('Bulk price'),
            onPressed: rows.isEmpty
                ? null
                : () => showAppDialog(context, BulkPriceDialog(products: rows, scopeLabel: scopeLabel())),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            label: const Text('Import CSV'),
            onPressed: () => showAppDialog(context, const ProductImportDialog()),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add product'),
            onPressed: openForm,
          ),
        ],
      ],
      toolbar: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SearchField(hint: 'Search name, code or SKU', onChanged: (v) => setState(() => _query = v)),
        FilterDropdown<String>(
          label: 'Category',
          value: _categoryId,
          items: [
            const DropdownMenuItem(value: null, child: Text('All categories')),
            for (final c in categories.items) DropdownMenuItem(value: c.id, child: Text(c.name)),
          ],
          onChanged: (v) => setState(() => _categoryId = v),
        ),
        FilterDropdown<String>(
          label: 'Brand',
          value: _brandId,
          items: [
            const DropdownMenuItem(value: null, child: Text('All brands')),
            for (final b in brands.items) DropdownMenuItem(value: b.id, child: Text(b.name)),
          ],
          onChanged: (v) => setState(() => _brandId = v),
        ),
        if (admin)
          FilterDropdown<_StatusFilter>(
            label: 'Status',
            value: _status,
            width: 150,
            items: const [
              DropdownMenuItem(value: _StatusFilter.active, child: Text('Active')),
              DropdownMenuItem(value: _StatusFilter.inactive, child: Text('Inactive')),
              DropdownMenuItem(value: _StatusFilter.all, child: Text('All')),
            ],
            onChanged: (v) => setState(() => _status = v ?? _StatusFilter.active),
          ),
      ]),
      body: LiveListGate(
        loading: productsP.loading,
        error: productsP.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.inventory_2_outlined,
                title: productsP.items.isEmpty ? 'No products yet' : 'No products match your filters',
                message: productsP.items.isEmpty && admin
                    ? 'Add products one by one or import your full price list from a CSV file.'
                    : (hiddenInactive > 0 ? '$hiddenInactive inactive products are hidden by the Status filter.' : null),
                action: productsP.items.isEmpty && admin
                    ? FilledButton.icon(onPressed: openForm, icon: const Icon(Icons.add), label: const Text('Add product'))
                    : (hiddenInactive > 0
                        ? OutlinedButton(
                            onPressed: () => setState(() => _status = _StatusFilter.inactive),
                            child: const Text('Show inactive products'),
                          )
                        : null),
              )
            : DataList<Product>(
                rows: rows,
                columns: columns,
                onTap: admin ? openForm : (p) => _showDetails(context, p, categories, brands),
                trailing: admin
                    ? (p) => PopupMenuButton<String>(
                          tooltip: 'More',
                          onSelected: (v) => v == 'edit' ? openForm(p) : _toggle(context, p),
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(value: 'toggle', child: Text(p.active ? 'Deactivate' : 'Activate')),
                          ],
                        )
                    : null,
                mobileCard: (p) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: _NameCell(p)),
                    if (admin && !p.active) const StatusChip(active: false),
                  ]),
                  const SizedBox(height: 10),
                  Wrap(spacing: 18, runSpacing: 6, children: [
                    _LabeledAmount('Selling', p.sellingRate, bold: true),
                    _LabeledAmount('Wholesale', p.wholesaleRate),
                    if (admin) _LabeledAmount('Purchase', costs!.of(p.id)),
                    Text('per ${p.unit}', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ]),
                ]),
              ),
      ),
    );
  }

  Future<void> _toggle(BuildContext context, Product p) async {
    if (!p.active && p.sellingRate == 0) {
      showMessage(context, 'Set a selling rate for ${p.name} before activating it.', error: true);
      return;
    }
    if (p.active) {
      final ok = await confirmAction(
        context,
        title: 'Deactivate product?',
        message: '${p.name} will be hidden from salesmen and can\'t be added to new orders. You can reactivate it anytime.',
        confirm: 'Deactivate',
      );
      if (!ok || !context.mounted) return;
    }
    await runGuarded(
      context,
      () => context.read<ProductsProvider>().repo.setActive(context.read<SessionProvider>().user!, p, !p.active),
      success: p.active ? 'Product deactivated' : 'Product activated',
    );
  }

  void _showDetails(BuildContext context, Product p, CategoriesProvider cats, BrandsProvider brands) {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(p.name),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          _kv('Code', p.code),
          if (p.sku != null) _kv('SKU', p.sku!),
          _kv('Category', cats.nameOf(p.categoryId)),
          _kv('Brand', brands.nameOf(p.brandId)),
          _kv('Unit', p.unit),
          _kv('Selling rate', Money.format(p.sellingRate)),
          _kv('Wholesale rate', Money.format(p.wholesaleRate)),
          if (p.minSellingRate != null) _kv('Minimum rate', Money.format(p.minSellingRate!)),
          if (p.stockQty != null) _kv('Stock', '${p.stockQty} ${p.unit}'),
          if (p.description.isNotEmpty) ...[const SizedBox(height: 8), Text(p.description)],
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 120, child: Text(k, style: const TextStyle(color: Colors.grey))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
      );
}

class _NameCell extends StatelessWidget {
  const _NameCell(this.p);
  final Product p;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            [p.code, if (p.sku != null) 'SKU ${p.sku}'].join(' · '),
            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      );
}

class _Amount extends StatelessWidget {
  const _Amount(this.paise, {this.bold = false, this.muted = false});
  final int? paise;
  final bool bold;
  final bool muted;

  @override
  Widget build(BuildContext context) => Text(
        Money.formatOrDash(paise),
        style: TextStyle(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: bold ? FontWeight.w600 : null,
          color: muted ? Theme.of(context).colorScheme.onSurfaceVariant : null,
        ),
      );
}

class _LabeledAmount extends StatelessWidget {
  const _LabeledAmount(this.label, this.paise, {this.bold = false});
  final String label;
  final int? paise;
  final bool bold;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        _Amount(paise, bold: bold),
      ]);
}
