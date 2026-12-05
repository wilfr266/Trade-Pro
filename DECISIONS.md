# Décisions techniques

## 2026-11-17 — Supabase central, Drift local

PostgreSQL Supabase est l’autorité permanente des données commerciales. SQLite
sert seulement aux préférences, caches futurs et opérations hors ligne en
attente. L’intégration utilise `SUPABASE_URL` et
`SUPABASE_PUBLISHABLE_KEY` au build; aucune clé service_role n’est permise.

## 2026-11-17 — Auth sécurisée

Supabase Auth utilise PKCE; session et verifier sont persistés par
`flutter_secure_storage` via l’interface LocalStorage de Supabase. Le SDK ne
reçoit pas de valeurs de configuration manquantes ou partielles.

## 2026-11-17 — Queue idempotente et RPC

Drift conserve un UUID d’opération unique, un payload, une version serveur de
base, des statuts, tentatives et horodatages. Après arrêt, `inProgress` revient
à `pending`. Le client marque `synced` seulement après un reçu serveur
concordant. Le contrat vise `apply_sync_operation`; la RPC et les migrations
PostgreSQL restent différées jusqu’à validation du modèle métier.

## 2026-11-17 — Drift et SQLite 3 native assets

Drift fournit le schéma typé et les migrations; `sqlite3` 3.x fournit le moteur
natif. `sqlite3_flutter_libs` 0.6.0+eol a été vérifié dans son manifeste et son
README : le paquet ne fait plus rien et recommande de le retirer après passage
à sqlite3 3.x. Il est donc volontairement absent.

## 2026-11-17 — État technique réduit

Riverpod gère l’injection d’`AppDatabase`; GoRouter porte la navigation. Un
seul écran de tableau de bord est créé pour éprouver le shell. Les autres
fonctionnalités attendent la validation de leurs règles métier.

## 2026-11-17 — Identité provisoire

Le nom Dart est `gestion_stock`; l’ID Android demeure `com.example.gestion_stock`
comme identifiant de développement. Il ne constitue pas un choix de marque et
doit être remplacé avant publication.

## 2026-11-17 — Devise

`XOF` et `FCFA` sont les valeurs d’affichage par défaut. Les règles de stockage
et d’arrondi des montants sont différées jusqu’à la définition du module ventes.

## 2026-11-19 — Recentrage du Tome 2 sur la boutique

Le périmètre est celui d'une boutique tenue par un propriétaire : stock par
taille, entrées/sorties, pointage, ventes, commandes, clients, dépenses et gains
quotidiens/mensuels. Fournisseurs avancés, unités et emplacements multiples sont
conservés en base mais non exposés. Aucune table n'est supprimée.

## 2026-11-19 — Correction des migrations initiales non appliquées

`20261117000100` et `000200` utilisaient `pg_catalog.greatest`, qui n'existe
pas (`GREATEST` est une construction SQL). Elles échouaient donc dans leur
transaction et n'ont pu être appliquées nulle part. Elles ont été corrigées sur
ce seul point ; tout le reste passe par la migration corrective
`20261119000100`. À vérifier avant `db push` : `supabase migration list` ne doit
pas les montrer comme appliquées.

## 2026-11-19 — Variantes et solde par variante

Chaque produit a au moins une variante ; stock et CMP sont tenus par variante.
Clé de `stock_balances` : `(owner_id, variant_id, location_id)`.

## 2026-11-19 — Écritures uniquement par RPC

Produits, ventes, entrées, pointages, commandes, dépenses et paiements ne sont
écrits que par `apply_sync_operation`. Les fonctions internes ne sont pas
exécutables par les clients (liste blanche : dispatcher et synthèses).
TRUNCATE, REFERENCES et TRIGGER sont révoqués : TRUNCATE contourne la RLS et
Supabase l'accorde par défaut.

## 2026-11-19 — Commande distincte de la vente

Une commande ne touche pas au stock. La livraison crée une vente unique et sa
sortie de stock. Pas de réservation (reportée).

## 2026-11-19 — Dates d'opération fournies par l'appareil

Ventes, annulations, retours, livraisons, paiements et dépenses acceptent leur
date réelle : une opération faite hors ligne le 12 et synchronisée le 13 reste
comptée le 12.

## 2026-11-19 — Calculs en centimes côté Dart

Les calculs Dart hors ligne utilisent des centimes entiers ; PostgreSQL utilise
`NUMERIC`. Le serveur reste la référence.

## 2026-11-19 — Projection locale effet par effet (Tome 3)

Le stock et les montants affichés combinent le cache serveur et les opérations
locales non encore reflétées. Une opération confirmée cesse d'être projetée,
pour chaque type de données, lorsqu'un rapatriement complet de ce type a
commencé après sa confirmation (colonne Drift `pass_started_at`, schéma v6).
Aucune seconde file n'est créée ; les quantités serveur ne sont jamais
modifiées localement.

## 2026-11-19 — Calculs d'écran = calculs du Tome 2

Les écrans utilisent `FinancialCalculator` sur la vue locale (données
confirmées + opérations en attente, marquées « En attente »). Les ventes en
attente utilisent le coût moyen local ; le serveur fixe le coût définitif.

## 2026-11-19 — Thème clair unique, police système

Fond blanc demandé ; police Roboto du système pour éviter tout téléchargement.

## 2026-11-19 — Périmètre des écrans Tome 3

Les commandes, clients et paramètres sont en consultation ; leur gestion
complète est au Tome 4. Les accès rapides n'ouvrent que des parcours réels :
vente, entrée, sortie, pointage, produit, dépense.
