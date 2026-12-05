# Plan d'intégration PowerSync (feuille de route)

Statut : **étape « miroir de lecture » réalisée** (voir POWERSYNC.md). Les étapes
suivantes (lecture des écrans, envoi par `uploadData`) restent à valider.
Sources : documentation officielle PowerSync lue le 2026-11-19 (guide Supabase,
installation de la base, Sync Streams, types, cohérence, chemin d'écriture,
checkpoint requests, SDK Flutter, Drift). Les points marqués **À vérifier**
ne sont pas établis par la documentation lue et seront tranchés par la preuve
de concept (étape 1).

## 1. Objectif et décision proposée

Utiliser PowerSync pour **télécharger** les données vers la tablette (le
« rapatriement »), en **conservant** l'écriture par la RPC transactionnelle
`apply_sync_operation`.

| Garde | Remplace | Ne fait pas |
| --- | --- | --- |
| La RPC `apply_sync_operation` (stock, CMP, numéros, idempotence, RLS) | `CachePullService`, `entity_cache`, `sync_metadata.pass_started_at` | Aucune écriture directe dans les tables (`upsert`/`delete` PostgREST) |
| Une seule file d'opérations (la file Drift `sync_queue`, statuts et écran de résolution) | Les curseurs `updated_at` / `created_at` et leur limite connue | Aucun abandon silencieux d'une opération refusée |
| La projection hors ligne `ShopSnapshot` | Le marqueur de rapatriement par type | Aucune clé `service_role` ni mot de passe de réplication dans l'application |

L'exemple « supabase-todolist » ne peut pas être repris tel quel :
1. Son `uploadData` écrit directement dans les tables, ce que nos droits
   interdisent : erreur 42501, et c'est voulu.
2. Sur une erreur 22, 23 ou 42501, il appelle `transaction.complete()`, ce qui
   supprime une vente ou un paiement refusé sans prévenir.

## 2. Ce qu'apporte PowerSync (documenté)

- **Cohérence.** Le client n'applique un point de contrôle que lorsqu'il a
  reçu toutes ses données, pour toutes les tables à la fois : « All tables and
  buckets are in the same checkpoint ».
- **Ordre envois / téléchargements.** « PowerSync never applies a checkpoint
  while local writes are waiting to upload. » Après un envoi, le client
  demande un *write checkpoint*, c'est-à-dire la position de la base à cet
  instant. Il n'applique ensuite la donnée qu'une fois ce point atteint, à
  condition que `uploadData()` ne rende la main qu'après la validation côté
  serveur.
- **Conséquence pour nous.** Si la RPC est appelée *dans* `uploadData()`, la
  donnée téléchargée ensuite contient forcément son effet. Cela remplace notre
  règle `pass_started_at`, avec une garantie globale plutôt que type par type.

## 3. Architecture cible

```text
Saisie ──► file Drift sync_queue (statuts, résolution)        [inchangé]
              │  + signal d'envoi (table PowerSync op_signals)  [nouveau]
              ▼
PowerSync uploadData() ──► SynchronizationService.synchronizePending()
              │                (RPC apply_sync_operation, photos Storage)
              │  complete() seulement après réponse serveur
              ▼
write checkpoint ──► PowerSync télécharge (Sync Streams par owner_id)
              ▼
Base SQLite PowerSync (tables métier en lecture) ──► ShopSnapshot
              + opérations encore projetées (pending, ou synced avant le
                point de contrôle qui les contient)
```

### Pourquoi un « signal » plutôt que de déplacer la file

PowerSync n'appelle `uploadData()` que s'il y a des écritures dans sa file
d'envoi. À chaque opération ajoutée à la file Drift, on insère donc une ligne
`op_signals(id = operation_id)` dans une table PowerSync. `uploadData()`
envoie alors **toute** la file Drift avec le code existant, puis « complète »
les signaux sans rien écrire sur le serveur.

- **Ce que ça garde.** La file, ses statuts (`failed`, `conflict`,
  `discarded`), l'écran Synchronisation et les 136 tests existants.
- **Panne entre les deux écritures.** Au démarrage, les opérations Drift
  `pending` sans signal sont signalées de nouveau ; l'identifiant est stable,
  donc il n'y a pas de doublon.
- **Rejet métier (23514…).** L'opération passe en `failed` dans Drift, puis
  le signal est complété. La file PowerSync n'est pas bloquée et rien n'est
  perdu.
- **Erreur réseau.** L'exception est relancée ; PowerSync réessaie plus tard.

**À vérifier.** La table `op_signals` doit être synchronisée, et non
`localOnly`, pour que ses écritures passent par la file d'envoi. Aucun
stream ne la sélectionne, donc rien n'en est téléchargé.

Variante plus tard, si la preuve de concept la valide : déplacer
`sync_queue` dans la base PowerSync (table `localOnly`) et utiliser Drift
dessus via `drift_sqlite_async`. Ce paquet est encore en bêta, d'où ce
report.

### Règle anti-double application

| Opération | Projetée ? |
| --- | --- |
| `pending` / `processing` | Oui (PowerSync n'avance pas de point de contrôle pendant ce temps) |
| `synced` | Oui jusqu'au premier point de contrôle appliqué **après** sa confirmation, puis non |
| `failed` / `conflict` / `discarded` | Non (inchangé) |

**À vérifier.** Pour savoir qu'un point de contrôle a été appliqué, deux
pistes :
- `SyncStatus` : champs `downloading`, `hasSynced` et un horodatage de
  dernière synchronisation, dont le nom exact n'est pas confirmé ;
- l'API alpha `requestCheckpoint()` / `waitForSync()` (service ≥ 1.24,
  `powersync` ≥ 2.4).

La preuve de concept choisira la piste la plus fiable.

## 4. Configuration Supabase (côté propriétaire du projet)

À exécuter dans le SQL Editor. Le mot de passe du rôle ne doit **jamais**
être mis dans le dépôt ni dans l'application.

```sql
-- Rôle de réplication (mot de passe fort, conservé hors du dépôt)
CREATE ROLE powersync_role WITH REPLICATION BYPASSRLS LOGIN PASSWORD '<secret>';

-- Lecture limitée aux tables synchronisées
GRANT SELECT ON public.business_settings, public.product_categories,
  public.products, public.product_variants, public.stock_balances,
  public.stock_movements, public.customers, public.purchases,
  public.purchase_items, public.sales, public.sale_items, public.sale_returns,
  public.sale_return_items, public.payments, public.inventory_sessions,
  public.inventory_items, public.orders, public.order_items,
  public.expense_categories, public.expenses, public.audit_logs,
  public.op_signals
  TO powersync_role;

-- Publication obligatoirement nommée « powersync », limitée aux mêmes tables
CREATE PUBLICATION powersync FOR TABLE <même liste>;
```

Ces deux instructions feront l'objet d'une migration versionnée, sans la
création du rôle : `supabase/migrations/2026xxxx_powersync_publication.sql`.
Elle créera aussi la table `op_signals`, avec RLS par propriétaire et
écriture réservée au propriétaire.

- La réplication logique est active par défaut sur Supabase ; aucune action
  n'est nécessaire.
- Connexion de l'instance : **Direct** (pas le pooler),
  `db.<project-ref>.supabase.co:5432`, SSL `verify-full`. **À vérifier** :
  compatibilité IPv4/IPv6 entre l'instance PowerSync et la connexion directe
  Supabase (non traitée par la documentation lue).
- Le journal d'audit (`audit_logs`) entre dans la publication : son volume est
  faible pour une boutique.

## 5. Configuration PowerSync (tableau de bord de l'instance)

- **Client Auth** : « Use Supabase Auth ». Le projet utilise des clés de
  signature JWT ; laisser vide le secret JWT « legacy ».
- **Sync Streams** (format actuel ; les Sync Rules sont dépréciées), édition 3.
  Une requête par table, toujours filtrée sur le propriétaire :

```yaml
config:
  edition: 3
streams:
  shop:
    auto_subscribe: true
    queries:
      - SELECT * FROM business_settings WHERE owner_id = auth.user_id()
      - SELECT * FROM products WHERE owner_id = auth.user_id()
      - SELECT * FROM product_variants WHERE owner_id = auth.user_id()
      - SELECT * FROM stock_balances WHERE owner_id = auth.user_id()
      - SELECT * FROM stock_movements WHERE owner_id = auth.user_id()
      - SELECT * FROM sales WHERE owner_id = auth.user_id()
      - SELECT * FROM sale_items WHERE owner_id = auth.user_id()
      # … une ligne par table de la publication (hors op_signals)
      - SELECT id, owner_id, entity_id AS order_id, action, actor_id,
          details ->> 'status' AS status,
          details ->> 'refund_amount' AS refund_amount,
          created_at
        FROM audit_logs
        WHERE owner_id = auth.user_id() AND entity_type = 'order'
          AND action != 'sync.accepted' AND action != 'sync.conflict'
```

Contraintes documentées dont le plan tient compte :
- **Une colonne `id` de type texte est obligatoire.** `business_settings` et
  `stock_balances` ont une colonne `id` unique (migration 1), à
  sélectionner. Les clés composites ne sont pas prises en charge.
- **Les vues PostgreSQL ne sont pas mentionnées.** La vue `v_order_events`
  est donc remplacée par la requête directe sur `audit_logs` ci-dessus.
- **Pas d'agrégation, de tri ni de `LIMIT`.** Les calculs restent côté
  tablette, comme aujourd'hui.
- **Le filtre `owner_id = auth.user_id()` est la seule barrière.**
  `powersync_role` contourne la RLS : ce filtre sera contrôlé par un test.

## 6. Modifications de l'application

| Zone | Changement |
| --- | --- |
| `pubspec.yaml` | Ajouter `powersync` (version exacte fixée à l'étape 1). |
| Configuration | `POWERSYNC_URL` dans `supabase.env.json` (adresse de l'instance, non secrète). Si elle est absente, l'application garde le rapatriement actuel. |
| `lib/core/powersync/` | Schéma client (une `Table` par table synchronisée, colonnes `text`/`integer`/`real`) ; ouverture de la base ; connecteur `fetchCredentials` (jeton Supabase) / `invalidateCredentials` (rafraîchissement) / `uploadData` (§3). |
| Types | `numeric` arrive en texte (déjà géré par `parseNum`). Les booléens arrivent en `1`/`0` : `parseBool` acceptera ces valeurs. `timestamptz` arrive au format `YYYY-MM-DD hh:mm:ss.sssZ`, lisible par `DateTime.tryParse` (test à ajouter). |
| `DriftShopRepository` | Lire les tables PowerSync (via `db.watch`) au lieu d'`entity_cache` ; même structure de lignes pour `ShopSnapshot.build`. |
| `ShopSnapshot` | Remplacer la règle `pass_started_at` par la règle du §3. |
| `SynchronizationService` | N'est plus déclenché par le réseau ni par un minuteur, mais par `uploadData`. Rapatriement supprimé. Indicateur alimenté par le `SyncStatus` de PowerSync. |
| Déconnexion | `db.disconnect()` sans effacer la file non envoyée (comportement actuel conservé). `disconnectAndClear()` seulement sur demande explicite, et jamais s'il reste des opérations non envoyées. |
| Supprimés après bascule | `CachePullService`, `EntityCacheDao`, tables Drift `entity_cache` / `sync_metadata` (migration Drift v7, après une version de transition). |

## 7. Étapes et critères de validation

1. **Preuve de concept** (branche dédiée, projet Supabase de test) :
   - réplication, streams et authentification fonctionnels ;
   - envoi d'une vente par `uploadData` + RPC ;
   - vérification qu'aucune double sortie de stock n'apparaît entre la
     confirmation et le point de contrôle ;
   - choix de la piste « point de contrôle appliqué » ;
   - réponse aux points « À vérifier ».
2. **Migration SQL** : publication, droits, `op_signals`. Tests sur base
   locale jetable, publication comprise.
3. **Lecture par PowerSync** en parallèle de l'ancien rapatriement
   (comparaison des vues), puis bascule.
4. **Envoi par `uploadData`**, signaux et reprise après coupure.
5. **Retrait de l'ancien rapatriement**, migration Drift et nettoyage.
6. **Validation** :
   - les 136 tests existants passent ;
   - nouveaux tests : connecteur (rejet → `failed`, réseau → nouvel essai,
     aucun abandon silencieux), conversion des types, anti-double
     application, déconnexion ;
   - test RLS des streams : un compte B ne reçoit rien de A ;
   - parcours complet sur tablette en mode avion.

## 8. Risques

| Risque | Parade |
| --- | --- |
| `powersync_role` contourne la RLS | Filtre `owner_id` sur chaque requête de stream ; test avec deux comptes ; publication limitée |
| Connexion directe Supabase (IPv6) | Vérifié en preuve de concept ; repli possible sur l'option IPv4 de Supabase |
| `drift_sqlite_async` en bêta | Non utilisé dans la cible proposée (deux bases SQLite distinctes) |
| Checkpoint requests en alpha | Facultatif ; repli sur `SyncStatus` |
| Deux bases locales (Drift + PowerSync) | La file reste dans Drift ; signaux rejoués au démarrage ; rien n'est perdu |
| Coût et plan PowerSync | À vérifier selon le volume (une boutique : faible) |

## 9. Décisions attendues du propriétaire

1. Valider l'approche hybride (§1) plutôt que l'exemple tel quel.
2. Fournir un projet Supabase de **test** pour la preuve de concept, ou
   accepter que l'étape 1 se fasse sur le projet réel, en lecture et
   publication seulement.
3. Créer `powersync_role` et connecter l'instance dans le tableau de bord
   PowerSync. Ces actions demandent vos accès ; le mot de passe reste chez
   vous.
