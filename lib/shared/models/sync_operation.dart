import 'dart:convert';

enum SyncQueueStatus {
  pending,
  processing,
  synced,
  failed,
  conflict,

  /// Opération rejetée ou en conflit que le propriétaire a choisi d'abandonner.
  /// Elle reste dans la file pour la traçabilité mais n'est plus projetée.
  discarded,
}

class SyncOperation {
  const SyncOperation({
    required this.ownerId,
    required this.operationId,
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.payload,
    required this.status,
    required this.attempts,
    required this.clientUpdatedAt,
    required this.createdAt,
    required this.updatedAt,
    this.lastError,
    this.serverVersion,
    this.syncedAt,
  });

  factory SyncOperation.fromFields({
    String? ownerId,
    required String operationId,
    required String entityType,
    required String entityId,
    required String operationType,
    required String payload,
    required String status,
    required int attempts,
    required DateTime clientUpdatedAt,
    required DateTime createdAt,
    required DateTime updatedAt,
    String? lastError,
    String? serverVersion,
    DateTime? syncedAt,
  }) {
    final decodedPayload = jsonDecode(payload);
    if (decodedPayload is! Map<String, dynamic>) {
      throw const FormatException('Sync payload must be a JSON object.');
    }

    return SyncOperation(
      ownerId: ownerId,
      operationId: operationId,
      entityType: entityType,
      entityId: entityId,
      operationType: operationType,
      payload: Map<String, Object?>.from(decodedPayload),
      status: SyncQueueStatus.values.byName(status),
      attempts: attempts,
      clientUpdatedAt: clientUpdatedAt,
      createdAt: createdAt,
      updatedAt: updatedAt,
      lastError: lastError,
      serverVersion: serverVersion,
      syncedAt: syncedAt,
    );
  }

  final String? ownerId;
  final String operationId;
  final String entityType;
  final String entityId;
  final String operationType;
  final Map<String, Object?> payload;
  final SyncQueueStatus status;
  final int attempts;
  final DateTime clientUpdatedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? lastError;
  final String? serverVersion;
  final DateTime? syncedAt;
}
