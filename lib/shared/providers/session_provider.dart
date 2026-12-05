import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import 'auth_state_provider.dart';

enum SessionStatus {
  /// Application compilée sans configuration Supabase.
  unconfigured,

  /// Session en cours de restauration depuis le stockage sécurisé au démarrage.
  /// Le routeur ne redirige pas vers /connexion pendant cet état.
  restoring,

  signedOut,
  signedIn,

  /// Ouverte depuis le lien « mot de passe oublié » : seul le choix d'un
  /// nouveau mot de passe est proposé.
  passwordRecovery,
}

class SessionInfo {
  const SessionInfo(this.status, {this.ownerId, this.email});

  const SessionInfo.unconfigured() : this(SessionStatus.unconfigured);
  const SessionInfo.restoring() : this(SessionStatus.restoring);

  final SessionStatus status;
  final String? ownerId;
  final String? email;
}

/// L'identité vient uniquement de la session Supabase ; le serveur la relit
/// avec `auth.uid()` et ignore tout identifiant fourni par l'application.
///
/// Logique de restauration au démarrage :
/// - Si le StreamProvider est encore en chargement (aucun événement reçu) ET
///   qu'une session locale existe (currentSession), on est en état `restoring` :
///   le routeur attend sans rediriger vers /connexion.
/// - Dès que le stream émet, on a l'état définitif.
/// - Si le stream est en chargement et qu'il n'y a pas de session locale, on
///   peut aller à /connexion directement.
final sessionProvider = Provider<SessionInfo>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return const SessionInfo.unconfigured();

  final authStateAsync = ref.watch(authStateProvider);

  // Le stream n'a pas encore émis son premier événement.
  if (authStateAsync.isLoading) {
    // S'il existe déjà une session locale restaurée depuis le stockage sécurisé,
    // on attend sans déconnecter (état restoring).
    final localUser = client.auth.currentUser;
    if (localUser != null) {
      return SessionInfo(
        SessionStatus.restoring,
        ownerId: localUser.id,
        email: localUser.email,
      );
    }
    // Pas de session locale connue : on affiche /connexion immédiatement.
    return const SessionInfo(SessionStatus.signedOut);
  }

  // Erreur du stream d'authentification : on retombe sur la session locale.
  if (authStateAsync.hasError) {
    final localUser = client.auth.currentUser;
    if (localUser != null) {
      return SessionInfo(
        SessionStatus.signedIn,
        ownerId: localUser.id,
        email: localUser.email,
      );
    }
    return const SessionInfo(SessionStatus.signedOut);
  }

  final authState = authStateAsync.value;
  final user = authState?.session?.user ?? client.auth.currentUser;
  if (user == null) return const SessionInfo(SessionStatus.signedOut);
  return SessionInfo(
    authState?.event == AuthChangeEvent.passwordRecovery
        ? SessionStatus.passwordRecovery
        : SessionStatus.signedIn,
    ownerId: user.id,
    email: user.email,
  );
});
