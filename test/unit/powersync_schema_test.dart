import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/powersync/powersync_schema.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';
import 'package:yaml/yaml.dart';

/// Schéma PostgreSQL réel, extrait des migrations (test/fixtures).
final Map<String, List<({String name, String type})>> _postgres = {
  for (final MapEntry(:key, :value)
      in (jsonDecode(
                File('test/fixtures/postgres_schema.json').readAsStringSync(),
              )
              as Map<String, Object?>)
          .entries)
    key: [
      for (final column in value! as List)
        (
          name: (column as Map)['name'] as String,
          type: column['type'] as String,
        ),
    ],
};

final _streams =
    (loadYaml(File('powersync/sync-streams.yaml').readAsStringSync())
        as YamlMap);

List<String> _queries() => [
  for (final stream in (_streams['streams'] as YamlMap).values)
    for (final query in (stream as YamlMap)['queries'] as YamlList) '$query',
];

String _expectedType(String postgresType) => switch (postgresType) {
  'boolean' || 'smallint' || 'integer' || 'bigint' => 'integer',
  'real' || 'double precision' => 'real',
  _ => 'text',
};

void main() {
  final clientTables = {
    for (final table in powerSyncSchema.tables) table.name: table,
  };

  test(
    'chaque table du schéma client existe dans PostgreSQL avec les mêmes colonnes',
    () {
      for (final table in powerSyncSchema.tables) {
        if (table.localOnly || table.name == 'audit_logs') continue;
        final real = _postgres[table.name];
        expect(real, isNotNull, reason: 'table ${table.name} inconnue');
        final expected = {
          for (final column in real!)
            if (column.name != 'id') column.name: _expectedType(column.type),
        };
        final actual = {
          for (final column in table.columns)
            column.name: column.type.sqlite.toLowerCase(),
        };
        expect(actual, expected, reason: table.name);
      }
    },
  );

  test(
    'aucune requête globale : chaque requête filtre sur le compte connecté',
    () {
      for (final query in _queries()) {
        final filter = query.contains('FROM profiles ')
            ? 'WHERE id = auth.user_id()'
            : 'WHERE owner_id = auth.user_id()';
        expect(query, contains(filter), reason: query);
        expect(query.toUpperCase(), isNot(contains(' OR ')), reason: query);
      }
    },
  );

  test('édition 3, tables des streams = schéma client = publication', () {
    expect((_streams['config'] as YamlMap)['edition'], 3);
    final fromStreams = <String>{
      for (final query in _queries())
        RegExp(r'FROM (\w+)').firstMatch(query)!.group(1)!,
    };
    final synced = {
      for (final table in powerSyncSchema.tables)
        if (!table.localOnly) table.name,
    };
    expect(fromStreams, synced);
    expect({
      for (final tables in powerSyncStreamTables.values) ...tables,
    }, synced);
    expect(
      (_streams['streams'] as YamlMap).keys.toSet(),
      powerSyncStreamTables.keys.toSet(),
    );

    // La publication (02) et la vérification (03) déclarent la même liste.
    for (final script in ['02_publication.sql', '03_verify.sql']) {
      final sql = File('supabase/powersync/$script').readAsStringSync();
      final declared = RegExp(
        r'v_expected text\[\] := array\[([^\]]+)\];',
      ).firstMatch(sql)!.group(1)!;
      expect(
        {
          for (final match in RegExp(r"'(\w+)'").allMatches(declared))
            match.group(1),
        },
        synced,
        reason: script,
      );
    }
  });

  test('order_events : seules les expressions JSON prises en charge', () {
    final audit = _queries().singleWhere((q) => q.contains('FROM audit_logs'));
    // Opérateurs documentés par PowerSync : ->> sur un champ, alias AS.
    final projections = RegExp(
      r"details ->> '(\w+)' AS (\w+)",
    ).allMatches(audit).map((m) => (m.group(1), m.group(2))).toList();
    expect(projections, [
      ('status', 'status'),
      ('refund_amount', 'refund_amount'),
      ('total_amount', 'total_amount'),
    ]);
    // Les valeurs JSON arrivent en texte : colonnes texte côté Flutter.
    final columns = {
      for (final column
          in powerSyncSchema.tables
              .singleWhere((t) => t.name == 'audit_logs')
              .columns)
        column.name: column.type.sqlite.toLowerCase(),
    };
    for (final (_, alias) in projections) {
      expect(columns[alias], 'text', reason: alias);
    }
    // Aucune autre clé de `details` (ex. previous_items) n'est transmise.
    expect(RegExp('details').allMatches(audit).length, 3);
  });

  test('tables techniques et sensibles jamais synchronisées', () {
    for (final table in ['sync_receipts', 'document_sequences', 'suppliers']) {
      expect(clientTables.containsKey(table), isFalse, reason: table);
      expect(
        _queries().any((q) => q.contains('FROM $table ')),
        isFalse,
        reason: table,
      );
    }
  });

  test('historique des commandes : colonnes réelles du journal d’audit', () {
    final audit = _queries().singleWhere((q) => q.contains('FROM audit_logs'));
    final real = {for (final column in _postgres['audit_logs']!) column.name};
    for (final source in [
      'entity_id',
      'action',
      'actor_id',
      'details',
      'created_at',
      'owner_id',
    ]) {
      expect(real, contains(source));
    }
    expect(audit, contains("entity_type = 'order'"));
    expect(audit, contains("action != 'sync.accepted'"));
    final aliases = {
      for (final column in clientTables['audit_logs']!.columns) column.name,
    };
    for (final alias in aliases) {
      expect(audit, contains(alias), reason: alias);
    }
  });

  test('le miroir couvre toutes les tables du cache Drift', () {
    for (final kind in CacheEntityKind.values) {
      final table = kind == CacheEntityKind.orderEvent
          ? 'audit_logs'
          : kind.tableName;
      expect(clientTables.containsKey(table), isTrue, reason: kind.name);
    }
  });

  test(
    'les clés étrangères composites rattachent chaque enfant à son propriétaire',
    () {
      // Les enfants filtrés sur leur propre owner_id ont tous cette colonne.
      for (final table in powerSyncSchema.tables) {
        if (table.localOnly || table.name == 'profiles') continue;
        expect(
          _postgres[table.name]!.map((c) => c.name),
          contains('owner_id'),
          reason: table.name,
        );
      }
      final initial = File(
        'supabase/migrations/20261117000100_initial_schema.sql',
      ).readAsStringSync();
      expect(
        initial,
        contains(
          'foreign key (owner_id, sale_id) references public.sales(owner_id, id)',
        ),
      );
      expect(
        initial,
        contains(
          'foreign key (owner_id, product_id) references public.products(owner_id, id)',
        ),
      );
    },
  );
}
