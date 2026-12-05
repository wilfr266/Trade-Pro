# Gestion de stock

Application Flutter destinée en priorité aux tablettes Android et à un
propriétaire authentifié. Supabase PostgreSQL est la source centrale des données
métier; SQLite/Drift garde les caches et opérations hors ligne. Le nom
commercial, le logo et l’identité visuelle restent à définir.

## État actuel

Tome 1 (socle) et Tome 2 (données) sont terminés : Supabase Auth (PKCE,
stockage sécurisé), Riverpod, GoRouter, thème Material 3, base Drift (cache et
file hors ligne), et un schéma PostgreSQL couvrant produits et tailles, stock
traçable au coût moyen pondéré, entrées, sorties, pointage, ventes, commandes,
clients et créances, dépenses, et synthèses de gains journalières et mensuelles.
Toutes les écritures passent par la RPC idempotente `apply_sync_operation`.
Tome 3 (interface) : connexion, navigation adaptative tablette (8 rubriques),
tableau de bord (gains du jour, stock, mois, commandes, activité), stock par
taille avec fiche produit et historique, mouvements et pointage, entrée, sortie,
vente rapide, ajout de produit, dépenses, commandes (consultation), clients
(appel et relance WhatsApp), bilans du jour et du mois, synchronisation avec
résolution des opérations rejetées. Le stock affiché intègre immédiatement les
opérations faites hors ligne, sans double application après synchronisation.

Tome 4 (modules métier complets) : commandes (création avec avance,
livraison unique, annulation avec avance rendue ou conservée, historique),
clients (fiche, dettes, paiements, relances, doublons), historique des ventes
(filtres, détail avec coûts historiques, paiement, annulation), modification
des produits et des tailles, photos avec envoi différé hors ligne, paramètres
modifiables, création de compte, mot de passe oublié et déconnexion.

## Configuration Supabase requise (manuelle)

1. Migrations : `20261120000100_order_history_and_photos.sql` est à appliquer
   (voir « Base de données distante »).
2. Authentication → URL Configuration → Redirect URLs : ajouter
   `com.example.gestion_stock://login-callback/` (confirmation d'e-mail et
   réinitialisation du mot de passe ouvrent l'application).
3. Authentication → Providers → Email : choisir d'exiger ou non la
   confirmation d'e-mail (l'application gère les deux cas).

## Environnement

- Flutter 3.44.7
- Dart 3.12.2
- Android application ID provisoire : `com.example.gestion_stock`
- SDK Android détecté : 36.1.0; licences Android à accepter localement

## Mise en route

```shell
flutter pub get
dart run build_runner build
flutter run --dart-define-from-file=supabase.env.json
```

Copier `supabase.env.example.json` vers `supabase.env.json`, puis renseigner les
valeurs de projet fournies précédemment. Ce fichier local est ignoré par Git.
Sans les deux variables, l’application peut démarrer en mode local; une
configuration partielle est refusée.

Pour préparer une APK Android :

```shell
flutter build apk --release --dart-define-from-file=supabase.env.json
```

En cas de première installation Android, exécuter `flutter doctor --android-licenses`
et accepter les licences dans le terminal. Sur Windows, activer le Mode
Développeur si Flutter réclame la prise en charge des liens symboliques.

## Base de données distante

La clé publishable ne permet pas de créer des tables. Pour appliquer les
migrations au projet :

```shell
npx supabase login
npx supabase link --project-ref styutnfmjcyippuqparw
npx supabase migration list   # aucune migration ne doit apparaître appliquée
npx supabase db push
```

À défaut, exécuter les trois fichiers de `supabase/migrations/` dans l'ordre
dans le SQL Editor. Ne jamais exécuter `supabase/tests/` sur Supabase.

## Vérifications

```shell
dart format lib test
flutter analyze
flutter test
```

Le test réseau réel est séparé et nécessite un appareil ainsi que la
configuration :

```shell
flutter test integration_test/supabase_connection_test.dart -d <device-id> --dart-define-from-file=supabase.env.json
```

## Documentation

- [Architecture](ARCHITECTURE.md)
- [Base de données](DATABASE.md)
- [Migrations Supabase](supabase/migrations/README.md)
- [Design system et navigation](DESIGN_SYSTEM.md)
- [Règles métier et calculs financiers](BUSINESS_RULES.md)
- [Règles de synchronisation](SYNCHRONISATION.md)
- [Photos des produits](PHOTOS.md)
- [Sécurité](SECURITY.md)
- [Tests](TESTING.md)
- [Backlog](BACKLOG.md)
- [Décisions](DECISIONS.md)
