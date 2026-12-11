import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart' show formatQty;
import '../../core/money.dart';
import '../../core/validators.dart';
import '../../models/catalog_item.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';

/// Add / edit product (admin only).
class ProductForm extends StatefulWidget {
  const ProductForm({super.key, this.product, this.purchaseRate});
  final Product? product;
  final int? purchaseRate;

  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.product?.name);
  late final _code = TextEditingController(text: widget.product?.code);
  late final _sku = TextEditingController(text: widget.product?.sku);
  late final _desc = TextEditingController(text: widget.product?.description);
  late final _purchase = TextEditingController(text: _m(widget.purchaseRate));
  late final _selling = TextEditingController(text: _m(widget.product?.sellingRate));
  late final _wholesale = TextEditingController(text: _m(widget.product?.wholesaleRate));
  late final _minSelling = TextEditingController(text: _m(widget.product?.minSellingRate));
  late final _stock = TextEditingController();
  late final _reorder = TextEditingController(text: widget.product?.reorderLevel?.toString());
  late String? _categoryId = widget.product?.categoryId;
  late String? _brandId = widget.product?.brandId;
  late String _unit = widget.product?.unit ?? 'Piece';
  late bool _active = widget.product?.active ?? true;
  bool _busy = false;

  static String? _m(int? paise) => paise == null ? null : Money.toInput(paise);

  @override
  void dispose() {
    for (final c in [_name, _code, _sku, _desc, _purchase, _selling, _wholesale, _minSelling, _stock, _reorder]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final selling = Money.parse(_selling.text)!;
    final wholesaleText = _wholesale.text.trim();
    final product = Product(
      id: widget.product?.id ?? '',
      name: _name.text.trim(),
      code: _code.text.trim().toUpperCase(),
      sku: _sku.text.trim().isEmpty ? null : _sku.text.trim(),
      categoryId: _categoryId,
      brandId: _brandId,
      description: _desc.text.trim(),
      unit: _unit,
      sellingRate: selling,
      wholesaleRate: wholesaleText.isEmpty ? selling : Money.parse(wholesaleText)!,
      minSellingRate: _minSelling.text.trim().isEmpty ? null : Money.parse(_minSelling.text),
      // Stock is set here only as the opening stock of a new product; after
      // that it changes through Inventory and bills.
      stockQty: widget.product == null
          ? (_stock.text.trim().isEmpty ? null : num.parse(_stock.text.trim()))
          : widget.product!.stockQty,
      reorderLevel: _reorder.text.trim().isEmpty ? null : num.parse(_reorder.text.trim()),
      active: _active,
    );
    setState(() => _busy = true);
    final ok = await runGuarded(
      context,
      () => context.read<ProductsProvider>().repo.save(
            actor: context.read<SessionProvider>().user!,
            product: product,
            purchaseRate: _purchase.text.trim().isEmpty ? null : Money.parse(_purchase.text),
            before: widget.product,
            purchaseRateBefore: widget.purchaseRate,
          ),
      success: widget.product == null ? 'Product added' : 'Product updated',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  List<DropdownMenuItem<String?>> _options(List<CatalogItem> items, String? current) => [
        const DropdownMenuItem(value: null, child: Text('— None —')),
        for (final i in items.where((i) => i.active || i.id == current))
          DropdownMenuItem(value: i.id, child: Text(i.name)),
      ];

  Widget _money(TextEditingController c, String label, {bool required = false, String? Function(String?)? extra}) =>
      TextFormField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, prefixText: '₹ '),
        validator: (v) => Validators.money(v, isRequired: required) ?? extra?.call(v),
      );

  @override
  Widget build(BuildContext context) {
    final categories = context.watch<CategoriesProvider>().items;
    final brands = context.watch<BrandsProvider>().items;
    final units = {...productUnits, _unit}.toList();

    return DialogFrame(
      title: widget.product == null ? 'Add product' : 'Edit product',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Saving…' : 'Save product')),
      ],
      body: Form(
        key: _form,
        child: Column(children: [
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Product name *'),
            validator: (v) => Validators.required(v, 'Product name'),
          ),
          const SizedBox(height: 14),
          FieldRow(children: [
            TextFormField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Product code *', helperText: 'Must be unique'),
              validator: (v) => Validators.required(v, 'Product code'),
            ),
            TextFormField(controller: _sku, decoration: const InputDecoration(labelText: 'SKU')),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            DropdownButtonFormField<String?>(
              initialValue: _categoryId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category'),
              items: _options(categories, _categoryId),
              onChanged: (v) => setState(() => _categoryId = v),
            ),
            DropdownButtonFormField<String?>(
              initialValue: _brandId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Brand'),
              items: _options(brands, _brandId),
              onChanged: (v) => setState(() => _brandId = v),
            ),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            DropdownButtonFormField<String>(
              initialValue: _unit,
              decoration: const InputDecoration(labelText: 'Unit *'),
              items: [for (final u in units) DropdownMenuItem(value: u, child: Text(u))],
              onChanged: (v) => setState(() => _unit = v!),
            ),
            if (widget.product == null)
              TextFormField(
                controller: _stock,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Opening stock', helperText: 'Optional. Empty = stock not tracked'),
                validator: Validators.quantity,
              )
            else
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Current stock', helperText: 'Change it from Inventory'),
                child: Text(widget.product!.stockQty == null
                    ? 'Not tracked'
                    : '${formatQty(widget.product!.stockQty!)} $_unit'),
              ),
          ]),
          const SizedBox(height: 14),
          TextFormField(
            controller: _reorder,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Low-stock alert at',
              helperText: 'Optional. Empty = the default level set in Inventory',
            ),
            validator: Validators.quantity,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _desc,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          const SizedBox(height: 22),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Pricing', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 12),
          FieldRow(children: [
            _money(_purchase, 'Purchase rate'),
            _money(_selling, 'Selling rate *', required: true, extra: (v) {
              if (_active && Money.parse(v ?? '') == 0) return 'Set a price above ₹0, or mark the product inactive';
              return null;
            }),
          ]),
          const SizedBox(height: 14),
          FieldRow(children: [
            _money(_wholesale, 'Wholesale rate', extra: (_) => null),
            _money(_minSelling, 'Minimum selling rate', extra: (v) {
              final min = Money.parse(v ?? '');
              final sell = Money.parse(_selling.text);
              if (min != null && sell != null && min > sell) return 'Cannot exceed the selling rate';
              return null;
            }),
          ]),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Wholesale rate defaults to the selling rate. Purchase rate is visible to admins only.',
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            subtitle: const Text('Inactive products are hidden from salesmen'),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
        ]),
      ),
    );
  }
}
