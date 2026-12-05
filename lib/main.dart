import 'dart:async';

import 'bootstrap.dart';
import 'core/errors/app_error_reporter.dart';

void main() {
  runZonedGuarded(() async {
    await bootstrap();
  }, AppErrorReporter.report);
}
