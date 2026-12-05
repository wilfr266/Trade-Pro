import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/features/reports/application/snapshot_financials.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';
import 'package:gestion_stock/features/stock/application/stock_catalog.dart';
import 'package:gestion_stock/features/stock/presentation/product_archive.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

/// Opération locale « produit supprimé » (en attente d'envoi).
List<SyncOperation> _archived(String productId) {
  final op = BusinessOperations.updateProduct(
    productId: productId,
    fields: const {'is_active': false},
  );
  return [operation(op.operationType, op.entityType, op.entityId, op.payload)];
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _inDialog(String text) =>
    find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

void main() {
  setUpAll(initTestLocale);

  testWidgets('suppression confirmée : produit désactivé, pas effacé', (
    tester,
  ) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/stock/bag',
      snapshot: demoShop().snapshot(),
      gateway: gateway,
    );
    await _tap(tester, find.byKey(const ValueKey('product-delete')));
    expect(find.text('Supprimer « Sac à main » ?'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('delete-stock-warning')),
      findsOneWidget,
      reason: '3 sacs encore en stock',
    );

    // Annuler : rien n'est envoyé.
    await _tap(tester, _inDialog('Annuler'));
    expect(gateway.submitted, isEmpty);

    await _tap(tester, find.byKey(const ValueKey('product-delete')));
    await _tap(tester, _inDialog('Supprimer'));
    final op = gateway.submitted.single;
    expect(op.operationType, 'product.upsert');
    expect(op.entityId, 'bag');
    expect(op.payload, {'is_active': false});
    expect(find.textContaining('Produit supprimé du catalogue'), findsWidgets);
  });

  testWidgets('produit dans une commande en cours : suppression bloquée', (
    tester,
  ) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/stock/shirt',
      snapshot: demoShop().snapshot(),
      gateway: gateway,
    );
    await _tap(tester, find.byKey(const ValueKey('product-delete')));
    expect(find.byKey(const ValueKey('delete-blocked')), findsOneWidget);
    expect(find.textContaining('CMD-o-today'), findsOneWidget);
    await _tap(tester, _inDialog('Compris'));
    expect(gateway.submitted, isEmpty);
  });

  testWidgets('produit supprimé : absent du catalogue et du sélecteur, '
      'restaurable', (tester) async {
    final gateway = RecordingGateway();
    final snapshot = demoShop().snapshot(operations: _archived('bag'));
    await pumpShopApp(
      tester,
      path: '/stock',
      snapshot: snapshot,
      gateway: gateway,
    );
    expect(find.byKey(const ValueKey('product-bag')), findsNothing);
    expect(find.byKey(const ValueKey('product-shirt')), findsOneWidget);
    expect(find.text('Produits supprimés (1)'), findsOneWidget);

    // Sélecteur de vente : le sac n'est plus proposé.
    expect(stockRows(snapshot).map((r) => r.product.id), ['shirt']);

    await _tap(tester, find.byKey(const ValueKey('archived-products')));
    expect(find.byKey(const ValueKey('archived-bag')), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('restore-bag')));
    final op = gateway.submitted.single;
    expect(op.entityId, 'bag');
    expect(op.payload, {'is_active': true});
  });

  testWidgets('fiche d’un produit supprimé : bandeau et restauration seule', (
    tester,
  ) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/stock/bag',
      snapshot: demoShop().snapshot(operations: _archived('bag')),
      gateway: gateway,
    );
    expect(
      find.byKey(const ValueKey('product-archived-banner')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('product-delete')), findsNothing);
    expect(find.byKey(const ValueKey('product-edit')), findsNothing);
    await _tap(tester, find.byKey(const ValueKey('product-restore')));
    expect(gateway.submitted.single.payload, {'is_active': true});
  });

  test('historique et bilans conservés après suppression', () {
    final before = demoShop().snapshot();
    final after = demoShop().snapshot(operations: _archived('shirt'));
    final day = ReportPeriod.day(DateTime(2026, 11, 19));
    expect(after.products['shirt'], isNotNull, reason: 'jamais effacé');
    expect(after.products['shirt']!.isActive, isFalse);
    expect(after.sales.length, before.sales.length);
    expect(after.movements.length, before.movements.length);
    expect(
      summarizeSnapshot(after, day).revenue,
      summarizeSnapshot(before, day).revenue,
    );
    expect(archivedProducts(after).map((p) => p.id), ['shirt']);
  });
}
