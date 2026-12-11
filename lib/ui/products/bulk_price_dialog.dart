import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../models/product.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';

/// Raise or lower selling/wholesale rates of the currently filtered products.
class BulkPriceDialog extends StatefulWidget {
  const BulkPriceDialog({super.key, required this.products, required this.scopeLabel});
  final List<Product> products;
  final String scopeLabel;

  @override
  State<BulkPriceDialog> createState() => _BulkPriceDialogState();
}

class _BulkPriceDialogState extends State<BulkPriceDialog> {
  final _percent = TextEditingController(text: '5');
  bool _selling = true;
  bool _wholesale = true;
  int _roundTo = 100;
  bool _busy = false;

  double? get _pct {
    final v = double.tryParse(_percent.text.trim());
    return (v == null || v == 0 || v <= -100 || v > 1000) ? null : v;
  }

  @override
  void dispose() {
    _percent.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final pct = _pct!;
    final ok = await confirmAction(
      context,
      title: 'Update prices?',
      message: 'This changes the ${[if (_selling) 'selling', if (_wholesale) 'wholesale'].join(' and ')} rate of '
          '${widget.products.length} products by ${pct > 0 ? '+' : ''}$pct%. The change is recorded in the audit log.',
      confirm: 'Update prices',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final n = await context.read<ProductsProvider>().repo.bulkPriceUpdate(
            actor: context.read<SessionProvider>().user!,
            products: widget.products,
            percent: pct,
            selling: _selling,
            wholesale: _wholesale,
            roundTo: _roundTo,
          );
      if (!mounted) return;
      Navigator.pop(context);
      showMessage(context, 'Prices updated for $n products.');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pct = _pct;
    final preview = widget.products.take(4).toList();
    final canApply = !_busy && pct != null && (_selling || _wholesale) && widget.products.isNotEmpty;

    return DialogFrame(
      title: 'Bulk price update',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: canApply ? _apply : null, child: Text(_busy ? 'Updating…' : 'Apply')),
      ],
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Applies to ${widget.products.length} products (${widget.scopeLabel}). '
            'Use the filters on the Products page to narrow this down by category or brand.'),
        const SizedBox(height: 18),
        FieldRow(children: [
          TextFormField(
            controller: _percent,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(
              labelText: 'Change by (%)',
              suffixText: '%',
              helperText: 'Use a negative value to reduce, e.g. -3',
            ),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (_) => _pct == null ? 'Enter a non-zero percentage' : null,
            onChanged: (_) => setState(() {}),
          ),
          DropdownButtonFormField<int>(
            initialValue: _roundTo,
            decoration: const InputDecoration(labelText: 'Round new prices to'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('Nearest paisa')),
              DropdownMenuItem(value: 100, child: Text('Nearest ₹1')),
              DropdownMenuItem(value: 500, child: Text('Nearest ₹5')),
              DropdownMenuItem(value: 1000, child: Text('Nearest ₹10')),
            ],
            onChanged: (v) => setState(() => _roundTo = v!),
          ),
        ]),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _selling,
          onChanged: (v) => setState(() => _selling = v!),
          title: const Text('Selling rate'),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _wholesale,
          onChanged: (v) => setState(() => _wholesale = v!),
          title: const Text('Wholesale rate'),
        ),
        if (pct != null && preview.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Preview', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final p in preview)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis)),
                if (_selling)
                  Text('${Money.format(p.sellingRate)} → ${Money.format(Money.adjustByPercent(p.sellingRate, pct, roundTo: _roundTo))}',
                      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              ]),
            ),
        ],
      ]),
    );
  }
}
