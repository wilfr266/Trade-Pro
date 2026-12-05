import 'package:flutter/material.dart';

/// Palette sobre : vert foncé pour la marque et les actions, couleurs
/// sémantiques réservées aux états (succès, avertissement, erreur, info).
abstract final class AppShadows {
  static const card = <BoxShadow>[
    BoxShadow(color: Color(0x140F251D), blurRadius: 12, offset: Offset(0, 4)),
  ];
}

abstract final class AppColors {
  static const primary = Color(0xFF1D6B48);
  static const primaryDark = Color(0xFF134D33);
  static const primarySoft = Color(0xFFE4F1EA);

  static const success = Color(0xFF2E8B57);
  static const successSoft = Color(0xFFE3F4EA);
  static const warning = Color(0xFFB8660B);
  static const warningSoft = Color(0xFFFDF0DC);
  static const danger = Color(0xFFC0392B);
  static const dangerSoft = Color(0xFFFBE6E3);
  static const info = Color(0xFF2F6DB0);
  static const infoSoft = Color(0xFFE5EEF9);

  static const background = Color(0xFFFFFFFF);
  static const surface = Color(0xFFF5F6F4);
  static const surfaceMuted = Color(0xFFEEF1ED);
  static const border = Color(0xFFE1E5E0);
  static const borderStrong = Color(0xFFC9D0C7);
  static const text = Color(0xFF1F2623);
  static const textMuted = Color(0xFF5D6762);
  static const textSubtle = Color(0xFF7A8580);
  static const navy = Color(0xFF183A3A);
  static const navySoft = Color(0xFFE8EEEE);
  static const warningAccent = warning;
}

/// Tonalité sémantique d'un badge, d'un indicateur ou d'un message.
enum AppTone {
  neutral,
  brand,
  success,
  warning,
  danger,
  info,
  teal;

  Color get foreground => switch (this) {
    AppTone.neutral => AppColors.textMuted,
    AppTone.brand => AppColors.primary,
    AppTone.success => AppColors.success,
    AppTone.warning => AppColors.warning,
    AppTone.danger => AppColors.danger,
    AppTone.info => AppColors.info,
    AppTone.teal => const Color(0xFF1F7A76),
  };

  Color get accent => foreground;

  Color get background => switch (this) {
    AppTone.neutral => AppColors.surface,
    AppTone.brand => AppColors.primarySoft,
    AppTone.success => AppColors.successSoft,
    AppTone.warning => AppColors.warningSoft,
    AppTone.danger => AppColors.dangerSoft,
    AppTone.info => AppColors.infoSoft,
    AppTone.teal => const Color(0xFFE3F1EF),
  };
}
