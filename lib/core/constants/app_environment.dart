enum AppEnvironment {
  development,
  staging,
  production;

  static const configuredName = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  static AppEnvironment get current => AppEnvironment.values.firstWhere(
    (environment) => environment.name == configuredName,
    orElse: () => throw StateError('Unknown APP_ENV: $configuredName'),
  );
}
