# TRADE PRO — identité visuelle

Planche de contrôle : `apercu.html` (ouvrir dans un navigateur).
Toutes les ressources sont produites par `tool/branding/trade_pro.py` à partir
d'une seule géométrie : ne pas retoucher les fichiers à la main, modifier le
script puis régénérer.

```
python tool/branding/trade_pro.py <Montserrat[wght].ttf>   # génère tout ici
python tool/branding/trade_pro.py --integrer                # copie les icônes Android validées
```

## Concept

- **Symbole TP** : T et P partagent le même fût ; la panse du P contient trois
  **barres de croissance** ; une **flèche ascendante** en sort par le haut à
  droite. La flèche est détourée par un masque vectoriel (aucun contour
  coloré) : elle reste nette sur tous les fonds et en version transparente.
- **Nom** : « TRADE PRO » en Montserrat ExtraBold (800), lettres légèrement
  espacées, converti en tracés (aucune police requise pour l'afficher).
  « TRADE » porte la couleur de structure, « PRO » la couleur de croissance.
- Les pictogrammes et libellés publicitaires (STOCKS, VENTES…) ne font pas
  partie du logo.

## Palette officielle

| Couleur | Code | Rôle |
| --- | --- | --- |
| Bleu nuit | `#172B4D` | Couleur dominante : lettres, navigation, confiance |
| Vert profond | `#176B4D` | Croissance, commerce, actions principales |
| Turquoise | `#28A7A0` | Accent technologique (barres, flèche sur fond sombre) |
| Vert clair | `#E5F3EB` | Fonds d'accent, barres sur fond sombre |
| Bleu clair | `#EAF1FA` | Fonds d'information |
| Blanc | `#FFFFFF` | Cartes, logo sur fond sombre |
| Fond clair | `#F5F7FA` | Fond de l'application |
| Texte principal | `#202B38` | Texte |
| Texte secondaire | `#758195` | Grands textes secondaires uniquement (3,9:1) ; texte courant : `#5F6E82` (5,2:1) |

Contrastes mesurés : bleu nuit / blanc 14,1:1 ; vert profond / blanc 6,5:1 ;
turquoise / bleu nuit 4,8:1. Le turquoise sur blanc (2,95:1) n'est jamais
utilisé pour du texte.

## Déclinaisons et règles d'usage

| Déclinaison | Fichiers | Usage |
| --- | --- | --- |
| Principal | `trade_pro_principal_*` | Symbole + nom sur deux lignes (compact) |
| Horizontal | `trade_pro_horizontal_*` | En-têtes, barres de navigation larges |
| Vertical | `trade_pro_vertical_*` | Écrans d'accueil, connexion |
| Symbole | `trade_pro_symbole_*` | Icônes, espaces réduits |
| Symbole compact | `trade_pro_symbole_compact_*` | 16 à 28 px (sans barres, flèche épaissie) |
| Icône | `trade_pro_icone*` | Icône carrée de l'application (fond bleu nuit) |

Suffixes : `couleur` (fonds clairs), `claire` (fond **bleu nuit**),
`mono-sombre` (une encre bleu nuit), `mono-claire` (blanc — à utiliser sur
**vert profond**, photos et fonds de couleur, où le turquoise manque de
contraste). Tous les logos sont **transparents** (sans arrière-plan) ; seule
l'icône possède un fond.

Ne pas : déformer, recolorer hors palette, ajouter ombre ou dégradé, placer
la version couleur sur fond sombre, réduire le symbole complet sous 28 px
(utiliser le symbole compact).

## Fichiers

- `svg/` : 24 SVG vectoriels purs (sans image intégrée, sans texte).
- `png/` : exports haute résolution transparents (logos 2400 px de large,
  vertical 1600 px, symboles 1024 px, icône 1024 px).
- `android/` : sources SVG de l'icône adaptative (couche avant, monochrome),
  icône classique et logo de l'écran de lancement ; `android/res/` : PNG par
  densité, copiés dans `android/app/src/main/res` après validation.

## Licence de la police

Montserrat — Copyright The Montserrat Project Authors, SIL Open Font
License 1.1. Seuls les tracés des lettres du nom sont utilisés ; la police
n'est ni redistribuée ni embarquée dans l'application.
