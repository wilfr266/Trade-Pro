import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/formatters.dart';

/// Champ de saisie commun. Les champs obligatoires affichent « * ».
class AppTextField extends StatelessWidget {
  const AppTextField({
    required this.label,
    this.controller,
    this.hint,
    this.helper,
    this.isRequired = false,
    this.keyboardType,
    this.inputFormatters,
    this.validator,
    this.onChanged,
    this.suffixText,
    this.prefixIcon,
    this.maxLines = 1,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction,
    super.key,
  });

  /// Montant en FCFA (entier, clavier numérique).
  factory AppTextField.amount({
    required String label,
    TextEditingController? controller,
    bool isRequired = false,
    bool allowZero = true,
    String? helper,
    ValueChanged<String>? onChanged,
    Key? key,
  }) => AppTextField(
    key: key,
    label: label,
    controller: controller,
    isRequired: isRequired,
    helper: helper,
    onChanged: onChanged,
    suffixText: 'FCFA',
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))],
    validator: (value) =>
        validateNumber(value, isRequired: isRequired, allowZero: allowZero),
  );

  /// Quantité (décimale autorisée avec la virgule).
  factory AppTextField.quantity({
    required String label,
    TextEditingController? controller,
    bool isRequired = true,
    bool allowZero = false,
    String? helper,
    ValueChanged<String>? onChanged,
    Key? key,
  }) => AppTextField(
    key: key,
    label: label,
    controller: controller,
    isRequired: isRequired,
    helper: helper,
    onChanged: onChanged,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))],
    validator: (value) =>
        validateNumber(value, isRequired: isRequired, allowZero: allowZero),
  );

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final String? helper;
  final bool isRequired;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final String? suffixText;
  final IconData? prefixIcon;
  final int maxLines;
  final bool autofocus;
  final bool enabled;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      maxLines: maxLines,
      autofocus: autofocus,
      enabled: enabled,
      textInputAction: textInputAction,
      validator:
          validator ??
          (isRequired
              ? (value) => (value == null || value.trim().isEmpty)
                    ? 'Ce champ est obligatoire.'
                    : null
              : null),
      decoration: InputDecoration(
        labelText: isRequired ? '$label *' : label,
        hintText: hint,
        helperText: helper,
        suffixText: suffixText,
        prefixIcon: prefixIcon == null ? null : Icon(prefixIcon),
      ),
    );
  }

  static String? validateNumber(
    String? value, {
    required bool isRequired,
    required bool allowZero,
  }) {
    if (value == null || value.trim().isEmpty) {
      return isRequired ? 'Ce champ est obligatoire.' : null;
    }
    final parsed = AppFormat.parseNumber(value);
    if (parsed == null) return 'Saisissez un nombre valide.';
    if (parsed < 0) return 'La valeur ne peut pas être négative.';
    if (!allowZero && parsed == 0) return 'La valeur doit être supérieure à 0.';
    return null;
  }
}
