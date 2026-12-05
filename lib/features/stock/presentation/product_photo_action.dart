import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/photos/photo_store.dart';
import '../../../shared/providers/photo_providers.dart';
import '../../../shared/providers/session_provider.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';

/// Choix, aperçu puis enregistrement d'une photo. Le fichier est conservé
/// sur la tablette et envoyé par la file de synchronisation existante.
Future<void> changeProductPhoto(
  BuildContext context,
  WidgetRef ref,
  Product product,
) async {
  final source = await showModalBottomSheet<PhotoSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('photo-gallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choisir dans la galerie'),
            onTap: () => Navigator.of(context).pop(PhotoSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Prendre une photo'),
            onTap: () => Navigator.of(context).pop(PhotoSource.camera),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;

  final PickedPhoto? picked;
  try {
    picked = await ref.read(photoPickerProvider).pick(source);
  } on PhotoRejected catch (error) {
    if (context.mounted) AppSnackbar.error(context, error.message);
    return;
  } catch (_) {
    if (context.mounted) {
      AppSnackbar.error(context, 'La photo n’a pas pu être ouverte.');
    }
    return;
  }
  if (picked == null || !context.mounted) return;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AppDialog(
      title: 'Utiliser cette photo ?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            child: Image.memory(
              picked!.bytes,
              key: const ValueKey('photo-preview'),
              height: 280,
              fit: BoxFit.contain,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('${(picked.bytes.length / 1024).round()} Ko'),
        ],
      ),
      actions: [
        AppButton(
          label: 'Annuler',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        AppButton(
          key: const ValueKey('photo-confirm'),
          label: 'Utiliser',
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await savePickedPhoto(context, ref, product, picked.bytes, picked.extension);
}

Future<void> savePickedPhoto(
  BuildContext context,
  WidgetRef ref,
  Product product,
  Uint8List bytes,
  String extension,
) async {
  final ownerId = ref.read(sessionProvider).ownerId;
  final contentType = photoContentType(extension);
  if (ownerId == null || contentType == null) return;
  final photoId = const Uuid().v4();
  final String localPath;
  try {
    final store = await ref.read(photoStoreProvider.future);
    localPath = (await store.savePending(photoId, extension, bytes)).path;
  } catch (_) {
    if (context.mounted) {
      AppSnackbar.error(
        context,
        'La photo n’a pas pu être enregistrée sur la tablette.',
      );
    }
    return;
  }
  if (!context.mounted) return;
  await submitOperation(
    context,
    ref,
    BusinessOperations.productPhoto(
      ownerId: ownerId,
      productId: product.id,
      photoId: photoId,
      extension: extension,
      localPath: localPath,
      contentType: contentType,
      previousPath: product.imagePath,
    ),
    successMessage: 'Photo enregistrée sur la tablette.',
  );
}
