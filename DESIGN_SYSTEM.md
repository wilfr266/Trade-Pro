# Design system

## Direction

Outil de travail calme et lisible sur tablette Android : fond blanc, vert foncé
pour la marque et les actions, couleurs sémantiques réservées aux états. Pas de
dégradé décoratif, pas d'animation superflue, pas de graphique complexe.

## Palette (`lib/core/theme/app_colors.dart`)

| Rôle | Couleur | Usage |
| --- | --- | --- |
| Principal | `#1D6B48` vert foncé | Boutons principaux, sélection, marque |
| Principal clair | `#E4F1EA` | Rubrique sélectionnée, fonds de badges |
| Succès | `#2E8B57` / `#E3F4EA` | Bénéfice positif, entrées, synchronisé |
| Avertissement | `#B8660B` / `#FDF0DC` | Stock faible, hors ligne, sorties |
| Erreur | `#C0392B` / `#FBE6E3` | Retards, rejets, perte, montants négatifs |
| Information | `#2F6DB0` / `#E5EEF9` | En attente, synchronisation, à venir |
| Fond | `#FFFFFF` | Arrière-plan principal |
| Surface | `#F5F6F4` / bordure `#E1E5E0` | Navigation latérale, séparateurs |
| Texte | `#1F2623` / secondaire `#5D6762` | |

`AppTone` (neutral, brand, success, warning, danger, info) fournit la paire
couleur/fond de chaque état ; les widgets ne codent pas de couleur en dur.

## Typographie

Police système (Roboto sur Android), sans fichier embarqué. Hiérarchie :

- `headlineSmall` 24/700 : titre de page ;
- `titleLarge` 700 : titre de la barre supérieure ;
- `titleMedium` 17/600 : titre de section (discret) ;
- `displaySmall` 28/700 : chiffres clés ;
- `bodyLarge` 16 / `bodyMedium` 15 : textes ; secondaire en gris.

## Mesures

Espacements 4, 8, 16, 24, 32, 48 dp ; rayon 8 dp ; cible tactile minimale
48 dp (boutons, champs, lignes de liste ≥ 56 dp) ; contenu plafonné à 1 280 dp,
formulaires à 720 dp.

## Composants (`lib/core/widgets`, `lib/shared/widgets`)

| Composant | Rôle |
| --- | --- |
| `AppButton` | Principal, secondaire, danger, texte ; état de chargement. |
| `AppTextField` (+ `.amount`, `.quantity`) | Libellé, « * » si obligatoire, validation en français, suffixe FCFA. |
| `AppCard`, `AppMetricCard`, `AppSectionHeader`, `AppResponsiveGrid` | Cartes, indicateurs chiffrés, titres de section, grille adaptative. |
| `AppBadge` | Statut court coloré. |
| `AppDialog`, `AppConfirmDialog` / `showAppConfirmDialog` | Dialogues et confirmation explicite. |
| `AppBottomSheet` / `showAppBottomSheet` | Feuille modale (choix d'un produit). |
| `AppDropdown`, `AppSearchField`, `AppDatePicker` | Sélection, recherche, date (calendrier français). |
| `AppEmptyState`, `AppLoadingState`, `AppErrorState`, `AppAsyncView` | États vide, chargement, erreur ; `AppAsyncView` les applique à toute valeur asynchrone. |
| `AppSnackbar` | Confirmation ou erreur courte. |
| `AppSyncStatus`, `AppOfflineIndicator`, `PendingBadge` | État de synchronisation, bandeau hors ligne, mention « En attente ». |
| `PageLayout` | En-tête de page, retour, largeur plafonnée, défilement. |

`AppLoadingIndicator` a été renommé `AppLoadingState`.

Ajouts du Tome 4 : `CartEditor` / `CartLineTile` (saisie d'articles),
`showPaymentDialog` (montant plafonné, mode, date réelle, référence,
commentaire), `showQuickCustomerDialog`, `PaymentsCard` (historique des
paiements), `ContactButtons` (appel et WhatsApp), badge d'état de photo.

## Navigation adaptative

| Largeur | Navigation |
| --- | --- |
| ≥ 1 000 dp (tablette paysage, 9 rubriques dont Ventes) | Barre latérale permanente étendue (icône + libellé). |
| 600–999 dp (tablette portrait) | Barre latérale compacte (icône + petit libellé). |
| < 600 dp | Menu latéral escamotable (bouton Menu). |

La barre supérieure affiche la rubrique, la date du jour et l'état de
synchronisation (cliquable vers l'écran Synchronisation). L'orientation n'est
pas verrouillée.

## Règles d'écriture

Libellés courts en français, montants en FCFA sans décimale (`12 500 FCFA`),
quantités sans zéro inutile (`2,5`). Les messages d'enregistrement disent
« Envoi au serveur dès que possible » : jamais de succès serveur supposé.

Thème sombre : non fourni (fond blanc demandé) ; reporté au backlog.
