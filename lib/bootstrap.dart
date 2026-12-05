import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'core/config/app_config.dart';
import 'core/constants/app_constants.dart';
import 'core/errors/app_error_reporter.dart';
import 'core/supabase/supabase_initializer.dart';
import 'routing/stock_app.dart';

Future<void> bootstrap({AppConfig? config}) async {
  WidgetsFlutterBinding.ensureInitialized();
  AppErrorReporter.install();
  await initializeDateFormatting(AppConstants.defaultLocale);
  await SupabaseInitializer.initialize(config ?? AppConfig.fromEnvironment);
  runApp(const ProviderScope(child: StockApp()));
}
