import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/app_user.dart';
import '../models/billing.dart';
import '../models/catalog_item.dart';
import '../models/customer.dart';
import '../models/inventory.dart';
import '../models/product.dart';
import '../services/billing_service.dart';
import '../services/catalog_repository.dart';
import '../services/customer_repository.dart';
import '../services/inventory_service.dart';
import '../services/product_repository.dart';
import '../services/user_repository.dart';

/// Keeps a live, in-memory copy of a Firestore collection while a user is
/// signed in. Search and filtering run client-side, which suits a catalogue
/// of a few thousand products/shops and keeps every screen real-time.
class LiveList<T> extends ChangeNotifier {
  LiveList(Stream<List<T>> Function() source, {this.adminOnly = false}) : _source = ((_) => source());

  /// For collections a salesman may only partly read: the query depends on who is signed in.
  LiveList.perUser(this._source, {this.adminOnly = false});

  final Stream<List<T>> Function(AppUser user) _source;
  AppUser? _user;
  final bool adminOnly;

  List<T> items = const [];
  bool loading = true;
  Object? error;

  StreamSubscription<List<T>>? _sub;
  String? _boundKey;

  /// Called by ProxyProvider whenever the session changes. Must not notify
  /// synchronously (it runs during build).
  void bind(AppUser? user) {
    final allowed = user != null && (!adminOnly || user.isAdmin);
    final key = allowed ? '${user.uid}:${user.role.name}' : null;
    if (key == _boundKey) return;
    _boundKey = key;
    _user = user;
    _sub?.cancel();
    _retryTimer?.cancel();
    _retries = 0;
    items = const [];
    error = null;
    loading = allowed;
    if (allowed) _listen(key!);
  }

  Timer? _retryTimer;
  int _retries = 0;

  void _listen(String key) {
    _sub = _source(_user!).listen(
      (v) {
        items = v;
        loading = false;
        error = null;
        _retries = 0;
        notifyListeners();
      },
      onError: (Object e) {
        // A Firestore listener stops after an error. Permission errors can be
        // transient (profile/role just changed, token refreshing), so retry a
        // few times with backoff before showing the error.
        if (_retries < 4 && e.toString().contains('permission-denied')) {
          final delay = Duration(seconds: 1 << _retries++);
          _retryTimer = Timer(delay, () {
            if (_boundKey == key) _listen(key);
          });
          return;
        }
        error = e;
        loading = false;
        notifyListeners();
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }
}

class ProductsProvider extends LiveList<Product> {
  ProductsProvider(this.repo) : super(repo.watchAll);
  final ProductRepository repo;

  Product? byId(String id) => items.where((p) => p.id == id).firstOrNull;
}

/// Purchase rates, admin only.
class ProductCostsProvider extends LiveList<MapEntry<String, int>> {
  ProductCostsProvider(ProductRepository repo)
      : super(() => repo.watchCosts().map((m) => m.entries.toList()), adminOnly: true);

  Map<String, int> _map = const {};
  List<MapEntry<String, int>>? _mapSource;

  int? of(String productId) {
    if (!identical(_mapSource, items)) {
      _mapSource = items;
      _map = Map.fromEntries(items);
    }
    return _map[productId];
  }
}

class CatalogProvider extends LiveList<CatalogItem> {
  CatalogProvider(this.repo, this.kind) : super(() => repo.watch(kind));
  final CatalogRepository repo;
  final CatalogKind kind;

  String nameOf(String? id) =>
      id == null ? '—' : (items.where((c) => c.id == id).firstOrNull?.name ?? '—');

  bool nameTaken(String name, {String? exceptId}) {
    final n = name.trim().toLowerCase();
    return items.any((c) => c.id != exceptId && c.name.toLowerCase() == n);
  }
}

class CategoriesProvider extends CatalogProvider {
  CategoriesProvider(CatalogRepository repo) : super(repo, CatalogKind.category);
}

class BrandsProvider extends CatalogProvider {
  BrandsProvider(CatalogRepository repo) : super(repo, CatalogKind.brand);
}

class CustomersProvider extends LiveList<Customer> {
  CustomersProvider(this.repo) : super(repo.watchAll);
  final CustomerRepository repo;

  Customer? byId(String id) => items.where((c) => c.id == id).firstOrNull;
}

/// All staff accounts, admin only.
class UsersProvider extends LiveList<AppUser> {
  UsersProvider(this.repo) : super(repo.watchAll, adminOnly: true);
  final UserRepository repo;

  List<AppUser> get salesmen => items.where((u) => u.role == UserRole.salesman).toList();
}

// ---------------------------------------------------------------- Billing (Phase 2)

/// Recent orders: all for the admin, own for a salesman.
class OrdersProvider extends LiveList<SalesOrder> {
  OrdersProvider(this.service) : super.perUser(service.watchOrders);
  final BillingService service;
}

/// Recent invoices: all for the admin, own for a salesman.
class InvoicesProvider extends LiveList<Invoice> {
  InvoicesProvider(this.service) : super.perUser(service.watchInvoices);
  final BillingService service;
}

/// Recent payments: all for the admin, those they collected for a salesman.
class PaymentsProvider extends LiveList<Payment> {
  PaymentsProvider(this.service) : super.perUser(service.watchPayments);
  final BillingService service;
}

/// Company details, numbering and billing policy (`settings/company`).
class SettingsProvider extends LiveList<CompanySettings> {
  SettingsProvider(this.service) : super(() => service.watchSettings().map((s) => [s]));
  final BillingService service;

  CompanySettings get value => items.firstOrNull ?? const CompanySettings();
}

// ---------------------------------------------------------------- Phase 4

/// Recent credit notes (returns): all for the admin, those on own invoices for a salesman.
class CreditNotesProvider extends LiveList<CreditNote> {
  CreditNotesProvider(this.service) : super.perUser(service.watchCreditNotes);
  final BillingService service;
}

/// `settings/system`: billing engine and inventory switches.
class SystemProvider extends LiveList<SystemSettings> {
  SystemProvider(this.service) : super(() => service.watchSystem().map((s) => [s]));
  final InventoryService service;

  SystemSettings get value => items.firstOrNull ?? const SystemSettings();
  bool get inventoryOn => value.inventoryEnabled;

  /// Low-stock level for [p]: its own, or the shop-wide default.
  num levelFor(Product p) => p.reorderLevel ?? value.lowStockLevel;
}
