import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../database/app_database.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/database_provider.dart';
import '../../../shared/providers/session_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../auth/domain/auth_validators.dart';
import '../../customers/application/customer_summary.dart';

/// Paramètres modifiables. La devise, le fuseau horaire et les identifiants
/// internes ne sont pas modifiables ici.
class SettingsFormPage extends ConsumerStatefulWidget {
  const SettingsFormPage({super.key});

  @override
  ConsumerState<SettingsFormPage> createState() => _SettingsFormPageState();
}

class _SettingsFormPageState extends ConsumerState<SettingsFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _locality = TextEditingController();
  final _reminder = TextEditingController();
  bool _allowNegative = false;
  String? _logoPath;
  bool _initialized = false;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _address, _locality, _reminder]) {
      c.dispose();
    }
    super.dispose();
  }

  void _initialize(ShopSnapshot snapshot) {
    if (_initialized) return;
    _initialized = true;
    final s = snapshot.settings;
    _name.text = s.businessName ?? '';
    _phone.text = s.phone ?? '';
    _email.text = s.contactEmail ?? '';
    _address.text = s.address ?? '';
    _locality.text = s.locality ?? '';
    _reminder.text = '${s.paymentReminderDays}';
    _allowNegative = s.allowNegativeStock;
    _logoPath = s.logoUrl;
  }

  Future<void> _pickLogo() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (picked == null) return;
    final bytes = await picked.length();
    if (bytes > 5 * 1024 * 1024) {
      if (mounted) {
        AppSnackbar.error(
          context,
          'Le logo dépasse la taille maximale de 5 Mo.',
        );
      }
      return;
    }
    final extension = path.extension(picked.path).toLowerCase();
    if (!const {'.jpg', '.jpeg', '.png', '.webp'}.contains(extension)) {
      if (mounted) {
        AppSnackbar.error(context, 'Format accepté : JPG, PNG ou WebP.');
      }
      return;
    }
    final ownerId = ref.read(sessionProvider).ownerId;
    if (ownerId == null) return;
    final directory = await getApplicationDocumentsDirectory();
    final logoDirectory = Directory(
      path.join(directory.path, 'logos', ownerId),
    );
    await logoDirectory.create(recursive: true);
    final safeExtension =
        const {'.jpg', '.jpeg', '.png', '.webp'}.contains(extension)
        ? extension
        : '.jpg';
    final destination = File(
      path.join(logoDirectory.path, 'shop-logo$safeExtension'),
    );
    try {
      await File(picked.path).copy(destination.path);
    } catch (_) {
      if (mounted) {
        AppSnackbar.error(
          context,
          'Le logo n’a pas pu être conservé sur l’appareil.',
        );
      }
      return;
    }
    if (mounted) setState(() => _logoPath = destination.path);
  }

  Future<void> _removeLogo() async {
    final logoPath = _logoPath;
    if (logoPath != null) {
      try {
        final file = File(logoPath);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // La préférence locale sera tout de même effacée lors de l'enregistrement.
      }
    }
    if (mounted) setState(() => _logoPath = null);
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final ownerId = ref.read(sessionProvider).ownerId;
    if (ownerId == null) return;
    String? text(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    setState(() => _saving = true);
    try {
      final database = await ref.read(appDatabaseProvider.future);
      final logoKey = 'shop_logo:$ownerId';
      if (_logoPath == null) {
        await (database.delete(
          database.appPreferences,
        )..where((row) => row.key.equals(logoKey))).go();
      } else {
        await database
            .into(database.appPreferences)
            .insertOnConflictUpdate(
              AppPreferencesCompanion.insert(key: logoKey, value: _logoPath!),
            );
      }

      if (!mounted) return;
      await submitOperation(
        context,
        ref,
        BusinessOperations.updateSettings(
          ownerId: ownerId,
          changes: {
            'business_name': text(_name),
            'phone': text(_phone),
            'contact_email': text(_email),
            'address': text(_address),
            'locality': text(_locality),
            'allow_negative_stock': _allowNegative,
            'payment_reminder_days': int.parse(_reminder.text.trim()),
          },
        ),
        successMessage: 'Paramètres enregistrés localement.',
        thenGo: '/parametres',
      );
    } catch (_) {
      if (mounted) {
        AppSnackbar.error(
          context,
          'Impossible d’enregistrer les paramètres. Réessayez.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        _initialize(snapshot);
        return PageLayout(
          title: 'Modifier les paramètres',
          backTo: '/parametres',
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
                      key: const ValueKey('settings-name'),
                      label: 'Nom de la boutique',
                      controller: _name,
                      isRequired: true,
                    ),
                    AppTextField(
                      key: const ValueKey('settings-phone'),
                      label: 'Téléphone',
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      validator: validatePhone,
                    ),
                    AppTextField(
                      label: 'E-mail de contact',
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? null
                          : AuthValidators.email(v),
                    ),
                    const Text(
                      'Logo de la boutique',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (_logoPath != null && File(_logoPath!).existsSync())
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppSpacing.radius),
                        child: Image.file(
                          File(_logoPath!),
                          height: 120,
                          fit: BoxFit.contain,
                        ),
                      ),
                    Wrap(
                      spacing: AppSpacing.sm,
                      children: [
                        AppButton(
                          key: const ValueKey('settings-logo-import'),
                          label: _logoPath == null ? 'Importer' : 'Remplacer',
                          icon: Icons.image_outlined,
                          variant: AppButtonVariant.secondary,
                          onPressed: _pickLogo,
                        ),
                        if (_logoPath != null)
                          AppButton(
                            key: const ValueKey('settings-logo-remove'),
                            label: 'Supprimer',
                            icon: Icons.delete_outline,
                            variant: AppButtonVariant.text,
                            onPressed: _removeLogo,
                          ),
                      ],
                    ),
                    AppTextField(label: 'Adresse', controller: _address),
                    AppTextField(
                      label: 'Ville ou quartier',
                      controller: _locality,
                    ),
                    AppTextField(
                      key: const ValueKey('settings-reminder'),
                      label: 'Délai de relance des crédits (jours)',
                      controller: _reminder,
                      isRequired: true,
                      keyboardType: TextInputType.number,
                      helper:
                          'Une vente à crédit sans échéance est en retard après ce délai.',
                      validator: (v) {
                        final days = int.tryParse(v?.trim() ?? '');
                        if (days == null) {
                          return 'Saisissez un nombre de jours.';
                        }
                        if (days < 0 || days > 365) {
                          return 'Entre 0 et 365 jours.';
                        }
                        return null;
                      },
                    ),
                    SwitchListTile(
                      key: const ValueKey('settings-negative'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Autoriser le stock négatif'),
                      subtitle: const Text(
                        'Déconseillé : permet de vendre un article non enregistré en stock.',
                      ),
                      value: _allowNegative,
                      onChanged: (value) =>
                          setState(() => _allowNegative = value),
                    ),
                    const Text(
                      'Devise : FCFA (XOF), non modifiable.',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                    AppButton(
                      key: const ValueKey('settings-save'),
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
