import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/app_empty_state.dart';
import '../features/auth/presentation/login_page.dart';
import '../features/customers/presentation/customer_detail_page.dart';
import '../features/customers/presentation/customer_form_page.dart';
import '../features/customers/presentation/customers_page.dart';
import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/expenses/presentation/expense_form_page.dart';
import '../features/expenses/presentation/expenses_page.dart';
import '../features/movements/presentation/movements_page.dart';
import '../features/movements/presentation/stock_count_page.dart';
import '../features/movements/presentation/stock_entry_page.dart';
import '../features/movements/presentation/stock_exit_page.dart';
import '../features/orders/presentation/order_detail_page.dart';
import '../features/orders/presentation/order_form_page.dart';
import '../features/orders/presentation/orders_page.dart';
import '../features/reports/presentation/reports_page.dart';
import '../features/sales/presentation/sale_detail_page.dart';
import '../features/sales/presentation/sale_form_page.dart';
import '../features/sales/presentation/sales_page.dart';
import '../features/settings/presentation/settings_form_page.dart';
import '../features/settings/presentation/settings_page.dart';
import '../features/stock/presentation/product_detail_page.dart';
import '../features/stock/presentation/product_form_page.dart';
import '../features/stock/presentation/stock_page.dart';
import '../features/suppliers/presentation/suppliers_page.dart';
import '../features/sync/presentation/sync_page.dart';
import '../shared/providers/session_provider.dart';
import 'app_shell.dart';

GoRoute _page(String path, Widget Function(GoRouterState state) build) =>
    GoRoute(
      path: path,
      pageBuilder: (context, state) =>
          NoTransitionPage(key: state.pageKey, child: build(state)),
    );

const _publicRoutes = {'/connexion', '/inscription', '/mot-de-passe-oublie'};

/// Redirection selon la session : configuration manquante, écrans publics,
/// récupération de mot de passe ou shell connecté. Une session expirée
/// (déconnexion par Supabase) ramène à la connexion.
String? sessionRedirect(SessionStatus status, String location) {
  switch (status) {
    case SessionStatus.unconfigured:
      return location == '/configuration' ? null : '/configuration';
    case SessionStatus.restoring:
      // La restauration distante peut être en attente hors ligne. Ne pas
      // rediriger une identité locale déjà restaurée vers la connexion.
      return null;
    case SessionStatus.signedOut:
      return _publicRoutes.contains(location) ? null : '/connexion';
    case SessionStatus.passwordRecovery:
      return location == '/mot-de-passe/nouveau'
          ? null
          : '/mot-de-passe/nouveau';
    case SessionStatus.signedIn:
      return _publicRoutes.contains(location) ||
              location == '/configuration' ||
              location == '/mot-de-passe/nouveau'
          ? '/'
          : null;
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionProvider, (previous, next) {
    if (previous?.status != next.status) refresh.value++;
  });
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    refreshListenable: refresh,
    redirect: (context, state) =>
        sessionRedirect(ref.read(sessionProvider).status, state.uri.path),
    routes: [
      GoRoute(
        path: '/configuration',
        builder: (context, state) => const SetupRequiredPage(),
      ),
      GoRoute(
        path: '/connexion',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: '/inscription',
        builder: (context, state) => const SignUpPage(),
      ),
      GoRoute(
        path: '/mot-de-passe-oublie',
        builder: (context, state) => const ForgotPasswordPage(),
      ),
      GoRoute(
        path: '/mot-de-passe/nouveau',
        builder: (context, state) => const NewPasswordPage(),
      ),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          _page('/', (_) => const DashboardPage()),
          _page('/ventes', (_) => const SalesPage()),
          _page('/ventes/nouvelle', (_) => const SaleFormPage()),
          _page(
            '/ventes/:saleId',
            (state) => SaleDetailPage(saleId: state.pathParameters['saleId']!),
          ),
          _page('/stock', (_) => const StockPage()),
          _page('/stock/nouveau', (_) => const ProductFormPage()),
          _page(
            '/stock/:productId',
            (state) => ProductDetailPage(
              productId: state.pathParameters['productId']!,
            ),
          ),
          _page(
            '/stock/:productId/modifier',
            (state) =>
                ProductFormPage(productId: state.pathParameters['productId']),
          ),
          _page('/mouvements', (_) => const MovementsPage()),
          _page(
            '/mouvements/entree',
            (state) => StockEntryPage(
              initialProductId: state.uri.queryParameters['produit'],
            ),
          ),
          _page(
            '/mouvements/sortie',
            (state) => StockExitPage(
              initialProductId: state.uri.queryParameters['produit'],
            ),
          ),
          _page(
            '/mouvements/pointage',
            (state) => StockCountPage(
              initialProductId: state.uri.queryParameters['produit'],
            ),
          ),
          _page('/commandes', (_) => const OrdersPage()),
          _page(
            '/commandes/nouvelle',
            (state) => OrderFormPage(
              initialCustomerId: state.uri.queryParameters['client'],
            ),
          ),
          _page(
            '/commandes/:orderId',
            (state) =>
                OrderDetailPage(orderId: state.pathParameters['orderId']!),
          ),
          _page('/clients', (_) => const CustomersPage()),
          _page('/clients/nouveau', (_) => const CustomerFormPage()),
          _page(
            '/clients/:customerId',
            (state) => CustomerDetailPage(
              customerId: state.pathParameters['customerId']!,
            ),
          ),
          _page(
            '/clients/:customerId/modifier',
            (state) => CustomerFormPage(
              customerId: state.pathParameters['customerId'],
            ),
          ),
          _page('/fournisseurs', (_) => const SuppliersPage()),
          _page('/fournisseurs/nouveau', (_) => const SupplierFormPage()),
          _page(
            '/fournisseurs/:supplierId/modifier',
            (state) => SupplierFormPage(
              supplierId: state.pathParameters['supplierId'],
            ),
          ),
          _page(
            '/fournisseurs/:supplierId',
            (state) => SupplierDetailPage(
              supplierId: state.pathParameters['supplierId']!,
            ),
          ),
          _page('/depenses', (_) => const ExpensesPage()),
          _page('/depenses/nouvelle', (_) => const ExpenseFormPage()),
          _page('/bilans', (_) => const ReportsPage()),
          _page('/bilans/jour', (_) => const DayReportPage()),
          _page('/parametres', (_) => const SettingsPage()),
          _page('/parametres/modifier', (_) => const SettingsFormPage()),
          _page('/synchronisation', (_) => const SyncPage()),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: AppEmptyState(
          icon: Icons.explore_off_outlined,
          title: 'Page introuvable',
          message: state.uri.path,
        ),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});
