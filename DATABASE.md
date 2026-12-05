# Données et synchronisation

## Autorités

- **PostgreSQL Supabase** est la source de vérité de toutes les données métier,
  protégées par RLS (`owner_id = auth.uid()`).
- **SQLite/Drift** est un cache local et une file d'opérations hors ligne. Il ne
  remplace jamais le serveur.
- Toute écriture métier passe par la RPC unique `apply_sync_operation`
  (transactionnelle, idempotente, auditée).

## Migrations PostgreSQL

| Fichier | Contenu |
| --- | --- |
| `20261117000100_initial_schema.sql` | Profils, paramètres, catalogue, ventes, achats, paiements, mouvements, pointage, audit, reçus, RLS, Storage. |
| `20261117000200_transactional_operations.sql` | Première génération des RPC (remplacée par la suivante). |
| `20261120000100_order_history_and_photos.sql` | Tome 4 : vue `v_order_events` (historique des commandes et auteur, depuis l'audit) et contrôle du chemin des photos (`NOT VALID`, données existantes intactes). |
| `20261119000100_shop_scope_alignment.sql` | **Corrective Tome 2** : variantes, commandes, dépenses, moteur de stock, RPC métier, vues et synthèses financières, durcissement des droits. |

Les deux premières migrations échouaient (`pg_catalog.greatest` n'existe pas) et
n'ont donc jamais pu être appliquées : elles ont été corrigées sur ce seul point
(voir DECISIONS.md). Toute évolution future se fait par une nouvelle migration.

## Schéma (périmètre boutique)

```mermaid
erDiagram
  profiles ||--|| business_settings : "paramètres (shop_settings)"
  profiles ||--o{ product_categories : possède
  product_categories ||--o{ products : classe
  products ||--|{ product_variants : "tailles"
  product_variants ||--|| stock_balances : "solde + CMP"
  product_variants ||--o{ stock_movements : "journal"
  customers ||--o{ sales : achète
  customers ||--o{ orders : commande
  sales ||--|{ sale_items : contient
  product_variants ||--o{ sale_items : vendue
  sales ||--o{ payments : "encaissements"
  orders ||--|{ order_items : contient
  orders ||--o{ payments : "avances"
  orders |o--o| sales : "livraison = 1 vente"
  sales ||--o{ sale_returns : retours
  sale_returns ||--|{ sale_return_items : contient
  purchases ||--|{ purchase_items : "entrée de marchandises"
  purchases ||--o{ payments : "achats payés"
  inventory_sessions ||--|{ inventory_items : "pointage"
  expense_categories ||--o{ expenses : classe
```

| Table | Rôle | Écriture |
| --- | --- | --- |
| `profiles`, `business_settings` | Profil, boutique, devise XOF, fuseau, stock négatif autorisé (non par défaut), délai de relance. | Direct (RLS) ou `settings.update` |
| `product_categories` | Catégories. | Direct ou `category.upsert` |
| `products` | Nom, référence (`sku`), code-barres, photo (`image_path`), catégorie, description, prix d'achat de référence, prix de vente, seuil d'alerte, actif. Unité facultative. | `product.upsert` |
| `product_variants` | Taille (`label`), prix/seuil propres facultatifs. Un produit sans taille a une variante « Standard ». | `product.upsert` |
| `stock_balances` | Quantité et coût moyen pondéré par variante. Projection mise à jour uniquement par `post_stock_movement`. | RPC |
| `stock_movements` | Journal immuable : type, quantité, coût, avant/après, motif (`notes`), référence, `idempotency_key`, `operation_id`. | RPC |
| `purchases`, `purchase_items` | Bon d'entrée de marchandises, fournisseur libre facultatif. | `stock.entry` |
| `inventory_sessions`, `inventory_items` | Pointage : théorique, compté, écart. | `inventory.validate` |
| `sales`, `sale_items` | Vente (numéro, date, total, remise, encaissé, reste, statut, échéance, notes) et lignes avec prix et coût historiques. | `sale.post`, `sale.cancel` |
| `sale_returns`, `sale_return_items` | Retours clients, remise en stock facultative. | `sale.return` |
| `payments` | Encaissements (`charge`) et remboursements (`refund`) liés à une vente, une commande ou une entrée. | RPC |
| `orders`, `order_items` | Commande client : tailles, quantités, total, avance, reste, date prévue, statut. | `order.*` |
| `customers` | Client, téléphone, notes. Solde calculé, jamais saisi. | Direct ou `customer.upsert` |
| `expense_categories`, `expenses` | Dépenses datées (transport, loyer, électricité, internet, salaires, emballages, entretien, autres). | `expense.*` |
| `audit_logs`, `sync_receipts` | Trace des opérations sensibles et reçus idempotents. Aucun secret. | RPC |

Conservées mais **non exposées** (hors périmètre, voir BACKLOG.md) :
`suppliers`, `product_units`, `stock_locations` (un emplacement principal
unique, nécessaire à la clé des soldes), `document_sequences` (numérotation).

## Opérations (`apply_sync_operation`)

| Opération | Entité | Effet |
| --- | --- | --- |
| `product.upsert` | product | Produit + tailles en une fois. |
| `stock.entry` | purchase | Entrée, recalcul du CMP, paiement facultatif. |
| `stock.adjust` | product_variant | Stock initial, ajustement ±, perte, casse, usage interne, retour fournisseur/client. |
| `inventory.validate` | inventory_session | Pointage et ajustements documentés. |
| `sale.post` | sale | Vente validée + sorties de stock + paiements. |
| `sale.cancel` | sale | Réintégration au coût historique, remboursement, historique conservé. |
| `sale.return` | sale_return | Retour client. |
| `payment.record` | payment | Paiement d'une vente, d'une commande ou d'une entrée. |
| `customer.payment` | customer | Règlement global affecté aux ventes les plus anciennes. |
| `order.upsert`, `order.set_status`, `order.deliver`, `order.cancel` | order | Cycle de commande. |
| `expense.record`, `expense.cancel` | expense | Dépenses. |
| `customer.upsert`, `category.upsert`, `expense_category.upsert`, `settings.update` | — | Référentiels. |

Réponses : `accepted` avec `server_version`, ou `conflict` avec
`conflict_code` (aucune écriture conservée). Les violations de règles
(`insufficient_stock`, `payment_exceeds_balance`…) lèvent une erreur SQL 23514 :
l'opération entière est annulée.

## Vues et fonctions de lecture

Toutes en `security_invoker` : la RLS de l'appelant s'applique.

- `v_variant_stock`, `v_product_stock` : quantités, CMP, valeurs, alerte de seuil.
- `v_stock_valuation` : totaux de valorisation de la boutique.
- `v_orders_board` : commandes avec `board_bucket` (`today`, `late`,
  `upcoming`, `delivered`, `cancelled`).
- `v_receivables`, `v_customer_balances` : créances, retards, avances détenues.
- `financial_summary(from, to)` et `daily_financials(from, to)` : voir
  BUSINESS_RULES.md.

## Schéma local Drift

Version `6`, fichier `gestion_stock.sqlite`.

| Table | Usage |
| --- | --- |
| `app_preferences` | Réglages techniques locaux. |
| `sync_queue` | Opérations en attente : UUID d'opération, entité, type, payload, statut (`pending`, `processing`, `synced`, `failed`, `conflict`, `discarded`), tentatives, erreur expurgée, version serveur. Index `(owner_id, status, created_at)` depuis la v5. |
| `entity_cache` | Copie JSON des lignes serveur par propriétaire et type. |
| `sync_metadata` | Curseur de rapatriement par type ; `pass_started_at` (v6) : début du dernier rapatriement complet, utilisé par la projection hors ligne. |

Tables rapatriées : voir `CacheEntityKind`. Curseur `updated_at` pour les
tables modifiables, `created_at` pour le journal des mouvements (un
`occurred_at` antidaté hors ligne serait manqué). Les reçus et l'audit ne sont
pas copiés sur l'appareil.

## Tester les migrations

```shell
# PostgreSQL local jetable (jamais un projet distant)
PSQL=psql PGHOST=localhost PGPORT=55432 PGUSER=tester supabase/tests/run_local.sh
```

Le script refuse un hôte non local et une base dont le nom ne contient pas
`test`. `00_supabase_stub.sql` émule `auth`, `storage`, les rôles et les
privilèges par défaut de Supabase ; il ne doit jamais être exécuté sur Supabase.
