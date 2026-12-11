import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/billing_calc.dart';
import '../../core/money.dart';
import '../../models/billing.dart';
import '../../models/customer.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/pos_cart.dart';
import '../../providers/session_provider.dart';
import '../../services/billing_service.dart';
import '../widgets/common.dart';
import 'bill_widgets.dart';

enum BillKind { order, invoice }

/// What the editor starts from: a new bill, an existing one being edited, an
/// order being invoiced, or a copy of an earlier bill.
class BillSource {
  const BillSource({
    this.customerId,
    this.rateType,
    this.lines = const [],
    this.allowInactive = const {},
    this.extraDiscountPaise = 0,
    this.chargesPaise = 0,
    this.chargesNote = '',
    this.notes = '',
    this.orderStatus,
    this.title,
    this.fromCart = false,
  });
  final String? customerId;
  final RateType? rateType;
  final List<LineItem> lines;
  final Set<String> allowInactive;
  final int extraDiscountPaise;
  final int chargesPaise;
  final String chargesNote;
  final String notes;
  final OrderStatus? orderStatus;
  final String? title;

  /// Opened from the billing counter: saving empties the cart, Back returns there.
  final bool fromCart;
}

/// Route entry: loads whatever the editor starts from, then shows [_BillEditor].
///
/// * order, no ids → new order (optionally [shopId], or a copy of order [copyFrom])
/// * order + [editId] → edit order
/// * invoice + [fromOrderId] → invoice an order
/// * invoice + [editId] → edit invoice
/// * invoice + [copyFrom] → new invoice with the lines of invoice [copyFrom]
class BillEditorScreen extends StatelessWidget {
  const BillEditorScreen({super.key, required this.kind, this.editId, this.fromOrderId, this.copyFrom, this.shopId, this.initial});
  final BillKind kind;
  final String? editId;
  final String? fromOrderId;
  final String? copyFrom;
  final String? shopId;

  /// Ready-made starting point (the billing counter's cart).
  final BillSource? initial;

  Future<BillSource> _load(BillingService s) async {
    if (initial != null) return initial!;
    BillSource fromOrder(SalesOrder o, {bool keepStatus = false}) => BillSource(
      customerId: o.customerId,
      rateType: o.rateType,
      lines: o.items,
      allowInactive: keepStatus ? {for (final l in o.items) l.productId} : const {},
      notes: o.notes,
      orderStatus: keepStatus ? o.status : null,
    );
    BillSource fromInvoice(Invoice i, {bool editing = false}) => BillSource(
      customerId: i.customerId,
      rateType: i.rateType,
      lines: i.items,
      allowInactive: editing ? {for (final l in i.items) l.productId} : const {},
      extraDiscountPaise: editing ? i.extraDiscountPaise : 0,
      chargesPaise: editing ? i.additionalChargesPaise : 0,
      chargesNote: editing ? i.chargesNote : '',
      notes: editing ? i.notes : '',
    );
    Future<SalesOrder> order(String id) async =>
        (await s.watchOrder(id).first) ?? (throw StateError('Order not found or not yours.'));
    Future<Invoice> invoice(String id) async =>
        (await s.watchInvoice(id).first) ?? (throw StateError('Invoice not found or not yours.'));

    if (kind == BillKind.order) {
      if (editId != null) return fromOrder(await order(editId!), keepStatus: true);
      if (copyFrom != null) return fromOrder(await order(copyFrom!));
      return BillSource(customerId: shopId);
    }
    if (editId != null) {
      final i = await invoice(editId!);
      return fromInvoice(i, editing: true);
    }
    if (fromOrderId != null) {
      final o = await order(fromOrderId!);
      return BillSource(
        customerId: o.customerId,
        rateType: o.rateType,
        lines: o.items,
        allowInactive: {for (final l in o.items) l.productId},
        notes: o.notes,
        title: 'Invoice for ${o.number}',
      );
    }
    if (copyFrom != null) return fromInvoice(await invoice(copyFrom!));
    return BillSource(customerId: shopId);
  }

  @override
  Widget build(BuildContext context) {
    final service = context.read<BillingService>();
    return FutureBuilder<BillSource>(
      future: _load(service),
      builder: (context, snap) {
        if (snap.hasError) {
          return PageScaffold(
            title: kind == BillKind.order ? 'Order' : 'Invoice',
            body: EmptyState(icon: Icons.error_outline, title: 'Could not open', message: friendlyError(snap.error!)),
          );
        }
        if (!snap.hasData || context.watch<ProductsProvider>().loading || context.watch<CustomersProvider>().loading) {
          return const Center(child: CircularProgressIndicator());
        }
        return _BillEditor(kind: kind, source: snap.data!, editId: editId, fromOrderId: fromOrderId);
      },
    );
  }
}

class _Line {
  _Line(this.product, {num qty = 1, num discount = 0, int? rate})
    : qty = TextEditingController(text: formatQty(qty)),
      disc = TextEditingController(text: discount == 0 ? '' : formatQty(discount)),
      rate = TextEditingController(text: rate == null ? '' : Money.toInput(rate)),
      key = UniqueKey();
  final Product product;
  final TextEditingController qty;
  final TextEditingController disc;

  /// Admin manual rate; empty = price list.
  final TextEditingController rate;
  final Key key;

  void dispose() {
    qty.dispose();
    disc.dispose();
    rate.dispose();
  }
}

class _Computed {
  _Computed(this.items, this.errors, this.totals, this.totalsError);
  final List<LineItem?> items;
  final List<String?> errors;
  final Totals totals;
  final String? totalsError;
  bool get ok => totalsError == null && errors.every((e) => e == null) && items.isNotEmpty;
}

class _BillEditor extends StatefulWidget {
  const _BillEditor({required this.kind, required this.source, this.editId, this.fromOrderId});
  final BillKind kind;
  final BillSource source;
  final String? editId;
  final String? fromOrderId;

  @override
  State<_BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends State<_BillEditor> {
  late String? _customerId = widget.source.customerId;
  late RateType? _rateOverride = widget.source.rateType;
  final List<_Line> _lines = [];
  late final _notes = TextEditingController(text: widget.source.notes);
  late final _charges = TextEditingController(
    text: widget.source.chargesPaise == 0 ? '' : Money.toInput(widget.source.chargesPaise),
  );
  late final _chargesNote = TextEditingController(text: widget.source.chargesNote);
  late final _extraDisc = TextEditingController(
    text: widget.source.extraDiscountPaise == 0 ? '' : Money.toInput(widget.source.extraDiscountPaise),
  );
  final _received = TextEditingController();
  final _reference = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  DateTime? _date;
  bool _busy = false;
  bool _dirty = false;

  bool get _isInvoice => widget.kind == BillKind.invoice;
  bool get _editing => widget.editId != null;

  @override
  void initState() {
    super.initState();
    final admin = context.read<SessionProvider>().isAdmin;
    final products = context.read<ProductsProvider>();
    final customer = _customerId == null ? null : context.read<CustomersProvider>().byId(_customerId!);
    final rt = _rateOverride ?? customer?.priceLevel ?? RateType.selling;
    for (final l in widget.source.lines) {
      final p = products.byId(l.productId);
      if (p == null) continue;
      // Keep an admin's manual rate; everyone else is re-priced from the list.
      final listRate = rt == RateType.wholesale ? p.wholesaleRate : p.sellingRate;
      _lines.add(
        _Line(p, qty: l.qty, discount: l.discountPercent, rate: admin && l.ratePaise != listRate ? l.ratePaise : null),
      );
    }
    if (!admin) _rateOverride = null;
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    for (final c in [_notes, _charges, _chargesNote, _extraDisc, _received, _reference]) {
      c.dispose();
    }
    super.dispose();
  }

  void _changed() => setState(() => _dirty = true);

  RateType _rateType(Customer? c) => _rateOverride ?? c?.priceLevel ?? RateType.selling;

  _Computed _compute(Customer? customer, CompanySettings settings, bool admin) {
    final rules = PricingRules(
      isAdmin: admin,
      maxDiscountPercent: settings.salesmanMaxDiscountPercent,
      allowInactive: widget.source.allowInactive,
    );
    final rt = _rateType(customer);
    final items = <LineItem?>[];
    final errors = <String?>[];
    for (final l in _lines) {
      try {
        final qty = num.tryParse(l.qty.text.trim());
        if (qty == null) throw CalcError('Enter a quantity.');
        final disc = l.disc.text.trim().isEmpty ? 0 : num.tryParse(l.disc.text.trim());
        if (disc == null) throw CalcError('Enter a valid discount %.');
        int? rate;
        if (admin && l.rate.text.trim().isNotEmpty) {
          rate = Money.parse(l.rate.text);
          if (rate == null) throw CalcError('Enter a valid rate.');
        }
        items.add(
          computeLine(
            pricedOf(l.product),
            LineInput(productId: l.product.id, qty: qty, discountPercent: disc, ratePaise: rate),
            rt,
            rules,
          ),
        );
        errors.add(null);
      } on CalcError catch (e) {
        items.add(null);
        errors.add(e.message);
      }
    }
    final valid = items.whereType<LineItem>().toList();
    try {
      final extra = _isInvoice && admin ? (Money.parse(_extraDisc.text.isEmpty ? '0' : _extraDisc.text) ?? -1) : 0;
      final charges = _isInvoice ? (Money.parse(_charges.text.isEmpty ? '0' : _charges.text) ?? -1) : 0;
      return _Computed(
        items,
        errors,
        totalsOf(valid, extraDiscountPaise: extra, additionalChargesPaise: charges),
        null,
      );
    } on CalcError catch (e) {
      return _Computed(items, errors, totalsOf(valid), e.message);
    }
  }

  void _addProduct(Product p) {
    final existing = _lines.where((l) => l.product.id == p.id).firstOrNull;
    setState(() {
      _dirty = true;
      if (existing != null) {
        final q = num.tryParse(existing.qty.text) ?? 0;
        existing.qty.text = formatQty(q + 1);
      } else {
        _lines.add(_Line(p));
      }
    });
  }

  Future<void> _pickShop() async {
    final c = await pickShop(context);
    if (c != null) {
      setState(() {
        _customerId = c.id;
        _dirty = true;
      });
    }
  }

  List<LineInput> _inputs(bool admin) => [
    for (final l in _lines)
      LineInput(
        productId: l.product.id,
        qty: num.parse(l.qty.text.trim()),
        discountPercent: l.disc.text.trim().isEmpty ? 0 : num.parse(l.disc.text.trim()),
        ratePaise: admin && l.rate.text.trim().isNotEmpty ? Money.parse(l.rate.text) : null,
      ),
  ];

  Future<void> _submit({OrderStatus? status}) async {
    final admin = context.read<SessionProvider>().isAdmin;
    final service = context.read<BillingService>();
    final customer = context.read<CustomersProvider>().byId(_customerId ?? '');
    final settings = context.read<SettingsProvider>().value;
    final calc = _compute(customer, settings, admin);
    if (customer == null) return showMessage(context, 'Select a shop first.', error: true);
    if (!calc.ok) return showMessage(context, calc.totalsError ?? 'Fix the highlighted lines first.', error: true);

    int received = 0;
    if (_isInvoice && !_editing && _received.text.trim().isNotEmpty) {
      final r = Money.parse(_received.text);
      if (r == null) return showMessage(context, 'Enter a valid amount received.', error: true);
      if (r > calc.totals.grandTotalPaise) {
        return showMessage(context, 'Amount received is more than the bill total.', error: true);
      }
      if (r > 0 && _method.needsReference && _reference.text.trim().isEmpty) {
        return showMessage(context, 'Enter the ${_method.label.toLowerCase()} reference.', error: true);
      }
      received = r;
    }

    setState(() => _busy = true);
    String? goTo;
    String? done;
    final ok = await runGuarded(context, () async {
      final items = _inputs(admin);
      final rt = admin ? _rateOverride : null;
      if (!_isInvoice) {
        final r = await service.saveOrder(
          id: widget.editId,
          customerId: customer.id,
          items: items,
          status: status ?? widget.source.orderStatus ?? OrderStatus.pending,
          rateType: rt,
          notes: _notes.text.trim(),
        );
        goTo = '/orders/${r.id}';
        done = _editing
            ? 'Order ${r.number} updated'
            : 'Order ${r.number} ${status == OrderStatus.draft ? 'saved as draft' : 'placed'}';
      } else if (_editing) {
        final rev = await service.updateInvoice(
          id: widget.editId!,
          items: items,
          rateType: rt,
          extraDiscountPaise: calc.totals.extraDiscountPaise,
          additionalChargesPaise: calc.totals.additionalChargesPaise,
          chargesNote: _chargesNote.text.trim(),
          notes: _notes.text.trim(),
        );
        goTo = '/invoices/${widget.editId}';
        done = 'Invoice updated (revision $rev)';
      } else {
        final r = await service.createInvoice(
          orderId: widget.fromOrderId,
          customerId: customer.id,
          items: items,
          rateType: rt,
          extraDiscountPaise: calc.totals.extraDiscountPaise,
          additionalChargesPaise: calc.totals.additionalChargesPaise,
          chargesNote: _chargesNote.text.trim(),
          notes: _notes.text.trim(),
          amountReceivedPaise: received,
          paymentMethod: _method,
          paymentReference: _reference.text.trim(),
          date: _date,
        );
        goTo = '/invoices/${r.id}';
        done = 'Invoice ${r.number} created${r.receiptNumber != null ? ' · receipt ${r.receiptNumber}' : ''}';
      }
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      if (widget.source.fromCart) context.read<PosCart>().clear();
      showMessage(context, done!);
      context.go(goTo!);
    }
  }

  Future<void> _leave() async {
    if (_dirty &&
        !await confirmAction(
          context,
          title: 'Discard changes?',
          message: 'Your changes to this bill will be lost.',
          confirm: 'Discard',
        )) {
      return;
    }
    if (!mounted) return;
    if (widget.source.fromCart) {
      context.go('/');
      return;
    }
    final back = switch ((widget.kind, widget.editId, widget.fromOrderId)) {
      (BillKind.order, final String id, _) => '/orders/$id',
      (BillKind.invoice, final String id, _) => '/invoices/$id',
      (BillKind.invoice, _, final String o) => '/orders/$o',
      (BillKind.order, _, _) => '/orders',
      (BillKind.invoice, _, _) => '/invoices',
    };
    context.go(back);
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.watch<SessionProvider>().isAdmin;
    final settings = context.watch<SettingsProvider>().value;
    final customer = _customerId == null ? null : context.watch<CustomersProvider>().byId(_customerId!);
    final calc = _compute(customer, settings, admin);
    final rt = _rateType(customer);
    final wide = MediaQuery.sizeOf(context).width >= 1180;
    final title =
        widget.source.title ??
        switch ((widget.kind, _editing)) {
          (BillKind.order, false) => 'New order',
          (BillKind.order, true) => 'Edit order',
          (BillKind.invoice, false) => 'New invoice',
          (BillKind.invoice, true) => 'Edit invoice',
        };

    final shopCard = _shopCard(customer, rt, admin);
    final linesCard = _linesCard(calc, customer, rt, admin, settings);
    final summary = _summaryCard(calc, customer, admin);

    return PageScaffold(
      title: title,
      subtitle: _editing && _isInvoice ? 'Saving keeps the previous version in the revision history.' : null,
      leading: IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back), onPressed: _busy ? null : _leave),
      body: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 28),
                    children: [shopCard, const SizedBox(height: 16), linesCard],
                  ),
                ),
                const SizedBox(width: 20),
                SizedBox(
                  width: 380,
                  child: ListView(padding: const EdgeInsets.only(bottom: 28), children: [summary]),
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 28),
              children: [shopCard, const SizedBox(height: 16), linesCard, const SizedBox(height: 16), summary],
            ),
    );
  }

  Widget _shopCard(Customer? c, RateType rt, bool admin) {
    final cs = Theme.of(context).colorScheme;
    final canChangeShop = !_editing && widget.fromOrderId == null;
    return SectionCard(
      title: 'Shop',
      trailing: canChangeShop && c != null
          ? TextButton.icon(
              onPressed: _pickShop,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Change'),
            )
          : null,
      child: c == null
          ? Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: _pickShop,
                icon: const Icon(Icons.storefront_outlined),
                label: const Text('Select shop'),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(c.shopName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    Text('${c.code} · ${c.place} · ${c.phone}', style: TextStyle(color: cs.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: 'Outstanding  ',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          TextSpan(
                            text: Money.format(c.outstanding),
                            style: TextStyle(fontWeight: FontWeight.w700, color: c.overCreditLimit ? cs.error : null),
                          ),
                          if (c.creditLimit != null)
                            TextSpan(
                              text: '  /  limit ${Money.format(c.creditLimit!)}',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    if (admin)
                      SegmentedButton<RateType>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
                        segments: const [
                          ButtonSegment(value: RateType.selling, label: Text('Retail rate')),
                          ButtonSegment(value: RateType.wholesale, label: Text('Wholesale rate')),
                        ],
                        selected: {rt},
                        onSelectionChanged: (s) => setState(() {
                          _rateOverride = s.first == c.priceLevel ? null : s.first;
                          _dirty = true;
                        }),
                      )
                    else
                      Pill('${rt.label} rates', rt == RateType.wholesale ? const Color(0xFF8A5CF6) : cs.primary),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _linesCard(_Computed calc, Customer? c, RateType rt, bool admin, CompanySettings settings) {
    final compact = Breakpoints.isCompact(context);
    final rules = PricingRules(isAdmin: admin, maxDiscountPercent: settings.salesmanMaxDiscountPercent);
    return SectionCard(
      title: 'Products (${_lines.length})',
      trailing: FilledButton.icon(
        onPressed: c == null
            ? null
            : () => pickProducts(
                context,
                rateType: rt,
                alreadyAdded: {for (final l in _lines) l.product.id},
                onPick: _addProduct,
              ),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add products'),
      ),
      child: _lines.isEmpty
          ? SizedBox(
              height: 160,
              child: EmptyState(
                icon: Icons.add_shopping_cart_outlined,
                title: c == null ? 'Select a shop first' : 'No products yet',
                message: c == null ? null : 'Tap "Add products" to build the bill.',
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < _lines.length; i++) ...[
                  if (i > 0) const Divider(height: 20),
                  _LineRow(
                    key: _lines[i].key,
                    line: _lines[i],
                    item: calc.items[i],
                    error: calc.errors[i],
                    admin: admin,
                    compact: compact,
                    listRate: rt == RateType.wholesale
                        ? _lines[i].product.wholesaleRate
                        : _lines[i].product.sellingRate,
                    maxDiscount: maxDiscountFor(
                      pricedOf(_lines[i].product),
                      rt == RateType.wholesale ? _lines[i].product.wholesaleRate : _lines[i].product.sellingRate,
                      rules,
                    ),
                    onChanged: _changed,
                    onRemove: () => setState(() {
                      _dirty = true;
                      _lines.removeAt(i).dispose();
                    }),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _summaryCard(_Computed calc, Customer? c, bool admin) {
    final cs = Theme.of(context).colorScheme;
    final money = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    final afterBill = c == null
        ? null
        : c.outstanding + calc.totals.grandTotalPaise - (Money.parse(_received.text) ?? 0);
    final overLimit = c?.creditLimit != null && afterBill != null && afterBill > c!.creditLimit!;

    final List<Widget> actions;
    if (!_isInvoice) {
      final status = widget.source.orderStatus;
      final canDraft = status == null || status == OrderStatus.draft;
      actions = [
        if (canDraft)
          OutlinedButton(
            onPressed: _busy ? null : () => _submit(status: OrderStatus.draft),
            child: Text(_editing ? 'Keep as draft' : 'Save as draft'),
          ),
        FilledButton(
          onPressed: _busy || !calc.ok || c == null
              ? null
              : () => _submit(status: canDraft ? (admin ? OrderStatus.confirmed : OrderStatus.pending) : status),
          child: Text(
            _busy
                ? 'Saving…'
                : !canDraft
                ? 'Save changes'
                : admin
                ? 'Confirm order'
                : 'Place order',
          ),
        ),
      ];
    } else {
      actions = [
        FilledButton(
          onPressed: _busy || !calc.ok || c == null ? null : _submit,
          child: Text(_busy ? 'Saving…' : (_editing ? 'Save changes' : 'Create invoice')),
        ),
      ];
    }

    return SectionCard(
      title: 'Summary',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isInvoice) ...[
            FieldRow(
              children: [
                TextField(
                  controller: _charges,
                  inputFormatters: money,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Additional charges', prefixText: '₹ '),
                  onChanged: (_) => _changed(),
                ),
                TextField(
                  controller: _chargesNote,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: 'Charges for',
                    hintText: 'Transport, loading…',
                    counterText: '',
                  ),
                  onChanged: (_) => _changed(),
                ),
              ],
            ),
            if (admin) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _extraDisc,
                inputFormatters: money,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Bill discount',
                  prefixText: '₹ ',
                  helperText: 'On top of item discounts',
                ),
                onChanged: (_) => _changed(),
              ),
            ],
            const SizedBox(height: 12),
          ],
          TotalsBlock(calc.totals, chargesNote: _chargesNote.text.trim()),
          if (calc.totalsError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(calc.totalsError!, style: TextStyle(color: cs.error)),
            ),
          if (_isInvoice && !_editing) ...[
            const SizedBox(height: 16),
            Text(
              'Payment received now',
              style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            FieldRow(
              children: [
                TextField(
                  controller: _received,
                  inputFormatters: money,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Amount received',
                    prefixText: '₹ ',
                    suffixIcon: calc.totals.grandTotalPaise > 0
                        ? TextButton(
                            onPressed: () =>
                                setState(() => _received.text = Money.toInput(calc.totals.grandTotalPaise)),
                            child: const Text('Full'),
                          )
                        : null,
                  ),
                  onChanged: (_) => _changed(),
                ),
                DropdownButtonFormField<PaymentMethod>(
                  initialValue: _method,
                  decoration: const InputDecoration(labelText: 'Method'),
                  items: [for (final m in PaymentMethod.values) DropdownMenuItem(value: m, child: Text(m.label))],
                  onChanged: (v) => setState(() => _method = v!),
                ),
              ],
            ),
            if (_method != PaymentMethod.cash) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _reference,
                decoration: InputDecoration(
                  labelText: _method.needsReference ? 'Reference / cheque no. *' : 'Reference',
                ),
              ),
            ],
            if (admin) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(_date == null ? 'Invoice date: today' : 'Invoice date: ${fmtDate(_date!)}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _date ?? now,
                    firstDate: DateTime(now.year - 2),
                    lastDate: now,
                  );
                  if (d != null) {
                    setState(() => _date = DateUtils.isSameDay(d, now) ? null : DateTime(d.year, d.month, d.day, 12));
                  }
                },
              ),
            ],
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 4,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Notes', counterText: ''),
            onChanged: (_) => _changed(),
          ),
          if (overLimit) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(10)),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'After this bill the shop will owe ${Money.format(afterBill)}, above its credit limit of ${Money.format(c.creditLimit!)}.',
                      style: TextStyle(color: cs.onErrorContainer),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 10, children: actions),
        ],
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({
    super.key,
    required this.line,
    required this.item,
    required this.error,
    required this.admin,
    required this.compact,
    required this.listRate,
    required this.maxDiscount,
    required this.onChanged,
    required this.onRemove,
  });

  final _Line line;
  final LineItem? item;
  final String? error;
  final bool admin;
  final bool compact;
  final int listRate;
  final num maxDiscount;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  void _step(int by) {
    final q = num.tryParse(line.qty.text.trim()) ?? 0;
    final next = q + by;
    if (next <= 0) return;
    line.qty.text = formatQty(next);
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = line.product;
    const dense = InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10));

    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          p.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          '${p.code} · ${admin ? 'list ' : ''}${listRate == 0 ? 'no price' : Money.format(listRate)} / ${p.unit}${p.active ? '' : ' · inactive'}',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
        ),
      ],
    );

    final qty = SizedBox(
      width: 150,
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Less',
            icon: const Icon(Icons.remove),
            onPressed: () => _step(-1),
          ),
          Expanded(
            child: Semantics(
              label: 'Quantity, ${p.name}',
              child: TextField(
                controller: line.qty,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                decoration: dense.copyWith(hintText: 'Qty'),
                onChanged: (_) => onChanged(),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'More',
            icon: const Icon(Icons.add),
            onPressed: () => _step(1),
          ),
        ],
      ),
    );

    final disc = SizedBox(
      width: 92,
      child: Semantics(
        label: 'Discount, ${p.name}',
        child: TextField(
          controller: line.disc,
          textAlign: TextAlign.right,
          enabled: admin || maxDiscount > 0,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: dense.copyWith(
            suffixText: '%',
            hintText: 'Disc',
            helperText: admin ? null : 'max ${formatQty(maxDiscount)}%',
            helperStyle: const TextStyle(fontSize: 11),
          ),
          onChanged: (_) => onChanged(),
        ),
      ),
    );

    final rate = admin
        ? SizedBox(
            width: 110,
            child: Semantics(
              label: 'Rate, ${p.name}',
              child: TextField(
                controller: line.rate,
                textAlign: TextAlign.right,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                decoration: dense.copyWith(
                  prefixText: '₹ ',
                  hintText: 'List',
                  helperText: 'Rate',
                  helperStyle: const TextStyle(fontSize: 11),
                ),
                onChanged: (_) => onChanged(),
              ),
            ),
          )
        : null;

    final total = SizedBox(
      width: 110,
      child: Text(
        item == null ? '—' : Money.format(item!.lineTotalPaise),
        textAlign: TextAlign.right,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    final remove = IconButton(
      tooltip: 'Remove',
      icon: Icon(Icons.delete_outline, color: cs.error),
      onPressed: onRemove,
    );
    final err = error == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(error!, style: TextStyle(color: cs.error, fontSize: 12.5)),
          );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: name),
              remove,
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [qty, ?rate, disc],
          ),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerRight, child: total),
          ?err,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: name),
            const SizedBox(width: 8),
            qty,
            if (rate != null) ...[const SizedBox(width: 8), rate],
            const SizedBox(width: 8),
            disc,
            const SizedBox(width: 8),
            total,
            remove,
          ],
        ),
        ?err,
      ],
    );
  }
}
