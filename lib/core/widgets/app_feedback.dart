import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'app_empty_state.dart';
import 'app_error_state.dart';

/// Indicateur de chargement accessible.
class AppLoadingState extends StatelessWidget {
  const AppLoadingState({this.label = 'Chargement en cours', super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      liveRegion: true,
      child: const Center(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: SizedBox.square(
            dimension: 36,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
        ),
      ),
    );
  }
}

/// Messages courts en bas d'écran.
abstract final class AppSnackbar {
  static void show(
    BuildContext context,
    String message, {
    AppTone tone = AppTone.success,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: switch (tone) {
            AppTone.danger => AppColors.danger,
            AppTone.warning => AppColors.warning,
            _ => AppColors.navy,
          },
          content: Row(
            children: [
              Icon(
                switch (tone) {
                  AppTone.danger => Icons.error_outline,
                  AppTone.warning => Icons.warning_amber_rounded,
                  AppTone.success => Icons.check_circle_outline,
                  _ => Icons.info_outline,
                },
                color: tone == AppTone.success
                    ? const Color(0xFF7FD3A8)
                    : Colors.white,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }

  static void error(BuildContext context, String message) =>
      show(context, message, tone: AppTone.danger);
}

/// Affiche chargement, erreur, vide ou contenu pour une valeur asynchrone.
class AppAsyncView<T> extends StatelessWidget {
  const AppAsyncView({
    required this.value,
    required this.builder,
    this.isEmpty,
    this.empty,
    this.onRetry,
    super.key,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final bool Function(T data)? isEmpty;
  final Widget? empty;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return switch (value) {
      AsyncData(:final value) =>
        (isEmpty?.call(value) ?? false)
            ? Center(
                child:
                    empty ??
                    const AppEmptyState(
                      icon: Icons.inbox_outlined,
                      title: 'Rien à afficher',
                      message: 'Aucune donnée pour le moment.',
                    ),
              )
            : builder(value),
      AsyncError() => Center(
        child: AppErrorState(
          message:
              'Les données n’ont pas pu être chargées. Vérifiez la connexion '
              'puis réessayez.',
          onRetry: onRetry,
        ),
      ),
      _ => const AppLoadingState(),
    };
  }
}
