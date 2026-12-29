# JOURNAL — agent d'amélioration continue

## 2026-12-21 — Journal « À table », validation sur TestFlight
- Premier frein, il faut ouvrir « Autres » pour chercher, scanner un code ou écrire. Les quatre entrées passent sous la dictée.
- Deuxième frein, le total ne dit pas quoi retenir. Relier le bilan aux repas saisis et conserver le détail des cinq apports.
- Troisième frein, une page vide le lendemain. À l'heure du repas, proposer une idée compatible avec les choix connus, sans ajouter de repas à la place de la personne.
- Arthur a demandé le build TestFlight du Journal présenté dans le chat, avec plus de relief, une dictée retravaillée et une ouverture plus fluide. Après les captures sur iPhone 16, il a validé « À table » et demandé la parution sur l’App Store, idéalement avec Xcode 27.

## 2026-12-16 — Passage 1 : amorçage
- Tâche : création de `docs/agent/` (BACKLOG, JOURNAL, DA-AUBE) après audit en lecture seule du démarrage, des pop-ups et des couleurs en dur. Aucun code modifié.
- PR : voir le compte rendu.
- Constats clés : brief du jour en `fullScreenCover` automatique au lancement (`ContentView.swift:425`) ; init synchrone avec RevenueCat, analytics et cache disque (`HealthMapApp.swift:26-59`) ; 176 couleurs en dur dans 19 fichiers ; app forcée en clair (`HealthMapApp.swift:77`).
- Chaîne de livraison : `gh pr list/create/merge` (porcelaine) est refusé (GraphQL) → utiliser `gh api repos/.../pulls`.
- Dernier build main en échec : accord Apple manquant (action d'Arthur).
- Reste : P0 vitesse de lancement, puis P0 pop-ups.
- Notes Obsidian à reporter : `Frontend iOS (SwiftUI).md` (DA Aube décidée le 16/12/2026) ; nouvelle ADR « DA Aube ».
- Incident CI : le job `tests` de la PR #350 a été annulé après 15 min sans étape en échec (annulation côté runner) ; `gh api …/rerun-failed-jobs` renvoie 403 (« Resource not accessible by integration »). Relance par un commit de docs réel.

## 2026-12-16 (19 h) — Passage 2 : reprise de la PR #350
- La CI de #350 avait été annulée côté runner ; relance par ce commit de journal. Docs seules, aucun code.
- Dès que `tests` est vert : fusion de #350, puis Z0a (couleurs et matière Aube) au passage suivant.

## 2026-12-16 (21 h) — Passage 3 : Z0a couleurs et matière (PR #351)
- Fait : tokens Aube dans `KiwiDS.swift`, `KiwiVerre.swift` (fond FFF8F0 + halos, carte blanc 84→60 %, ombre chaude, bouton principal orange, macros), `Color+Theme.swift`, `KiwioPalette.swift`, `HealthScale` ; famille `teinteKiwi*` → orange ; fond de lancement ; CLAUDE.md §2.3, DESIGN-PAGES.md, DA-AUBE.md (écarts WCAG documentés).
- Écarts assumés : textes secondaire/accent/rouge/jaune/vert assombris pour tenir 4,5:1 ; bouton orange un cran plus profond (voir DA-AUBE.md).
- Limites : le workflow Screenshots n'est pas lançable par l'agent (403) → aucune capture vue ; compilation vérifiée par la CI seulement.
- Reste : Z0b ; micronutriments (Z5) ; mode sombre ; renommer `teinteKiwi*`/`kiwiGreen` (Z11).
- Notes Obsidian à reporter : `Frontend iOS (SwiftUI).md` (tokens Aube) ; ADR « DA Aube ».
- CI : le code (f9f1f63) a passé `tests` ; le run du commit de docs suivant a été annulé côté runner, relancé par ce commit.

## 2026-12-16 (23 h) — Passage 4 : reprise de #351
- Le job `tests` du dernier commit avait été annulé côté runner (15 min) ; le code f9f1f63 avait passé. Relance par ce commit de journal, fusion si vert.

## 2026-12-17 (1 h) — Passage 5 : Z0b mouvement et lancement
- Fait : clé `CADisableMinimumFrameDurationOnPhone` (120 Hz) ; `KiwiMotion` : entrée/jauge/soft/snap en ressorts + `kiwiFondu` (Reduce Motion) ; remplacement de ~80 courbes `easeInOut/easeOut` dans 31 fichiers ; splash plancher 0,9 → 0,6 s ; `LancementMesure` (processus → fin du splash) affiché dans le badge de build du Profil (« 2.0.5 (N) · lancement 1,2 s »).
- Limites : compilation vérifiée par la CI seulement ; aucune capture (workflow Screenshots non lançable).
- Reste : squelettes, différé des services au lancement (après première mesure), transitions partagées.
- Notes Obsidian à reporter : `Frontend iOS (SwiftUI).md` (vocabulaire de mouvement = ressorts ; 120 Hz ; mesure du lancement).

## 2026-12-17 (3 h) — Passage 6 : Z1 Journal, tranche 1
- Fait : `dsSquelette` (squelette partagé, Reduce Motion respecté) ; le libellé du jour respire pendant le chargement de l'archive au lieu d'un spinner.
- Limites : compilation vérifiée par la CI seulement ; aucune capture. Passage volontairement court : pas de changement visible large sans pouvoir le regarder.
- Reste : Z1 (cartes du Journal), puis Z2.

## 2026-12-17 (19 h) — Passage 7 : Z1 Journal, tranche 2 (PR #354)
- Fait : la mosaïque des repas utilise `dsSquelette` pendant le chargement d'un jour d'archive (plus de créneaux faussement vides). Petit changement volontaire : compilation seule vérifiable (CI verte), aucune capture.
- Reste : transitions partagées du Journal, puis Z2 Saisie.
- CI : le run du commit de docs a échoué en 3 min (code 70, infra) ; le code (mosaïque) avait passé tests. Relancé par ce commit.

## 2026-12-17 (21 h) — Passage 8 : Z2 Saisie, tranche 1
- Fait : la bulle de dictée (orbe liquide + face du micro) était restée verte alors que le bouton Dicter est orange : elle passe à l'orange Aube via des tokens `dictee*` (`KiwiDS.swift`). Gratification d'ajout : coche en vert « atteint », jauge du gain en orange (plus de dégradé vert → orange brun).
- Limites : compilation vérifiée par la CI seulement ; aucune capture (workflow Screenshots non lançable : 403).
- Reste : suite de Z2 (voir BACKLOG).
- Build main précédent : #916 (TestFlight vert).

## 2026-12-17 (23 h) — Passage 9 : Z2 Saisie, tranche 2
- Fait : hachures du surplus des macros, aura de la bulle de dictée (verte, désormais orange) et fond opaque de la feuille de dictée (vert pâle, désormais blanc chaud) lisent des tokens ; plus de couleur écrite en dur dans ces trois endroits.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (workflow Screenshots non lançable : 403 ; `gh pr` GraphQL refusé, REST utilisé).
- Reste : feuille de résultats de dictée, recherche, scanner (voir BACKLOG).

## 2026-12-18 (1 h) — Passage 10 : Z3 Progrès, tranche 1
- Fait : cercle et axes de la toile des apports sur tokens chauds (plus de gris froid en dur) ; le pourcentage central roule quand on change d'apport. Z2 jugée terminée côté couleurs.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots non lançable : 403).
- Reste : voir BACKLOG (Z3).

## 2026-12-18 — Z3 tranche 2 (Progrès et Suivi)
- Bilan de la semaine : le spinner de préparation est remplacé par le squelette partagé (`dsSquelette`) sur le sous-titre ; la carte garde sa forme.
- Reste de Z3 : courbes en Swift Charts, captures (workflow Screenshots non lançable par l'agent).
- Notes vault à reporter : aucune.

## 2026-12-18 (19 h) — Z4 Plan, tranche 1
- Friction : (1) cul-de-sac « Aucune analyse disponible » sans action ; (2) spinner à la place du graphe ; (3) légende lue « vert/bleu/gris » alors que les teintes sont orange/rouge/brun. Traité : 1, 2, 3 ; couleurs en dur du graphe (6 hex + 3 RVB) passées aux tokens.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots non lançable). Écran à regarder : Plan (chargement, vide, graphe).
- Reste : feuille du nœud, puis Z5.
- CI : 1er run en échec d'infra (« Unable to find a device matching the provided destination »), aucun test lancé ; relance par ce commit de journal.

## 2026-12-18 (21 h) — Z5 Compléments, tranche 1
- Friction : (1) cul-de-sac « Rien à ajouter » sans action ; (2) spinner « Chargement… » à la place de la mosaïque ; (3) portes Premium dans chaque fiche d'apport (à regrouper). Traité : 1 et 2.
- Limites : compilation vérifiée par la CI seulement ; aucune capture. Écran à regarder : Compléments (chargement, vide).
- Reste : voir BACKLOG (Z5).

## 2026-12-18 (23 h) — Z6 Profil et Réglages, tranche 1
- Friction : (1) deux rappels Premium empilés (carte du haut + ligne « Abonnement · Gratuit ») ; (2) l'identité n'était qu'une ligne de 40 pt dans la liste ; (3) pas de lien identité → objectif. Traité : 1 et 2.
- Fait : carte d'identité (avatar 64 pt, prénom en titre, e-mail, chevron) ; ligne « Abonnement » masquée tant que la carte Premium est visible ; interrupteur sans RVB ni noir en dur.
- Limites : compilation vérifiée par la CI seulement ; aucune capture. Écran à regarder : Réglages (en haut), avec et sans offre Premium.
- Reste : voir BACKLOG (Z6).

## 2026-12-19 (1 h) — Z7 Onboarding, tranche 1
- Friction : (1) trois pages de texte avec une simple icône : rien ne montre ce que l'app fera ; (2) la page de garde répète la promesse de l'accueil ; (3) dans le questionnaire, un choix unique demande un second toucher sur « Continuer ». Traité : 1. Les autres vont au BACKLOG.
- Fait : aperçu en carte de verre sur chaque page (apports, score, plan), bouton principal à 54 pt ; aucune couleur en dur ajoutée.
- Limites : compilation vérifiée par la CI seulement ; aucune capture. Écran à regarder : Onboarding, pages 2 à 4.
- Notes vault à reporter : aucune.

## 2026-12-19 (19 h) — Z8 Paywall, tranche 1
- Friction : (1) chargement des offres = spinner, écran vide d'offres ; (2) captures d'exemple de la feuille « limite » en gris/vert froid, hors Aube ; (3) comparatif à relire. Traité : 1 et 2.
- Fait : squelette de deux formules + bouton à la place du loader ; palette des captures sur tokens (fond, carte, encre, trait, alerte) ; cadre du téléphone d'exemple sur l'encre chaude.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots refusé : 403). Écrans à regarder : Premium (chargement), feuille « limite du jour ».
- Notes vault à reporter : aucune.

## 2026-12-19 (21 h) — Z9 Pop-ups et feuilles, tranche 1
- Friction : (1) alerte modale d'appareil modifié au lancement, qui bloque l'écran ; (2) brief/récap du jour qui s'ouvre seul au lancement (voie B, au BACKLOG) ; (3) une fiche sans détents. Traité : 1 et 3.
- Fait : bandeau de verre fermable (44 pt, Reduce Motion) 3 s après le premier écran ; fiche « point d'attention » en mi-hauteur puis pleine hauteur.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots refusé : 403). Écran à regarder : Bilan → point d'attention.
- Notes vault à reporter : aucune.

## 2026-12-19 (23 h) — Z10 Widgets et partage, tranche 1
- Friction : (1) widgets restés sur la palette verte d'octobre, hors Aube ; (2) bouton « Dicter » du widget vert alors que l'action principale est orange partout ailleurs ; (3) pas de capture pour juger. Traité : 1 et 2.
- Fait : fond d'accueil chaud (orange de marque 4,9:1 sous le blanc), boutons d'action en dégradé orange avec ombre chaude, énergie jaune Aube, carte d'activité en direct sur l'encre chaude, couleurs centralisées dans `TeinteW`. Aucune logique touchée.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots refusé : 403). Écrans à regarder : widgets Journée et Apports (petit/moyen), Dynamic Island, aperçus Réglages. Texte blanc sur bouton orange ≈ 3,3:1 (gras seulement).
- Notes vault à reporter : aucune.

## 2026-12-20 (1 h) — Z11 Revue d'ensemble, tranche 1
- Friction : gris froids iOS (60/60/67) et bruns en dur sur un fond chaud Aube ; traité. Aucune logique touchée.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots refusé). Écrans à regarder : Progrès (courbes), dictée, récap du jour.
- Notes vault à reporter : aucune.

## 2026-12-20 (3 h) — Z11 Revue d'ensemble, tranche 2
- Friction : gris froids iOS dans l'anneau de cause, étincelles indigo hors Aube, hex en dur dans la gerbe d'eau. Traité. Aucune logique touchée.
- Limites : compilation vérifiée par la CI seulement ; aucune capture (Screenshots refusé). Écrans à regarder : Compléments (anneau de cause), gerbe d'eau du Journal, étincelles de fin de série.
- Notes vault à reporter : aucune.

## 2026-12-20 (19 h) — Z11 Revue d'ensemble, tranche 3 (audit, sans code Swift)
- Friction : l'app est cohérente en couleurs ; les tokens Aube couvrent désormais toutes les vues. Aucune PR visible possible sans captures : tout le reste de Z11 (mode sombre, Dynamic Type, relecture sur images) demande de VOIR l'app, et le workflow Screenshots m'est refusé (403).
- Fait : balayage complet des couleurs en dur (résultat dans BACKLOG, Z11 tranche 3) ; audit produit du dimanche, 5 idées classées dans IDEES.md (Siri, écriture Apple Santé, favoris, rappel intelligent, partage du récap).
- Limites : docs seulement ; aucune capture. Écrans à regarder (lancés depuis le poste d'Arthur) : tous, en priorité Journal, Progrès, Compléments, Profil, en taille de texte AX3 et en mode sombre.
- Notes vault à reporter : aucune.

## 2026-12-22 (1 h) — Repas favoris, maquette (voie B)
- Aucun travail inachevé, aucune PR ouverte ; refonte visuelle faite (reste Z11 : captures, mode sombre, Dynamic Type, qui demandent de voir l'app).
- Fait : maquette `docs/agent/maquettes/favoris.html` (idée 3 de IDEES.md), PR brouillon `a-valider`. Aucun code Swift.
- Reste : attendre l'accord d'Arthur (étiquette `valide`).
- Notes vault à reporter : aucune.
