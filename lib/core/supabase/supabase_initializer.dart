import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import 'secure_auth_storage.dart';

abstract final class SupabaseInitializer {
  static bool _isInitialized = false;

  static bool get isInitialized => _isInitialized;

  static FlutterAuthClientOptions authOptions(AuthStorageBackend backend) {
    final authStorage = SecureSupabaseAuthStorage(backend);
    return FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
      localStorage: authStorage,
      pkceAsyncStorage: authStorage,
    );
  }

  static Future<bool> initialize(
    AppConfig config, {
    AuthStorageBackend? storageBackend,
  }) async {
    if (!config.hasSupabaseConfiguration) {
      if (config.hasPartialSupabaseConfiguration) {
        throw StateError(
          'Supabase URL and publishable key must be provided together.',
        );
      }
      return false;
    }

    if (_isInitialized) return true;

    await Supabase.initialize(
      url: config.supabaseUrl,
      publishableKey: config.supabasePublishableKey,
      debug: false,
      authOptions: authOptions(storageBackend ?? FlutterSecureStorageBackend()),
    );
    _isInitialized = true;
    return true;
  }
}
