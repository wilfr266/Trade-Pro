import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../application/customer_summary.dart';

/// Création ou modification d'un client : nom, téléphone, note.
class CustomerFormPage extends ConsumerStatefulWidget {
  const CustomerFormPage({this.customerId, super.key});

  /// `null` : nouveau client.
  final String? customerId;

  @override
  ConsumerState<CustomerFormPage> createState() => _CustomerFormPageState();
}

class _CustomerFormPageState extends ConsumerState<CustomerFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _notes = TextEditingController();
  bool _initialized = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _initialize(ShopSnapshot snapshot) {
    if (_initialized) return;
    _initialized = true;
    final customer = snapshot.customers[widget.customerId];
    if (customer == null) return;
    _name.text = customer.name;
    _phone.text = customer.phone ?? '';
    _notes.text = customer.notes ?? '';
  }

  Future<void> _save(ShopSnapshot snapshot) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final phone = _phone.text.trim().isEmpty ? null : _phone.text.trim();
    final duplicate = findDuplicateCustomer(
      snapshot,
      name: _name.text,
      phone: phone,
      excludeId: widget.customerId,
    );
    if (duplicate != null) {
      final proceed = await showAppConfirmDialog(
        context,
        title: 'Doublon possible',
        message:
            '« ${duplicate.name} »${duplicate.phone == null ? '' : ' (${duplicate.phone})'} '
            'existe déjà avec un nom ou un numéro identique. Enregistrer quand même ?',
        confirmLabel: 'Enregistrer quand même',
      );
      if (!proceed || !mounted) return;
    }
    setState(() => _saving = true);
    final operation = BusinessOperations.upsertCustomer(
      customerId: widget.customerId,
      name: _name.text.trim(),
      phone: phone,
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    );
    await submitOperation(
      context,
      ref,
      operation,
      successMessage: widget.customerId == null
          ? 'Client ajouté.'
          : 'Client modifié.',
      thenGo: '/clients/${operation.entityId}',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.customerId == null;
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        if (!isNew && snapshot.customers[widget.customerId] == null) {
          return const PageLayout(
            title: 'Client',
            backTo: '/clients',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Client introuvable',
                message: 'Ce client n’existe pas sur cette tablette.',
              ),
            ],
          );
        }
        _initialize(snapshot);
        return PageLayout(
          title: isNew ? 'Nouveau client' : 'Modifier le client',
          backTo: isNew ? '/clients' : '/clients/${widget.customerId}',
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
                      key: const ValueKey('customer-name'),
                      label: 'Nom complet',
                      controller: _name,
                      isRequired: true,
                      autofocus: isNew,
                    ),
                    AppTextField(
                      key: const ValueKey('customer-phone'),
                      label: 'Téléphone',
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      hint: '07 00 00 00 00',
                      validator: validatePhone,
                    ),
                    AppTextField(
                      label: 'Note',
                      controller: _notes,
                      maxLines: 3,
                    ),
                    AppButton(
                      key: const ValueKey('customer-save'),
                      label: 'Enregistrer',
                      icon: Icons.check,
                      isLoading: _saving,
                      onPressed: () => _save(snapshot),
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
