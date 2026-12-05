import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../models/shop_models.dart';
import '../models/sync_status.dart';

/// Pastille d'état de synchronisation (barre supérieure).
class AppSyncStatus extends StatelessWidget {
  const AppSyncStatus({required this.status, this.onTap, super.key});

  final SyncStatusView status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final state = status.state;
    final (icon, tone) = switch (state) {
      SyncIndicatorState.notConfigured => (Icons.cloud_off, AppTone.neutral),
      SyncIndicatorState.offline => (Icons.cloud_off, AppTone.warning),
      SyncIndicatorState.syncing => (Icons.sync, AppTone.info),
      SyncIndicatorState.error => (Icons.error_outline, AppTone.danger),
      SyncIndicatorState.conflict => (Icons.call_split, AppTone.warning),
      SyncIndicatorState.waiting => (
        Icons.cloud_upload_outlined,
        AppTone.warning,
      ),
      SyncIndicatorState.synced => (Icons.cloud_done_outlined, AppTone.success),
      SyncIndicatorState.connected => (Icons.cloud_outlined, AppTone.success),
    };
    final count = status.problemCount > 0
        ? status.problemCount
        : status.waitingCount;
    final countLabel = count > 0 ? ' · $count' : '';
    final description = [
      status.label,
      if (status.waitingCount > 0)
        '${status.waitingCount} opération(s) en attente',
      if (status.problemCount > 0) '${status.problemCount} à résoudre',
    ].join(', ');

    return Semantics(
      button: onTap != null,
      label: description,
      excludeSemantics: true,
      child: Tooltip(
        message: description,
        child: Material(
          color: tone.background,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state == SyncIndicatorState.syncing)
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tone.foreground,
                        ),
                      )
                    else
                      Icon(icon, size: 18, color: tone.foreground),
                    const SizedBox(width: 8),
                    Text(
                      '${status.label}$countLabel',
                      style: Theme.of(
                        context,
                      ).textTheme.labelLarge?.copyWith(color: tone.foreground),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bandeau discret affiché hors ligne : les saisies restent possibles.
class AppOfflineIndicator extends StatelessWidget {
  const AppOfflineIndicator({required this.status, super.key});

  final SyncStatusView status;

  @override
  Widget build(BuildContext context) {
    if (status.state != SyncIndicatorState.offline) {
      return const SizedBox.shrink();
    }
    final waiting = status.waitingCount;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: AppTone.warning.background,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.wifi_off, size: 18, color: AppTone.warning.foreground),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                waiting > 0
                    ? 'Hors ligne — $waiting opération(s) enregistrée(s) sur '
                          'la tablette, envoi au retour du réseau.'
                    : 'Hors ligne — vos saisies sont conservées sur la tablette.',
                style: TextStyle(color: AppTone.warning.foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mention « En attente » sur une donnée pas encore confirmée.
class PendingBadge extends StatelessWidget {
  const PendingBadge({required this.state, super.key});

  final SyncState state;

  @override
  Widget build(BuildContext context) {
    if (state == SyncState.confirmed) return const SizedBox.shrink();
    return Tooltip(
      message: 'Enregistré sur la tablette, en attente de confirmation serveur',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppTone.warning.background,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule, size: 13, color: AppTone.warning.foreground),
            const SizedBox(width: 3),
            Text(
              'En attente',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppTone.warning.foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
