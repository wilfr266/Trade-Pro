# Migrations Supabase

Quatre migrations, à appliquer dans l'ordre (voir DATABASE.md). Ne jamais
modifier une migration appliquée : créer une migration corrective. Tester
d'abord avec `supabase/tests/run_local.sh` sur une base locale jetable.

## Exigences de chaque migration

- Versionner les migrations dans ce dossier et vérifier `supabase db reset`.
- Activer RLS sur chaque table exposée par l’API.
- Utiliser `auth.uid()` pour restreindre lecture et écriture à la propriété des
  lignes; un seul compte applicatif ne dispense pas de ces politiques.
- Toute écriture commerciale doit être validée par une RPC transactionnelle.
- La RPC future `apply_sync_operation` doit enregistrer de manière unique
  `operation_id` côté serveur, renvoyer le même reçu lors d’un retry, contrôler
  la version serveur attendue et renvoyer un conflit sans écraser une version
  plus récente.
- La réponse acceptée doit contenir l’identifiant d’opération et une version
  serveur non vide. Le client ne marque alors la queue locale comme synchronisée.
- Les politiques Storage doivent vérifier que le chemin du fichier appartient à
  `auth.uid()` et limiter les types/taille autorisés.
- Ne jamais inclure une clé `service_role` dans les migrations client ou Flutter.

Nouvelle évolution :

```shell
supabase migration new <nom>
supabase/tests/run_local.sh
supabase db push
```
