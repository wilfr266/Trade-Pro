abstract final class AppConstants {
  static const appName = 'Gestion de stock';
  static const databaseFileName = 'gestion_stock.sqlite';
  static const defaultCurrencyCode = 'XOF';
  static const defaultCurrencySymbol = 'FCFA';
  static const defaultLocale = 'fr_FR';

  /// Lien profond des e-mails d'authentification (confirmation, mot de passe
  /// oublié). À déclarer dans Supabase : Authentication > URL Configuration.
  static const authRedirectUrl = 'com.example.gestion_stock://login-callback/';
}
