import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart';
import '../../core/money.dart';
import '../../core/stock_calc.dart';
import '../../core/theme.dart';
import '../../models/billing.dart';
import '../../models/catalog_item.dart';
import '../../models/customer.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/pos_cart.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../../services/pdf_service.dart';
import '../billing/bill_editor.dart';
import '../billing/bill_widgets.dart';
import '../widgets/common.dart';

/// Everything the counter needs to price the cart, read from providers.
class _Pos {
  _Pos(BuildContext context, {required bool listen})
      : cart = Provider.of<PosCart>(context, listen: listen),
        admin = Provider.of<SessionProvider>(context, listen: listen).isAdmin,
        settings = Provider.of<SettingsProvider>(context, listen: listen).value,
        products = Provider.of<ProductsProvider>(context, listen: listen),
        customers = Provider.of<CustomersProvider>(context, listen: listen) {
    final id = cart.customerId;
    shop = id == null ? null : customers.byId(id);
    rules = PricingRules(isAdmin: admin, maxDiscountPercent: settings.salesmanMaxDiscountPercent);
    bill = priceCart(cart.lines, (id) {
      final p = products.byId(id);
      return p == null ? null : pricedOf(p);
    }, rateType, rules);
  }

  final PosCart cart;
  final bool admin;
  final CompanySettings settings;
  final ProductsProvider products;
  final CustomersProvider customers;
  late final Customer? shop;
  late final PricingRules rules;
  late final PosBill bill;

  RateType get rateType => shop?.priceLevel ?? RateType.selling;
  int rateOf(Product p) => rateType == RateType.wholesale ? p.wholesaleRate : p.sellingRate;
}

enum _Action { order, invoice, more }

/// Billing counter: shop at the top, every product in a tappable grid, and the
/// bill building up beside it (or in a sheet on phones). One screen to sell.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _search = TextEditingController();
  final _busy = ValueNotifier(false);
  String _q = '';
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    _busy.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- actions

  Future<void> _pickShop() async {
    final c = await pickShop(context);
    if (c != null && mounted) context.read<PosCart>().setShop(c.id);
  }

  void _add(Product p, _Pos pos) {
    if (!pos.admin && pos.rateOf(p) == 0) {
      showMessage(context, '${p.name} has no price set yet. Ask the admin to add one.', error: true);
      return;
    }
    pos.cart.add(p.id);
  }

  /// Checks the cart can be saved; asks for the shop if none is picked yet.
  Future<_Pos?> _ready() async {
    var pos = _Pos(context, listen: false);
    if (!pos.cart.hasLines) {
      showMessage(context, 'Tap products to add them to the bill.', error: true);
      return null;
    }
    if (pos.shop == null) {
      await _pickShop();
      if (!mounted) return null;
      pos = _Pos(context, listen: false);
      if (pos.shop == null) return null;
    }
    if (!pos.bill.ok) {
      showMessage(context, pos.bill.firstError ?? 'Fix the bill first.', error: true);
      return null;
    }
    return pos;
  }

  Future<void> _run(_Action a) async {
    if (_busy.value) return;
    switch (a) {
      case _Action.order:
        await _saveOrder();
      case _Action.invoice:
        await _createInvoice();
      case _Action.more:
        await _openEditor();
    }
  }

  Future<void> _saveOrder() async {
    final pos = await _ready();
    if (pos == null || !mounted) return;
    final service = context.read<BillingService>();
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    _busy.value = true;
    ({String id, String number})? r;
    await runGuarded(context, () async {
      r = await service.saveOrder(
        customerId: pos.shop!.id,
        items: [for (final l in pos.cart.lines) l.input(admin: pos.admin)],
        status: pos.admin ? OrderStatus.confirmed : OrderStatus.pending,
      );
    });
    _busy.value = false;
    final saved = r;
    if (saved == null) return;
    pos.cart.clear();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false,
        content: Text('Order ${saved.number} placed for ${pos.shop!.shopName}'),
        action: SnackBarAction(label: 'View', onPressed: () => router.go('/orders/${saved.id}')),
      ));
  }

  Future<void> _createInvoice() async {
    final pos = await _ready();
    if (pos == null || !mounted) return;
    final pay = await showAppDialog<_Payment>(context, _CheckoutDialog(pos.shop!, pos.bill.totals.grandTotalPaise),
        maxWidth: 480);
    if (pay == null || !mounted) return;
    final service = context.read<BillingService>();
    _busy.value = true;
    ({String id, String number, String? receiptNumber})? r;
    await runGuarded(context, () async {
      r = await service.createInvoice(
        customerId: pos.shop!.id,
        items: [for (final l in pos.cart.lines) l.input(admin: pos.admin)],
        amountReceivedPaise: pay.amountPaise,
        paymentMethod: pay.method,
        paymentReference: pay.reference,
      );
    });
    _busy.value = false;
    final saved = r;
    if (saved == null || !mounted) return;
    pos.cart.clear();
    await showDialog<void>(
      context: context,
      builder: (_) => _DoneDialog(
        invoiceId: saved.id,
        number: saved.number,
        receiptNumber: saved.receiptNumber,
        totalPaise: pos.bill.totals.grandTotalPaise,
        shop: pos.shop!,
      ),
    );
  }

  /// Hands the cart to the full invoice editor (charges, bill discount, date…).
  Future<void> _openEditor() async {
    final pos = _Pos(context, listen: false);
    if (!pos.bill.ok) {
      showMessage(context, pos.bill.firstError ?? 'Add products first.', error: true);
      return;
    }
    context.go(
      '/invoices/new',
      extra: BillSource(customerId: pos.shop?.id, lines: pos.bill.items.whereType<LineItem>().toList(), fromCart: true),
    );
  }

  Future<void> _editLine(String productId) async {
    final pos = _Pos(context, listen: false);
    final p = pos.products.byId(productId);
    final line = pos.cart.lineOf(productId);
    if (p == null || line == null) {
      pos.cart.remove(productId);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: pos.cart,
        child: _LineDialog(
          product: p,
          line: line,
          listRate: pos.rateOf(p),
          admin: pos.admin,
          maxDiscount: maxDiscountFor(pricedOf(p), pos.rateOf(p), pos.rules),
        ),
      ),
    );
  }

  Future<void> _openSheet() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheet) => FractionallySizedBox(
          heightFactor: 0.92,
          child: _CartPanel(
            busy: _busy,
            onShop: _pickShop,
            onEditLine: _editLine,
            onAction: (a) {
              Navigator.pop(sheet);
              _run(a);
            },
          ),
        ),
      );

  // ---------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final productsP = context.watch<ProductsProvider>();
    if (productsP.loading || context.watch<CustomersProvider>().loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final pos = _Pos(context, listen: true);
    final categories = context.watch<CategoriesProvider>().items;
    final active = productsP.items.where((p) => p.active).toList();
    final used = {for (final p in active) p.categoryId};
    final cats = categories.where((c) => used.contains(c.id)).toList();
    final visible =
        active.where((p) => (_category == null || p.categoryId == _category) && p.matches(_q)).toList();

    return LayoutBuilder(builder: (context, box) {
      final side = box.maxWidth >= 900;
      final pad = box.maxWidth < 600 ? 12.0 : 20.0;
      final catalog = Padding(
        padding: EdgeInsets.fromLTRB(pad, pad, side ? 16 : pad, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _topBar(pos, visible, stacked: box.maxWidth < 640),
          if (cats.isNotEmpty) ...[const SizedBox(height: 12), _categoryChips(cats)],
          const SizedBox(height: 12),
          Expanded(child: _grid(pos, visible, active.isEmpty)),
        ]),
      );
      if (side) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: catalog),
          SizedBox(
            width: box.maxWidth >= 1200 ? 420 : 370,
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: _CartPanel(busy: _busy, onShop: _pickShop, onEditLine: _editLine, onAction: _run),
            ),
          ),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: catalog),
        if (pos.cart.hasLines) _CartBar(pos: pos, busy: _busy, onOpen: _openSheet),
      ]);
    });
  }

  Widget _topBar(_Pos pos, List<Product> visible, {required bool stacked}) {
    final shop = _ShopButton(shop: pos.shop, onTap: _pickShop);
    final search = TextField(
      controller: _search,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 20),
        hintText: 'Search product name or code',
        suffixIcon: _q.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() {
                  _search.clear();
                  _q = '';
                }),
              ),
      ),
      onChanged: (v) => setState(() => _q = v),
      // Enter adds the product when the search narrows to exactly one.
      onSubmitted: (_) {
        if (visible.length != 1) return;
        _add(visible.single, pos);
        setState(() {
          _search.clear();
          _q = '';
        });
      },
    );
    if (stacked) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [shop, const SizedBox(height: 10), search]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(flex: 5, child: shop),
      const SizedBox(width: 12),
      Expanded(flex: 6, child: search),
    ]);
  }

  Widget _categoryChips(List<CatalogItem> cats) => SizedBox(
        height: 38,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: const Text('All'),
              selected: _category == null,
              onSelected: (_) => setState(() => _category = null),
            ),
          ),
          for (final c in cats)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(c.name),
                selected: _category == c.id,
                onSelected: (on) => setState(() => _category = on ? c.id : null),
              ),
            ),
        ]),
      );

  Widget _grid(_Pos pos, List<Product> visible, bool noProducts) {
    if (visible.isEmpty) {
      return EmptyState(
        icon: Icons.inventory_2_outlined,
        title: noProducts ? 'No products to sell yet' : 'No matching products',
        message: noProducts
            ? (pos.admin
                ? 'Add products, set their rates and mark them active in Products.'
                : 'Ask the admin to add products and set their rates.')
            : 'Try another name or code.',
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 20),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 210,
        mainAxisExtent: 124,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: visible.length,
      itemBuilder: (_, i) {
        final p = visible[i];
        return _ProductTile(
          product: p,
          rate: pos.rateOf(p),
          qty: pos.cart.qtyOf(p.id),
          admin: pos.admin,
          onTap: () => _add(p, pos),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- shop selector

class _ShopButton extends StatelessWidget {
  const _ShopButton({required this.shop, required this.onTap});
  final Customer? shop;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = shop;
    return Semantics(
      button: true,
      label: c == null ? 'Select shop' : 'Shop ${c.shopName}, tap to change',
      excludeSemantics: true,
      child: Material(
        color: c == null ? Brand.orange.withValues(alpha: 0.10) : cs.primaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              Icon(Icons.storefront_outlined, color: c == null ? Brand.orange : cs.primary),
              const SizedBox(width: 12),
              Expanded(
                child: c == null
                    ? const Text('Select shop', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(c.shopName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                          '${c.place.isEmpty ? c.code : c.place} · owes ${Money.format(c.outstanding)}'
                          '${c.priceLevel == RateType.wholesale ? ' · Wholesale' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: c.overCreditLimit ? cs.error : cs.onSurfaceVariant),
                        ),
                      ]),
              ),
              Icon(c == null ? Icons.arrow_drop_down : Icons.swap_horiz, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- product tile

const _tileColors = [
  Color(0xFF2F6FDE),
  Color(0xFFFF7A1A),
  Color(0xFF1E9E61),
  Color(0xFF8A5CF6),
  Color(0xFFD94A64),
  Color(0xFF0E9AA7),
  Color(0xFFB57200),
];

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.rate,
    required this.qty,
    required this.admin,
    required this.onTap,
  });
  final Product product;
  final int rate;
  final num qty;
  final bool admin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = product;
    final inCart = qty > 0;
    final color = _tileColors[(p.categoryId ?? p.name).hashCode.abs() % _tileColors.length];
    final noPrice = rate == 0;
    // Stock hint when inventory is on and this product is tracked.
    final sys = context.watch<SystemProvider>();
    final stock = sys.inventoryOn ? p.stockQty : null;
    final left = stock == null ? null : roundQty(stock - qty);
    final level = stock == null ? null : stockLevel(left, sys.levelFor(p));
    final stockText = left == null
        ? null
        : left < 0
            ? 'Only ${formatQty(stock!)} in stock'
            : left == 0
                ? (inCart ? 'Last in stock' : 'Out of stock')
                : '${formatQty(left)} in stock';
    final stockColor = switch (level) {
      StockLevel.out => cs.error,
      StockLevel.low => const Color(0xFFB87400),
      _ => cs.onSurfaceVariant,
    };
    return Semantics(
      button: true,
      label: 'Add ${p.name}${inCart ? ', ${formatQty(qty)} in bill' : ''}${stockText == null ? '' : ', $stockText'}',
      excludeSemantics: true,
      child: Material(
        color: inCart ? cs.primaryContainer.withValues(alpha: 0.45) : cs.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: inCart ? cs.primary : cs.outlineVariant, width: inCart ? 1.6 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                  child: Text(
                    p.name.trim().isEmpty ? '?' : p.name.trim()[0].toUpperCase(),
                    style: TextStyle(color: color, fontWeight: FontWeight.w800),
                  ),
                ),
                const Spacer(),
                if (inCart)
                  Container(
                    constraints: const BoxConstraints(minWidth: 26),
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(13)),
                    child: Text(formatQty(qty),
                        style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  ),
              ]),
              const SizedBox(height: 8),
              Expanded(
                child: Text(p.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.25)),
              ),
              if (stockText != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(stockText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: stockColor)),
                ),
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Flexible(
                  child: Text(
                    noPrice ? 'No price' : Money.format(rate),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, color: noPrice ? cs.error : null),
                  ),
                ),
                Text(' / ${p.unit}', style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- cart

class _CartPanel extends StatelessWidget {
  const _CartPanel({required this.busy, required this.onShop, required this.onEditLine, required this.onAction});
  final ValueNotifier<bool> busy;
  final VoidCallback onShop;
  final void Function(String productId) onEditLine;
  final void Function(_Action a) onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pos = _Pos(context, listen: true);
    final cart = pos.cart;
    final shop = pos.shop;
    final t = pos.bill.totals;
    final afterBill = shop == null ? null : shop.outstanding + t.grandTotalPaise;
    final overLimit = shop?.creditLimit != null && afterBill! > shop!.creditLimit!;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
        child: Row(children: [
          Text('Current bill', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          if (cart.hasLines) Pill('${cart.lines.length} ${cart.lines.length == 1 ? 'item' : 'items'}', cs.primary),
          const Spacer(),
          if (cart.hasLines || shop != null)
            TextButton(
              onPressed: () async {
                if (await confirmAction(context,
                    title: 'Clear this bill?', message: 'The shop and all items will be removed.', confirm: 'Clear')) {
                  cart.clear();
                }
              },
              child: const Text('Clear'),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: shop == null
            ? OutlinedButton.icon(
                onPressed: onShop,
                icon: const Icon(Icons.storefront_outlined, size: 18),
                label: const Text('Select shop'),
              )
            : Text(
                '${shop.shopName} · ${shop.priceLevel.label} rates',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
      ),
      const SizedBox(height: 8),
      const Divider(height: 1),
      Expanded(
        child: !cart.hasLines
            ? const EmptyState(
                icon: Icons.touch_app_outlined,
                title: 'No items yet',
                message: 'Tap a product to add it. Tap again to add one more.',
              )
            : ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: cart.lines.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 18, endIndent: 18),
                itemBuilder: (_, i) {
                  final l = cart.lines[i];
                  final p = pos.products.byId(l.productId);
                  return _CartLine(
                    name: p?.name ?? 'Unavailable product',
                    line: l,
                    item: pos.bill.items[i],
                    error: pos.bill.errors[i],
                    onEdit: () => onEditLine(l.productId),
                    onLess: () => cart.step(l.productId, -1),
                    onMore: () => cart.step(l.productId, 1),
                  );
                },
              ),
      ),
      const Divider(height: 1),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (t.itemDiscountPaise > 0) ...[
            TotalRow('Subtotal', Money.format(t.subtotalPaise)),
            TotalRow('Discount', '− ${Money.format(t.itemDiscountPaise)}'),
          ],
          TotalRow('Total', Money.format(t.grandTotalPaise), bold: true, big: true),
          if (overLimit)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(10)),
              child: Text(
                'After this bill the shop will owe ${Money.format(afterBill)}, above its limit of '
                '${Money.format(shop.creditLimit!)}.',
                style: TextStyle(color: cs.onErrorContainer, fontSize: 12.5),
              ),
            ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: busy,
            builder: (_, isBusy, _) {
              final can = !isBusy && cart.hasLines;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: can ? () => onAction(_Action.order) : null,
                      icon: const Icon(Icons.receipt_long_outlined, size: 18),
                      label: const Text('Save order'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: can ? () => onAction(_Action.invoice) : null,
                      icon: isBusy
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.request_quote_outlined, size: 18),
                      label: Text(isBusy ? 'Saving…' : 'Create bill'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                    ),
                  ),
                ]),
                TextButton(
                  onPressed: can ? () => onAction(_Action.more) : null,
                  child: const Text('More options: charges, notes, bill discount'),
                ),
              ]);
            },
          ),
        ]),
      ),
    ]);
  }
}

class _CartLine extends StatelessWidget {
  const _CartLine({
    required this.name,
    required this.line,
    required this.item,
    required this.error,
    required this.onEdit,
    required this.onLess,
    required this.onMore,
  });
  final String name;
  final PosLine line;
  final LineItem? item;
  final String? error;
  final VoidCallback onEdit;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final it = item;
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(it == null ? '—' : Money.format(it.lineTotalPaise),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
          Row(children: [
            Expanded(
              child: Text(
                it == null
                    ? 'Tap to fix'
                    : '${Money.format(it.ratePaise)} / ${it.unit}'
                        '${it.discountPercent > 0 ? ' · ${formatQty(it.discountPercent)}% off' : ''}',
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: line.qty <= 1 ? 'Remove $name' : 'One less $name',
              icon: Icon(line.qty <= 1 ? Icons.delete_outline : Icons.remove_circle_outline,
                  size: 22, color: line.qty <= 1 ? cs.error : null),
              onPressed: onLess,
            ),
            Semantics(
              label: 'Quantity of $name',
              button: true,
              child: InkWell(
                onTap: onEdit,
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 34),
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  alignment: Alignment.center,
                  child: Text(formatQty(line.qty), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'One more $name',
              icon: const Icon(Icons.add_circle_outline, size: 22),
              onPressed: onMore,
            ),
          ]),
          if (error != null) Text(error!, style: TextStyle(color: cs.error, fontSize: 12.5)),
        ]),
      ),
    );
  }
}

/// Phone footer: item count, total and a button that opens the bill.
class _CartBar extends StatelessWidget {
  const _CartBar({required this.pos, required this.busy, required this.onOpen});
  final _Pos pos;
  final ValueNotifier<bool> busy;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = pos.cart.lines.length;
    return Material(
      color: cs.primary,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('$n ${n == 1 ? 'item' : 'items'}${pos.shop == null ? ' · no shop yet' : ' · ${pos.shop!.shopName}'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onPrimary.withValues(alpha: 0.85), fontSize: 12.5)),
                Text(Money.format(pos.bill.totals.grandTotalPaise),
                    style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w800, fontSize: 18)),
              ]),
            ),
            FilledButton.tonalIcon(
              onPressed: onOpen,
              icon: const Icon(Icons.receipt_outlined, size: 18),
              label: const Text('View bill'),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- dialogs

class _LineDialog extends StatefulWidget {
  const _LineDialog({
    required this.product,
    required this.line,
    required this.listRate,
    required this.admin,
    required this.maxDiscount,
  });
  final Product product;
  final PosLine line;
  final int listRate;
  final bool admin;
  final num maxDiscount;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late final _qty = TextEditingController(text: formatQty(widget.line.qty));
  late final _disc =
      TextEditingController(text: widget.line.discountPercent == 0 ? '' : formatQty(widget.line.discountPercent));
  late final _rate =
      TextEditingController(text: widget.line.ratePaise == null ? '' : Money.toInput(widget.line.ratePaise!));
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    _disc.dispose();
    _rate.dispose();
    super.dispose();
  }

  void _save() {
    final qty = num.tryParse(_qty.text.trim());
    final disc = _disc.text.trim().isEmpty ? 0 : num.tryParse(_disc.text.trim());
    int? rate;
    if (widget.admin && _rate.text.trim().isNotEmpty) {
      rate = Money.parse(_rate.text);
      if (rate == null) return setState(() => _error = 'Enter a valid rate.');
    }
    if (qty == null || qty <= 0) return setState(() => _error = 'Enter a quantity above 0.');
    if (disc == null || disc < 0 || disc > 100) return setState(() => _error = 'Discount must be 0–100%.');
    if (!widget.admin && disc > widget.maxDiscount) {
      return setState(() => _error = 'You can give at most ${formatQty(widget.maxDiscount)}% on this product.');
    }
    context.read<PosCart>().update(widget.product.id, qty: qty, discountPercent: disc, ratePaise: rate);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    final p = widget.product;
    return AlertDialog(
      title: Text(p.name),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${p.code} · ${widget.listRate == 0 ? 'no price' : Money.format(widget.listRate)} / ${p.unit}',
              style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          TextField(
            controller: _qty,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: digits,
            decoration: InputDecoration(labelText: 'Quantity', suffixText: p.unit),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _disc,
            enabled: widget.admin || widget.maxDiscount > 0,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: digits,
            decoration: InputDecoration(
              labelText: 'Discount',
              suffixText: '%',
              helperText: widget.admin ? null : 'Up to ${formatQty(widget.maxDiscount)}%',
            ),
            onSubmitted: (_) => _save(),
          ),
          if (widget.admin) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Rate', prefixText: '₹ ', helperText: 'Leave empty for the list rate'),
              onSubmitted: (_) => _save(),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: cs.error)),
          ],
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () {
            context.read<PosCart>().remove(p.id);
            Navigator.pop(context);
          },
          style: TextButton.styleFrom(foregroundColor: cs.error),
          child: const Text('Remove'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

typedef _Payment = ({int amountPaise, PaymentMethod method, String reference});

/// Asks how much the shop is paying now, then confirms the bill.
class _CheckoutDialog extends StatefulWidget {
  const _CheckoutDialog(this.shop, this.totalPaise);
  final Customer shop;
  final int totalPaise;

  @override
  State<_CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<_CheckoutDialog> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  void _confirm() {
    final text = _amount.text.trim();
    final amount = text.isEmpty ? 0 : Money.parse(text);
    if (amount == null || amount < 0) return setState(() => _error = 'Enter a valid amount.');
    if (amount > widget.totalPaise) return setState(() => _error = 'Amount received is more than the bill total.');
    if (amount > 0 && _method.needsReference && _reference.text.trim().isEmpty) {
      return setState(() => _error = 'Enter the ${_method.label.toLowerCase()} reference.');
    }
    Navigator.pop<_Payment>(context, (amountPaise: amount, method: _method, reference: _reference.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final received = Money.parse(_amount.text.trim().isEmpty ? '0' : _amount.text) ?? 0;
    final due = widget.totalPaise - received;
    return DialogFrame(
      title: 'Create bill',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.shop.shopName, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 4),
        Text(Money.format(widget.totalPaise),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 20),
        Text('Payment received now', style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(
            label: const Text('Nothing now'),
            selected: received == 0,
            onSelected: (_) => setState(() => _amount.clear()),
          ),
          ChoiceChip(
            label: const Text('Full amount'),
            selected: received == widget.totalPaise,
            onSelected: (_) => setState(() => _amount.text = Money.toInput(widget.totalPaise)),
          ),
        ]),
        const SizedBox(height: 14),
        TextField(
          controller: _amount,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount received', prefixText: '₹ '),
          onChanged: (_) => setState(() => _error = null),
        ),
        if (received > 0) ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<PaymentMethod>(
            initialValue: _method,
            decoration: const InputDecoration(labelText: 'Method'),
            items: [for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(m.label))],
            onChanged: (v) => setState(() => _method = v!),
          ),
          if (_method != PaymentMethod.cash) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _reference,
              decoration: InputDecoration(labelText: _method.needsReference ? 'Reference / cheque no. *' : 'Reference'),
            ),
          ],
        ],
        const SizedBox(height: 14),
        TotalRow('Balance on this bill', Money.format(due < 0 ? 0 : due), bold: true),
        if (_error != null) Text(_error!, style: TextStyle(color: cs.error)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
        FilledButton(onPressed: _confirm, child: const Text('Create invoice')),
      ],
    );
  }
}

/// After a bill is saved: share it on WhatsApp, print it, or start the next one.
class _DoneDialog extends StatefulWidget {
  const _DoneDialog({
    required this.invoiceId,
    required this.number,
    required this.receiptNumber,
    required this.totalPaise,
    required this.shop,
  });
  final String invoiceId;
  final String number;
  final String? receiptNumber;
  final int totalPaise;
  final Customer shop;

  @override
  State<_DoneDialog> createState() => _DoneDialogState();
}

class _DoneDialogState extends State<_DoneDialog> {
  bool _busy = false;

  Future<void> _pdf({required bool share}) async {
    final settings = context.read<SettingsProvider>().value;
    final service = context.read<BillingService>();
    setState(() => _busy = true);
    await runGuarded(context, () async {
      final inv = await service.watchInvoice(widget.invoiceId).firstWhere((i) => i != null);
      final bytes = await PdfService.instance.invoice(settings, inv!);
      if (share) {
        await PdfService.instance
            .share(bytes, inv.number, phone: widget.shop.phone, message: invoiceShareMessage(settings, inv));
      } else {
        await PdfService.instance.printPdf(bytes, PdfService.fileName(inv.number));
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: const Icon(Icons.check_circle, color: Color(0xFF1E9E61), size: 44),
      title: Text('Bill ${widget.number} saved'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.shop.shopName, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 6),
        Text(Money.format(widget.totalPaise),
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        if (widget.receiptNumber != null) ...[
          const SizedBox(height: 6),
          Text('Payment receipt ${widget.receiptNumber}', style: TextStyle(color: cs.onSurfaceVariant)),
        ],
      ]),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _pdf(share: true),
          icon: const Icon(Icons.share_outlined, size: 18),
          label: const Text('Share'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _pdf(share: false),
          icon: const Icon(Icons.print_outlined, size: 18),
          label: const Text('Print'),
        ),
        TextButton(
          onPressed: () {
            final router = GoRouter.of(context);
            Navigator.pop(context);
            router.go('/invoices/${widget.invoiceId}');
          },
          child: const Text('View'),
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('New bill')),
      ],
    );
  }
}
