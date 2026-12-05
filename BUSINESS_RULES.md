# Règles métier

Logiciel de gestion d'une boutique, pour un propriétaire unique sur tablette
Android. Devise XOF (FCFA). Les dates de rapport sont des dates calendaires dans
le fuseau de la boutique (`business_settings.timezone`, `Africa/Abidjan` par défaut).

## Produits et tailles

- Un produit a au moins une variante. Sans taille : variante « Standard ».
- Avec tailles : une variante par taille (S, M, L, XL…), chacune avec son stock.
- Stock total du produit = somme des stocks de ses tailles (vue `v_product_stock`).
- Seuls le nom est obligatoire ; prix, référence, code-barres, photo, catégorie,
  description, seuil et unité sont facultatifs.

## Stock

- Le stock ne change **que** par un mouvement de `stock_movements`, écrit par
  `post_stock_movement` dans la transaction de l'opération.
- Entrées (+) : entrée de marchandises, stock initial, retour client, annulation
  de vente, ajustement positif. Sorties (−) : vente, perte, casse, usage interne,
  retour fournisseur, ajustement négatif.
- Stock négatif interdit, sauf si `allow_negative_stock` est activé.
- Chaque mouvement porte une clé d'idempotence unique : un rejeu ne peut pas le
  dupliquer.

### Coût moyen pondéré (CMP)

À chaque entrée valorisée :
`CMP = (quantité × CMP actuel + quantité entrée × coût entrée) / nouvelle quantité`.
Si le stock était nul ou négatif, le CMP devient le coût de l'entrée. Une sortie
ne change pas le CMP. Exemple : 5 chemises à 5 000 puis 5 à 6 000 → CMP 5 500,
valeur 55 000 FCFA.

La vente enregistre le CMP du moment dans `sale_items.unit_cost` : la marge
d'une vente passée ne change plus. Retours et annulations réintègrent le stock
à ce coût historique.

### Valorisation (`v_stock_valuation`)

| Indicateur | Calcul |
| --- | --- |
| Montant investi (valeur au coût de valorisation) | Σ quantité × CMP |
| Valeur au prix d'achat actuel | Σ quantité × prix d'achat catalogue |
| Prix de vente potentiel | Σ quantité × prix de vente |
| Marge potentielle | Prix de vente potentiel − montant investi |

La valeur du stock n'est pas un bénéfice.

### Pointage

Le commerçant compte tout ou partie des articles. Pour chaque taille, le serveur
compare le compté au théorique et crée un ajustement positif ou négatif, avec
pour motif le numéro du pointage (`PTG-…`). Si le stock théorique a changé entre
le comptage et la validation (une vente synchronisée entre-temps), l'opération
renvoie le conflit `stock_changed_since_count` : le commerçant recompte ou
confirme (`force`).

## Ventes

- Une vente validée crée ses sorties de stock dans la même transaction.
- Prix : celui de la taille, sinon celui du produit, sauf prix négocié saisi.
- Remise globale ≤ sous-total ; total arrondi au franc.
- Comptant, paiement partiel ou crédit. Une vente avec reste à payer exige un client.
- Statuts : `validated` (rien payé), `partially_paid`, `paid`, `cancelled`.
- Annulation : jamais de suppression. Réintégration des quantités non
  retournées, remboursement de l'encaissé, statut `cancelled`, motif conservé.

## Commandes

- Statuts : `pending` (en attente), `confirmed`, `ready` (prête), `delivered`,
  `cancelled`.
- Classement (`v_orders_board`) : livrée, annulée, sinon par date prévue
  — en retard (< aujourd'hui), aujourd'hui, à venir (> aujourd'hui ou sans date).
- **Une commande ne réserve pas et ne sort pas le stock.** Seule la livraison
  crée l'unique vente associée (index unique `sales.order_id`) et la sortie de
  stock. Une seconde livraison renvoie `order_already_delivered`.
- Les avances restent datées du jour où elles ont été encaissées et sont
  rattachées à la vente à la livraison.
- Annulation d'une commande ouverte : remboursement de l'avance (totalité par
  défaut). Une commande livrée s'annule en annulant sa vente.

## Clients et créances

- Solde dû = Σ restes à payer des ventes non annulées. Il est calculé, jamais saisi.
- Échéance : date fournie, sinon date de vente + `payment_reminder_days` (7 j).
  Après l'échéance, la créance est « en retard ».
- Un règlement global (`customer.payment`) solde les ventes les plus anciennes
  d'abord ; il ne peut dépasser le solde dû.
- Appel (`tel:`) et relance WhatsApp (`wa.me`) : liens générés par
  `customer_contact.dart`, sans messagerie intégrée.

## Dépenses

Catégorie (« Autres » par défaut), libellé, montant > 0, date, moyen de
paiement, référence et notes facultatives. Une dépense est considérée payée à sa
date. Correction : annulation tracée puis nouvelle saisie.

## Calculs financiers (`financial_summary`)

| Indicateur | Définition |
| --- | --- |
| A. Chiffre d'affaires | Σ totaux (après remise) des ventes validées non annulées datées de la période − retours validés de la période |
| B. Encaissé | Σ paiements clients reçus pendant la période (date d'encaissement) |
| C. Coût des marchandises vendues | Σ quantité × coût historique des lignes − coût des articles retournés remis en stock |
| D. Bénéfice brut | A − C |
| E. Bénéfice net estimé | D − dépenses de la période |
| F. Trésorerie | B − remboursements − entrées payées − dépenses |

Informations complémentaires : reste à payer des ventes de la période, valeur
des entrées de marchandises, valeur des pertes/casses (affichées à part, non
déduites du bénéfice net estimé).

### Exemple obligatoire (vérifié par les tests SQL et Dart)

Un article acheté 5 000 FCFA, vendu 8 000 FCFA, 5 unités, payé comptant, 2 000
FCFA de transport le même jour :

| | FCFA |
| --- | ---: |
| Ventes (CA) | 40 000 |
| Coût des marchandises | 25 000 |
| Bénéfice brut | 15 000 |
| Dépenses | 2 000 |
| Bénéfice net estimé | 13 000 |
| Trésorerie du jour | 38 000 |

### Vente à crédit

Le 11, vente de 2 articles (16 000 FCFA), avance de 5 000 FCFA : CA 16 000,
bénéfice brut 6 000, encaissé 5 000, reste 11 000. Le 20, le client paie
6 000 FCFA : CA du 20 = 0, encaissé du 20 = 6 000, solde client 5 000.

### Périodes

Jour courant, date choisie, mois courant, mois précédent ou période libre :
`ReportPeriod` (Dart) fournit les bornes, `financial_summary` le total,
`daily_financials` le détail jour par jour (366 jours au plus). La somme des
jours est égale au total du mois (vérifié par les tests).

Aucun total n'est stocké en double : les montants de documents (`paid_amount`,
`balance_due`) sont des projections mises à jour dans la même transaction que
les paiements, et les synthèses sont des agrégations.
