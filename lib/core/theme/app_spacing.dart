abstract final class AppSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 16.0;
  static const lg = 24.0;
  static const xl = 32.0;
  static const xxl = 48.0;

  /// Rayon commun des cartes, champs, boutons et dialogues.
  static const radius = 8.0;
  static const radiusLg = 16.0;

  /// Cible tactile minimale.
  static const touchTarget = 48.0;

  /// Largeur maximale du contenu lisible.
  static const contentMaxWidth = 1280.0;

  /// Largeur maximale des formulaires.
  static const formMaxWidth = 720.0;
}

/// Seuils de mise en page adaptative (largeur logique).
abstract final class AppBreakpoints {
  /// Navigation latérale étendue (tablette paysage).
  static const expanded = 1000.0;

  /// Navigation latérale compacte (tablette portrait).
  static const medium = 600.0;
}
