# Tests

## Commandes

```shell
flutter pub get
dart run build_runner build
dart format lib test
dart format .
flutter analyze
flutter test
flutter build apk --release --dart-define-from-file=supabase.env.json

# Migrations + règles métier sur un PostgreSQL local jetable
PSQL=psql PGHOST=localhost PGPORT=55432 PGUSER=tester supabase/tests/run_local.sh
```

Les tests destructifs n'utilisent jamais la base de production : le script SQL
refuse tout hôte non local et toute base dont le nom ne contient pas `test`.
Cluster jetable : `initdb -D <dossier temporaire> -U tester -A trust`, puis
`pg_ctl -D <dossier> -o "-p 55432" start`.

## Couverture des exigences

| # | Exigence | SQL (`10_business_rules_test.sql`) | Dart |
| --- | --- | --- | --- |
| 1 | Création d'un produit | produit + variante par défaut | `business_operations_test` |
| 2 | Tailles | 4 tailles, 4 soldes | `business_operations_test` |
| 3 | Entrée de stock | `stock.entry` | `shop_domain_test` |
| 4 | Sortie de stock | casse, stock négatif refusé | `shop_domain_test` |
| 5 | Stock restant | total = somme des tailles | `shop_domain_test` |
| 6 | Pointage et ajustement | écart, mouvement, conflit | `shop_domain_test` |
| 7 | Validation d'une vente | `sale.post` | `business_operations_test` |
| 8 | Doubles mouvements | rejeu, UUID réutilisé, vente existante, double livraison | `synchronization_service_test` |
| 9 | CMP | 5 000 puis 6 000 → 5 500 | `shop_domain_test` |
| 10–11 | Bénéfices brut et net du jour | 40 000 / 25 000 / 15 000 / 13 000 | `shop_domain_test` |
| 12 | Cumul mensuel | mois complet = somme des jours | `shop_domain_test` |
| 13 | CA ≠ encaissements | vente à crédit | `shop_domain_test` |
| 14–15 | Crédit, paiement partiel client | `customer.payment` | `shop_domain_test` |
| 16 | Dépense | saisie, annulation exclue | `shop_domain_test` |
| 17 | Trésorerie | mois : −7 500 | `shop_domain_test` |
| 18 | Classement des commandes | aujourd'hui, en retard, à venir, livrée, annulée | `shop_domain_test` |
| 19 | Hors ligne | — | `business_operations_test`, `synchronization_service_test` |
| 20 | RLS entre propriétaires | 2 comptes, TRUNCATE, écritures directes, anon | — |

Également : annulation et retour de vente (SQL), migration Drift v4 → v5
(`app_database_migration_test`), cache, configuration, stockage sécurisé,
capture d'erreurs, shell du tableau de bord.

Interruptions réseau : opération restée `pending` hors ligne, échec réseau
remis en file, reprise après arrêt en `processing`, confirmation uniquement sur
reçu concordant.

`integration_test/supabase_connection_test.dart` nécessite un appareil et la
configuration réelle ; il n'est pas lancé par `flutter test`.

## Tome 3 — interface et hors ligne

| # | Exigence | Test |
| --- | --- | --- |
| 1 | Navigation entre les écrans | `widget/shell_navigation_test` (8 rubriques, accès rapides, redirections) |
| 2 | Tableau de bord | `widget/dashboard_and_reports_test` |
| 3 | Formatage FCFA | `widget/dashboard_and_reports_test` (`AppFormat`) |
| 4 | Stock par taille | `widget/stock_and_offline_test` (fiche produit, liste) |
| 5 | Stock après vente hors ligne | `widget/stock_and_offline_test`, `unit/shop_snapshot_test` |
| 6 | Stock après entrée hors ligne | `widget/stock_and_offline_test`, `unit/shop_snapshot_test` |
| 7 | Pas de double application | `widget/stock_and_offline_test` (confirmation puis rapatriement), `unit/shop_snapshot_test` (complet, partiel, antérieur) |
| 8 | États de synchronisation | `widget/sync_and_lists_test`, `unit/sync_activity_test` |
| 9 | Bénéfices du jour | `widget/dashboard_and_reports_test` (exemple 40 000 / 15 000 / 13 000) |
| 10 | Indicateurs mensuels | `widget/dashboard_and_reports_test` |
| 11 | Filtres des commandes | `widget/sync_and_lists_test` |
| 12 | Portrait et paysage | `widget/shell_navigation_test` (1 280×800, 800×1 280, 420×860) |
| 13 | Chargement, vide, erreur | `widget/dashboard_and_reports_test` |

Également : pointage avec confirmation obligatoire, résolution d'une opération
rejetée (réessai, abandon confirmé), appel et lien WhatsApp avec le montant dû,
migration Drift v4 → v6.

Les tests d'interface utilisent `test/helpers/pump_app.dart` : session simulée,
date figée (19 novembre 2026), vue de démonstration `demoShop()` définie
uniquement dans `test/`. Les parcours hors ligne de bout en bout utilisent le
vrai dépôt Drift en mémoire et alternent temps réel (requêtes SQLite) et images
simulées (`_settleWithDatabase`).

## Tome 4 — modules métier

| Domaine | Tests |
| --- | --- |
| Commandes | `unit/tome4_projection_test` (plusieurs produits et tailles, avance, stock inchangé, livraison, seconde livraison sans effet, annulation avec avance rendue ou conservée, historique) ; `widget/tome4_flows_test` (création avec récapitulatif, client créé à la volée, livraison, stock insuffisant, annulation, commande livrée, filtres et recherche) |
| Clients et paiements | création, modification, champ effacé, solde, paiement partiel puis total, montant non positif refusé, doublons, téléphone ; fiche, paiement plafonné, relance |
| Ventes | annulation unique (stock, remboursement, hors CA), coûts historiques conservés ; historique filtré, détail, paiement, annulation motivée |
| Produits et photos | taille désactivée et conservée ; envoi idempotent, cache, nettoyage, erreurs réseau et Storage, chemin d'un autre compte, format et taille ; parcours photo complet |
| Paramètres | projection hors ligne, champs non modifiables refusés ; formulaire validé |
| Authentification | validations, messages d'erreur, redirections (dont session expirée et récupération) ; inscription avec confirmation e-mail, erreur de connexion, mot de passe oublié, déconnexion confirmée |
| Hors ligne | commande, livraison et paiement conservés après fermeture et réouverture, ordre de la file |
| SQL (`20_tome4_test.sql`) | historique et auteur des actions, avance conservée hors CA, RLS de la vue, chemin de photo, taille désactivée, paiement daté, plafonné et idempotent |

Non testé automatiquement : envoi réel vers Supabase Storage et Auth (projet
distant), ouverture des liens d'e-mail, sélection de photo et appareil photo
sur tablette physique.
