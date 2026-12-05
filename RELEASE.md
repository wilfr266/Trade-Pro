# Livraison Android

## Décisions à prendre avant la première publication

| Élément | Valeur actuelle | À faire |
| --- | --- | --- |
| Nom affiché | `TRADE PRO` (`AndroidManifest.xml`, `android:label`) | Fait (identité TRADE PRO). |
| Identifiant Android | `com.example.gestion_stock` | **Obligatoire** : remplacer (ex. `com.<votre-domaine>.stock`). Définitif après publication. |
| Lien de connexion | `com.example.gestion_stock://login-callback/` | Suit l'identifiant : modifier `AppConstants.authRedirectUrl` (le manifeste suit automatiquement, un test vérifie la cohérence). |
| Icône | icône Flutter par défaut (`mipmap-*`) | Fournir une image 1024×1024 et générer les `mipmap-*`. |
| Version | `1.0.0+1` (`pubspec.yaml`) | Augmenter le `+N` à chaque livraison. |
| Signature | clé de débogage si `key.properties` absent | Créer la clé de production (ci-dessous). |

Après changement d'identifiant : ajouter le nouveau lien dans Supabase →
Authentication → URL Configuration → Redirect URLs (et retirer l'ancien).

## Clé de signature (une seule fois, à conserver précieusement)

```shell
keytool -genkey -v -keystore %USERPROFILE%\gestion-stock-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias gestion-stock
```

Créer `android/key.properties` (jamais versionné, jamais partagé) :

```properties
storePassword=<mot de passe>
keyPassword=<mot de passe>
keyAlias=gestion-stock
storeFile=C:\\Users\\<vous>\\gestion-stock-release.jks
```

Perdre cette clé empêche toute mise à jour de l'application installée.

## Compilation

Commandes lancées séparément, jamais en parallèle :

```shell
dart format .
flutter analyze
flutter test
flutter build apk --release --dart-define-from-file=supabase.env.json
```

`supabase.env.json` contient uniquement l'URL du projet et la clé
**publishable** (le démarrage est refusé avec une clé secrète). Sans ce fichier,
l'APK démarre hors connexion, sans Supabase : inutilisable en production.

APK : `build\app\outputs\flutter-apk\app-release.apk`.

## Validation avant remise au client

1. Supabase : exécuter `supabase/admin/audit_remote.sql` (lecture seule) ;
   aucune ligne `ÉCHEC`. Lire `npx supabase migration list`.
2. Compte de test dédié (jamais les données réelles du client).
3. Sur la tablette, avec l'APK release :
   - connexion, déconnexion, mot de passe oublié (le lien ouvre l'application) ;
   - scénarios A–F (TESTING.md) en ligne puis en mode avion ;
   - opérations hors ligne → retour du réseau → synchronisées une seule fois ;
   - photo produit hors ligne, puis envoi ;
   - déconnexion avec opérations en attente : avertissement, opérations
     conservées et envoyées à la reconnexion ;
   - fluidité avec l'historique réel (tableau de bord, ventes, mouvements).
4. Noter pour chaque point : réussi / échec, date, appareil, version Android.
