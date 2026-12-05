import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/models/sync_operation.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/providers/sync_status_provider.dart';
import '../../../shared/providers/synchronization_service_provider.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import 'powersync_diagnostics_card.dart';

String operationLabel(String type) => switch (type) {
  'product.upsert' => 'Produit',
  'product.create' => 'Nouveau produit et stock initial',
  'category.upsert' => 'Catégorie',
  'unit.upsert' => 'Unité de mesure',
  'stock.entry' || 'purchase.receive' => 'Entrée de marchandises',
  'stock.adjust' => 'Sortie ou ajustement',
  'inventory.validate' => 'Pointage',
  'sale.post' => 'Vente',
  'sale.cancel' => 'Annulation de vente',
  'sale.return' => 'Retour client',
  'payment.record' || 'customer.payment' => 'Paiement',
  'expense.record' => 'Dépense',
  'expense.cancel' => 'Annulation de dépense',
  'customer.upsert' => 'Client',
  _ when type.startsWith('order.') => 'Commande',
  _ => type,
};

/// Motifs serveur traduits pour le commerçant.
String problemLabel(String? code) => switch (code) {
  'insufficient_stock' => 'Stock insuffisant sur le serveur.',
  'stock_changed_since_count' =>
    'Le stock a changé pendant le comptage : refaites le pointage.',
  'payment_exceeds_balance' => 'Le paiement dépasse le montant dû.',
  'customer_required_for_credit' => 'Un client est requis pour un crédit.',
  'version_conflict' => 'La donnée a été modifiée ailleurs entre-temps.',
  'sale_already_cancelled' => 'Cette vente était déjà annulée.',
  'order_already_delivered' => 'Cette commande était déjà livrée.',
  'owner_mismatch' => 'Opération d’un autre compte.',
  'product_unavailable' =>
    'Produit supprimé du catalogue : restaurez-le pour l’utiliser.',
  'attributes_invalid' =>
    'Caractéristiques invalides (libellé ou valeur vide).',
  'unit_decimals_invalid' => 'Nombre de décimales invalide pour l’unité.',
  'product_already_exists' => 'Ce produit existe déjà sur le serveur.',
  'initial_stock_invalid' => 'Stock initial invalide (quantité négative ?).',
  'operation_type_unsupported' =>
    'Le serveur n’accepte pas encore cette opération : '
        'sa base doit être mise à jour.',
  null => 'Rejetée par le serveur.',
  _ => 'Rejetée par le serveur ($code).',
};

class SyncPage extends ConsumerWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider);
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final waiting = snapshot.operations
            .where(
              (o) =>
                  o.status == SyncQueueStatus.pending ||
                  o.status == SyncQueueStatus.processing,
            )
            .toList();
        final problems = snapshot.problemOperations;
        return PageLayout(
          title: 'Synchronisation',
          backTo: '/parametres',
          actions: [
            AppButton(
              label: 'Synchroniser maintenant',
              icon: Icons.sync,
              onPressed: status.isOnline && !status.isRunning
                  ? () async {
                      final service = await ref.read(
                        synchronizationServiceProvider.future,
                      );
                      await service?.synchronizeAll();
                    }
                  : null,
            ),
          ],
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: AppSyncStatus(status: status),
            ),
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'Une opération n’est marquée synchronisée qu’après confirmation '
              'du serveur.',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const _LastRunDiagnostics(),
            const SizedBox(height: AppSpacing.lg),
            AppSectionHeader(title: 'À résoudre (${problems.length})'),
            if (problems.isEmpty)
              const AppCard(child: Text('Aucune opération rejetée.'))
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final operation in problems)
                      _ProblemTile(operation: operation),
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.xl),
            AppSectionHeader(title: 'En attente d’envoi (${waiting.length})'),
            if (waiting.isEmpty)
              const AppCard(child: Text('Toutes les opérations sont envoyées.'))
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final operation in waiting)
                      ListTile(
                        leading: const Icon(
                          Icons.schedule,
                          color: AppColors.info,
                        ),
                        title: Text(operationLabel(operation.operationType)),
                        subtitle: Text(
                          'Enregistrée le ${AppFormat.dateTime(operation.createdAt.toLocal())}'
                          '${operation.attempts > 0 ? ' · ${operation.attempts} essai(s)' : ''}',
                        ),
                        trailing: const PendingBadge(state: SyncState.pending),
                      ),
                  ],
                ),
              ),
            const PowerSyncDiagnosticsCard(),
          ],
        );
      },
    );
  }
}

class _ProblemTile extends ConsumerWidget {
  const _ProblemTile({required this.operation});

  final SyncOperation operation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isConflict = operation.status == SyncQueueStatus.conflict;
    final gateway = ref.read(operationGatewayProvider);
    return ListTile(
      key: ValueKey('problem-${operation.operationId}'),
      leading: const Icon(Icons.error_outline, color: AppColors.danger),
      title: Row(
        children: [
          Flexible(child: Text(operationLabel(operation.operationType))),
          const SizedBox(width: AppSpacing.sm),
          AppBadge(
            label: isConflict ? 'Conflit' : 'Rejetée',
            tone: AppTone.danger,
          ),
        ],
      ),
      subtitle: Text(
        '${problemLabel(operation.lastError)}\n'
        'Saisie le ${AppFormat.dateTime(operation.createdAt.toLocal())}. '
        'Elle n’est pas prise en compte dans le stock affiché.',
      ),
      isThreeLine: true,
      trailing: Wrap(
        spacing: AppSpacing.xs,
        children: [
          if (!isConflict)
            AppButton(
              label: 'Réessayer',
              variant: AppButtonVariant.text,
              onPressed: () async {
                final done = await gateway.retry(operation.operationId);
                if (context.mounted && done) {
                  AppSnackbar.show(context, 'Opération remise en file.');
                }
              },
            ),
          AppButton(
            label: 'Abandonner',
            variant: AppButtonVariant.text,
            onPressed: () async {
              final confirmed = await showAppConfirmDialog(
                context,
                title: 'Abandonner l’opération ?',
                message:
                    'Elle ne sera jamais appliquée. Vous pourrez la saisir à '
                    'nouveau si nécessaire. Elle reste conservée pour '
                    'l’historique.',
                confirmLabel: 'Abandonner',
                isDestructive: true,
              );
              if (!confirmed) return;
              await gateway.discard(operation.operationId);
              if (context.mounted) {
                AppSnackbar.show(context, 'Opération abandonnée.');
              }
            },
          ),
        ],
      ),
    );
  }
}

/// Détail de la dernière passe en échec : étape, table ou opération, code et
/// message du serveur. Aucun jeton ni donnée saisie n'y figure.
class _LastRunDiagnostics extends ConsumerWidget {
  const _LastRunDiagnostics();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(syncActivityProvider).value?.lastReport;
    if (report == null || report.failureCode == null) {
      return const SizedBox.shrink();
    }
    final step = switch (report.failureStep) {
      SyncStep.pull => 'Réception des données',
      SyncStep.push => 'Envoi des opérations',
      null => 'Synchronisation',
    };
    final entity = report.failureEntity;
    final cause = switch (report.failureCode) {
      'network' ||
      'timeout' => 'Serveur injoignable : nouvel essai automatique.',
      'sync_already_running' => 'Une synchronisation est déjà en cours.',
      'session_refresh' =>
        'Session à renouveler : renouvellement dès que le serveur est '
            'joignable. Vos opérations restent sur la tablette.',
      'session_changed' =>
        'Un autre compte est connecté : les opérations restent réservées à '
            'leur propriétaire.',
      _ when report.status == SyncRunStatus.retryableFailure =>
        'Erreur temporaire : nouvel essai automatique.',
      _ => 'Le serveur a refusé une partie des données.',
    };
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: AppCard(
        key: const ValueKey('sync-last-error'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Dernière erreur — $step',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(cause),
            const SizedBox(height: AppSpacing.xs),
            SelectableText(
              [
                ?entity,
                'code ${report.failureCode}',
                ?report.failureMessage,
              ].join(' · '),
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
