import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../shared/providers/powersync_providers.dart';

/// Diagnostic du miroir PowerSync (lecture seule). Affiché uniquement si
/// POWERSYNC_URL est configuré ; n'agit sur aucune donnée métier.
class PowerSyncDiagnosticsCard extends ConsumerWidget {
  const PowerSyncDiagnosticsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(powerSyncConfigProvider).isEnabled) {
      return const SizedBox.shrink();
    }
    final status = ref.watch(powerSyncStatusProvider).value;
    final diagnostics = ref.watch(powerSyncDiagnosticsProvider);
    final comparison = ref.watch(mirrorComparisonProvider);
    final (label, tone) = switch (status) {
      null => ('Miroir inactif', AppTone.neutral),
      _ when status.anyError != null => ('Erreur PowerSync', AppTone.danger),
      _ when status.downloading => ('Téléchargement…', AppTone.info),
      _ when status.connected => ('Connecté', AppTone.success),
      _ when status.connecting => ('Connexion…', AppTone.info),
      _ => ('Déconnecté', AppTone.warning),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.xl),
        AppSectionHeader(
          title: 'Miroir PowerSync (diagnostic)',
          action: AppButton(
            label: 'Comparer',
            icon: Icons.compare_arrows,
            variant: AppButtonVariant.text,
            onPressed: () => ref.invalidate(mirrorComparisonProvider),
          ),
        ),
        AppCard(
          key: const ValueKey('powersync-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.sm,
            children: [
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  AppBadge(label: label, tone: tone),
                  if (status?.lastSyncedAt != null)
                    AppBadge(
                      label:
                          'Dernière synchro ${AppFormat.dateTime(status!.lastSyncedAt!.toLocal())}',
                    ),
                  if (diagnostics.discardedLocalWrites > 0)
                    AppBadge(
                      label:
                          '${diagnostics.discardedLocalWrites} écriture(s) locale(s) écartée(s)',
                      tone: AppTone.warning,
                    ),
                ],
              ),
              const Text(
                'Lecture seule : les écrans et les envois utilisent toujours '
                'la synchronisation existante.',
                style: TextStyle(color: AppColors.textMuted),
              ),
              ...switch (comparison) {
                AsyncData(:final value) when value.isNotEmpty => [
                  for (final row in value)
                    Row(
                      children: [
                        Icon(
                          row.matches
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 18,
                          color: row.matches
                              ? AppColors.success
                              : AppColors.warning,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text(row.table)),
                        Text(
                          'PowerSync ${row.mirrorRows} · Drift ${row.driftRows ?? '—'}',
                        ),
                      ],
                    ),
                ],
                AsyncError() => [const Text('Comparaison impossible.')],
                _ => const <Widget>[],
              },
              for (final event in diagnostics.events.reversed.take(5))
                Text(
                  '${AppFormat.dateTime(event.at)} · ${event.message}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
