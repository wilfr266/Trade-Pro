import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/config/app_config.dart';
import 'package:gestion_stock/core/supabase/supabase_initializer.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const config = AppConfig.fromEnvironment;

  testWidgets('Supabase Auth health endpoint responds', (tester) async {
    if (!config.hasSupabaseConfiguration) {
      markTestSkipped(
        'Provide SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY at compile time.',
      );
    }

    await SupabaseInitializer.initialize(config);
    final httpClient = HttpClient();
    addTearDown(httpClient.close);

    final request = await httpClient.getUrl(
      Uri.parse('${config.supabaseUrl}/auth/v1/health'),
    );
    request.headers.set('apikey', config.supabasePublishableKey);
    final response = await request.close();
    await response.drain<void>();

    expect(response.statusCode, HttpStatus.ok);
  });
}
