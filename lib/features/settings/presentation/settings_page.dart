import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/branding/brand.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/auth_service_provider.dart';
import '../../../shared/providers/session_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/providers/sync_status_provider.dart';
import '../../../shared/services/local_data_cleaner.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final snapshot = ref.watch(shopSnapshotProvider).value;
    final status = ref.watch(syncStatusProvider);
    final settings = snapshot?.settings;
    String show(String? value) => value ?? 'Non renseigné';
    return PageLayout(
      title: 'Paramètres',
      maxWidth: AppSpacing.formMaxWidth,
      actions: [
        AppButton(
          key: const ValueKey('settings-edit'),
          label: 'Modifier',
          icon: Icons.edit_outlined,
          onPressed: snapshot == null
              ? null
              : () => context.go('/parametres/modifier'),
        ),
      ],
      children: [
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text('Boutique'),
                subtitle: Text(show(settings?.businessName)),
                trailing: PendingBadge(
                  state: settings?.syncState ?? SyncState.confirmed,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: const Text('Téléphone'),
                subtitle: Text(show(settings?.phone)),
              ),
              ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('E-mail de contact'),
                subtitle: Text(show(settings?.contactEmail)),
              ),
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: const Text('Adresse'),
                subtitle: Text(
                  [?settings?.address, ?settings?.locality].join(', ').isEmpty
                      ? 'Non renseignée'
                      : [?settings?.address, ?settings?.locality].join(', '),
                ),
              ),
              const ListTile(
                leading: Icon(Icons.payments_outlined),
                title: Text('Devise'),
                subtitle: Text(
                  '${AppConstants.defaultCurrencySymbol} '
                  '(${AppConstants.defaultCurrencyCode})',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.inventory_outlined),
                title: const Text('Stock négatif'),
                subtitle: Text(
                  (settings?.allowNegativeStock ?? false)
                      ? 'Autorisé'
                      : 'Interdit (recommandé)',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.alarm_outlined),
                title: const Text('Délai de relance des crédits'),
                subtitle: Text('${settings?.paymentReminderDays ?? 7} jours'),
              ),
              ListTile(
                leading: const Icon(Icons.sync),
                title: const Text('Synchronisation'),
                subtitle: Text(status.label),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go('/synchronisation'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Compte', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpacing.sm),
              Text(session.email ?? 'Non connecté'),
              const SizedBox(height: AppSpacing.md),
              if (session.status == SessionStatus.signedIn)
                AppButton(
                  key: const ValueKey('sign-out'),
                  label: 'Se déconnecter',
                  icon: Icons.logout,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _signOut(context, ref, status.waitingCount),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        // Signature de la marque (éléments de présentation de l'application).
        Column(
          key: const ValueKey('brand-footer'),
          children: [
            const BrandLogo(kind: BrandLogoKind.horizontal, height: 32),
            const SizedBox(height: AppSpacing.xs),
            Text(
              Brand.tagline,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _signOut(
    BuildContext context,
    WidgetRef ref,
    int waiting,
  ) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Se déconnecter ?',
      message:
          '${waiting > 0 ? '$waiting opération(s) ne sont pas encore envoyées : '
                    'elles restent sur la tablette et partiront à la prochaine '
                    'connexion avec ce compte. ' : ''}'
          'Les données consultables (stock, ventes, clients, photos) seront '
          'effacées de la tablette et retéléchargées à la prochaine connexion.',
      confirmLabel: 'Se déconnecter',
      isDestructive: waiting > 0,
    );
    if (!confirmed) return;
    final ownerId = ref.read(sessionProvider).ownerId;
    try {
      await ref.read(authServiceProvider)?.signOut();
    } catch (error) {
      // Déconnexion refusée : rien n'est effacé.
      if (context.mounted) AppSnackbar.error(context, '$error');
      return;
    }
    if (ownerId == null) return;
    try {
      // Après confirmation de la déconnexion seulement. La file d'opérations
      // et les photos en attente sont conservées.
      final cleaner = await ref.read(localDataCleanerProvider.future);
      await cleaner.clearOwner(ownerId);
    } catch (_) {
      // Le nettoyage est une protection supplémentaire : son échec ne doit
      // pas bloquer la déconnexion déjà effectuée.
    }
  }
}
