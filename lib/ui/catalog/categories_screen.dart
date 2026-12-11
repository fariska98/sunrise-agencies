import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/catalog_item.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';

/// Admin: manage product categories and brands.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final compact = Breakpoints.isCompact(context);
    final cats = context.watch<CategoriesProvider>();
    final brands = context.watch<BrandsProvider>();

    if (compact) {
      return DefaultTabController(
        length: 2,
        child: PageScaffold(
          title: 'Categories & Brands',
          toolbar: const TabBar(tabs: [Tab(text: 'Categories'), Tab(text: 'Brands')]),
          body: TabBarView(children: [_CatalogPanel(provider: cats), _CatalogPanel(provider: brands)]),
        ),
      );
    }
    return PageScaffold(
      title: 'Categories & Brands',
      subtitle: 'Organise the product catalogue. Deactivated entries stay on existing products.',
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: _CatalogPanel(provider: cats)),
        const SizedBox(width: 20),
        Expanded(child: _CatalogPanel(provider: brands)),
      ]),
    );
  }
}

class _CatalogPanel extends StatelessWidget {
  const _CatalogPanel({required this.provider});
  final CatalogProvider provider;

  CatalogKind get kind => provider.kind;

  @override
  Widget build(BuildContext context) {
    final products = context.watch<ProductsProvider>().items;
    final counts = <String, int>{};
    for (final p in products) {
      final id = kind == CatalogKind.category ? p.categoryId : p.brandId;
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 24),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
          child: Row(children: [
            Expanded(
              child: Text('${kind.pluralLabel} (${provider.items.length})',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add, size: 18),
              label: Text('Add ${kind.label.toLowerCase()}'),
              onPressed: () => _edit(context),
            ),
          ]),
        ),
        const Divider(),
        Expanded(
          child: LiveListGate(
            loading: provider.loading,
            error: provider.error,
            child: provider.items.isEmpty
                ? EmptyState(
                    icon: kind == CatalogKind.category ? Icons.category_outlined : Icons.sell_outlined,
                    title: 'No ${kind.pluralLabel.toLowerCase()} yet',
                  )
                : ListView.separated(
                    itemCount: provider.items.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) {
                      final item = provider.items[i];
                      final n = counts[item.id] ?? 0;
                      return ListTile(
                        title: Text(item.name, style: TextStyle(color: item.active ? null : Theme.of(context).disabledColor)),
                        subtitle: Text('$n product${n == 1 ? '' : 's'}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (!item.active) const StatusChip(active: false),
                          PopupMenuButton<String>(
                            onSelected: (v) => v == 'rename' ? _edit(context, item) : _toggle(context, item),
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'rename', child: Text('Rename')),
                              PopupMenuItem(value: 'toggle', child: Text(item.active ? 'Deactivate' : 'Activate')),
                            ],
                          ),
                        ]),
                      );
                    },
                  ),
          ),
        ),
      ]),
    );
  }

  Future<void> _toggle(BuildContext context, CatalogItem item) => runGuarded(
        context,
        () => provider.repo.update(context.read<SessionProvider>().user!, kind, item, active: !item.active),
      );

  Future<void> _edit(BuildContext context, [CatalogItem? item]) async {
    final controller = TextEditingController(text: item?.name);
    final formKey = GlobalKey<FormState>();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(item == null ? 'Add ${kind.label.toLowerCase()}' : 'Rename ${kind.label.toLowerCase()}'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(labelText: '${kind.label} name'),
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Name is required';
              if (provider.nameTaken(v, exceptId: item?.id)) return 'This ${kind.label.toLowerCase()} already exists';
              return null;
            },
            onFieldSubmitted: (_) {
              if (formKey.currentState!.validate()) Navigator.pop(c, controller.text.trim());
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(c, controller.text.trim());
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || !context.mounted) return;
    final actor = context.read<SessionProvider>().user!;
    await runGuarded(
      context,
      () => item == null ? provider.repo.add(actor, kind, name) : provider.repo.update(actor, kind, item, name: name),
      success: item == null ? '${kind.label} added' : '${kind.label} renamed',
    );
  }
}
