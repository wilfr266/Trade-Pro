/// Validations des formulaires d'authentification (messages en français).
abstract final class AuthValidators {
  static final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  static String? email(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Ce champ est obligatoire.';
    if (!_email.hasMatch(text)) return 'Adresse e-mail invalide.';
    return null;
  }

  /// 8 caractères au moins, avec au moins une lettre et un chiffre.
  static String? password(String? value) {
    final text = value ?? '';
    if (text.isEmpty) return 'Ce champ est obligatoire.';
    if (text.length < 8) return 'Au moins 8 caractères.';
    if (!RegExp('[A-Za-zÀ-ÿ]').hasMatch(text) ||
        !RegExp('[0-9]').hasMatch(text)) {
      return 'Utilisez au moins une lettre et un chiffre.';
    }
    return null;
  }

  static String? confirmation(String? value, String password) {
    if (value == null || value.isEmpty) return 'Ce champ est obligatoire.';
    if (value != password) return 'Les mots de passe ne correspondent pas.';
    return null;
  }

  static String? fullName(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Ce champ est obligatoire.';
    if (text.length < 2) return 'Nom trop court.';
    return null;
  }
}
