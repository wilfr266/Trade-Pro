import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/supabase/secure_auth_storage.dart';

void main() {
  test(
    'persists sessions and PKCE values through the secure backend',
    () async {
      final backend = _MemoryAuthStorageBackend();
      final storage = SecureSupabaseAuthStorage(backend);

      await storage.persistSession(
        jsonEncode({'access_token': 'session-value'}),
      );
      await storage.setItem(key: 'verifier', value: 'pkce-value');

      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), 'session-value');
      expect(await storage.getItem(key: 'verifier'), 'pkce-value');

      await storage.removePersistedSession();
      await storage.removeItem(key: 'verifier');
      expect(await storage.hasAccessToken(), isFalse);
    },
  );
}

class _MemoryAuthStorageBackend implements AuthStorageBackend {
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}
