/// Configuration du miroir PowerSync, fournie au build :
/// `--dart-define=POWERSYNC_URL=https://<instance>.powersync.journeyapps.com`
/// (ou dans supabase.env.json). L'adresse de l'instance n'est pas un secret.
///
/// Sans adresse valide, PowerSync reste totalement inactif : l'application
/// fonctionne exactement comme avant (Drift + file + RPC).
class PowerSyncConfig {
  const PowerSyncConfig(this.url);

  static const fromEnvironment = PowerSyncConfig(
    String.fromEnvironment('POWERSYNC_URL'),
  );

  final String url;

  /// Seule une adresse https complète active le miroir.
  bool get isEnabled {
    final uri = Uri.tryParse(url.trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  String get endpoint => url.trim();
}
