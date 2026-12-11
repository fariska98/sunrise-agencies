import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/download.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../../services/product_csv.dart';
import '../widgets/common.dart';

/// Bulk product import from a CSV file (Excel: File → Save As → CSV UTF-8).
class ProductImportDialog extends StatefulWidget {
  const ProductImportDialog({super.key});

  @override
  State<ProductImportDialog> createState() => _ProductImportDialogState();
}

class _ProductImportDialogState extends State<ProductImportDialog> {
  String? _fileName;
  ProductCsvResult? _result;
  bool _updateExisting = true;
  bool _busy = false;

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['csv']);
    if (file == null) return;
    final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    setState(() {
      _fileName = file.name;
      _result = ProductCsv.parse(text);
    });
  }

  Future<void> _import() async {
    final result = _result!;
    setState(() => _busy = true);
    final products = context.read<ProductsProvider>();
    try {
      final summary = await products.repo.import(
        actor: context.read<SessionProvider>().user!,
        drafts: result.drafts,
        existing: products.items,
        categories: context.read<CategoriesProvider>().items,
        brands: context.read<BrandsProvider>().items,
        updateExisting: _updateExisting,
      );
      if (!mounted) return;
      Navigator.pop(context);
      showMessage(context,
          'Import complete: ${summary.created} added, ${summary.updated} updated, ${summary.skipped} skipped.');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, friendlyError(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final result = _result;
    final existingCodes = context.watch<ProductsProvider>().items.map((p) => p.code.toUpperCase()).toSet();
    final matching = result?.drafts.where((d) => existingCodes.contains(d.code)).length ?? 0;

    return DialogFrame(
      title: 'Import products',
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: (_busy || result == null || result.drafts.isEmpty) ? null : _import,
          child: Text(_busy ? 'Importing…' : 'Import ${result?.drafts.length ?? ''} products'),
        ),
      ],
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text(
          'Upload a CSV file with one product per row. Required columns: Name, Code, Selling Rate. '
          'Optional: SKU, Category, Brand, Unit, Description, Purchase Rate, Wholesale Rate, '
          'Minimum Selling Rate, Stock Quantity, Status (Active/Inactive). New categories and brands are created automatically.',
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('Download template'),
            onPressed: () => downloadTextFile('sunrise-products-template.csv', ProductCsv.template()),
          ),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            label: Text(_fileName == null ? 'Choose CSV file' : 'Choose another file'),
            onPressed: _busy ? null : _pick,
          ),
        ]),
        if (result != null) ...[
          const SizedBox(height: 20),
          Text(_fileName!, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(children: [
            Icon(Icons.check_circle_outline, color: Colors.green.shade600, size: 20),
            const SizedBox(width: 8),
            Text('${result.drafts.length} valid rows'
                '${matching > 0 ? ' ($matching match existing product codes)' : ''}'),
          ]),
          if (matching > 0)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _updateExisting,
              onChanged: (v) => setState(() => _updateExisting = v!),
              title: const Text('Update existing products that have the same code'),
              subtitle: const Text('Unticked: those rows are skipped'),
            ),
          if (result.errors.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.error_outline, color: cs.error, size: 20),
              const SizedBox(width: 8),
              Text('${result.errors.length} rows will be skipped:', style: TextStyle(color: cs.error)),
            ]),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 180),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: cs.errorContainer.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(8)),
              child: ListView(
                shrinkWrap: true,
                children: [for (final e in result.errors) Text(e, style: const TextStyle(fontSize: 13))],
              ),
            ),
          ],
        ],
      ]),
    );
  }
}
