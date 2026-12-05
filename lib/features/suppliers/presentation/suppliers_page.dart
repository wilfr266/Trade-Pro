import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';

class SuppliersPage extends ConsumerStatefulWidget {
  const SuppliersPage({super.key});

  @override
  ConsumerState<SuppliersPage> createState() => _SuppliersPageState();
}

class _SuppliersPageState extends ConsumerState<SuppliersPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final suppliers =
            snapshot.suppliers.values
                .where((supplier) => supplier.isActive)
                .where(
                  (supplier) =>
                      supplier.name.toLowerCase().contains(
                        _query.toLowerCase(),
                      ) ||
                      (supplier.phone ?? '').contains(_query) ||
                      (supplier.locality ?? '').toLowerCase().contains(
                        _query.toLowerCase(),
                      ),
                )
                .toList()
              ..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              );
        return PageLayout(
          title: 'Fournisseurs',
          actions: [
            AppButton(
              key: const ValueKey('supplier-add'),
              label: 'Ajouter',
              icon: Icons.add,
              onPressed: () => context.go('/fournisseurs/nouveau'),
            ),
          ],
          children: [
            AppTextField(
              key: const ValueKey('supplier-search'),
              label: 'Rechercher un fournisseur',
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (suppliers.isEmpty)
              const AppCard(child: Text('Aucun fournisseur enregistré.'))
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final supplier in suppliers)
                      ListTile(
                        key: ValueKey('supplier-${supplier.id}'),
                        title: Text(supplier.name),
                        subtitle: Text(
                          [
                            if (supplier.phone != null) supplier.phone!,
                            if (supplier.locality != null) supplier.locality!,
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.go('/fournisseurs/${supplier.id}'),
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

class SupplierFormPage extends ConsumerStatefulWidget {
  const SupplierFormPage({this.supplierId, super.key});

  final String? supplierId;

  @override
  ConsumerState<SupplierFormPage> createState() => _SupplierFormPageState();
}

class _SupplierFormPageState extends ConsumerState<SupplierFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _locality = TextEditingController();
  final _notes = TextEditingController();
  bool _active = true;
  bool _initialized = false;
  bool _saving = false;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _phone,
      _email,
      _address,
      _locality,
      _notes,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _initialize(Supplier supplier) {
    if (_initialized) return;
    _initialized = true;
    _name.text = supplier.name;
    _phone.text = supplier.phone ?? '';
    _email.text = supplier.email ?? '';
    _address.text = supplier.address ?? '';
    _locality.text = supplier.locality ?? '';
    _notes.text = supplier.notes ?? '';
    _active = supplier.isActive;
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.upsertSupplier(
        supplierId: widget.supplierId,
        name: _name.text.trim(),
        phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        email: _email.text.trim().isEmpty ? null : _email.text.trim(),
        address: _address.text.trim().isEmpty ? null : _address.text.trim(),
        locality: _locality.text.trim().isEmpty ? null : _locality.text.trim(),
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        isActive: _active,
      ),
      successMessage: 'Fournisseur enregistré.',
      thenGo: '/fournisseurs',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final supplier = widget.supplierId == null
            ? null
            : snapshot.suppliers[widget.supplierId];
        if (supplier != null) _initialize(supplier);
        return PageLayout(
          title: supplier == null
              ? 'Nouveau fournisseur'
              : 'Modifier le fournisseur',
          backTo: '/fournisseurs',
          maxWidth: AppSpacing.formMaxWidth,
          children: [
            Form(
              key: _formKey,
              child: AppCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    AppTextField(
                      key: const ValueKey('supplier-name'),
                      label: 'Nom du fournisseur',
                      controller: _name,
                      isRequired: true,
                    ),
                    AppTextField(
                      label: 'Téléphone',
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                    ),
                    AppTextField(
                      label: 'E-mail',
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                    ),
                    AppTextField(label: 'Adresse', controller: _address),
                    AppTextField(label: 'Localité', controller: _locality),
                    AppTextField(
                      label: 'Notes',
                      controller: _notes,
                      maxLines: 4,
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Fournisseur actif'),
                      value: _active,
                      onChanged: (value) => setState(() => _active = value),
                    ),
                    AppButton(
                      key: const ValueKey('supplier-save'),
                      label: 'Enregistrer',
                      icon: Icons.check,
                      isLoading: _saving,
                      onPressed: _save,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class SupplierDetailPage extends ConsumerWidget {
  const SupplierDetailPage({required this.supplierId, super.key});

  final String supplierId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final supplier = snapshot.suppliers[supplierId];
        if (supplier == null) {
          return const PageLayout(
            title: 'Fournisseur introuvable',
            backTo: '/fournisseurs',
            children: [Text('Ce fournisseur n’est pas disponible localement.')],
          );
        }
        final purchaseMovements = snapshot.movements
            .where((movement) => movement.type == 'purchase_receipt')
            .toList();
        return PageLayout(
          title: supplier.name,
          backTo: '/fournisseurs',
          actions: [
            AppButton(
              label: 'Modifier',
              icon: Icons.edit_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/fournisseurs/$supplierId/modifier'),
            ),
          ],
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (supplier.phone != null)
                    Text('Téléphone : ${supplier.phone}'),
                  if (supplier.email != null)
                    Text('E-mail : ${supplier.email}'),
                  if (supplier.address != null)
                    Text('Adresse : ${supplier.address}'),
                  if (supplier.locality != null)
                    Text('Localité : ${supplier.locality}'),
                  if (supplier.notes != null) Text('Notes : ${supplier.notes}'),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Historique d’approvisionnement',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (purchaseMovements.isEmpty)
                    const Text('Aucune entrée disponible localement.')
                  else
                    for (final movement in purchaseMovements.take(30))
                      ListTile(
                        title: Text(
                          '${movement.quantity} · ${movement.productId.substring(0, 8)}',
                        ),
                        subtitle: Text(
                          movement.occurredAt.toLocal().toString(),
                        ),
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
