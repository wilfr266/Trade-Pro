# PowerSync — intégration additive (miroir de lecture)

Statut : **intégré, désactivé par défaut, audité. Non activé.** Sans
`POWERSYNC_URL`, l'application fonctionne exactement comme avant. Rien n'a été
supprimé ni remplacé : Drift, la file `sync_queue`, `SynchronizationService`,
`apply_sync_operation`, les migrations et les tables sont intacts. Aucun script
n'a été exécuté sur Supabase.

## 1. Rôle de chaque mécanisme

| | Drift + file + RPC (existant) | PowerSync (ajouté) |
| --- | --- | --- |
| Fichier local | `gestion_stock.sqlite` | `powersync_mirror.db` (distinct) |
| Écritures métier | **Seul responsable** : file `sync_queue` → `apply_sync_operation` | **Aucune** |
| Téléchargement | Rapatriement `CachePullService` → `entity_cache` | Sync Streams → tables du miroir |
| Lu par les écrans | **Oui** (`ShopSnapshot`) | Non (diagnostic uniquement) |
| Conflits, rejets, résolution | Oui (inchangé) | Sans objet (lecture seule) |
| Photos (Storage) | Oui (`product.photo` dans la file) | Non |

Garanties de coexistence :
- **Une seule file d'envoi** (Drift). L'application n'écrit jamais dans les
  tables PowerSync. Une écriture locale inattendue serait une erreur de
  programmation : elle est écartée sans être envoyée, puis comptée et
  journalisée, sans aucune donnée.
- **Aucune donnée écrite par deux moteurs** : les deux bases sont distinctes,
  et le miroir n'est lu par aucun écran.
- **Aucune opération synchronisée deux fois** : PowerSync n'envoie rien.

## 2. Flux de données

```text
                 ┌──────────────── Supabase PostgreSQL ────────────────┐
 Saisie ─► file Drift ─► apply_sync_operation (RPC, transaction, RLS)  │
   ▲                                │                                  │
   │                                ├─► PostgREST ─► CachePullService ─► entity_cache ─► ShopSnapshot ─► écrans
   │                                │                                  │
   │                                └─► réplication logique (publication « powersync »)
   │                                         ─► service PowerSync (Sync Streams, filtre owner_id)
   │                                         ─► powersync_mirror.db ─► diagnostic (comparaison)
   └── projection hors ligne des opérations en attente (inchangée)
```

## 3. Composants ajoutés (`lib/core/powersync/`)

| Fichier | Rôle |
| --- | --- |
| `powersync_config.dart` | `POWERSYNC_URL` (build) ; actif seulement avec une adresse https. |
| `powersync_schema.dart` | Schéma client généré depuis le schéma PostgreSQL réel (23 tables + `mirror_owner` local). |
| `powersync_connector.dart` | Jeton JWT de la session Supabase ; rafraîchissement sur refus ; aucun envoi. |
| `powersync_mirror.dart` | Base, connexion, déconnexion, vidage au changement de compte, comptages. |
| `powersync_diagnostics.dart` | Journal borné sans jeton ni donnée métier. |
| `lib/shared/providers/powersync_providers.dart` | Ouverture conditionnelle, statut, comparaison miroir / cache Drift. |
| `lib/features/sync/presentation/powersync_diagnostics_card.dart` | Carte « Miroir PowerSync » dans Paramètres → Synchronisation (si activé). |

## 4. Sync Streams (`powersync/sync-streams.yaml`, édition 3)

| Stream | Tables | Filtre |
| --- | --- | --- |
| `shop_profile` | `profiles`, `business_settings` | `id` / `owner_id = auth.user_id()` |
| `catalogue` | `product_categories`, `products`, `product_variants` | `owner_id = auth.user_id()` |
| `stock` | `stock_balances`, `stock_movements`, `inventory_sessions`, `inventory_items`, `purchases`, `purchase_items` | idem |
| `sales` | `sales`, `sale_items`, `sale_returns`, `sale_return_items`, `payments` | idem |
| `orders` | `orders`, `order_items` | idem |
| `customers` | `customers` | idem |
| `expenses` | `expense_categories`, `expenses` | idem |
| `order_events` | `audit_logs` (colonnes choisies) | idem + `entity_type = 'order'`, hors `sync.*` |

- **Les relations parent-enfant n'exigent aucune jointure.** Chaque table
  enfant porte son propre `owner_id`. Les clés étrangères composites
  `(owner_id, parent_id) → parent(owner_id, id)` des migrations l'obligent à
  valoir celui du parent. Le test 40 vérifie, pour les deux comptes, que
  chaque enfant reçu a son parent dans le même miroir (13 relations).
- **`order_events`** : les expressions `details ->> 'status' | 'refund_amount'
  | 'total_amount'` et les alias `AS` sont des opérations documentées par
  PowerSync.
  - Les valeurs arrivent en texte, comme le déclarent les colonnes du schéma
    Flutter.
  - Les montants transmis sont numériques ou vides, et le changement de statut
    arrive bien.
  - Aucune autre clé de `details` n'est transmise : `previous_items` est exclu.
- **Clés primaires** : 20 tables ont `id` comme clé primaire. Pour
  `business_settings` et `stock_balances`, `id` est unique et non nul (voir
  §5).
- **Tables exclues** : `sync_receipts`, `document_sequences`, `suppliers`,
  `product_units`, `stock_locations`.

## 5. Identité de réplication : analyse

| Table | Clé primaire réelle | `id` | Ce que PostgreSQL transmet sur suppression |
| --- | --- | --- | --- |
| `business_settings` | `owner_id` | unique, non nul | **DEFAULT** : `owner_id` seul, sans `id` (mesuré). **FULL** : ligne complète, `id` compris. |
| `stock_balances` | `(owner_id, location_id, variant_id)` | unique, non nul | **DEFAULT** : clé composite seule, sans `id` (mesuré). **FULL** : ligne complète. |

**Conclusion** : la documentation PowerSync ne dit pas comment il retrouve la
ligne à supprimer quand la clé primaire n'est pas `id`. Avec l'identité par
défaut, l'`id` de la ligne supprimée n'est **pas** transmis. C'est démontré
par décodage logique (`test_decoding`, test 40). `FULL` est donc retenu par
prudence : il garantit que l'`id` figure dans chaque mise à jour et chaque
suppression.

- **Clés métier inchangées.** Elles ne sont pas modifiées : ce serait une
  migration de schéma risquée et non nécessaire.
- **L'`id` d'une ligne ne change jamais.** Aucune fonction ne le modifie
  (vérifié dans le catalogue). Une mise à jour transmet le même `id` avant et
  après (mesuré).
- **Coût de `FULL`** : le journal reçoit l'ancienne ligne à chaque mise à jour.
  C'est négligeable ici : lignes courtes, une boutique.
- **Changer l'identité après la connexion** de PowerSync entraîne une
  re-réplication complète de la table. L'étape 2 doit donc précéder la
  connexion de l'instance.
- **Option plus légère non retenue** : `USING INDEX` sur l'index unique
  d'`id` (`stock_balances_id_key`, `business_settings_id_key`). Sa prise en
  charge par PowerSync n'est pas documentée.

## 6. Sécurité (vérifiée par tests)

- **Authentification** : PowerSync valide le JWT de la session Supabase
  (« Use Supabase Auth »). Aucune clé `service_role` ni aucun mot de passe de
  réplication n'est embarqué.
- **Rôle `powersync_role`** :
  - LOGIN, REPLICATION et BYPASSRLS uniquement ; ni SUPERUSER, ni CREATEROLE,
    ni CREATEDB, ni NOINHERIT levé ;
  - membre d'aucun rôle ;
  - lecture seule sur les 23 tables ;
  - aucun droit d'écriture, de TRUNCATE ni de RPC (`apply_sync_operation`,
    `post_stock_movement`) ;
  - pas d'accès aux reçus de synchronisation.
- **Isolation** : `powersync_role` contourne la RLS, d'où le contrôle
  systématique. Le test 40 exécute les 23 requêtes du YAML déployé, telles
  quelles, sous `powersync_role` pour deux comptes.
  - Aucune ligne étrangère n'est renvoyée.
  - Le résultat est identique à ce que chaque compte voit avec la RLS.
  - Le résultat n'est jamais vide pour les tables clés.
- **Changement d'utilisateur sur la tablette** : le miroir est vidé avant la
  connexion du nouveau compte (test sur base PowerSync réelle).
- **Publication** : exactement les 23 tables, sans filtre de lignes ni liste
  de colonnes, avec INSERT, UPDATE, DELETE et TRUNCATE publiés.

## 7. Scripts (`supabase/powersync/`, jamais dans `migrations/`)

Chaque script est un bloc unique et atomique : il réussit entièrement ou ne
change rien. Il ne modifie jamais un objet existant non conforme et indique
la correction exacte.

| Script | Rôle |
| --- | --- |
| `01_role.sql` | Crée le rôle **sans mot de passe** ; ou contrôle un rôle existant (attributs, droits excessifs, appartenances, expiration) sans le modifier. |
| `02_publication.sql` | Contrôle les droits et la publication existants (tables manquantes ou en trop, `FOR ALL TABLES`, filtres, opérations, privilèges par défaut). Sauvegarde l'identité de réplication d'origine dans `powersync_admin` (non exposé), passe en FULL, accorde la lecture et crée la publication si elle est absente. |
| `03_verify.sql` | Vérification en lecture seule ; liste les slots et le WAL retenu. |
| `98_drop_slot.sql` | Supprime **un** slot désigné par son nom exact (préfixe `powersync_`, inactif, `pgoutput`, base courante). Ne touche à aucun autre slot. |
| `99_rollback.sql` | Refuse de s'exécuter si PowerSync est connecté. Retire publication, droits et rôle. Restaure l'identité **d'origine sauvegardée** (DEFAULT, FULL, NOTHING ou index). Ne supprime aucun slot : il les liste. |

## 8. Procédure d'activation manuelle (après votre autorisation)

1. **Supabase → SQL Editor** : exécuter `01_role.sql`.
2. **Mot de passe (1b), jamais écrit dans un script ni un journal.**
   Recommandé : depuis votre poste, avec psql installé dans
   `C:\Program Files\PostgreSQL\17\bin` :
   ```text
   psql "postgresql://postgres@db.<project-ref>.supabase.co:5432/postgres"
   \password powersync_role
   ```
   psql chiffre le mot de passe (SCRAM) avant de l'envoyer : seul le haché
   circule. À défaut, `ALTER ROLE powersync_role PASSWORD '…'` dans le SQL
   Editor fonctionne, mais le texte reste dans l'historique de l'éditeur :
   supprimez ensuite la requête.
3. **Supabase → SQL Editor** : exécuter `02_publication.sql`, puis
   `03_verify.sql`, qui doit afficher « conforme ».
4. **Valider le YAML** avant tout déploiement, avec le CLI PowerSync relié à
   votre instance : `powersync validate`, ou « Validate » dans l'éditeur du
   tableau de bord. Corriger toute erreur avant de continuer.
5. **Tableau de bord PowerSync** :
   - **Database Connections** : hôte `db.<project-ref>.supabase.co`, port
     5432 (connexion Direct), base `postgres`, utilisateur `powersync_role`,
     SSL `verify-full`, puis « Test connection ». Ce test vérifie aussi le
     mot de passe et la compatibilité IPv4/IPv6.
   - **Client Auth** : « Use Supabase Auth ». Laisser vide le secret JWT
     « legacy » si le projet utilise les clés de signature.
   - **Sync Streams** : coller `powersync/sync-streams.yaml`, puis « Deploy ».
6. **Supabase → SQL Editor** : relancer `03_verify.sql`. Un slot
   `powersync_…` actif doit apparaître ; noter son nom.
7. **Application** : ajouter `"POWERSYNC_URL": "https://<instance>…"` dans
   `supabase.env.json`, puis recompiler.
8. **Contrôle** : Paramètres → Synchronisation → « Miroir PowerSync ». Le
   miroir doit être « Connecté », avec les mêmes comptes de lignes que Drift.

## 9. Procédure de retour arrière

À appliquer dans l'ordre. Chaque niveau est indépendant et sans perte de
données métier.

1. **Application** : retirer `POWERSYNC_URL` puis recompiler. Le miroir
   devient inactif ; le fichier `powersync_mirror.db` peut être supprimé.
2. **Tableau de bord PowerSync** : retirer la connexion à la base. Le slot
   devient inactif.
3. **Supabase** : `03_verify.sql` pour relever le nom exact du slot, puis :
   ```sql
   set powersync.slot_to_drop = 'powersync_1_xxxxxxxx';
   -- puis le contenu de 98_drop_slot.sql
   ```
   Un slot inactif laissé en place retient le WAL et peut remplir le disque :
   ne pas l'oublier.
4. **Supabase** : `99_rollback.sql`. Il refuse de s'exécuter tant que
   PowerSync est connecté.
5. **Code (facultatif)** : retirer `powersync` du `pubspec.yaml`, le dossier
   `lib/core/powersync/`, `powersync_providers.dart`, la carte de diagnostic
   et deux lignes (`stock_app.dart`, `sync_page.dart`).

## 10. Risques restants

| Risque | Statut |
| --- | --- |
| Validation du YAML par le service PowerSync | Non exécutée ici (nécessite votre instance) : étape 4 obligatoire. Contrôle statique et exécution SQL des requêtes réussis. |
| Connexion directe Supabase IPv4/IPv6 | À constater au « Test connection » (étape 5). |
| Comportement PowerSync avec FULL sur une clé primaire non `id` | Non documenté. FULL transmet toute l'information ; à confirmer par la comparaison des comptages (étape 8). |
| Un nouveau déploiement des Sync Streams crée un second slot temporaire | Normal ; PowerSync supprime l'ancien. Surveiller avec `03_verify.sql`. |
| Slot inactif oublié après déconnexion | Procédure §9.3 ; `max_slot_wal_keep_size` est affiché par `03_verify.sql`. |
| Nouvelles tables ajoutées par une future migration | Ni publiées ni lisibles par défaut (aucun privilège par défaut) : mettre à jour le YAML, `02` et `03` ; les tests le détectent. |
| `BYPASSRLS` | Inhérent à PowerSync ; l'isolation dépend du filtre de chaque requête (testé). Ne jamais ajouter de requête sans filtre. |
| Extension native téléchargée à la compilation | Accès réseau requis au build ; empreinte SHA-256 vérifiée par le paquet. |
