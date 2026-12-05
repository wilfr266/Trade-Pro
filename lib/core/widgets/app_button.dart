import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

enum AppButtonVariant { primary, secondary, danger, text }

/// Bouton commun : hauteur tactile 48 dp, état de chargement intégré.
class AppButton extends StatelessWidget {
  const AppButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = AppButtonVariant.primary,
    this.isLoading = false,
    this.expand = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final AppButtonVariant variant;
  final bool isLoading;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final onTap = isLoading ? null : onPressed;
    final Widget content = isLoading
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label, overflow: TextOverflow.ellipsis);
    final leading = isLoading || icon == null ? null : Icon(icon, size: 20);

    final Widget button = switch (variant) {
      AppButtonVariant.primary => FilledButton.icon(
        onPressed: onTap,
        icon: leading,
        label: content,
      ),
      AppButtonVariant.danger => FilledButton.icon(
        onPressed: onTap,
        icon: leading,
        label: content,
        style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
      ),
      AppButtonVariant.secondary => OutlinedButton.icon(
        onPressed: onTap,
        icon: leading,
        label: content,
      ),
      AppButtonVariant.text => TextButton.icon(
        onPressed: onTap,
        icon: leading,
        label: content,
      ),
    };
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}
