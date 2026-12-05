import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/app_feedback.dart';
import '../providers/shop_providers.dart';
import '../sync/business_operations.dart';

/// Enregistre une opération dans la file locale puis informe l'utilisateur.
/// Le message ne prétend jamais que le serveur a confirmé l'opération.
Future<bool> submitOperation(
  BuildContext context,
  WidgetRef ref,
  PendingOperation operation, {
  required String successMessage,
  String? thenGo,
}) async {
  try {
    await ref.read(operationGatewayProvider).submit(operation);
  } catch (_) {
    if (context.mounted) {
      AppSnackbar.error(
        context,
        'L’opération n’a pas pu être enregistrée sur la tablette. Réessayez.',
      );
    }
    return false;
  }
  if (!context.mounted) return true;
  AppSnackbar.show(
    context,
    '$successMessage Envoi au serveur dès que possible.',
  );
  if (thenGo != null) context.go(thenGo);
  return true;
}
