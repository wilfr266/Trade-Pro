# Sécurité

## État actuel

- `supabase_flutter` est initialisé uniquement si `SUPABASE_URL` et
  `SUPABASE_PUBLISHABLE_KEY` sont fournies au build. Aucun service-role key
  n’est utilisé.
- Les valeurs locales de configuration vont dans `supabase.env.json`, ignoré par
  Git; l’exemple versionnable ne contient que des placeholders.
- Supabase Auth utilise PKCE et `flutter_secure_storage` pour la session et le
  code verifier. L’interface de connexion n’est pas implémentée.
- Android déclare les permissions réseau nécessaires; aucun accès métier n’est
  permis sans session et politiques RLS.
- La base SQLite n’est pas chiffrée. Les données en attente peuvent contenir
  des payloads métier; le chiffrement au repos reste à décider.

## Mesures et risques

- Activer RLS sur chaque table métier et filtrer le propriétaire via
  `auth.uid()`; ne jamais compter sur l’interface Flutter comme contrôle d’accès.
- Toute RPC sensible vérifie identité, propriété, payload, version et idempotence
  dans une transaction PostgreSQL.
- Les politiques Supabase Storage devront vérifier la propriété de chaque
  chemin et limiter types/taille des fichiers.
- Ne pas journaliser clés, jetons, payloads ou messages bruts de transport. Les
  erreurs de synchronisation persistées sont réduites à un type/catégorie sûr.
- Les requêtes serveur utilisent le client typé, des paramètres et le RLS; les
  opérations de stock ne sont pas réalisées localement comme autorité.
- Protéger l’appareil et son stockage système; une base locale non chiffrée peut
  être accessible sur un appareil compromis ou via une sauvegarde système.
- Avant le déploiement, décider explicitement de la politique Android Auto
  Backup, du chiffrement au repos, des sauvegardes/exportations et de la
  suppression sécurisée.
- Toute future fonction d’export doit demander une action explicite et éviter
  les destinations réseau automatiques.

Le mode hors ligne réduit l’exposition réseau, mais ne remplace ni RLS lors de
la synchronisation ni le contrôle d’accès à l’appareil.

## Mesures en base

- RLS activée sur toutes les tables ; politique `owner_id = auth.uid()`.
- `anon` n'a aucun droit sur les tables, vues et fonctions.
- `authenticated` lit ses lignes ; il n'écrit directement que ses paramètres,
  catégories, clients, catégories de dépenses et son nom d'affichage.
- Stock, ventes, paiements, entrées, pointages, commandes et dépenses ne sont
  modifiables que par `apply_sync_operation` (SECURITY DEFINER, `search_path`
  vide, propriétaire tiré de `auth.uid()`, jamais du payload).
- TRUNCATE, REFERENCES et TRIGGER révoqués (TRUNCATE ignore la RLS).
- Toute fonction de `public` est révoquée par défaut ; seules
  `apply_sync_operation`, `financial_summary`, `daily_financials`,
  `shop_timezone` et `shop_today` sont exécutables par `authenticated`.
- Vues en `security_invoker` : la RLS de l'utilisateur s'applique.
- Storage : bucket privé `business-files`, chemin préfixé par l'UID, images et
  PDF de 10 Mo au plus.
- Journaux : actions, montants et identifiants uniquement ; jamais de mot de
  passe, de jeton ou de clé.
- La clé `service_role` n'est jamais utilisée par Flutter ; seule la clé
  publishable est compilée (`supabase.env.json`, ignoré par Git).

Ces règles sont vérifiées par `supabase/tests/10_business_rules_test.sql` :
isolation de deux propriétaires, refus de TRUNCATE, des écritures directes et de
l'appel des fonctions internes, accès `anon` refusé.

## Tome 4

- Comptes : Supabase Auth (PKCE, stockage sécurisé), aucun mot de passe
  conservé par l'application ; mot de passe d'au moins 8 caractères avec
  lettre et chiffre.
- L'identité vient de la session ; les paramètres sont rattachés au compte
  vérifié par le serveur (`p_entity_id = auth.uid()`).
- Photos : bucket privé, dossier du propriétaire, contrainte de chemin en base.
- Vue `v_order_events` en `security_invoker`, refusée à `anon`.
