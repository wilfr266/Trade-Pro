import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/config/app_config.dart';
import 'package:gestion_stock/core/supabase/secure_auth_storage.dart';
import 'package:gestion_stock/core/supabase/supabase_initializer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('allows offline startup when both Supabase values are absent', () async {
    const config = AppConfig(supabaseUrl: '', supabasePublishableKey: '');

    expect(config.hasSupabaseConfiguration, isFalse);
    expect(await SupabaseInitializer.initialize(config), isFalse);
  });

  test('rejects a partial Supabase configuration', () async {
    const config = AppConfig(
      supabaseUrl: 'https://project.supabase.co',
      supabasePublishableKey: '',
    );

    await expectLater(
      SupabaseInitializer.initialize(config),
      throwsA(isA<StateError>()),
    );
  });

  test('initializes Supabase with injectable secure session storage', () async {
    const config = AppConfig(
      supabaseUrl: 'https://project.supabase.co',
      supabasePublishableKey: 'test-publishable-key',
    );

    final initialized = await SupabaseInitializer.initialize(
      config,
      storageBackend: _MemoryAuthStorageBackend(),
    );

    expect(initialized, isTrue);
    expect(SupabaseInitializer.isInitialized, isTrue);
  });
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
