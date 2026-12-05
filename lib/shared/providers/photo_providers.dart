import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../photos/photo_store.dart';
import 'connectivity_service_provider.dart';
import 'session_provider.dart';

final photoStoreProvider = FutureProvider<PhotoStore>((ref) async {
  final directory = await getApplicationSupportDirectory();
  return PhotoStore(directory);
});

final photoRemoteProvider = Provider<PhotoRemote?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return client == null ? null : SupabasePhotoRemote(client);
});

/// État d'une photo déjà envoyée (chemin Storage connu).
sealed class ProductPhotoFile {
  const ProductPhotoFile();
}

/// Photo disponible sur la tablette (cache disque `photo_cache`).
class PhotoAvailable extends ProductPhotoFile {
  const PhotoAvailable(this.file);

  final File file;
}

/// Photo non récupérable pour l'instant (hors ligne, erreur serveur ou sans
/// session) : un nouvel essai a lieu au retour du réseau.
class PhotoUnavailable extends ProductPhotoFile {
  const PhotoUnavailable();
}

/// Photo envoyée : cache disque d'abord (aucun téléchargement répété), sinon
/// téléchargement authentifié puis mise en cache. Le fichier, et non ses
/// octets, est renvoyé : l'image est décodée à la taille affichée par le
/// cache d'images de Flutter. Libéré quand plus aucun écran ne l'affiche.
final productPhotoProvider = FutureProvider.autoDispose
    .family<ProductPhotoFile, String>((ref, storagePath) async {
      // Isolation : seul le dossier du compte connecté est lu, sur disque
      // comme sur le serveur (dont la politique Storage refuse déjà le reste).
      final ownerId = ref.watch(sessionProvider).ownerId;
      if (!isOwnPhotoPath(storagePath, ownerId)) {
        return const PhotoUnavailable();
      }
      final store = await ref.watch(photoStoreProvider.future);
      final cached = store.cacheFileFor(storagePath);
      if (await cached.exists()) {
        ref.keepAlive();
        return PhotoAvailable(cached);
      }
      final remote = ref.watch(photoRemoteProvider);
      if (remote != null) {
        try {
          final bytes = await remote.download(storagePath);
          await store.writeCache(storagePath, bytes);
          ref.keepAlive();
          return PhotoAvailable(store.cacheFileFor(storagePath));
        } catch (_) {
          // Échec : on réessaiera au retour du réseau (ci-dessous).
        }
      }
      final subscription = ref
          .watch(connectivityServiceProvider)
          .availabilityChanges
          .where((online) => online)
          .listen((_) => ref.invalidateSelf());
      ref.onDispose(subscription.cancel);
      return const PhotoUnavailable();
    });

/// Un chemin Storage appartient au compte quand il commence par son
/// identifiant (`<owner_id>/products/...`, règle du bucket).
bool isOwnPhotoPath(String storagePath, String? ownerId) =>
    ownerId != null &&
    ownerId.isNotEmpty &&
    storagePath.startsWith('$ownerId/') &&
    !storagePath.contains('..');

class PickedPhoto {
  const PickedPhoto({required this.bytes, required this.extension});

  final Uint8List bytes;
  final String extension;
}

class PhotoRejected implements Exception {
  const PhotoRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

enum PhotoSource { gallery, camera }

abstract interface class PhotoPicker {
  /// `null` si l'utilisateur annule ; [PhotoRejected] si le fichier ne convient pas.
  Future<PickedPhoto?> pick(PhotoSource source);
}

/// Sélection par `image_picker` : redimensionnée à 1 600 px et compressée.
class DevicePhotoPicker implements PhotoPicker {
  DevicePhotoPicker([ImagePicker? picker]) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<PickedPhoto?> pick(PhotoSource source) async {
    final file = await _picker.pickImage(
      source: source == PhotoSource.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (file == null) return null;
    final name = file.name.toLowerCase();
    final extension = name.contains('.') ? name.split('.').last : 'jpg';
    return validatePhoto(await File(file.path).readAsBytes(), extension);
  }
}

PickedPhoto validatePhoto(Uint8List bytes, String extension) {
  final lower = extension.toLowerCase();
  final normalized = lower == 'jpeg' ? 'jpg' : lower;
  if (photoContentType(normalized) == null) {
    throw const PhotoRejected('Format non pris en charge (JPEG, PNG ou WebP).');
  }
  if (bytes.isEmpty) throw const PhotoRejected('Image vide.');
  if (bytes.length > maxPhotoBytes) {
    throw const PhotoRejected('Image trop volumineuse (5 Mo au maximum).');
  }
  return PickedPhoto(bytes: bytes, extension: normalized);
}

final photoPickerProvider = Provider<PhotoPicker>((ref) => DevicePhotoPicker());
