import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../application/customer_summary.dart';
import '../domain/customer_contact.dart';

/// Ouverture des liens d'appel/WhatsApp (remplaçable dans les tests). Aucun
/// message n'est envoyé : l'application de messagerie s'ouvre pré-remplie.
final uriLauncherProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

class CustomersPage extends ConsumerStatefulWidget {
  const CustomersPage({super.key});

  @override
  ConsumerState<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends ConsumerState<CustomersPage> {
  String _query = '';
  CustomerSort _sort = CustomerSort.due;

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final rows = customerSummaries(snapshot, query: _query, sort: _sort);
        final totalDue = rows.fold<num>(0, (sum, row) => sum + row.due);
        return PageLayout(
          title: 'Clients',
          subtitle:
              '${rows.length} client(s) · restant dû ${AppFormat.money(totalDue)}',
          actions: [
            AppButton(
              key: const ValueKey('new-customer'),
              label: 'Ajouter un client',
              icon: Icons.person_add_alt,
              onPressed: () => context.go('/clients/nouveau'),
            ),
          ],
          children: [
            AppResponsiveGrid(
              minItemWidth: 280,
              children: [
                AppSearchField(
                  hint: 'Nom ou téléphone',
                  onChanged: (value) => setState(() => _query = value),
                ),
                AppDropdown<CustomerSort>(
                  label: 'Trier par',
                  value: _sort,
                  items: [
                    for (final sort in CustomerSort.values)
                      AppDropdownItem(sort, sort.label),
                  ],
                  onChanged: (value) =>
                      setState(() => _sort = value ?? CustomerSort.due),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (rows.isEmpty)
              const AppEmptyState(
                icon: Icons.people_outline,
                title: 'Aucun client',
                message:
                    'Ajoutez vos clients pour suivre leurs achats et leurs dettes.',
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final row in rows)
                      _CustomerTile(
                        row: row,
                        shopName: snapshot.settings.businessName,
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CustomerTile extends StatelessWidget {
  const _CustomerTile({required this.row, required this.shopName});

  final CustomerSummary row;
  final String? shopName;

  @override
  Widget build(BuildContext context) {
    final customer = row.customer;
    return ListTile(
      key: ValueKey('customer-${customer.id}'),
      onTap: () => context.go('/clients/${customer.id}'),
      title: Row(
        children: [
          Flexible(child: Text(customer.name, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: AppSpacing.sm),
          PendingBadge(state: customer.syncState),
        ],
      ),
      subtitle: Text(
        [
          customer.phone ?? 'Pas de téléphone',
          '${row.ordersCount} commande(s) · ${row.salesCount} achat(s)',
          'Achats ${AppFormat.money(row.purchases)} · payé ${AppFormat.money(row.paid)}',
        ].join('\n'),
      ),
      isThreeLine: true,
      trailing: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (row.due > 0)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Text(
                'Doit ${AppFormat.money(row.due)}',
                style: const TextStyle(
                  color: AppColors.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ContactButtons(customer: customer, due: row.due, shopName: shopName),
        ],
      ),
    );
  }
}

/// Appel et relance WhatsApp, sur action explicite uniquement.
class ContactButtons extends ConsumerWidget {
  const ContactButtons({
    required this.customer,
    required this.due,
    required this.shopName,
    super.key,
  });

  final Customer customer;
  final num due;
  final String? shopName;

  Future<void> _open(BuildContext context, WidgetRef ref, Uri? uri) async {
    if (uri == null) return;
    final opened = await ref.read(uriLauncherProvider)(uri);
    if (!opened && context.mounted) {
      AppSnackbar.error(context, 'Aucune application disponible pour ce lien.');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = callUri(customer.phone);
    final whatsapp = whatsappUri(
      customer.phone,
      message: due > 0
          ? reminderMessage(
              customerName: customer.name,
              formattedAmount: AppFormat.money(due),
              shopName: shopName,
            )
          : null,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Appeler',
          icon: const Icon(Icons.phone_outlined),
          onPressed: call == null ? null : () => _open(context, ref, call),
        ),
        IconButton(
          tooltip: due > 0 ? 'Relancer sur WhatsApp' : 'Écrire sur WhatsApp',
          icon: const Icon(Icons.chat_outlined),
          onPressed: whatsapp == null
              ? null
              : () => _open(context, ref, whatsapp),
        ),
      ],
    );
  }
}
