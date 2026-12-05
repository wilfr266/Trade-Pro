/// Journal de diagnostic du miroir PowerSync (en mémoire, borné).
/// Ne contient jamais de jeton, de mot de passe ni de donnée métier :
/// uniquement des événements, des noms de tables et des types d'erreur.
class PowerSyncDiagnostics {
  PowerSyncDiagnostics({this.capacity = 50, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final int capacity;
  final DateTime Function() _clock;
  final _events = <PowerSyncEvent>[];

  /// Écritures locales inattendues écartées (voir SupabasePowerSyncConnector).
  int discardedLocalWrites = 0;

  List<PowerSyncEvent> get events => List.unmodifiable(_events);

  void record(String message) {
    _events.add(PowerSyncEvent(_clock(), message));
    if (_events.length > capacity) _events.removeAt(0);
  }
}

class PowerSyncEvent {
  const PowerSyncEvent(this.at, this.message);

  final DateTime at;
  final String message;
}
