import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/models/cached_entity.dart';
import '../repositories/entity_cache_repository.dart';

/// Tables copiées dans le cache local, avec la colonne servant de curseur.
///
/// Les tables modifiables utilisent `updated_at`. Les journaux immuables
/// utilisent `created_at` (et non `occurred_at`, qui peut être antidaté par une
/// opération hors ligne et serait alors manqué par le curseur). Les reçus de
/// synchronisation et le journal d'audit restent uniquement côté serveur.
enum CacheEntityKind {
  profile('profiles', 'updated_at'),
  businessSettings('business_settings', 'updated_at'),
  productCategory('product_categories', 'updated_at'),
  productUnit('product_units', 'updated_at'),
  product('products', 'updated_at'),
  productVariant('product_variants', 'updated_at'),
  stockBalance('stock_balances', 'updated_at'),
  customer('customers', 'updated_at'),
  supplier('suppliers', 'updated_at'),
  purchase('purchases', 'updated_at'),
  purchaseItem('purchase_items', 'updated_at'),
  sale('sales', 'updated_at'),
  saleItem('sale_items', 'updated_at'),
  saleReturn('sale_returns', 'updated_at'),
  saleReturnItem('sale_return_items', 'updated_at'),
  payment('payments', 'updated_at'),
  stockMovement('stock_movements', 'created_at'),
  inventorySession('inventory_sessions', 'updated_at'),
  inventoryItem('inventory_items', 'updated_at'),
  order('orders', 'updated_at'),
  orderItem('order_items', 'updated_at'),
  expenseCategory('expense_categories', 'updated_at'),
  expense('expenses', 'updated_at'),
  orderEvent('v_order_events', 'created_at');

  const CacheEntityKind(this.tableName, this.changedAtColumn);

  final String tableName;
  final String changedAtColumn;

  String get ownerColumn => this == CacheEntityKind.profile ? 'id' : 'owner_id';
}

class RemoteEntityPage {
  const RemoteEntityPage({
    required this.entities,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<CachedEntity> entities;
  final String? nextCursor;
  final bool hasMore;
}

abstract interface class CachePullSource {
  Future<RemoteEntityPage> fetchPage({
    required String ownerId,
    required CacheEntityKind entityKind,
    required String? cursor,
    required int pageSize,
  });
}

class SupabaseCachePullSource implements CachePullSource {
  const SupabaseCachePullSource(this._client);

  final SupabaseClient _client;

  @override
  Future<RemoteEntityPage> fetchPage({
    required String ownerId,
    required CacheEntityKind entityKind,
    required String? cursor,
    required int pageSize,
  }) async {
    var query = _client
        .from(entityKind.tableName)
        .select()
        .eq(entityKind.ownerColumn, ownerId);
    if (cursor != null) {
      final decodedCursor = _decodeCursor(cursor);
      final timestamp = decodedCursor.$1;
      final entityId = decodedCursor.$2;
      query = query.or(
        '${entityKind.changedAtColumn}.gt.$timestamp,'
        'and(${entityKind.changedAtColumn}.eq.$timestamp,id.gt.$entityId)',
      );
    }

    final rows = await query
        .order(entityKind.changedAtColumn, ascending: true)
        .order('id', ascending: true)
        .limit(pageSize);
    final entities = rows
        .map((row) => _toCachedEntity(ownerId, entityKind, row))
        .toList(growable: false);
    final nextCursor = rows.isEmpty
        ? cursor
        : _encodeCursor(entities.last.serverUpdatedAt, entities.last.entityId);
    return RemoteEntityPage(
      entities: entities,
      nextCursor: nextCursor,
      hasMore: rows.length == pageSize,
    );
  }

  CachedEntity _toCachedEntity(
    String ownerId,
    CacheEntityKind entityKind,
    Map<String, dynamic> row,
  ) {
    final id = row['id'];
    final changedAt = row[entityKind.changedAtColumn];
    if (id is! String || changedAt is! String) {
      throw const FormatException(
        'Remote cache row is missing its cursor fields.',
      );
    }

    return CachedEntity(
      ownerId: ownerId,
      entityType: entityKind.name,
      entityId: id,
      serverVersion: changedAt,
      serverUpdatedAt: DateTime.parse(changedAt),
      payload: Map<String, Object?>.from(row),
      isDeleted: row['deleted_at'] != null,
    );
  }

  String _encodeCursor(DateTime changedAt, String entityId) => jsonEncode({
    'changed_at': changedAt.toUtc().toIso8601String(),
    'id': entityId,
  });

  (String, String) _decodeCursor(String cursor) {
    final decoded = jsonDecode(cursor);
    if (decoded is! Map<String, dynamic> ||
        decoded['changed_at'] is! String ||
        decoded['id'] is! String) {
      throw const FormatException('Invalid cache pull cursor.');
    }
    return (decoded['changed_at'] as String, decoded['id'] as String);
  }
}

enum CachePullStatus { completed, conflict }

class CachePullReport {
  const CachePullReport({
    required this.status,
    required this.entityCount,
    this.conflictedEntityId,
  });

  final CachePullStatus status;
  final int entityCount;
  final String? conflictedEntityId;
}

class CachePullService {
  CachePullService({
    required this.cacheRepository,
    required this.pullSource,
    this.pageSize = 200,
  }) {
    if (pageSize < 1 || pageSize > 1000) {
      throw RangeError.range(pageSize, 1, 1000, 'pageSize');
    }
  }

  final EntityCacheRepository cacheRepository;
  final CachePullSource pullSource;
  final int pageSize;
  bool _isPulling = false;

  Future<CachePullReport> pull(
    String ownerId,
    CacheEntityKind entityKind,
  ) async {
    if (_isPulling) {
      return const CachePullReport(
        status: CachePullStatus.conflict,
        entityCount: 0,
      );
    }
    _isPulling = true;
    var entityCount = 0;
    final startedAt = DateTime.now().toUtc();
    try {
      var cursor = await cacheRepository.readCursor(ownerId, entityKind.name);
      while (true) {
        final page = await pullSource.fetchPage(
          ownerId: ownerId,
          entityKind: entityKind,
          cursor: cursor,
          pageSize: pageSize,
        );
        for (final entity in page.entities) {
          final result = await cacheRepository.applyServerEntity(entity);
          if (result == CacheApplyResult.conflict) {
            return CachePullReport(
              status: CachePullStatus.conflict,
              entityCount: entityCount,
              conflictedEntityId: entity.entityId,
            );
          }
          entityCount++;
        }
        if (page.entities.isNotEmpty) {
          await cacheRepository.commitCursor(
            ownerId: ownerId,
            entityType: entityKind.name,
            cursor: page.nextCursor,
            completedAt: DateTime.now().toUtc(),
          );
        }
        cursor = page.nextCursor;
        if (!page.hasMore) {
          await cacheRepository.markPassCompleted(
            ownerId: ownerId,
            entityType: entityKind.name,
            startedAt: startedAt,
          );
          return CachePullReport(
            status: CachePullStatus.completed,
            entityCount: entityCount,
          );
        }
      }
    } finally {
      _isPulling = false;
    }
  }
}
