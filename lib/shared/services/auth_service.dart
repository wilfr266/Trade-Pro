import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/constants/app_constants.dart';

enum SignUpOutcome {
  /// Compte créé et session ouverte (confirmation e-mail désactivée).
  signedIn,

  /// Compte créé, connexion possible seulement après confirmation e-mail.
  confirmationRequired,
}

/// Actions d'authentification utilisées par les écrans (remplaçables en test).
abstract interface class AuthActions {
  Future<void> signIn({required String email, required String password});

  Future<SignUpOutcome> signUp({
    required String fullName,
    required String email,
    required String password,
  });

  /// Envoie le lien de réinitialisation (ouvre l'application sur la tablette).
  Future<void> requestPasswordReset(String email);

  /// Nouveau mot de passe, pendant une session de récupération.
  Future<void> updatePassword(String password);

  Future<void> signOut();
}

/// Supabase Auth avec PKCE ; session et vérificateur sont conservés par le
/// stockage sécurisé (Tome 1). Aucun mot de passe n'est stocké localement.
class AuthService implements AuthActions {
  const AuthService(this._client);

  final SupabaseClient _client;

  Session? get currentSession => _client.auth.currentSession;

  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  @override
  Future<void> signIn({required String email, required String password}) async {
    if (email.trim().isEmpty || password.isEmpty) {
      throw const AuthServiceException(
        'Adresse e-mail et mot de passe requis.',
      );
    }
    await _guard(
      () => _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      ),
      fallback: 'Connexion impossible. Vérifiez vos identifiants.',
    );
  }

  @override
  Future<SignUpOutcome> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    final response = await _guard(
      () => _client.auth.signUp(
        email: email.trim(),
        password: password,
        data: {'full_name': fullName.trim()},
        emailRedirectTo: AppConstants.authRedirectUrl,
      ),
      fallback: 'La création du compte n’a pas abouti.',
    );
    return response.session == null
        ? SignUpOutcome.confirmationRequired
        : SignUpOutcome.signedIn;
  }

  @override
  Future<void> requestPasswordReset(String email) => _guard(
    () => _client.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: AppConstants.authRedirectUrl,
    ),
    fallback: 'L’e-mail de réinitialisation n’a pas pu être envoyé.',
  );

  @override
  Future<void> updatePassword(String password) => _guard(
    () => _client.auth.updateUser(UserAttributes(password: password)),
    fallback: 'Le mot de passe n’a pas pu être modifié.',
  );

  @override
  Future<void> signOut() => _guard(
    () => _client.auth.signOut(),
    fallback: 'La déconnexion n’a pas pu aboutir.',
  );

  Future<T> _guard<T>(
    Future<T> Function() action, {
    required String fallback,
  }) async {
    try {
      return await action();
    } on AuthRetryableFetchException {
      throw const AuthServiceException(
        'Connexion internet requise pour cette action.',
      );
    } on AuthException catch (error) {
      throw AuthServiceException(authErrorMessage(error.code, fallback));
    }
  }
}

/// Messages français des codes d'erreur Supabase Auth.
String authErrorMessage(String? code, String fallback) => switch (code) {
  'invalid_credentials' => 'Adresse e-mail ou mot de passe incorrect.',
  'email_not_confirmed' =>
    'Adresse e-mail non confirmée. Ouvrez le lien reçu par e-mail, puis '
        'connectez-vous.',
  'user_already_exists' ||
  'email_exists' => 'Un compte existe déjà avec cette adresse e-mail.',
  'weak_password' => 'Mot de passe trop faible.',
  'same_password' => 'Choisissez un mot de passe différent de l’ancien.',
  'email_address_invalid' => 'Adresse e-mail invalide.',
  'over_email_send_rate_limit' || 'over_request_rate_limit' =>
    'Trop de tentatives. Patientez quelques minutes puis réessayez.',
  'signup_disabled' => 'La création de compte est désactivée sur ce serveur.',
  'session_expired' ||
  'refresh_token_not_found' => 'Session expirée. Reconnectez-vous.',
  _ => fallback,
};

class AuthServiceException implements Exception {
  const AuthServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}
