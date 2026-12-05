import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/powersync/powersync_config.dart';
import 'package:gestion_stock/core/powersync/powersync_connector.dart';
import 'package:gestion_stock/core/powersync/powersync_diagnostics.dart';
import 'package:gestion_stock/core/powersync/powersync_mirror.dart';
import 'package:gestion_stock/core/powersync/powersync_schema.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';
import 'package:powersync/powersync.dart';

class _FakeAuth implements PowerSyncAuthSource {
  SessionToken? token;
  int refreshes = 0;
  bool failRefresh = false;

  @override
  SessionToken? currentToken() => token;

  @override
  Future<void> refresh() async {
    refreshes++;
    if (failRefresh) throw StateError('réseau');
  }
}

/// Connecteur hors réseau : sans jeton, PowerSync ne contacte aucun serveur.
class _OfflineConnector extends PowerSyncBackendConnector {
  @override
  Future<PowerSyncCredentials?> fetchCredentials() async => null;

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {}
}

void main() {
  group('configuration', () {
    test('désactivé sans adresse https valide', () {
      expect(const PowerSyncConfig('').isEnabled, isFalse);
      expect(
        const PowerSyncConfig('http://x.powersync.journeyapps.com').isEnabled,
        isFalse,
      );
      expect(const PowerSyncConfig('pas une url').isEnabled, isFalse);
      expect(
        const PowerSyncConfig(
          'https://abc.powersync.journeyapps.com',
        ).isEnabled,
        isTrue,
      );
      // Sans --dart-define, la compilation de test n'active pas PowerSync.
      expect(PowerSyncConfig.fromEnvironment.isEnabled, isFalse);
    });
  });

  group('décision selon la session', () {
    test('connexion, changement de compte et déconnexion', () {
      expect(
        decideMirrorAction(
          sessionOwnerId: 'a',
          mirrorOwnerId: null,
          isConnected: false,
        ),
        MirrorAction.connect,
      );
      expect(
        decideMirrorAction(
          sessionOwnerId: 'a',
          mirrorOwnerId: 'a',
          isConnected: false,
        ),
        MirrorAction.connect,
      );
      expect(
        decideMirrorAction(
          sessionOwnerId: 'a',
          mirrorOwnerId: 'a',
          isConnected: true,
        ),
        MirrorAction.none,
      );
      expect(
        decideMirrorAction(
          sessionOwnerId: 'b',
          mirrorOwnerId: 'a',
          isConnected: true,
        ),
        MirrorAction.clearThenConnect,
      );
      expect(
        decideMirrorAction(
          sessionOwnerId: null,
          mirrorOwnerId: 'a',
          isConnected: true,
        ),
        MirrorAction.disconnect,
      );
      expect(
        decideMirrorAction(
          sessionOwnerId: null,
          mirrorOwnerId: null,
          isConnected: false,
        ),
        MirrorAction.none,
      );
    });
  });

  group('connecteur Supabase', () {
    test('jeton de la session uniquement, rien sans session', () async {
      final auth = _FakeAuth();
      final connector = SupabasePowerSyncConnector(
        endpoint: 'https://abc.powersync.journeyapps.com',
        auth: auth,
        diagnostics: PowerSyncDiagnostics(),
      );
      expect(await connector.fetchCredentials(), isNull);
      auth.token = SessionToken(
        accessToken: 'jwt-utilisateur',
        userId: 'owner-1',
        expiresAt: DateTime.utc(2026, 11, 19, 12),
      );
      final credentials = (await connector.fetchCredentials())!;
      expect(credentials.endpoint, 'https://abc.powersync.journeyapps.com');
      expect(credentials.token, 'jwt-utilisateur');
      expect(credentials.userId, 'owner-1');
    });

    test('jeton refusé : rafraîchissement, échec sans blocage', () async {
      final auth = _FakeAuth()..failRefresh = true;
      final diagnostics = PowerSyncDiagnostics();
      final connector = SupabasePowerSyncConnector(
        endpoint: 'https://abc.powersync.journeyapps.com',
        auth: auth,
        diagnostics: diagnostics,
      );
      connector.invalidateCredentials();
      expect(await connector.fetchCredentials(), isNull);
      expect(auth.refreshes, 1);
      expect(diagnostics.events.single.message, contains('rafraîchissement'));
    });
  });

  group('base PowerSync réelle (extension native)', () {
    late Directory directory;
    late PowerSyncDatabase database;
    late PowerSyncDiagnostics diagnostics;
    late PowerSyncMirror mirror;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp();
      database = PowerSyncDatabase(
        schema: powerSyncSchema,
        path: '${directory.path}/powersync_mirror.db',
      );
      await database.initialize();
      diagnostics = PowerSyncDiagnostics();
      mirror = PowerSyncMirror(
        database: database,
        diagnostics: diagnostics,
        connectorFactory: _OfflineConnector.new,
      );
    });

    tearDown(() async {
      await mirror.close();
      await directory.delete(recursive: true);
    });

    Future<int> count(String table) async =>
        (await database.get('SELECT count(*) AS n FROM $table'))['n'] as int;

    test('toutes les tables du schéma sont créées et vides', () async {
      final counts = await mirror.rowCounts();
      expect(counts.keys, hasLength(23));
      expect(counts.values.every((n) => n == 0), isTrue);
    });

    test('changement de compte : miroir vidé avant la connexion', () async {
      await mirror.applySession('owner-a');
      await database.execute(
        "INSERT INTO products(id, owner_id, name) VALUES (uuid(), 'owner-a', 'Chemise')",
      );
      expect(await count('products'), 1);

      // Même compte après redémarrage : données conservées.
      await mirror.applySession(null);
      await mirror.applySession('owner-a');
      expect(await count('products'), 1);

      // Autre compte : aucune donnée du compte précédent ne reste lisible.
      await mirror.applySession('owner-b');
      expect(await count('products'), 0);
      expect(
        (await database.get('SELECT owner_id FROM mirror_owner'))['owner_id'],
        'owner-b',
      );
      expect(
        diagnostics.events.map((e) => e.message),
        contains('Autre compte : miroir vidé.'),
      );
    });

    test(
      'écriture locale inattendue : écartée, jamais envoyée, comptée',
      () async {
        await database.execute(
          "INSERT INTO sales(id, owner_id, status) VALUES (uuid(), 'owner-a', 'paid')",
        );
        expect(await count('ps_crud'), 1);
        final connector = SupabasePowerSyncConnector(
          endpoint: 'https://abc.powersync.journeyapps.com',
          auth: _FakeAuth(),
          diagnostics: diagnostics,
        );
        await connector.uploadData(database);
        expect(await count('ps_crud'), 0);
        expect(diagnostics.discardedLocalWrites, 1);
        expect(diagnostics.events.last.message, contains('sales'));
        expect(diagnostics.events.last.message, isNot(contains('paid')));
      },
    );

    test(
      'coexistence : la file Drift n’est jamais touchée par le miroir',
      () async {
        final drift = AppDatabase.inMemory();
        addTearDown(drift.close);
        final operationId = await drift.syncQueueDao.enqueueOperation(
          'owner-a',
          BusinessOperations.expense(label: 'Taxi', amount: 2000),
        );
        await mirror.applySession('owner-a');
        await mirror.applySession('owner-b');
        await mirror.applySession(null);
        final operations = await drift.syncQueueDao.allOperations();
        expect(operations.single.operationId, operationId);
        expect(
          await count('ps_crud'),
          0,
          reason: 'aucune seconde file d’envoi',
        );
      },
    );
  });
}
