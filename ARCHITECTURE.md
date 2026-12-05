# Architecture

## Principes

- Supabase PostgreSQL est la source centrale et l’autorité des données métier.
- L’interface et la file Drift restent utilisables hors ligne; les opérations
  attendent une confirmation explicite du serveur avant d’être marquées
  synchronisées.
- Organisation par fonctionnalité; la logique métier appartient à `domain`, les
  adaptateurs et sources de données à `data`, et l’interface à `presentation`.
- Drift ne contient que les préférences locales, les caches futurs et la file
  d’opérations; il n’est pas la source centrale des données métier.
- Riverpod fournit les dépendances et états; GoRouter déclare la navigation.
- Les abstractions sont ajoutées avec les premiers usages métier, pas à vide.

## Structure réalisée

```text
lib/
  main.dart
  bootstrap.dart
  core/
    config/          # Variables compile-time Supabase
    constants/       # Identifiants, devise et environnement
    errors/          # Capture globale des erreurs
    supabase/        # Initialisation, client et stockage Auth sécurisé
    theme/           # Palette, espacements et thème Material
    utils/           # Formatage XOF
    widgets/         # États vides, chargement et erreur
  database/
    tables/          # Préférences locales et file de synchronisation
    daos/            # Accès Drift à la queue
    app_database.dart
    migrations/      # Conventions de migration
  shared/
    models/          # Opérations à synchroniser
    providers/       # Dépendances partagées
    services/        # Auth, connectivité et orchestration sync
  features/
    customers/domain/  # Liens d'appel et de relance WhatsApp
    dashboard/presentation/
    orders/domain/     # Classement des commandes
    reports/domain/    # Calculs financiers et périodes
    stock/domain/      # CMP, sorties, pointage
  routing/
  shared/
    sync/              # Catalogue typé des opérations métier hors ligne
supabase/
  migrations/          # Évolutions PostgreSQL versionnées
  tests/               # Stub Supabase + tests SQL sur base locale jetable
```

Les couches `data` et `presentation` des fonctionnalités seront créées avec
leurs écrans (Tome 3). Les dossiers sans contenu ne sont pas précréés.

## Flux de démarrage

`main.dart` ouvre une zone protégée puis appelle `bootstrap()`. Celui-ci attache
les gestionnaires d’erreurs, initialise Supabase lorsque les deux variables de
compilation sont présentes, puis lance `ProviderScope` et `StockApp`. Les
sessions et le code PKCE sont conservés avec `flutter_secure_storage`.

## Dépendances

Les fournisseurs de données sont injectés avec Riverpod. `appDatabaseProvider`
ouvre une base locale persistante; `synchronizationServiceProvider` construit le
worker avec la connectivité et le client Supabase. L’opération passe par un
contrat RPC transactionnel avec UUID stable. Le DAO persiste le statut
`inProgress` avant l’appel, reprend ces statuts au redémarrage, ne marque
`synced` qu’après un reçu serveur concordant et conserve les conflits sans
écraser le payload local.

Le client RPC vise `apply_sync_operation`, implémentée par la migration
`20261119000100`. Les écrans construisent leurs opérations avec
`BusinessOperations` (UUID générés sur l'appareil), les placent dans la file via
`enqueueOperation`, puis le worker les envoie au retour du réseau. Les lectures
hors ligne viennent du cache `entity_cache` ; les synthèses en ligne viennent des
vues et de `financial_summary`. Les règles pures de `features/*/domain`
reproduisent les calculs serveur pour l'affichage hors ligne ; le serveur reste
la référence.

## Conventions

- Noms Dart en `lower_snake_case`; types en `UpperCamelCase`.
- Les valeurs d’environnement non secrètes passent par `--dart-define=APP_ENV=...`.
- Les sources générées `*.g.dart` sont produites par `build_runner` et ne sont
  pas éditées manuellement.
- Toute nouvelle persistance doit être migrée et testée avant d’être utilisée.

## Interface (Tome 3)

```text
lib/
  routing/          # appRouterProvider (redirection par session), AppShell, rubriques
  core/widgets/     # Composants du design system
  shared/
    data/shop_snapshot.dart      # Vue locale : cache serveur + projection de la file
    repositories/shop_repository.dart  # Lecture (flux) et écriture (file Drift)
    providers/      # session, shopSnapshot, operationGateway, syncStatus, clock
    widgets/        # PageLayout, indicateurs de synchronisation, soumission
  features/<module>/
    application/    # Correspondance vue locale → calculs du Tome 2 (sans règle nouvelle)
    domain/         # Règles pures (Tome 2)
    presentation/   # Écrans
```

### Flux de données

1. **Lecture** : `DriftShopRepository.watch()` reconstruit un `ShopSnapshot` à
   chaque modification du cache, de la file ou des marqueurs de rapatriement.
   `shopSnapshotProvider` l'expose aux écrans.
2. **Calculs** : les écrans n'additionnent rien. `features/*/application`
   transmet la vue aux fonctions du Tome 2 (`FinancialCalculator`,
   `StockPosition`, `classifyOrder`, `isProductLowStock`).
3. **Écriture** : `BusinessOperations` construit l'opération (UUID générés sur
   la tablette), `operationGatewayProvider` la place dans l'unique file Drift
   (`sync_queue`) et demande une synchronisation. Aucun appel Supabase dans les
   widgets ; aucune modification directe du cache.

### Projection hors ligne (correction du Tome 2)

`ShopSnapshot.build` applique aux données du cache l'effet des opérations
locales : ventes, entrées, sorties, pointages, produits, clients, dépenses,
paiements, commandes. Une vente hors ligne diminue donc immédiatement le stock
affiché ; une entrée l'augmente et recalcule le CMP local.

Règle anti-double application : une opération confirmée par le serveur reste
projetée jusqu'à ce qu'un rapatriement **complet** du type concerné ait
**commencé après** sa confirmation (`sync_metadata.pass_started_at` >
`sync_queue.synced_at`). La règle s'applique effet par effet (stock, vente,
paiement…) : un rapatriement partiel ne provoque ni trou ni doublon. Les
opérations `failed`, `conflict` ou `discarded` ne sont jamais projetées.

`SynchronizationService.synchronizeAll` enchaîne rapatriement, envoi, puis
nouveau rapatriement si des opérations ont été confirmées, et publie son
activité (`activityChanges`) pour l'indicateur. Une demande reçue pendant une
passe en relance une à la fin.

### Session et navigation

`sessionProvider` dérive l'état (non configuré, déconnecté, connecté) du client
Supabase ; le routeur redirige vers `/configuration`, `/connexion` ou le shell.
Les écrans sont des routes de `ShellRoute` (sans transition) : la navigation
reste visible sur les formulaires.

## Modules métier (Tome 4)

| Module | Écrans | Opérations | Calculs (application) |
| --- | --- | --- | --- |
| Ventes | `/ventes`, `/ventes/:id`, `/ventes/nouvelle` | `sale.post`, `payment.record`, `sale.cancel` | `sale_rows.dart` |
| Commandes | `/commandes`, `/commandes/nouvelle`, `/commandes/:id` | `order.upsert`, `order.set_status`, `order.deliver`, `order.cancel`, `payment.record` | `order_rows.dart` |
| Clients | `/clients`, `/clients/nouveau`, `/clients/:id`, `/clients/:id/modifier` | `customer.upsert`, `customer.payment` | `customer_summary.dart` |
| Produits | `/stock/:id/modifier`, photo depuis la fiche | `product.upsert`, `product.photo` | `stock_catalog.dart` |
| Paramètres | `/parametres/modifier` | `settings.update` | — |
| Compte | `/connexion`, `/inscription`, `/mot-de-passe-oublie`, `/mot-de-passe/nouveau` | Supabase Auth | `auth_validators.dart` |

Composants partagés ajoutés : `CartEditor` (articles d'une vente ou d'une
commande), `showPaymentDialog` (encaissement daté et plafonné),
`showQuickCustomerDialog` (client créé à la volée, doublon signalé).

Photos : `PhotoStore` (fichiers en attente et cache), `PhotoUploadExecutor`
(décorateur de l'exécuteur RPC, sans seconde file). Voir PHOTOS.md.

Authentification : `AuthActions` (interface) implémentée par `AuthService`.
`sessionProvider` distingue `signedOut`, `signedIn` et `passwordRecovery`
(ouverture par le lien de réinitialisation) ; le routeur redirige en
conséquence. Voir SYNCHRONISATION.md pour les règles de la file.
