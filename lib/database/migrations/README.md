# Migrations Drift

Les migrations applicatives sont déclarées par `MigrationStrategy` dans
`lib/database/app_database.dart`; cette base est à la version 6 (v5 : index de la file ; v6 : `sync_metadata.pass_started_at`). Ce dossier
documente le processus et recevra les migrations versionnées si leur séparation
devient nécessaire.

Pour chaque évolution : incrémenter `schemaVersion`, écrire les opérations
`onCreate`/`onUpgrade` adaptées, conserver les données existantes et couvrir la
transition par un test de migration. Générer les fichiers Drift avec
`dart run build_runner build`. Ne pas éditer les `*.g.dart` manuellement.
