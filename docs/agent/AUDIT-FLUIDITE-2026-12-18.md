# Audit fluidité et produit : 18 déc. 2026

Demande d'Arthur : « relire l'entièreté du code, voir où sont les défauts, améliorer
considérablement… une app à gros budget, parfaitement fluide, et penser produit de A à Z
(icône, logo, favicon…) ». Ce fichier est le point de départ commun (Claude desktop et
agent quotidien). **Il se met à jour à chaque passage** : une ligne passe de ⏳ à ✅ avec le
numéro de PR, jamais l'inverse sans explication.

Méthode honnête : tout ce qui suit est **lu dans le code** (fichier:ligne). Rien n'est encore
**mesuré sur un téléphone**. Chaque ligne dit donc si le gain est « certain » (bug) ou
« à mesurer » (structure). Le badge en bas du Profil affiche déjà « lancement X,X s » :
c'est la mesure de référence à relever avant/après chaque lot.

Périmètre lu ce jour : démarrage (`HealthMapApp`, `ContentView`, `AuthViewModel`,
`DashboardViewModel.loadProfile`), conteneur d'onglets, ajout d'un repas (`MealScanView`,
`MealJournalViewModel`), bouton Dicter (`JournalSaisieBloc`), fond (`VerreFond`), marque
(icône, écran de lancement, widgets). 359 fichiers Swift, ~90 000 lignes : le reste est à lire
(voir « Zones non lues »).

## Ce qui est déjà sain (ne pas refaire)

- Fond de verre : un `Canvas` à 15 images/s (30 pendant un fondu), à l'arrêt hors écran, en
  économie d'énergie et sous « Réduire les animations » (`KiwiVerre.swift:258`).
- Formateurs de dates : mis en cache (`static let`) dans les vues ; aucun décodage JSON
  pendant le rendu.
- Ouverture sur la copie gardée sur l'appareil, sans attendre le réseau
  (`DashboardViewModel.afficherLaCopie`, `MealJournalViewModel.afficherLaCopie`).
- Lectures du journal qui se recouvrent fusionnées en une (`LecturesDuJournal`).

## Défauts vérifiés

| # | Constat | Preuve | Gain | Statut |
|---|---|---|---|---|
| F1 | **Flash noir au lancement en mode sombre.** L'app force le thème clair, mais l'écran de lancement système a une variante sombre **noire** : l'utilisateur voit noir, puis crème. | `LaunchScreenBackground.colorset` (variante `dark` = 0,0,0) et `HealthMapApp.swift:77` (`.preferredColorScheme(.light)`) | certain | ✅ lot 1 |
| F2 | **Les 5 onglets sont montés d'un coup au lancement** et chacun lance ses chargements (Progrès : rappels + `journal.load()` + bilan semaine ; Plan : analyse IA ; Réglages ; Compléments) alors que seul le Journal est visible. | `ContentView.swift:508` (`ForEach(Tab.allCases)`), `SuiviView.swift:178`, `RecommendationsView.swift:52`, `ReglagesView.swift:104` | à mesurer | ✅ lot 1 (montage différé de 1,2 s après l'accueil) |
| F3 | **Chaque changement de `DashboardViewModel` (23 `@Published`) réévalue les 5 onglets**, y compris les 4 cachés. `MealScanView` contourne déjà le problème à la main pour les poids (« sans réveiller les quatre autres onglets »). | `ContentView.swift:486-496` (même objet injecté partout) ; `MealScanView.swift:193` | à mesurer | ⏳ lot 4 : découper en objets par écran |
| F4 | **Après un ajout de repas, la confirmation attend 3 aller-retours réseau en série** : insertion → relecture de 14+ jours → composition des nouveaux aliments (`load()` finit par `await chargerCompositions()`), puis 450 ms fixes avant la carte de gratification. | `MealJournalViewModel.swift:178-240`, `MealScanView.swift:214-252` | à mesurer, probablement le « pop-up décalé » ressenti | ⏳ lot 2 : mise à jour optimiste + préchargement de la composition dès le choix de l'aliment |
| F5 | **96 délais écrits à la main** (`Task.sleep` / `asyncAfter`) pour ordonner les pop-ups : 11 dans `ContentView`, 8 dans `QuestionnaireContainerView`, 6 dans `MealScanView`… Au lancement : brief → +1,2 s offre de lancement ; onglet Journal → +0,9 s offre annuelle ; récap → +0,5 s invitation notifications ; tutoriel +1,0 s. Ils s'empilent et ne tiennent pas compte de l'appareil. | liste complète : `grep -rnE 'asyncAfter\|Task\.sleep' HealthMap` | certain (le principe), gain à mesurer | ⏳ lot 3 : une file de présentations (`PresentationQueue`) qui attend la fermeture de la précédente (événement, pas minuterie) |
| F6 | **La démarrage du profil attend la fin du splash.** `DashboardViewModel` n'est créé que dans `MainTabView`, après le plancher de 0,6 s et l'événement d'auth : le chargement n'est pas en parallèle du splash. | `ContentView.swift:19,83`, `ContentView.swift:279` | à mesurer | ⏳ à étudier après mesure de « lancement X s » |
| F7 | **Aucune mesure sur appareil** hors le chiffre du dernier lancement. Ni MetricKit (temps jusqu'au 1er dessin, blocages), ni `os_signpost`. D'où l'impression qu'on n'audite pas : on ne peut pas prouver un gain. | `Core/LancementMesure.swift` seul | — | ⏳ lot 5 : MetricKit + signposts, chiffres lus dans le badge |

## Marque : ce qui n'a pas suivi le passage à la DA « Aube »

| # | Constat | Preuve | Statut |
|---|---|---|---|
| B1 | **Icône de l'app : vert uni** (#5DA838) avec la tranche de kiwi. L'app, elle, est crème/pêche/orange : l'icône sur l'écran d'accueil et la fiche App Store racontent l'ancienne identité. | `AppIcon.png` | ⏳ décision d'Arthur (options en maquette dans le chat) |
| B2 | **Widgets : base verte** (`FondVerreW` « peint la base verte de la maquette », `TeinteW.vert = #5DA838`) alors que l'app est Aube. | `Partage/VuesWidgets.swift:5-32` | ⏳ décision liée à B1 |
| B3 | **Captures et textes de la fiche App Store** : prises avant Aube. À refaire avec la version qui sortira (workflow Screenshots). | — | ⏳ à la soumission |
| B4 | Mascotte et signe restent verts (`KiwiMascotte`, `KiwiSigne`) : cohérent (un kiwi est vert) tant que le fond et l'accent sont Aube. À garder. | `KiwiSigne.swift:29` | ✅ décision d'audit |
| B5 | Site `healthmap.fr` : DNS mort (hors repo). Favicon et image de partage à refaire quand le domaine reviendra. | mémoire projet | ⏳ |

## Zones non lues (à parcourir dans l'ordre, une par passage)

`VoiceMealSheet.swift` (2 257 l.), `EcouteDictee.swift`, `JournalEditorComponents.swift`,
`SuiviView.swift` + `SuiviEngineV4.swift`, `PaywallView.swift`, `BilanEcrans.swift` +
`QuestionnaireContainerView.swift` (8 délais), `DashboardViewModel.swift` (1 225 l.),
`Services/` réseau (`NetworkService`, `AIAnalysisService`), widgets, `Partage/`.
Pour chaque zone : lister les travaux faits sur le fil principal, les attentes fixes, les
`@Published` qui réveillent trop de vues, les écrans sans état vide ni chargement honnête.

## Règle pour la suite

Un passage de l'agent qui touche à la fluidité cite le **fichier:ligne** du défaut, le
chiffre avant/après quand il existe (badge « lancement »), et met à jour ce tableau.
