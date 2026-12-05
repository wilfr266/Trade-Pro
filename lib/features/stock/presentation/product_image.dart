import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../shared/providers/photo_providers.dart';

/// Photo d'un produit, avec des états explicites :
/// - photo choisie sur la tablette, pas encore envoyée → fichier local et
///   pastille « en attente » ;
/// - photo envoyée → cache disque, sinon téléchargement authentifié (bucket
///   privé) ; décodée à la taille affichée ;
/// - chargement, photo indisponible (hors ligne / échec) ou produit sans
///   photo → emplacements distincts. Jamais d'image générique présentée comme
///   la vraie photo.
///
/// [size] fixe un carré ; sans [size], la photo remplit son parent.
class ProductImage extends ConsumerWidget {
  const ProductImage({
    required this.path,
    this.localPath,
    this.size = 72,
    this.name,
    this.radius,
    this.showPendingBadge = true,
    super.key,
  });

  /// Remplit l'espace disponible (cartes du catalogue et du sélecteur).
  const ProductImage.fill({
    required this.path,
    this.localPath,
    this.name,
    this.radius,
    this.showPendingBadge = true,
    super.key,
  }) : size = null;

  final String? path;

  /// Photo choisie sur la tablette, pas encore confirmée.
  final String? localPath;
  final double? size;

  /// Nom du produit : initiales affichées quand il n'y a pas de photo.
  final String? name;
  final double? radius;
  final bool showPendingBadge;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final borderRadius = BorderRadius.circular(radius ?? AppSpacing.radius);
    final dpr = MediaQuery.devicePixelRatioOf(context);

    Widget frame(Widget child) {
      final clipped = ClipRRect(borderRadius: borderRadius, child: child);
      final side = size;
      return side == null
          ? SizedBox.expand(child: clipped)
          : SizedBox.square(dimension: side, child: clipped);
    }

    Widget fromFile(File source, {required String label}) => LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : (size ?? 160);
        return Image.file(
          source,
          fit: BoxFit.cover,
          // Décodage à la taille affichée : mémoire et fluidité préservées.
          cacheWidth: (width * dpr).round().clamp(64, 1200),
          semanticLabel: label,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _Placeholder(
            kind: _PlaceholderKind.unavailable,
            name: name,
            size: size,
          ),
        );
      },
    );

    final local = localPath;
    if (local != null) {
      return frame(
        Stack(
          fit: StackFit.expand,
          children: [
            fromFile(
              File(local),
              label: 'Photo du produit (en attente d’envoi)',
            ),
            if (showPendingBadge)
              const Positioned(top: 6, right: 6, child: _PendingDot()),
          ],
        ),
      );
    }

    final remote = path;
    if (remote == null) {
      return frame(
        _Placeholder(kind: _PlaceholderKind.none, name: name, size: size),
      );
    }

    final photo = ref.watch(productPhotoProvider(remote));
    return frame(switch (photo) {
      AsyncData(value: PhotoAvailable(:final file)) => fromFile(
        file,
        label: 'Photo du produit',
      ),
      AsyncData() || AsyncError() => _Placeholder(
        kind: _PlaceholderKind.unavailable,
        name: name,
        size: size,
      ),
      _ => _Placeholder(kind: _PlaceholderKind.loading, name: name, size: size),
    });
  }
}

enum _PlaceholderKind { none, loading, unavailable }

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.kind, this.name, this.size});

  final _PlaceholderKind kind;
  final String? name;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final initials = _initials(name);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side =
            size ??
            (constraints.biggest.shortestSide.isFinite
                ? constraints.biggest.shortestSide
                : 96);
        final icon = side * 0.32;
        final child = switch (kind) {
          _PlaceholderKind.loading => SizedBox.square(
            dimension: (side * 0.22).clamp(14, 28),
            child: const CircularProgressIndicator(strokeWidth: 2),
          ),
          _PlaceholderKind.unavailable => Icon(
            Icons.cloud_off_outlined,
            size: icon.clamp(16, 40),
            color: AppColors.textSubtle,
          ),
          _PlaceholderKind.none when initials != null && side >= 44 => Text(
            initials,
            style: TextStyle(
              fontSize: (side * 0.3).clamp(14, 40),
              fontWeight: FontWeight.w700,
              color: AppColors.navy.withValues(alpha: 0.55),
              letterSpacing: 1,
            ),
          ),
          _PlaceholderKind.none => Icon(
            Icons.image_outlined,
            size: icon.clamp(16, 40),
            color: AppColors.textSubtle,
          ),
        };
        return Semantics(
          label: switch (kind) {
            _PlaceholderKind.loading => 'Chargement de la photo',
            _PlaceholderKind.unavailable => 'Photo indisponible pour le moment',
            _PlaceholderKind.none => 'Produit sans photo',
          },
          child: Container(
            key: ValueKey('photo-${kind.name}'),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.navySoft, AppColors.surfaceMuted],
              ),
            ),
            alignment: Alignment.center,
            child: child,
          ),
        );
      },
    );
  }

  static String? _initials(String? name) {
    final all = (name ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    // Les petits mots (« à », « de ») ne forment pas les initiales.
    final significant = all.where((w) => w.length > 2).toList();
    final words = significant.isEmpty ? all : significant;
    if (words.isEmpty) return null;
    final letters = words.length == 1
        ? words.first.substring(0, words.first.length.clamp(0, 2))
        : '${words[0][0]}${words[1][0]}';
    return letters.toUpperCase();
  }
}

class _PendingDot extends StatelessWidget {
  const _PendingDot();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Photo en attente d’envoi',
      child: Container(
        key: const ValueKey('photo-pending'),
        padding: const EdgeInsets.all(3),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
          boxShadow: AppShadows.card,
        ),
        child: const Icon(
          Icons.schedule,
          size: 14,
          color: AppColors.warningAccent,
        ),
      ),
    );
  }
}
