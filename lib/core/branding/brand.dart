import 'package:flutter/material.dart';

/// Identité commerciale TRADE PRO : nom et ressources graphiques officielles.
///
/// Les logos sont produits par `tool/branding/trade_pro.py` dans
/// `assets/branding/trade_pro/` ; aucun écran ne redessine le logo à la main.
/// Le nom commercial est distinct des identifiants techniques (package
/// Android, base locale, lien d'authentification), qui restent inchangés.
abstract final class Brand {
  static const name = 'TRADE PRO';
  static const tagline = 'Gestion de stock et de ventes';

  static const _dir = 'assets/branding/trade_pro/png';

  static String asset(BrandLogoKind kind, {required bool onDark}) {
    final tone = onDark ? 'claire' : 'couleur';
    return switch (kind) {
      BrandLogoKind.symbol => '$_dir/trade_pro_symbole_$tone.png',
      BrandLogoKind.symbolCompact =>
        '$_dir/trade_pro_symbole_compact_$tone.png',
      BrandLogoKind.horizontal => '$_dir/trade_pro_horizontal_$tone.png',
      BrandLogoKind.vertical => '$_dir/trade_pro_vertical_$tone.png',
      BrandLogoKind.principal => '$_dir/trade_pro_principal_$tone.png',
    };
  }

  /// Rapport largeur / hauteur des fichiers livrés (aucune déformation).
  static double aspectRatio(BrandLogoKind kind) => switch (kind) {
    BrandLogoKind.symbol || BrandLogoKind.symbolCompact => 1,
    BrandLogoKind.horizontal => 2400 / 579,
    BrandLogoKind.vertical => 1600 / 964,
    BrandLogoKind.principal => 2400 / 841,
  };
}

enum BrandLogoKind {
  /// Symbole TP seul.
  symbol,

  /// Symbole simplifié pour les très petites tailles (≤ 28 px).
  symbolCompact,

  /// Symbole à gauche, nom sur une ligne.
  horizontal,

  /// Symbole au-dessus du nom.
  vertical,

  /// Symbole à gauche, nom sur deux lignes.
  principal,
}

/// Logo officiel à une hauteur donnée, proportions conservées. [onDark] :
/// version claire pour les fonds bleu nuit. Le fichier est décodé à la taille
/// affichée (aucune image pleine résolution gardée en mémoire).
class BrandLogo extends StatelessWidget {
  const BrandLogo({
    required this.height,
    this.kind = BrandLogoKind.horizontal,
    this.onDark = false,
    super.key,
  });

  final double height;
  final BrandLogoKind kind;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final effective = kind == BrandLogoKind.symbol && height <= 28
        ? BrandLogoKind.symbolCompact
        : kind;
    final width = height * Brand.aspectRatio(effective);
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    return Image.asset(
      Brand.asset(effective, onDark: onDark),
      width: width,
      height: height,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      cacheWidth: (width * ratio).round(),
      semanticLabel: Brand.name,
    );
  }
}
