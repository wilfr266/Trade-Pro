import 'package:flutter/foundation.dart';

abstract final class AppErrorReporter {
  static void install() {
    FlutterError.onError = (details) {
      report(details.exception, details.stack ?? StackTrace.current);
    };

    PlatformDispatcher.instance.onError = (error, stackTrace) {
      report(error, stackTrace);
      return true;
    };
  }

  static void report(Object error, StackTrace stackTrace) {
    debugPrint('Unhandled application error (${error.runtimeType}).');
  }
}
