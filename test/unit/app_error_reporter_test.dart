import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/errors/app_error_reporter.dart';

void main() {
  test('does not log exception messages that may contain sensitive values', () {
    String? loggedMessage;
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => loggedMessage = message;

    try {
      AppErrorReporter.report(
        StateError('sensitive-session-value'),
        StackTrace.current,
      );
    } finally {
      debugPrint = previousDebugPrint;
    }

    expect(loggedMessage, contains('StateError'));
    expect(loggedMessage, isNot(contains('sensitive-session-value')));
  });
}
