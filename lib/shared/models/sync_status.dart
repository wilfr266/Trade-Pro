import '../services/synchronization_service.dart';

enum SyncIndicatorState {
  /// Pas de session : aucune synchronisation possible.
  notConfigured,
  offline,
  syncing,
  error,

  /// Opérations en conflit avec le serveur : intervention nécessaire.
  conflict,

  /// En ligne, opérations en file pas encore envoyées.
  waiting,

  /// Dernière passe terminée sans opération en attente.
  synced,

  /// En ligne, aucune passe encore terminée.
  connected,
}

/// État affiché par l'indicateur de synchronisation.
class SyncStatusView {
  const SyncStatusView({
    this.isConfigured = true,
    this.isOnline = false,
    this.isRunning = false,
    this.waitingCount = 0,
    this.problemCount = 0,
    this.conflictCount = 0,
    this.lastRun,
  });

  final bool isConfigured;
  final bool isOnline;
  final bool isRunning;

  /// Opérations locales pas encore confirmées par le serveur.
  final int waitingCount;

  /// Opérations rejetées ou en conflit à résoudre.
  final int problemCount;

  /// Parmi elles, opérations en conflit (les autres sont rejetées).
  final int conflictCount;
  final SyncRunStatus? lastRun;

  SyncIndicatorState get state {
    if (!isConfigured) return SyncIndicatorState.notConfigured;
    if (isRunning) return SyncIndicatorState.syncing;
    if (problemCount > 0) {
      return conflictCount == problemCount
          ? SyncIndicatorState.conflict
          : SyncIndicatorState.error;
    }
    if (!isOnline) return SyncIndicatorState.offline;
    if (lastRun == SyncRunStatus.conflict) return SyncIndicatorState.conflict;
    if (lastRun == SyncRunStatus.failed ||
        lastRun == SyncRunStatus.retryableFailure) {
      return SyncIndicatorState.error;
    }
    if (waitingCount > 0) return SyncIndicatorState.waiting;
    if (lastRun == SyncRunStatus.completed) return SyncIndicatorState.synced;
    return SyncIndicatorState.connected;
  }

  /// Une synchronisation n'est déclarée réussie que si le serveur a confirmé
  /// toutes les opérations (aucune en attente).
  String get label => switch (state) {
    SyncIndicatorState.notConfigured => 'Non connecté',
    SyncIndicatorState.offline => 'Hors ligne',
    SyncIndicatorState.syncing => 'Synchronisation…',
    SyncIndicatorState.error => 'Erreur de synchronisation',
    SyncIndicatorState.conflict => 'Conflit à résoudre',
    SyncIndicatorState.waiting => 'En attente d’envoi',
    SyncIndicatorState.synced => 'Synchronisé',
    SyncIndicatorState.connected => 'Connecté',
  };
}
