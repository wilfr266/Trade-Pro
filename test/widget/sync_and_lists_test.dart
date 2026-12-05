import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/theme/app_theme.dart';
import 'package:gestion_stock/features/customers/presentation/customers_page.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/models/sync_status.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/widgets/sync_indicators.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

void main() {
  setUpAll(initTestLocale);

  group('états de synchronisation', () {
    final cases = <SyncStatusView, (SyncIndicatorState, String)>{
      const SyncStatusView(isConfigured: false): (
        SyncIndicatorState.notConfigured,
        'Non connecté',
      ),
      const SyncStatusView(waitingCount: 2): (
        SyncIndicatorState.offline,
        'Hors ligne',
      ),
      const SyncStatusView(isOnline: true, isRunning: true): (
        SyncIndicatorState.syncing,
        'Synchronisation…',
      ),
      const SyncStatusView(isOnline: true, problemCount: 1): (
        SyncIndicatorState.error,
        'Erreur de synchronisation',
      ),
      const SyncStatusView(
        isOnline: true,
        lastRun: SyncRunStatus.retryableFailure,
      ): (
        SyncIndicatorState.error,
        'Erreur de synchronisation',
      ),
      const SyncStatusView(isOnline: true, waitingCount: 3): (
        SyncIndicatorState.waiting,
        'En attente d’envoi',
      ),
      const SyncStatusView(isOnline: true, lastRun: SyncRunStatus.completed): (
        SyncIndicatorState.synced,
        'Synchronisé',
      ),
      const SyncStatusView(isOnline: true): (
        SyncIndicatorState.connected,
        'Connecté',
      ),
    };

    for (final MapEntry(key: status, value: (state, label)) in cases.entries) {
      testWidgets(label, (tester) async {
        expect(status.state, state);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: Column(
                children: [
                  AppSyncStatus(status: status),
                  AppOfflineIndicator(status: status),
                ],
              ),
            ),
          ),
        );
        final count = status.problemCount > 0
            ? status.problemCount
            : status.waitingCount;
        expect(
          find.text(count > 0 ? '$label · $count' : label),
          findsOneWidget,
        );
        expect(
          find.textContaining('Hors ligne —'),
          state == SyncIndicatorState.offline ? findsOneWidget : findsNothing,
        );
      });
    }

    test('jamais « Synchronisé » tant qu’une opération attend', () {
      const status = SyncStatusView(
        isOnline: true,
        waitingCount: 1,
        lastRun: SyncRunStatus.completed,
      );
      expect(status.state, SyncIndicatorState.waiting);
    });
  });

  testWidgets('barre supérieure : indicateur et bandeau hors ligne', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      snapshot: demoShop().snapshot(),
      syncStatus: const SyncStatusView(waitingCount: 2),
    );
    expect(find.text('Hors ligne · 2'), findsOneWidget);
    expect(
      find.textContaining('2 opération(s) enregistrée(s)'),
      findsOneWidget,
    );
  });

  testWidgets('opération rejetée : motif affiché, réessai et abandon', (
    tester,
  ) async {
    final gateway = RecordingGateway();
    final rejected = operation(
      'stock.adjust',
      'product_variant',
      'shirt-S',
      {'movement_type': 'loss', 'quantity': 20},
      status: SyncQueueStatus.failed,
      id: 'op-rejected',
    );
    final snapshot = demoShop().snapshot(
      operations: [
        SyncOperation(
          ownerId: rejected.ownerId,
          operationId: rejected.operationId,
          entityType: rejected.entityType,
          entityId: rejected.entityId,
          operationType: rejected.operationType,
          payload: rejected.payload,
          status: rejected.status,
          attempts: 1,
          clientUpdatedAt: rejected.clientUpdatedAt,
          createdAt: rejected.createdAt,
          updatedAt: rejected.updatedAt,
          lastError: 'insufficient_stock',
        ),
      ],
    );
    await pumpShopApp(
      tester,
      path: '/synchronisation',
      snapshot: snapshot,
      gateway: gateway,
    );
    expect(find.text('À résoudre (1)'), findsOneWidget);
    expect(
      find.textContaining('Stock insuffisant sur le serveur.'),
      findsOneWidget,
    );
    expect(find.text('Rejetée'), findsOneWidget);

    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(gateway.retried, ['op-rejected']);

    await tester.tap(find.text('Abandonner').first);
    await tester.pumpAndSettle();
    expect(gateway.discarded, isEmpty, reason: 'confirmation requise');
    await tester.tap(find.widgetWithText(FilledButton, 'Abandonner'));
    await tester.pumpAndSettle();
    expect(gateway.discarded, ['op-rejected']);
  });

  testWidgets('commandes : quatre filtres selon date et statut', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      path: '/commandes',
      snapshot: demoShop().snapshot(),
    );
    Finder order(String id) => find.byKey(ValueKey('order-$id'));

    expect(order('o-today'), findsOneWidget);
    expect(order('o-late'), findsNothing);

    await tester.tap(find.text('En retard (1)'));
    await tester.pumpAndSettle();
    expect(order('o-late'), findsOneWidget);
    expect(order('o-today'), findsNothing);

    await tester.tap(find.text('À venir (1)'));
    await tester.pumpAndSettle();
    expect(order('o-next'), findsOneWidget);

    await tester.tap(find.text('Livrées (1)'));
    await tester.pumpAndSettle();
    expect(order('o-done'), findsOneWidget);
    expect(find.text('Livrée'), findsOneWidget);
  });

  testWidgets('clients : dettes, appel et relance WhatsApp', (tester) async {
    final opened = <Uri>[];
    await pumpShopApp(
      tester,
      path: '/clients',
      snapshot: demoShop().snapshot(),
      overrides: [
        uriLauncherProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    final awa = find.byKey(const ValueKey('customer-awa'));
    expect(awa, findsOneWidget);
    expect(findNormalizedText('Doit 11 000 FCFA'), findsOneWidget);
    // Achats nets d'Awa : vente à crédit de 16 000.
    expect(find.textContaining('Achats 16'), findsOneWidget);

    await tester.tap(
      find.descendant(of: awa, matching: find.byTooltip('Appeler')),
    );
    await tester.tap(
      find.descendant(
        of: awa,
        matching: find.byTooltip('Relancer sur WhatsApp'),
      ),
    );
    await tester.pumpAndSettle();
    expect(opened.first.toString(), 'tel:+2250700000000');
    expect(opened.last.host, 'wa.me');
    expect(opened.last.path, '/2250700000000');
    expect(
      normalizeSpaces(opened.last.queryParameters['text']!),
      contains('11 000 FCFA'),
    );
  });
}
