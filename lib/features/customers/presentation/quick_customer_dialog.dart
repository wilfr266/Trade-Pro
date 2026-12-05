import 'package:flutter/material.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../application/customer_summary.dart';

class CustomerDraft {
  const CustomerDraft(this.name, this.phone);

  final String name;
  final String? phone;
}

/// Création rapide d'un client (nom, téléphone) depuis un autre formulaire.
/// Un doublon probable est signalé : l'utilisateur peut choisir le client
/// existant (retour de son identifiant) ou confirmer la création.
Future<Object?> showQuickCustomerDialog(
  BuildContext context,
  ShopSnapshot snapshot,
) => showDialog<Object>(
  context: context,
  builder: (context) => _QuickCustomerDialog(snapshot: snapshot),
);

class _QuickCustomerDialog extends StatefulWidget {
  const _QuickCustomerDialog({required this.snapshot});

  final ShopSnapshot snapshot;

  @override
  State<_QuickCustomerDialog> createState() => _QuickCustomerDialogState();
}

class _QuickCustomerDialogState extends State<_QuickCustomerDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final phone = _phone.text.trim().isEmpty ? null : _phone.text.trim();
    final duplicate = findDuplicateCustomer(
      widget.snapshot,
      name: _name.text,
      phone: phone,
    );
    if (duplicate != null) {
      final useExisting = await showAppConfirmDialog(
        context,
        title: 'Client déjà enregistré ?',
        message:
            '« ${duplicate.name} »${duplicate.phone == null ? '' : ' (${duplicate.phone})'} '
            'ressemble à ce client. Utiliser ce client existant ?',
        confirmLabel: 'Utiliser le client existant',
        cancelLabel: 'Créer quand même',
      );
      if (!mounted) return;
      if (useExisting) {
        Navigator.of(context).pop(duplicate.id);
        return;
      }
    }
    if (mounted) {
      Navigator.of(context).pop(CustomerDraft(_name.text.trim(), phone));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: 'Nouveau client',
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.md,
          children: [
            AppTextField(
              key: const ValueKey('quick-customer-name'),
              label: 'Nom complet',
              controller: _name,
              isRequired: true,
              autofocus: true,
            ),
            AppTextField(
              key: const ValueKey('quick-customer-phone'),
              label: 'Téléphone',
              controller: _phone,
              keyboardType: TextInputType.phone,
              validator: validatePhone,
            ),
          ],
        ),
      ),
      actions: [
        AppButton(
          label: 'Annuler',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppButton(
          key: const ValueKey('quick-customer-save'),
          label: 'Ajouter',
          onPressed: _submit,
        ),
      ],
    );
  }
}
