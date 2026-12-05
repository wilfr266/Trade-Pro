import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class AuthStorageBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureStorageBackend implements AuthStorageBackend {
  FlutterSecureStorageBackend([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

class SecureSupabaseAuthStorage extends LocalStorage
    implements GotrueAsyncStorage {
  SecureSupabaseAuthStorage(this._backend);

  static const _sessionKey = 'supabase.auth.session';
  static const _pkcePrefix = 'supabase.auth.pkce';

  final AuthStorageBackend _backend;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => (await accessToken()) != null;

  @override
  Future<String?> accessToken() async {
    try {
      final session = await _backend.read(_sessionKey);
      if (session == null) return null;

      final decoded = jsonDecode(session);
      if (decoded is! Map<String, dynamic>) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> persistSession(String persistSessionString) =>
      _backend.write(_sessionKey, persistSessionString);

  @override
  Future<void> removePersistedSession() => _backend.delete(_sessionKey);

  @override
  Future<String?> getItem({required String key}) =>
      _backend.read('$_pkcePrefix.$key');

  @override
  Future<void> setItem({required String key, required String value}) =>
      _backend.write('$_pkcePrefix.$key', value);

  @override
  Future<void> removeItem({required String key}) =>
      _backend.delete('$_pkcePrefix.$key');
}
