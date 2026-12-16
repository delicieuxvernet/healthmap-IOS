# DA « Aube » — décidée par Arthur le 16/12/2026

Remplace la règle 8 de `CLAUDE.md` §2.3 (fond neutre, cartes sans ombre, vert réservé à l'interactif). Le reste de `CLAUDE.md` s'applique.

## Principe
Plus clair et plus chaud, façon app Santé d'Apple : grands titres, grandes cartes arrondies (rayon 24), anneaux, gros chiffres, peu de mots. 60 % neutre chaud, 30 % encre, 10 % accent.

## Tokens
| Rôle | Valeur |
|---|---|
| Fond de base | `#FFF8F0` |
| Halo haut-gauche | `#FFEBC2` |
| Halo bas-droite | `#FFD9D0` |
| Encre | `#2B1D16` |
| Texte secondaire | `#8C7567` |
| Accent (dégradé) | `#FFA45C` → `#F2701F` (à 55 %) → `#DD5A0B` |
| Texte d'accent | `#C2540A` |
| Texte sur accent | `#FFFFFF` |
| Alerte | `#E5484D` |
| Énergie / jaune | `#F5B82E` |
| Objectif atteint | `#6BAF5B` (le vert ne sert plus qu'à « atteint » ; logo et mascotte kiwi restent verts) |
| Macros | protéines `#E5484D`, glucides `#F5B82E`, lipides `#F2701F`, fibres `#6BAF5B` |
| Micronutriments | `#F2701F`, `#E5484D`, `#F5B82E` |

## Matière verre
- Dégradé blanc de 84 % à 60 % d'opacité
- Liseré intérieur blanc de 0,5 pt
- Ombre chaude `rgba(140,60,10,0.22)`, rayon 32, décalée de 12 vers le bas
- Rayon des cartes : 24

## Règles
- Au plus 4 tailles de police et 2 graisses par écran
- Espacements multiples de 4 ou 8
- Accent réservé à ce qui compte (action principale, alerte)
- Mouvement subtil (respecter Reduce Motion)
- Zones tactiles ≥ 44 pt
- Dynamic Type bridé
- Contraste WCAG : 4,5:1 pour le texte courant, 3:1 pour le gras de 17 pt et plus

## Écarts assumés avec la maquette (WCAG, Z0a du 16/12/2026)
Les valeurs de la maquette ne tiennent pas le contraste demandé en texte ; les jetons de TEXTE sont descendus d'un cran, les objets graphiques gardent la valeur d'origine.
| Rôle | Maquette | Code | Contraste obtenu |
|---|---|---|---|
| Secondaire (texte) | `#8C7567` (3,7 à 4,1:1) | `#775F50` (`dsSecondaire`) ; `#8C7567` reste `dsTertiaire` (objets) | 4,6 à 5,6:1 |
| Texte d'accent | `#C2540A` (3,5 à 4,4:1) | `#A84406` (`dsAccent`) | 4,6 à 5,7:1 |
| Bouton principal | `#FFA45C → #F2701F → #DD5A0B` (2,0 à 3,8:1 sous du blanc) | `#E8782A → #D9640F → #C2540A` | 2,9 · 3,6 · 4,6:1 (libellé 17 gras centré : 3:1) |
| Rouge texte | `#E5484D` | `#A63035` (`dsAComblerTexte`) | 5,2 à 6,4:1 |
| Jaune texte | `#F5B82E` | `#7F5400` | 5,6 à 6,3:1 |
| Vert « atteint » texte | `#6BAF5B` | `#356B2B` (`dsCouvertTexte`) | 5,5 à 6,1:1 |
Jauges et anneaux : `#6BAF5B` (2,5:1) et `#F5B82E` (1,7:1) restent sur piste neutre ; la valeur est toujours écrite en texte à côté.
Ombre des cartes : `dsCard` utilise rayon 32, décalage 12, `rgba(140,60,10,.22)` ; les petites matières (puces, boutons) gardent un rayon réduit.
Les teintes d'apport (vitamines, minéraux) ne sont pas encore recolorées : Z5 (Compléments).

## Variante sombre (à documenter par l'agent)
Statut : **non décidée**. Aujourd'hui l'app force le clair (`HealthMapApp.swift:77`, `.preferredColorScheme(.light)`). Règle par défaut : en cas de doute, garder les couleurs système en sombre. Proposition à valider (voie B) : fond `#1C1410`, cartes verre à 12 % de blanc, encre `#FFF3E8`, secondaire `#BFA899`, accent inchangé.

## Mise en œuvre
1. Audit des couleurs écrites en dur (voir BACKLOG.md, section DA).
2. UNE PR qui bascule les tokens centraux (`KiwiDS.swift`, `Color+Theme.swift`) vers Aube + met à jour `CLAUDE.md` §2.3 et `DESIGN-PAGES.md`.
3. Ensuite un écran par passage (Journal, Progrès, Plan, Compléments, Réglages, onboarding, paywall, dictée…).
