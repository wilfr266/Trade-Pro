# Règles de synchronisation

## Principes

- **Supabase est la source de vérité.** La tablette garde un cache (`entity_cache`)
  et une **file unique** d'opérations (`sync_queue`, Drift).
- Toute écriture métier (vente, commande, paiement, produit, photo, client,
  paramètres…) est une opération de la file, construite par
  `BusinessOperations` avec des UUID générés sur la tablette.
- Le serveur applique chaque opération dans une transaction (`apply_sync_operation`),
  vérifie l'identité avec `auth.uid()` et enregistre un reçu par identifiant
  d'opération : renvoyer la même opération renvoie le même reçu, sans doublon.

## Cycle d'une opération

| Statut | Signification | Affichage |
| --- | --- | --- |
| `pending` | Enregistrée sur la tablette | « En attente », effet visible immédiatement |
| `processing` | En cours d'envoi (remise en `pending` après une coupure) | « En attente » |
| `synced` | Reçu serveur confirmé | Effet visible jusqu'au rapatriement, puis donnée serveur |
| `failed` | Rejetée (règle métier, fichier refusé…) | « À résoudre » : réessayer ou abandonner |
| `conflict` | Donnée modifiée entre-temps | « À résoudre » : abandonner puis ressaisir |
| `discarded` | Abandonnée par l'utilisateur | Conservée pour l'historique, sans effet |

Une opération n'est jamais déclarée synchronisée sans reçu serveur.

## Ordre et dépendances

La file est envoyée dans l'ordre de saisie. Un client créé depuis le
formulaire de commande est donc enregistré avant la commande ; une livraison
après la création de sa commande ; une photo après la création du produit.

## Projection (affichage hors ligne)

`ShopSnapshot` applique au cache l'effet des opérations non encore reflétées :
stock, ventes, commandes, paiements, clients, dépenses, paramètres, photos et
historique des commandes. Une opération confirmée cesse d'être projetée, effet
par effet, dès qu'un rapatriement complet du type concerné a commencé après la
confirmation : jamais de double application.

## Garde-fous propres au Tome 4

- Commande : aucune sortie de stock à la création ; sortie unique à la
  livraison (index unique `sales.order_id`) ; une seconde livraison est refusée
  par le serveur (`order_already_delivered`) et n'a aucun effet local.
- Les boutons « Livrer », « Annuler », « Annuler la vente » disparaissent dès
  qu'une clôture est en file, pour éviter une double demande.
- Paiement : montant positif, plafonné au reste à payer (contrôlé à l'écran et
  par le serveur), daté de l'encaissement réel ; il ne modifie jamais la date
  ni le chiffre d'affaires de la vente.
- Annulation de vente : une seule (`sale_already_cancelled`), remboursement du
  montant encaissé, retour en stock au coût historique.

## Déclenchement

- Au démarrage de la session, au retour du réseau et après chaque saisie.
- Une saisie faite pendant une passe déclenche une passe supplémentaire.
- Bouton « Synchroniser maintenant » dans Paramètres → Synchronisation.

## Déconnexion

La déconnexion invalide la session. Les opérations non envoyées restent sur la
tablette (avertissement avant confirmation) et partent à la prochaine connexion
avec le même compte ; un autre compte ne les voit pas et ne peut pas les
envoyer.

## Incident « Erreur de synchronisation » au démarrage (corrigé)

Cause : le rapatriement filtrait `profiles` sur `owner_id`, colonne absente de
cette table (sa clé est `id`). Le vrai Supabase répondait `400 / 42703`
(`column profiles.owner_id does not exist`). `profiles` étant la première table,
chaque passe échouait, et l'échec du rapatriement empêchait aussi l'envoi de la
file. Seul le type d'exception était conservé : la cause n'était pas visible.

Corrections (`cache_pull_service.dart`, `synchronization_service.dart`) :

- colonne propriétaire par table (`CacheEntityKind.ownerColumn`) ; un test
  confronte chaque requête au schéma réel des migrations ;
- une table en échec n'empêche plus les autres tables, ni l'envoi de la file ;
- une opération refusée (rejet définitif ou conflit) est conservée avec son
  motif et l'envoi continue avec les suivantes ; une erreur temporaire arrête
  la passe et laisse l'opération en attente ;
- nouvel essai automatique après une erreur temporaire : 5 s, 10 s, 20 s…
  plafonné à 5 min ; le retour du réseau relance immédiatement ;
- diagnostic : étape (réception / envoi), table ou opération, code et message
  du serveur, affichés sur la page Synchronisation et journalisés
  (`gestion_stock.sync`) avec l'état du réseau, la présence de la session et le
  nombre d'opérations par état. Jamais de jeton, de mot de passe, ni des champs
  `details`/`hint` du serveur ;
- état distinct « Conflit à résoudre ».

Lire le journal sur la tablette : `adb logcat | findstr gestion_stock.sync`.

Supabase Realtime n'a pas été ajouté : la synchronisation se fait au démarrage,
à la connexion, au retour du réseau, après chaque saisie et en nouvel essai
temporisé. Realtime n'est utile que si plusieurs appareils modifient les mêmes
données en même temps ; à étudier si ce besoin est confirmé.
