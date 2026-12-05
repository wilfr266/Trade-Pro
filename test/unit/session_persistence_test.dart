import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/supabase/secure_auth_storage.dart';
import 'package:gestion_stock/core/supabase/supabase_initializer.dart';
import 'package:gestion_stock/shared/providers/synchronization_service_provider.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Persistance et restauration de la session avec la VRAIE bibliothèque
/// supabase_flutter et les options d'authentification de l'application
/// ([SupabaseInitializer.authOptions]). Le stockage sécurisé est simulé en
/// mémoire (il survit à la « fermeture » comme le Keystore) et le serveur
/// d'authentification est simulé par un client HTTP.
///
/// Ce ne sont PAS des essais sur appareil : ils vérifient le contrat entre
/// l'application et Supabase Auth, cause de l'incident.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const url = 'https://projet-test.supabase.co';
  const key = 'sb_publishable_test_key_0000000000';
  const ownerA = '00000000-0000-4000-8000-00000000000a';
  const ownerB = '00000000-0000-4000-8000-00000000000b';

  String jwt(String sub, DateTime exp) {
    String part(Map<String, Object?> json) =>
        base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    return '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
        '${part({'sub': sub, 'role': 'authenticated', 'exp': exp.millisecondsSinceEpoch ~/ 1000})}'
        '.signature';
  }

  Map<String, Object?> sessionJson(
    String sub, {
    required DateTime expiresAt,
    String refresh = 'refresh-1',
  }) => {
    'access_token': jwt(sub, expiresAt),
    'token_type': 'bearer',
    'expires_in': 3600,
    'expires_at': expiresAt.millisecondsSinceEpoch ~/ 1000,
    'refresh_token': refresh,
    'user': {
      'id': sub,
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': '$sub@exemple.test',
      'app_metadata': {'provider': 'email'},
      'user_metadata': <String, Object?>{},
      'created_at': '2026-11-20T10:00:00Z',
    },
  };

  var running = false;

  /// Démarre l'application (Supabase) comme au lancement réel.
  Future<GoTrueClient> launch(
    _MemoryBackend storage,
    Future<http.Response> Function(http.Request request) server,
  ) async {
    await Supabase.initialize(
      url: url,
      publishableKey: key,
      debug: false,
      httpClient: MockClient(server),
      authOptions: SupabaseInitializer.authOptions(storage),
    );
    running = true;
    return Supabase.instance.client.auth;
  }

  /// Ferme complètement l'application (processus terminé).
  Future<void> close() async {
    if (!running) return;
    running = false;
    await Supabase.instance.dispose();
  }

  Future<http.Response> offline(http.Request _) async =>
      throw const SocketException('réseau indisponible');

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  /// Serveur Auth : connexion par mot de passe, renouvellement, déconnexion.
  Future<http.Response> Function(http.Request) authServer({
    String sub = ownerA,
    bool revokeRefresh = false,
    void Function(String grant)? onToken,
  }) => (request) async {
    final path = request.url.path;
    if (path.endsWith('/auth/v1/token')) {
      final grant = request.url.queryParameters['grant_type']!;
      onToken?.call(grant);
      if (grant == 'refresh_token' && revokeRefresh) {
        return json({
          'code': 'refresh_token_not_found',
          'error_code': 'refresh_token_not_found',
          'msg': 'Invalid Refresh Token: Refresh Token Not Found',
        }, 400);
      }
      return json(
        sessionJson(
          sub,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
          refresh: grant == 'refresh_token' ? 'refresh-2' : 'refresh-1',
        ),
      );
    }
    if (path.endsWith('/auth/v1/logout')) return http.Response('', 204);
    return json({'message': 'not found'}, 404);
  };

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  tearDown(close);

  test(
    'contrat du stockage : la session complète est relue au démarrage',
    () async {
      final storage = _MemoryBackend();
      final secure = SecureSupabaseAuthStorage(storage);
      final persisted = jsonEncode(
        sessionJson(
          ownerA,
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      await secure.persistSession(persisted);
      expect(await secure.hasAccessToken(), isTrue);
      expect(await secure.accessToken(), persisted, reason: 'JSON complet');
      expect(
        Session.fromJson(
          jsonDecode((await secure.accessToken())!) as Map<String, dynamic>,
        )?.user.id,
        ownerA,
      );
      expect(
        storage.values.values.join(),
        isNot(contains('motdepasse')),
        reason: 'jamais de mot de passe stocké',
      );
    },
  );

  test(
    'stockage sécurisé illisible : aucune session, pas de plantage',
    () async {
      final storage = _MemoryBackend()..failReads = true;
      final auth = await launch(storage, offline);
      expect(auth.currentSession, isNull);
    },
  );

  test('1-2. première connexion puis fermeture / réouverture avec Internet : '
      'espace restauré sans ressaisir les identifiants', () async {
    final storage = _MemoryBackend();
    var auth = await launch(storage, authServer());
    expect(auth.currentSession, isNull, reason: 'aucune session au départ');
    await auth.signInWithPassword(
      email: 'a@exemple.test',
      password: 'motdepasse',
    );
    // Écriture asynchrone par supabase_flutter après l'événement signedIn.
    await until(() => storage.values.containsKey('supabase.auth.session'));
    expect(storage.values.keys, contains('supabase.auth.session'));
    expect(storage.values.values.join(), isNot(contains('motdepasse')));
    await close();

    final grants = <String>[];
    auth = await launch(storage, authServer(onToken: grants.add));
    expect(auth.currentUser?.id, ownerA, reason: 'session restaurée');
    expect(grants, isNot(contains('password')), reason: 'aucun mot de passe');
  });

  test('3-4. réouverture SANS Internet (redémarrage du téléphone compris) : '
      'session restaurée, même expirée, sans rien effacer', () async {
    final storage = _MemoryBackend();
    final secure = SecureSupabaseAuthStorage(storage);
    // Jeton d'accès expiré depuis la veille (téléphone resté éteint).
    await secure.persistSession(
      jsonEncode(
        sessionJson(
          ownerA,
          expiresAt: DateTime.now().subtract(const Duration(days: 1)),
        ),
      ),
    );
    final auth = await launch(storage, offline);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(auth.currentUser?.id, ownerA, reason: 'espace local accessible');
    expect(
      storage.values.keys,
      contains('supabase.auth.session'),
      reason: 'session conservée pour le retour du réseau',
    );
    // Pas de faux succès : la synchronisation attend le renouvellement.
    expect(await ensureOwnerSession(auth, ownerA), isFalse);
  });

  test('7a. retour d’Internet : jeton expiré renouvelé, synchronisation '
      'autorisée pour le bon compte seulement', () async {
    final storage = _MemoryBackend();
    await SecureSupabaseAuthStorage(storage).persistSession(
      jsonEncode(
        sessionJson(
          ownerA,
          expiresAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
      ),
    );
    final grants = <String>[];
    final auth = await launch(storage, authServer(onToken: grants.add));
    await until(() => grants.contains('refresh_token'));
    expect(await ensureOwnerSession(auth, ownerA), isTrue);
    expect(auth.currentSession!.refreshToken, 'refresh-2');
    expect(
      storage.values['supabase.auth.session'],
      contains('refresh-2'),
      reason: 'jetons renouvelés persistés',
    );
    expect(
      await ensureOwnerSession(auth, ownerB),
      isFalse,
      reason: 'jamais sous l’identité d’un autre compte',
    );
  });

  test(
    '7b. session révoquée côté serveur : déconnexion, plus aucun envoi',
    () async {
      final storage = _MemoryBackend();
      await SecureSupabaseAuthStorage(storage).persistSession(
        jsonEncode(
          sessionJson(
            ownerA,
            expiresAt: DateTime.now().subtract(const Duration(hours: 2)),
          ),
        ),
      );
      final auth = await launch(storage, authServer(revokeRefresh: true));
      await until(() => auth.currentSession == null);
      expect(auth.currentSession, isNull);
      expect(storage.values.containsKey('supabase.auth.session'), isFalse);
      expect(await ensureOwnerSession(auth, ownerA), isFalse);
    },
  );

  test('8-9. déconnexion volontaire puis changement de compte', () async {
    final storage = _MemoryBackend();
    var auth = await launch(storage, authServer());
    await auth.signInWithPassword(email: 'a@exemple.test', password: 'x');
    await until(() => storage.values.containsKey('supabase.auth.session'));
    await auth.signOut();
    await until(() => !storage.values.containsKey('supabase.auth.session'));
    expect(storage.values.containsKey('supabase.auth.session'), isFalse);
    await close();

    auth = await launch(storage, offline);
    expect(auth.currentSession, isNull, reason: 'écran de connexion');
    await close();

    auth = await launch(storage, authServer(sub: ownerB));
    await auth.signInWithPassword(email: 'b@exemple.test', password: 'y');
    await until(
      () => storage.values['supabase.auth.session']?.contains(ownerB) ?? false,
    );
    await close();
    auth = await launch(storage, offline);
    expect(
      auth.currentUser?.id,
      ownerB,
      reason: 'seul le compte B est restauré',
    );
    expect(await ensureOwnerSession(auth, ownerA), isFalse);
  });
}

class _MemoryBackend implements AuthStorageBackend {
  final values = <String, String>{};
  bool failReads = false;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async {
    if (failReads) throw StateError('Keystore indisponible');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}
