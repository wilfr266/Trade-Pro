enum CacheApplyResult { inserted, updated, unchanged, ignoredOlder, conflict }

class CachedEntity {
  const CachedEntity({
    required this.ownerId,
    required this.entityType,
    required this.entityId,
    required this.serverVersion,
    required this.serverUpdatedAt,
    required this.payload,
    this.isDeleted = false,
  });

  final String ownerId;
  final String entityType;
  final String entityId;
  final String serverVersion;
  final DateTime serverUpdatedAt;
  final Map<String, Object?> payload;
  final bool isDeleted;
}
