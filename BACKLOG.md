# Backlog

## Réalisé au Tome 3

Connexion et déconnexion, navigation adaptative, tableau de bord, stock et
fiche produit, mouvements, pointage, entrée, sortie, vente rapide, ajout de
produit, dépenses, consultation des commandes, clients avec appel et relance,
bilans, synchronisation et résolution, projection hors ligne.

## Réalisé au Tome 4

Commandes, clients et paiements, historique et annulation des ventes,
modification des produits et photos, paramètres, comptes. Voir README.

## Encore à faire

- Modification des articles d'une commande ouverte (`order.upsert` le permet
  côté serveur ; pas d'écran).
- Retour partiel d'une vente depuis l'interface (`sale.return` existe).
- Création de catégories de produits depuis l'interface.
- Renommage du package Android (`com.example.gestion_stock`) avant
  publication, avec mise à jour du lien profond d'authentification.
- Nettoyage automatique des photos orphelines dans Storage.

## Ancien plan Tome 4 (pour mémoire)

- Commandes : création, modification, avance, passage « prête », livraison
  (`order.deliver`), annulation.
- Clients : création et fiche (ventes, paiements, échéances), règlement global
  (`customer.payment`), paiement d'une vente.
- Ventes : historique, détail, annulation (`sale.cancel`), retour client,
  remise, échéance de paiement.
- Produits : modification, photos (téléversement vers `business-files/<uid>/`),
  catégories, archivage, gestion des tailles existantes.
- Dépenses : annulation et catégories personnalisées.
- Paramètres modifiables (nom de la boutique, stock négatif, délai de relance).
- Préchargement des photos pour l'affichage hors ligne.
- Création de compte et réinitialisation du mot de passe.
- Thème sombre.

## Reporté (hors périmètre actuel)

- Gestion avancée des fournisseurs (table `suppliers` conservée, non exposée).
- Multi-entrepôts (`stock_locations` limité à l'emplacement principal).
- Unités de mesure avancées (`product_units` conservé, facultatif).
- Réservation de stock pour les commandes.
- Annulation d'une entrée de marchandises (aujourd'hui : retour fournisseur).
- Dépenses à crédit et avances de commande conservées en dédommagement.
- Prise en compte des pertes et casses dans le bénéfice net (affichées à part).
- Comptabilité générale, fiscalité, facturation électronique, API de paiement,
  multi-utilisateurs, RH.

## Socle restant

- Nom de package Android définitif avant publication.
- Chiffrement local, Android Auto Backup, export/import.
- CI : analyse, tests Flutter et `supabase/tests/run_local.sh`.
- Curseurs de cache basés sur l'horloge de transaction : une transaction longue
  validée après une plus récente pourrait être sautée. Acceptable pour un seul
  appareil ; à remplacer par un numéro de séquence en cas de multi-appareils.
