# BACKLOG — agent d'amélioration continue Kiwio

> ⛔ **LIS D'ABORD `docs/agent/MISSION-UX.md`** (priorité d'Arthur du 18/12/2026 : friction, rétention, « pré-mâcher », boutons, accessibilité). Elle prime sur l'ordre des zones ci-dessous et corrige ton prompt (TestFlight OK, version 2.1.0 à ne jamais toucher, Journal/Dicter réservés). **Puis `docs/agent/AUDIT-FLUIDITE-2026-12-18.md`** : défauts vérifiés de fluidité (F1–F7) et de marque (B1–B5) ; chaque passage fluidité met ce tableau à jour (fichier:ligne, chiffre avant/après).

Dernière mise à jour : 2026-12-16 (Z0a faite). Voie A = fusion autonome si CI verte ; voie B = PR brouillon `a-valider` + maquette HTML.

## Plan de refonte (une zone par passage)
- [x] **Z0a Couleurs et matière** (16/12, PR #351) : tokens Aube (`KiwiDS`, `KiwiVerre`, `Color+Theme`, `KiwioPalette`), famille `teinteKiwi*`/`kiwiGreen` basculée sur l'orange (noms à renommer en Z11), échelle de score (vert « atteint »), fond de lancement `#FFF8F0`, CLAUDE.md §2.3, DESIGN-PAGES.md. **Reste de Z0a** : micronutriments (`#F2701F/#E5484D/#F5B82E`) non recolorés (10 apports doivent rester distincts → Z5) ; mode sombre non décidé (`HealthMapApp.swift:77` force `.light`) ; widgets/Partage ont leur palette (Z10) ; captures non vues (workflow Screenshots non lançable par l'agent : 403).
- [x] **Z0b Mouvement et lancement** (17/12) : clé 120 Hz (`Info.plist`), tokens `kiwiEntrance/Gauge/Soft/Snap` passés en ressorts, ~80 `easeInOut/easeOut` remplacés par les tokens (restent volontairement : pulsations `repeatForever`, rotation/shimmer `linear`, courbe du plan), splash 0,9 → 0,6 s, durée de lancement dans le badge du Profil (`LancementMesure`). **Reste de Z0b** : composant de squelette partagé (`DashboardSkeletonView` existe mais n'est branché nulle part) ; différer analytics/RevenueCat/URLCache (risque d'événements perdus, à mesurer d'abord avec le nouveau badge) ; `.contentTransition(.numericText())` ; `matchedGeometryEffect`/`navigationTransition(.zoom)`.
- [ ] **Z1 Journal** (tranche 1, 17/12, PR agent/2026-12-17-z1-journal) : composant `dsSquelette` (`KiwiSquelette.swift`) branché sur le libellé du jour (remplace le spinner). **Tranche 2 (PR #354)** : la mosaïque des repas respire pendant le chargement d'un jour d'archive. **Reste de Z1** : transitions partagées, relecture visuelle sur captures (workflow Screenshots non lançable).
- [ ] **Z2 Saisie** (tranche 1, 17/12, PR agent/2026-12-17-z2-saisie) : bulle de dictée et micro passent à l'orange Aube (tokens `dictee*`), gratification d'ajout (coche verte « atteint », jauge orange). **Tranche 2 (23 h)** : hachures du surplus de `BarreMacro`, aura de la bulle de dictée (verte → orange) et fond opaque de la feuille de dictée passent aux tokens (`surplus*`, `dsFeuilleOpaque`). **Reste de Z2** : feuille de résultats de dictée, recherche, scanner code-barres, Nutri-Score (couleurs officielles : à garder), parcours en moins de taps (voie B).
- [ ] **Z3 Progrès et Suivi** (tranche 1, 18/12) : toile des apports (cercle et axes en gris froid `E6E6EA/E9E9EC`) passe aux tokens chauds `dsTrait`/`dsSeparateur` ; le pourcentage au centre roule (`numericText`) quand on change d'apport. **Z2 : plus de couleur Aube à reprendre** (le reste est blanc/noir neutre ou Nutri-Score officiel). **Reste de Z3** : spinner du bilan de la semaine (`BilanSemaineSheet.swift:365`) → squelette, courbes en Swift Charts, captures.
- [ ] **Z4 Plan** (tranche 1, 18/12) : couleurs en dur du graphe → tokens chauds, légende VoiceOver sans couleur, chargement = graphe d'exemple estompé (plus de spinner), état vide = bouton « Préparer mon plan ». **Reste** : feuille du nœud (`PlanSolutionsComponents`), captures.
- [ ] **Z5 Compléments** (tranche 1, 18/12) : chargement = mosaïque-squelette (plus de spinner), état vide = bouton « Actualiser mon bilan » (plus de cul-de-sac). **Reste** : gris des freins (`AnneauDeCause.swift:30`, `48484A`/système) à passer en tokens chauds, micronutriments `#F2701F/#E5484D/#F5B82E`, un seul rappel Premium (`FicheApport.swift:474`, `CauseApportSheet.swift:107`), captures.
- [ ] **Z6 Profil et Réglages** (tranche 1, 18/12) : carte d'identité en tête (avatar 64 pt, prénom en titre), plus de ligne « Abonnement · Gratuit » quand la carte Premium est visible, interrupteur sur tokens. **Reste** : `WidgetsReglagesView` (aperçus verts, lié à B2), `EditProfileView` (801 l., polices en dur), sous-pages, captures.
- [ ] **Z7 Onboarding et questionnaire** (tranche 1, 19/12) : les 3 pages d'introduction montrent un aperçu en carte de verre (apports colorés, score + barres, volets du plan) au lieu d'un disque d'icône ; bouton principal à 54 pt. **Reste** : questionnaire (choix unique qui avance au toucher ? voie B à valider), `BilanComposants.swift:595` (teinte de peau en dur, donnée métier), écran d'accueil `LandingView`, captures.
- [ ] **Z8 Paywall et comparatif** (tranche 1, 19/12) : captures de la feuille « limite » (palette froide `EEF3EA/1C1C1E/6E6E73`) passées aux tokens Aube ; chargement des offres = squelette (plus de `KiwiLoader`). **Reste** : `ComparatifPremiumView`, overlays d'offre (`teinteKiwi*` déjà orange), captures.
- [ ] **Z9 Pop-ups et feuilles** (tranche 1, 19/12) : l'alerte modale « Avertissement de sécurité » (appareil modifié) devient un bandeau de verre fermable, 3 s après le premier écran (`HealthMapApp.swift`) ; `AttentionDetailSheet` gagne détents medium/large, poignée, coins (seule fiche sans). **Reste** : brief/récap du jour qui s'ouvre seul au lancement (`ContentView.swift:436`, `proposerBrief`) et invitation notifications (`:874`) → carte dans le Journal ou ouverture au toucher = changement de parcours, voie B ; file d'attente unique (`FilePopups`) à maquetter ; alerte « session expirée » (`ContentView.swift:120`) ; 19 `.alert/.confirmationDialog` à relire.
- [ ] **Z10 Widgets et partage** (tranche 1, 19/12) : fond d'accueil des widgets du vert d'octobre à un dégradé chaud (`#C2540A` → `#8F3A12` → `#3A2018`, halo `#FFA45C`), boutons d'action en dégradé orange Aube (plus de vert), énergie `#F5B82E`, carte d'activité en direct sur l'encre chaude ; couleurs `Color(red:)` ramenées en hex centralisés dans `TeinteW`. **Reste** : teintes d'apports sur fond sombre à vérifier sur captures, fond d'écran factice des aperçus Réglages (`WidgetsReglagesView.swift:367`, volontairement coloré), variantes Teinté/Transparent, captures.
- [ ] Z11 Revue d'ensemble (tranche 1, 20/12) : gris froid `Color(red:60,60,67)` (courbes, pointillés, dictée) et brun `Color(red:40,30,20)` du récap passés aux tokens `dsSecondaire`/`dsEncre`, `3A3833` du Premium → `dsTexte`. **Tranche 2 (20/12, 3 h)** : gris des freins de l'anneau de cause → `dsSecondaire/dsTertiaire/dsTrait`, étincelles sans indigo (`dsAccentVif/dsARenforcer/dsAccent`), gerbe d'eau sans hex en dur. **Tranche 3 (20/12, 19 h) : bilan.** Balayage des couleurs en dur dans `Views/`, `App/`, `ViewModels/` : il ne reste que des cas voulus (Nutri-Score officiel `FoodHitRow.swift:129`, teinte de peau `KiwiSigne`, fond factice des aperçus widgets, interpolation `RecapDuJourView.swift:704`). Les teintes bleues de `GamificationService.swift:467`, `FoodScanService.swift:22/89` et `premiumTease*`/`premiumBadge` (`Color+Theme.swift`) ne sont lues par aucune vue : code mort à supprimer plus tard (invisible, donc pas fait). `LimiteDuJour.swift` (23 `.font(.system(size:))`) est un faux téléphone d'exemple : tailles fixes voulues. **Reste** : mode sombre (décision d'Arthur), Dynamic Type des ~280 `.font(.system(size:))` de `Views/` à trier texte/icône (gros chantier, à faire avec captures AX3), captures de tous les écrans (Screenshots refusé : 403, à lancer depuis le poste d'Arthur).

## P0 — Vitesse de lancement (voie A)
Constats (HealthMap/App/HealthMapApp.swift, `init()` synchrone sur le thread principal avant le premier écran) :
- [ ] `:26` `CrashReportingService.shared.start()` : légitime en premier, mais mesurer son coût.
- [ ] `:34` `SupabaseService.shared.configure()` : client + Keychain, probablement nécessaire à la session ; à mesurer.
- [ ] `:43` `Purchases.configure(...)` : RevenueCat fait du réseau/disque au configure. Candidat n°1 à différer (après le premier écran) ou à lancer hors main thread si le SDK le permet ; vérifier que `SubscriptionService` tolère l'ordre.
- [ ] `:51` `AnalyticsService.shared.start()` + `.track(.appLaunched)` : différable après le premier affichage.
- [ ] `:41` `URLCache.shared = URLCache(... 150 Mo)` : création du cache disque au démarrage, différable.
- [ ] `:81-` `.task` sur la racine : `pushService.refreshAuthorizationStatus()` puis `DeviceIntegrityService.check()` ; vérifier qu'ils ne bloquent pas le rendu.
- [ ] Parcours profil/bilan : vérifier que le Journal s'affiche depuis le cache (`LecturesDuJournal`, `CopieDeDemarrage`, session gardée existent déjà) sans spinner ; afficher des squelettes sinon.
- [ ] Mesure : ajouter un signpost `os_signpost` du `init()` au premier écran utile pour chiffrer avant/après.

## P0 — Pop-ups (voie A pour le timing, B si un écran disparaît)
Inventaire : 87 `.sheet/.fullScreenCover/.alert/.confirmationDialog` dans HealthMap/. Automatiques à l'ouverture :
- [ ] **Brief / Récap du jour** : `ContentView.swift:425` `.fullScreenCover(isPresented: $afficheBrief)`, déclenché par `presenter(_:)` (`:1072`) via `momentOpportun` (`:1055`), appelé `:756`, `:1013`, `:1048`. S'ouvre tout seul au lancement, ce qui contredit la règle d'Arthur « jamais d'auto-feuille au lancement ». À transformer en carte/bannière dans le Journal ou ouverture sur tap (changement de parcours : probablement voie B ; la partie « retirer l'attente réseau avant affichage » est voie A).
- [ ] **Invitation notifications** : `ContentView.swift:841` `.sheet($afficheInvitationNotifs)` (armée `:932`), s'ajoute au brief.
- [ ] **Récap animé fin de questionnaire** : `ContentView.swift:777` `.fullScreenCover($afficheRecap)` (OK car suite d'une action utilisateur, à garder).
- [ ] **Alerte « Avertissement de sécurité »** (jailbreak) : `HealthMapApp.swift:98`, déclenchée au lancement par le `.task`. Passer en bannière discrète, hors file de lancement.
- [ ] **Alerte « Ta session a expiré »** : `ContentView.swift:120`, légitime mais à passer dans la file unique.
- [ ] **Paywall via deep link** : `ContentView.swift:620`.
- [ ] Objectif : UNE file d'attente avec priorité (type `FilePopups`), apparition rapide, plus d'attente d'état réseau (`BriefDuJourStore.statutNotificationsMemorise` évite déjà d'attendre iOS, bien).

## P1 — Saisie (voie B si la structure change)
- [ ] Parcours questionnaire, dictée (`Views/MealScan/EcouteDictee.swift`), photo, recherche, check-in : cartographier les taps nécessaires par action, proposer raccourcis/récents/valeurs par défaut. Maquette avant tout code.

## P1 — DA Aube (voir DA-AUBE.md)
Audit couleurs en dur : 176 occurrences de `Color(hex:`, `kiwiGreen`, `.green` dans 19 fichiers. Les plus chargés :
- [ ] `Views/Shared/KiwiVerre.swift` (42) — matière verre, à aligner sur la spec Aube (84→60 %, liseré 0,5 pt, ombre chaude, rayon 24)
- [ ] `Utilities/Color+Theme.swift` (41) — `kiwiGreen #5DA838` (`:93`), `kiwiGreenSoft #EAF3DE`, `kiwiGreenInk #3B6D11` (`:220-222`)
- [ ] `Utilities/KiwioPalette.swift` (17)
- [ ] `Views/Shared/KiwiMascotte.swift` (9, vert à conserver : mascotte)
- [ ] `Services/FoodScanService.swift` (9), `Services/GamificationService.swift` (8) — couleurs dans des services, à déplacer vers les tokens
- [ ] `Views/Recommendations/PlanGraphComponents.swift` (7), `Views/Paywall/LimiteDuJour.swift` (6), `Views/MealScan/EcouteDictee.swift` (6), `Models/AIAnalysisV2.swift` (6), `Views/Profile/WidgetsReglagesView.swift` (5), `Views/Shared/KiwiDS.swift` (5)
- Tokens centraux à basculer : `KiwiDS.swift:125` `dsFond #EEF2EC` (→ `#FFF8F0` + halos), `:127` `dsCarte` (→ verre), `:187` `dsAccent` (vert → dégradé orange), `:195` `dsCouvert #4C982B`, `:197` `dsVoile`, `:204` `dsACombler #FF3B30` (→ `#E5484D`), macros `:217-220`.
- [ ] **PR 1** : bascule des tokens centraux + CLAUDE.md §2.3 + DESIGN-PAGES.md + adapter les tests de couleurs.
- [ ] Puis un écran par passage : Journal, Progrès, Plan, Compléments, Réglages, onboarding, paywall, dictée.
- [ ] Mode sombre : `HealthMapApp.swift:77` force `.light` ; décision sombre à prendre (voir DA-AUBE.md).

## P2 — Fluidité (voie A)
- [ ] `App/ContentView.swift` fait 1228 lignes avec ~15 `@State` d'affichage : recalculs de vue, à profiler.
- [ ] Listes lourdes, animations, tâches redondantes, images non redimensionnées (à auditer).

## P2 — Fiabilité (voie A)
- [ ] États vide / erreur / hors ligne par écran ; accessibilité ; tests sur zones fragiles (file de pop-ups quand elle existera).

## P3 — Idées de parcours (voie B, à proposer avant de maquetter)
- (vide)

## Actions d'Arthur en attente
- **Accord Apple à signer** : le dernier run « Build & Deploy to TestFlight » sur main (run 46289329240, 2026-11-29) a le job `tests` vert mais `build-and-upload` en échec : « A required agreement is missing or has expired » (App Store Connect → Accords). Aucun build TestFlight depuis.
