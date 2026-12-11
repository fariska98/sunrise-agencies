import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/env.dart';
import 'core/theme.dart';
import 'firebase_options.dart';
import 'providers/data_providers.dart';
import 'providers/pos_cart.dart';
import 'providers/session_provider.dart';
import 'providers/theme_provider.dart';
import 'router.dart';
import 'services/audit_service.dart';
import 'services/auth_service.dart';
import 'services/billing_service.dart';
import 'services/report_service.dart';
import 'services/catalog_repository.dart';
import 'services/customer_repository.dart';
import 'services/inventory_service.dart';
import 'services/product_repository.dart';
import 'services/user_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await connectEmulators();
  final prefs = await SharedPreferences.getInstance();
  runApp(SunriseApp(prefs: prefs));
}

class SunriseApp extends StatefulWidget {
  const SunriseApp({super.key, required this.prefs});
  final SharedPreferences prefs;

  @override
  State<SunriseApp> createState() => _SunriseAppState();
}

class _SunriseAppState extends State<SunriseApp> {
  late final FirebaseFirestore db = FirebaseFirestore.instance;
  late final AuditService audit = AuditService(db);
  late final UserRepository users = UserRepository(db, audit);
  late final CatalogRepository catalog = CatalogRepository(db, audit);
  late final ProductRepository products = ProductRepository(db, audit, catalog);
  late final CustomerRepository customers = CustomerRepository(db, audit);
  late final BillingService billing = BillingService(db, billingFunctions(), audit, () => session.user);
  late final ReportService reports = ReportService(db);
  late final InventoryService inventory = InventoryService(db, audit);
  late final SessionProvider session =
      SessionProvider(FirebaseAuth.instance, AuthService(FirebaseAuth.instance, db), users);
  late final GoRouter router = buildRouter(session);

  @override
  void dispose() {
    router.dispose();
    session.dispose();
    super.dispose();
  }

  /// A live list that (re)subscribes whenever the signed-in user changes.
  ChangeNotifierProxyProvider<SessionProvider, T> _live<T extends LiveList<Object?>>(T Function() create) =>
      ChangeNotifierProxyProvider<SessionProvider, T>(
        create: (_) => create(),
        update: (_, s, p) => p!..bind(s.status == SessionStatus.ready ? s.user : null),
      );

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider(create: (_) => ThemeProvider(widget.prefs)),
        Provider.value(value: users),
        _live(() => ProductsProvider(products)),
        _live(() => ProductCostsProvider(products)),
        _live(() => CategoriesProvider(catalog)),
        _live(() => BrandsProvider(catalog)),
        _live(() => CustomersProvider(customers)),
        _live(() => UsersProvider(users)),
        Provider.value(value: billing),
        Provider.value(value: reports),
        _live(() => OrdersProvider(billing)),
        _live(() => InvoicesProvider(billing)),
        _live(() => PaymentsProvider(billing)),
        _live(() => SettingsProvider(billing)),
        Provider.value(value: inventory),
        Provider.value(value: audit),
        _live(() => SystemProvider(inventory)),
        _live(() => CreditNotesProvider(billing)),
        ChangeNotifierProxyProvider<SessionProvider, PosCart>(
          create: (_) => PosCart(),
          update: (_, s, cart) => cart!..bind(s.status == SessionStatus.ready ? s.user?.uid : null),
        ),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, theme, _) => MaterialApp.router(
          title: 'Sunrise Agencies',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: theme.mode,
          routerConfig: router,
        ),
      ),
    );
  }
}
