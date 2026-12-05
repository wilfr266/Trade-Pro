import 'dart:io';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Bucket privé des fichiers de la boutique (migration initiale).
const productPhotoBucket = 'business-files';

/// Taille maximale acceptée après redimensionnement (le bucket accepte 10 Mo).
const maxPhotoBytes = 5 * 1024 * 1024;

/// Fichiers photo sur la tablette :
/// - `pending_photos/` : photos choisies, en attente d'envoi (supprimées
///   après confirmation serveur) ;
/// - `photo_cache/` : photos déjà envoyées ou téléchargées, pour l'affichage
///   hors ligne.
class PhotoStore {
  PhotoStore(this.root);

  final Directory root;

  Directory get _pending => Directory('${root.path}/pending_photos');
  Directory get _cache => Directory('${root.path}/photo_cache');

  Future<File> savePending(
    String photoId,
    String extension,
    Uint8List bytes,
  ) async {
    await _pending.create(recursive: true);
    final file = File('${_pending.path}/$photoId.$extension');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  File cacheFileFor(String storagePath) =>
      File('${_cache.path}/${storagePath.replaceAll('/', '__')}');

  Future<Uint8List?> readCached(String storagePath) async {
    final file = cacheFileFor(storagePath);
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> writeCache(String storagePath, Uint8List bytes) async {
    await _cache.create(recursive: true);
    await cacheFileFor(storagePath).writeAsBytes(bytes, flush: true);
  }

  /// Efface les photos déjà envoyées ou téléchargées (dossier `photo_cache`
  /// uniquement). Les photos en attente d'envoi (`pending_photos`) sont
  /// conservées : la file en a besoin.
  Future<void> clearCache() async {
    if (await _cache.exists()) await _cache.delete(recursive: true);
  }
}

/// Accès au stockage distant (remplaçable dans les tests).
abstract interface class PhotoRemote {
  /// Envoi idempotent : un nouvel essai remplace le même fichier.
  Future<void> upload(String path, Uint8List bytes, String contentType);

  Future<Uint8List> download(String path);

  Future<void> remove(String path);
}

class SupabasePhotoRemote implements PhotoRemote {
  const SupabasePhotoRemote(this._client);

  final SupabaseClient _client;

  StorageFileApi get _bucket => _client.storage.from(productPhotoBucket);

  @override
  Future<void> upload(String path, Uint8List bytes, String contentType) =>
      _bucket.uploadBinary(
        path,
        bytes,
        fileOptions: FileOptions(contentType: contentType, upsert: true),
      );

  @override
  Future<Uint8List> download(String path) => _bucket.download(path);

  @override
  Future<void> remove(String path) => _bucket.remove([path]);
}

String? photoContentType(String extension) => switch (extension.toLowerCase()) {
  'jpg' || 'jpeg' => 'image/jpeg',
  'png' => 'image/png',
  'webp' => 'image/webp',
  _ => null,
};
