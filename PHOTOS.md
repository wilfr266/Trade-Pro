# Photos des produits

## Parcours

1. Fiche produit → « Ajouter une photo » / « Changer la photo ».
2. Choix : galerie ou appareil photo (`image_picker`).
3. Redimensionnement à 1 600 px maximum et compression JPEG (qualité 80) par
   le système Android, puis contrôle : JPEG, PNG ou WebP, 5 Mo au plus.
4. Aperçu, puis « Utiliser » : la photo est **enregistrée sur la tablette** et
   une opération `product.photo` est ajoutée à la **file de synchronisation
   existante** (aucune seconde file).
5. La fiche et la liste affichent immédiatement la photo locale, avec l'état
   « Photo en attente ». Après confirmation serveur : « Photo envoyée ». En cas
   de rejet : « Échec d'envoi » (résolution dans Synchronisation).

## Envoi (`PhotoUploadExecutor`)

L'opération est traitée par l'exécuteur de synchronisation habituel :

1. envoi du fichier vers Supabase Storage (bucket privé `business-files`) avec
   `upsert` ;
2. enregistrement du chemin par la RPC idempotente `apply_sync_operation`
   (`product.upsert` avec `image_path`), sous **le même identifiant
   d'opération** ;
3. après réponse acceptée seulement : copie dans le cache local, suppression du
   fichier en attente, suppression de l'ancienne photo distante.

Une erreur réseau laisse l'opération en attente (nouvel essai automatique au
retour de la connexion). Un fichier refusé (400, 403, 413, 415), absent ou dont
le chemin n'appartient pas au compte passe en « rejetée ».

## Nommage et accès

```text
<owner_id>/products/<product_id>/<photo_id>.<jpg|png|webp>
```

- `photo_id` est un UUID généré à la sélection : un nouvel essai remplace le
  même fichier, il n'y a jamais de doublon.
- La politique Storage (migration initiale) n'autorise lecture et écriture que
  dans le dossier `<owner_id>/` de l'utilisateur connecté.
- La contrainte `products_image_path_owner_check` (migration
  `20261120000100`) refuse un chemin hors du dossier du propriétaire.
- La lecture se fait par téléchargement authentifié ; aucune URL publique et
  aucune clé secrète dans l'application.

## Hors ligne et cache

| Dossier (support de l'application) | Contenu | Suppression |
| --- | --- | --- |
| `pending_photos/` | Photos choisies non confirmées | Après confirmation serveur |
| `photo_cache/` | Photos envoyées ou déjà téléchargées | Avec les données de l'application |

Une photo déjà vue (ou envoyée depuis cette tablette) reste affichable sans
connexion. Une photo jamais téléchargée affiche le pictogramme par défaut hors
ligne.

## Suppression

Remplacer une photo supprime l'ancienne du stockage après confirmation de la
nouvelle. Si cette suppression échoue (réseau), le fichier ancien reste
orphelin sans conséquence sur les données ; il peut être retiré depuis le
tableau de bord Supabase (Storage).
