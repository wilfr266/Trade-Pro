import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/routing/app_router.dart';
import 'package:gestion_stock/routing/stock_app.dart';
import 'package:gestion_stock/shared/data/shop_snapshot.dart';
import 'package:gestion_stock/shared/models/sync_status.dart';
import 'package:gestion_stock/shared/providers/clock_provider.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';
import 'package:gestion_stock/shared/providers/shop_providers.dart';
import 'package:gestion_stock/shared/providers/sync_status_provider.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'shop_fixtures.dart';

/// Date figée des tests : jeudi 19 novembre 2026, 10 h.
final testNow = DateTime(2026, 11, 19, 10);

const landscapeTablet = Size(1280, 800);
const portraitTablet = Size(800, 1280);
const phone = Size(420, 860);

Future<void> initTestLocale() => initializeDateFormatting('fr_FR');

class RecordingGateway implements OperationGateway {
  final submitted = <PendingOperation>[];
  final retried = <String>[];
  final discarded = <String>[];

  @override
  Future<String> submit(PendingOperation operation) async {
    submitted.add(operation);
    return 'op-${submitted.length}';
  }

  @override
  Future<bool> retry(String operationId) async {
    retried.add(operationId);
    return true;
  }

  @override
  Future<bool> discard(String operationId) async {
    discarded.add(operationId);
    return true;
  }
}

/// Lance l'application connectée, sur [path], avec des données maîtrisées.
///
/// - [snapshot] : vue fixe ; ou [snapshotStream] (chargement, erreur) ;
/// - [repository] : vrai dépôt Drift (parcours hors ligne de bout en bout).
Future<ProviderContainer> pumpShopApp(
  WidgetTester tester, {
  String path = '/',
  ShopSnapshot? snapshot,
  Stream<ShopSnapshot>? snapshotStream,
  ShopRepository? repository,
  SyncStatusView syncStatus = const SyncStatusView(isOnline: true),
  OperationGateway? gateway,
  Size size = landscapeTablet,
  bool settle = true,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        sessionProvider.overrideWithValue(
          const SessionInfo(
            SessionStatus.signedIn,
            ownerId: ownerId,
            email: 'boutique@test.local',
          ),
        ),
        clockProvider.overrideWithValue(() => testNow),
        syncStatusProvider.overrideWithValue(syncStatus),
        if (repository != null)
          shopRepositoryProvider.overrideWith((ref) async => repository)
        else
          shopSnapshotProvider.overrideWith(
            (ref) =>
                snapshotStream ?? Stream.value(snapshot ?? ShopSnapshot.empty),
          ),
        if (gateway != null)
          operationGatewayProvider.overrideWithValue(gateway),
        ...overrides,
      ],
      child: const StockApp(),
    ),
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(StockApp)),
  );
  if (path != '/') container.read(appRouterProvider).go(path);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return container;
}

/// Boutique de démonstration des tests (jamais en production).
CacheFixture demoShop() {
  final day = DateTime(2026, 11, 19, 9);
  return CacheFixture()
    ..product(
      'shirt',
      'Chemise homme',
      sku: 'CH-001',
      minimumStock: 6,
      sizes: {'S': 5, 'M': 10, 'L': 8, 'XL': 4},
    )
    ..product(
      'bag',
      'Sac à main',
      sku: 'SAC-01',
      purchasePrice: 2000,
      sellingPrice: 3500,
      averageCost: 2000,
      standardQuantity: 3,
      minimumStock: 5,
    )
    ..customer('awa', 'Awa Koné', phone: '0700000000')
    ..customer('ali', 'Ali Traoré', phone: '0500000000')
    // Exemple obligatoire : 5 articles achetés 5 000, vendus 8 000.
    ..sale(
      'today',
      date: day,
      total: 40000,
      items: [
        (
          variantId: 'shirt-M',
          productId: 'shirt',
          quantity: 5,
          price: 8000,
          cost: 5000,
        ),
      ],
    )
    // Vente à crédit du mois : 16 000, 5 000 encaissés.
    ..sale(
      'credit',
      date: DateTime(2026, 11, 11, 9),
      total: 16000,
      paid: 5000,
      customerId: 'awa',
      items: [
        (
          variantId: 'shirt-L',
          productId: 'shirt',
          quantity: 2,
          price: 8000,
          cost: 5000,
        ),
      ],
    )
    ..expense('taxi', 'Taxi livraison', 2000, DateTime(2026, 11, 19))
    ..expense('rent', 'Loyer', 50000, DateTime(2026, 11, 5))
    ..order(
      'o-today',
      customerId: 'awa',
      dueDate: DateTime(2026, 11, 19),
      total: 16000,
      items: [
        (variantId: 'shirt-S', productId: 'shirt', quantity: 1, price: 8000),
        (variantId: 'shirt-XL', productId: 'shirt', quantity: 1, price: 8000),
      ],
    )
    ..order(
      'o-late',
      customerId: 'ali',
      dueDate: DateTime(2026, 11, 15),
      total: 8000,
    )
    ..order(
      'o-next',
      customerId: 'ali',
      dueDate: DateTime(2026, 11, 25),
      total: 3500,
    )
    ..order(
      'o-done',
      customerId: 'awa',
      dueDate: DateTime(2026, 11, 10),
      total: 7000,
      status: 'delivered',
    );
}

/// Vérifie un texte en ignorant les espaces insécables du format français.
Finder findNormalizedText(String expected) => find.byWidgetPredicate((widget) {
  if (widget is! Text) return false;
  final data = widget.data ?? widget.textSpan?.toPlainText();
  return data != null && normalizeSpaces(data) == expected;
});

String normalizeSpaces(String value) => value.replaceAll(RegExp('[  ]'), ' ');
