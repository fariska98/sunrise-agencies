import 'package:cloud_firestore/cloud_firestore.dart';

/// A product category or brand (`categories/{id}`, `brands/{id}`).
class CatalogItem {
  final String id;
  final String name;
  final bool active;

  const CatalogItem({required this.id, required this.name, this.active = true});

  factory CatalogItem.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return CatalogItem(
      id: doc.id,
      name: d['name'] as String? ?? '',
      active: d['active'] as bool? ?? true,
    );
  }
}

enum CatalogKind {
  category('categories', 'Category', 'Categories'),
  brand('brands', 'Brand', 'Brands');

  const CatalogKind(this.collection, this.label, this.pluralLabel);
  final String collection;
  final String label;
  final String pluralLabel;
}
