import SwiftUI
import Combine

// MARK: - Plan · une idée de repas, puis « Comprendre » pour explorer le graphe.
//
// Un graphe à trois anneaux, sans scroll : l'objectif au centre, les symptômes
// suivis autour, les leviers (apports et habitudes) en périphérie, reliés à ce
// qu'ils font bouger. Les solutions restent CACHÉES jusqu'au toucher : on
// choisit un nœud, le bandeau le résume, et il ouvre la feuille — la cause en
// une phrase citant les vraies valeurs du bilan, puis 3 leviers (nutrition,
// compléments, habitudes) de 2 puces chacun, le délai d'effet, un seul bouton.
//
// Les bindings au ViewModel sont conservés : le contenu est dérivé de
// dashboardVM.aiAnalysis (symptomesAnalyse, objectifsAnalyse, priorityActions,
// nutriments + solutions) et du catalogue de sources d'aliments (Fluent3D).
// La mise en page vit dans `PlanGraphScreen` (PlanGraphComponents.swift),
// partagée avec le repli sur contrat v2 ; le modèle dans `Core/PlanGraph.swift`.
struct RecommendationsView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    /// « Comprendre mon plan » : le graphe, poussé par-dessus les gestes.
    @State private var montreGraphe = false

    /// L'étude du bilan quand elle porte des gestes : en Premium, c'est elle
    /// que l'onglet montre d'abord (`PlanGestesView`).
    private var etudeDuPlan: EtudeProfil? {
        guard dashboardVM.bilanComplete, subscriptionService.isPremium,
              let etude = dashboardVM.analysisV2?.etude,
              !LectureEtude.gestesDuPlan(etude).isEmpty else { return nil }
        return etude
    }

    /// Topics dérivés du contrat v2 (repli quand `aiAnalysis` v7 manque).
    private var v2Topics: [PlanTopic] {
        guard let v2 = dashboardVM.analysisV2 else { return [] }
        return planTopicsFromV2(v2)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                DSPageBackground()

                // Le titre vit dans la page (34 / 700, 18 pt sous la zone
                // sûre), comme sur Progrès : il reste en tête de TOUS les
                // états (découverte, plan, chargement, vide).
                if let etude = etudeDuPlan {
                    // Premium, bilan étudié : les gestes chiffrés d'abord.
                    PlanGestesView(etude: etude) { montreGraphe = true }
                } else if dashboardVM.bilanComplete,
                   let compte = AuthService.shared.cachedCurrentUserIdString,
                   IdeeJournal.suggestionsAutorisees(PlanRepas.profil(dashboardVM.profile)) {
                    PlanAssietteView(compte: compte) { montreGraphe = true }
                        .id(compte)
                } else {
                    // Avant le bilan ou si une idée générique n'est pas sûre,
                    // conserver la découverte et les chemins du plan initial.
                    VStack(spacing: 0) {
                        DSLargeTitle(titre: "Plan")
                            .padding(.top, DS.hautTitreOnglet)
                            .padding(.horizontal, DS.marge)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        contenu
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .kiwiTabBarBottomInset()
            .navigationDestination(isPresented: $montreGraphe) { graphePousse }
            // Un raccourci qui demande le Plan ramène aux gestes.
            .onReceive(NotificationCenter.default.publisher(for: .healthmapNavigateToTab)) { notification in
                if notification.object as? String == NavCardDestination.plan.rawValue { montreGraphe = false }
            }
            // Sécurité : si l'utilisateur ouvre le Plan sans qu'aucune analyse
            // n'ait été déclenchée (ni v7 ni v2), on lance (garde de ré-entrance
            // dans le VM). N'écrase rien si une analyse est déjà là / en cours.
            .task {
                // Découverte (V12c) : sans bilan, AUCUN appel IA depuis cet
                // onglet — la garde du VM tient déjà l'invariant (V12a), on
                // ne déclenche même pas.
                guard dashboardVM.bilanComplete else { return }
                if dashboardVM.aiAnalysis == nil, dashboardVM.analysisV2 == nil,
                   !dashboardVM.isLoadingAnalysis, !dashboardVM.isLoadingAnalysisV2 {
                    await dashboardVM.triggerAnalysis()
                }
            }
            // Le titre est dans la page : la barre native est masquée. Il
            // reste déclaré, c'est le nom de l'écran dans la pile.
            .navigationTitle("Plan")
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    /// Le graphe de liens, poussé depuis « Comprendre mon plan ».
    private var graphePousse: some View {
        ZStack {
            DSPageBackground()
            contenu
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .kiwiTabBarBottomInset()
        .navigationTitle("Comprendre mon plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    /// Ce qui se pose sous le titre, selon l'état du bilan et de l'analyse.
    @ViewBuilder
    private var contenu: some View {
        if !dashboardVM.bilanComplete {
            // Mode découverte (V12c) : le MÊME graphe, en exemples
            // génériques canoniques — tout toucher mène au bilan, la
            // feuille de solutions n'existe pas ici.
            let exemples = planTopicsDecouverte()
            PlanGraphScreen(
                topics: exemples.filter { $0.kind != .apport },
                apports: exemples.filter { $0.kind == .apport },
                decouverte: { dashboardVM.demarrerBilan() }
            )
            .kiwiEntrance()
        } else if let analysis = dashboardVM.aiAnalysis {
            // Arrivée en fondu d'un bloc, pas en cascade : le graphe
            // est un tout, le décomposer le ferait clignoter.
            RecommendationsContentView(analysis: analysis).kiwiEntrance()
        } else if !v2Topics.isEmpty {
            // Repli : le v7 (aiAnalysis) manque mais le bilan v2 a un
            // plan → on le rend depuis le contrat v2 (le Plan ne reste
            // plus jamais vide quand le Bilan, lui, s'affiche).
            RecommendationsV2ContentView(topics: v2Topics).kiwiEntrance()
        } else if dashboardVM.isLoadingAnalysis || dashboardVM.isLoadingAnalysisV2 {
            // Jamais d'écran vide : le graphe d'exemple, estompé, tient la
            // place pendant que le vrai plan se prépare (non touchable).
            let exemples = planTopicsDecouverte()
            PlanGraphScreen(
                topics: exemples.filter { $0.kind != .apport },
                apports: exemples.filter { $0.kind == .apport },
                decouverte: {}
            )
            .opacity(0.45)
            .allowsHitTesting(false)
            .overlay(alignment: .bottom) {
                Text("Je prépare ton plan…")
                    .dsPolice(15, .semibold)
                    .foregroundStyle(Color.dsSecondaire)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .verreClair()
                    .padding(.bottom, 24)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Je prépare ton plan")
        } else {
            // Pas de cul-de-sac : un seul bouton, qui relance l'analyse.
            VStack(spacing: Theme.spacingMD) {
                KiwiSigne(taille: 72)
                Text("Ton plan n'est pas encore prêt")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                Button {
                    Task { await dashboardVM.triggerAnalysis() }
                } label: {
                    Text("Préparer mon plan")
                        .dsPolice(17, .semibold)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 28)
                        .frame(minHeight: 52)
                        .verrePrincipal()
                }
                .buttonStyle(.dsPress)
            }
        }
    }
}

// MARK: - Recommendations Content (ViewModel stable)
/// Contenu du plan une fois l'analyse disponible. `@StateObject` créé une
/// seule fois ; `onReceive` resynchronise si l'analyse est régénérée.
struct RecommendationsContentView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @StateObject private var vm: RecommendationsViewModel

    init(analysis: MergedAnalysis) {
        _vm = StateObject(wrappedValue: RecommendationsViewModel(analysis: analysis))
    }

    var body: some View {
        PlanGraphScreen(
            topics: topics,
            apports: apportTopics,
            causes: PlanGraphScreen.causes(depuis: dashboardVM.analysisV2),
            registre: dashboardVM.registre
        )
            .onReceive(dashboardVM.$aiAnalysis) { newAnalysis in
                if let newAnalysis {
                    vm.updateAnalysis(newAnalysis)
                }
            }
    }

    // MARK: - Les leviers (un nœud par apport à renforcer)
    /// Les apports à renforcer, scores les plus bas d'abord (invariant 3-6 tenu
    /// par `planTopicsFromApports`) ; le graphe n'affiche que ceux que le bilan
    /// rattache à un symptôme ou à l'objectif. Source :
    /// les nutriments du bilan via le VM du Dashboard (analyse si disponible,
    /// sinon scores locaux) — labels/emojis/couleurs canoniques garantis.
    private var apportTopics: [PlanTopic] {
        planTopicsFromApports(dashboardVM.nutrients, statuts: dashboardVM.statuts, verdicts: dashboardVM.verdictsEstimes)
    }

    /// Les apports à travailler : ceux en alerte (« à renforcer » puis « à
    /// surveiller »), trois au plus. Sans statut, l'ancien tri de l'analyse.
    private var aTravailler: [EnrichedNutrient] {
        let statuts = dashboardVM.statuts
        guard !statuts.isEmpty else { return vm.topDeficiencies }
        return Array(dashboardVM.deficiencies.filter { statuts[$0.id]?.estASuivre == true }.prefix(3))
    }

    // MARK: - Construction des topics (symptômes + objectifs)
    /// Source : symptômes déclarés (cause croisée IA) + objectifs (priorityActions
    /// d'abord, sinon objectifsAnalyse). Le contenu de chaque pop-up est dérivé
    /// des nutriments à renforcer associés + du catalogue de sources d'aliments.
    private var topics: [PlanTopic] {
        var result: [PlanTopic] = []
        // Pool d'apports à DISTRIBUER de façon distincte entre les cartes :
        // chaque carte consomme SES propres apports, plus aucun fond commun
        // partagé (corrige le doublon de solutions d'une carte à l'autre).
        var pool = aTravailler

        // Apports pertinents cités dans le texte IA ET réellement insuffisants.
        // `fallbackToDeficiencies` : pour un SYMPTÔME, à défaut de correspondance
        // on retombe sur les apports les plus faibles (lien défendable). Pour un
        // OBJECTIF, JAMAIS : on n'injecte pas un apport hors-sujet sous un titre
        // comme « Mieux dormir » — la carte s'appuie alors sur ses leviers de vie.
        func focus(matching text: String, fallbackToDeficiencies: Bool) -> [EnrichedNutrient] {
            let matched = nutrientsMentioned(in: text).filter { e in pool.contains { $0.id == e.id } }
            let picked: [EnrichedNutrient]
            if matched.isEmpty {
                picked = fallbackToDeficiencies ? Array(pool.prefix(2)) : []
            } else {
                picked = Array(matched.prefix(2))
            }
            for n in picked { pool.removeAll { $0.id == n.id } }
            return picked
        }

        // SYMPTÔMES — titre = le symptôme (ex. « Ongles cassants »).
        for s in vm.symptomesAnalyse.prefix(3) {
            guard let name = s.symptome, !name.isEmpty else { continue }
            result.append(makeTopic(
                id: "sym_\(name)",
                kind: .symptome,
                name: prettify(name),
                intro: symptomeIntro(s),
                focus: focus(matching: (s.causesProbables ?? []).joined(separator: " "), fallbackToDeficiencies: true)
            ))
        }

        // OBJECTIFS — titre = le NOM de l'objectif (ex. « Plus d'énergie »),
        // jamais une phrase d'action longue. L'explication passe en intro.
        // Le levier est un GESTE (ordonnance) : en gratuit, la pop-up affiche
        // la reformulation neutre (`introTeasing`), jamais le levier en clair.
        for o in vm.objectifsAnalyse.prefix(3) {
            guard let name = o.objectif, !name.isEmpty else { continue }
            let levierText = (o.leviers ?? []).first
            result.append(makeTopic(
                id: "obj_\(name)",
                kind: .objectif,
                name: prettify(name),
                intro: levierText.map { "Ton levier principal\u{202F}: \($0)." }
                    ?? "Voici comment t'en rapprocher au quotidien.",
                introTeasing: levierText != nil ? "Voici comment t'en rapprocher au quotidien." : nil,
                focus: focus(matching: ((o.leviers ?? []) + (o.freins ?? [])).joined(separator: " "), fallbackToDeficiencies: false)
            ))
        }

        return result
    }

    /// Assemble un PlanTopic à partir des apports DÉJÀ attribués à ce nœud
    /// (distincts des autres nœuds — voir `topics`).
    private func makeTopic(id: String, kind: PlanTopic.Kind, name: String, intro: String, introTeasing: String? = nil, focus: [EnrichedNutrient]) -> PlanTopic {
        PlanTopic(
            id: id,
            kind: kind,
            name: name,
            intro: intro,
            introTeasing: introTeasing,
            ritual: ritual(for: focus, kind: kind),
            nutrition: nutritionSolutions(for: focus),
            habitudes: habits(for: focus, kind: kind, objectifName: name),
            complements: supplementSolutions(for: focus),
            // Les vraies valeurs du bilan, citées telles quelles par la pop-up.
            evidence: focus.map { PlanEvidence(label: $0.label, score: $0.score, statut: dashboardVM.statuts[$0.id]) },
            // Délai d'effet : celui de l'analyse, ou rien.
            delai: focus.compactMap { $0.solution?.delai }.first { !$0.isEmpty }
        )
    }

    // MARK: - Rituel matin / midi / soir
    // Dérivé du moment de prise de la solution IA quand il est connu ; sinon
    // exemple borné (le créneau « à jeun / avec vitamine C / pas de thé-café »
    // est un repère générique, jamais un dosage inventé). cf. gaps.
    private func ritual(for nutrients: [EnrichedNutrient], kind: PlanTopic.Kind) -> [PlanRitualStep] {
        // Aucun apport ciblé (objectif d'hygiène de vie) : on reste sur des
        // leviers de mode de vie, sans parachuter de nutriment.
        guard !nutrients.isEmpty else {
            return [
                PlanRitualStep(slot: .matin, title: "Matin", detail: "15 min de lumière\ndehors"),
                PlanRitualStep(slot: .journee, title: "Journée", detail: "20 min\nde marche"),
                PlanRitualStep(slot: .soir, title: "Soir", detail: "Écrans coupés\n1 h avant le lit")
            ]
        }

        // Chaque apport a son créneau d'absorption. On construit le rituel
        // AUTOUR d'eux : le créneau qui leur convient, un aliment concret qui
        // les apporte, et la règle d'association qui compte vraiment.
        let ids = nutrients.map(\.id)
        let principal = nutrients[0]

        var matin = repereRituel(for: principal, slot: .matin)
        var midi = nutrients.count > 1
            ? repereRituel(for: nutrients[1], slot: .journee)
            : "\(alimentConcret(principal))\nau déjeuner"
        var soir = nutrients.count > 2
            ? repereRituel(for: nutrients[2], slot: .soir)
            : "Repas léger\net coucher régulier"

        // Interactions qui changent réellement l'absorption : elles prennent le
        // pas sur le repère générique du créneau concerné.
        if ids.contains("iron") {
            midi = "Fer + vitamine C\n(kiwi, poivron)"
            soir = "Thé et café\nà distance du fer"
        }
        if ids.contains("calcium") && ids.contains("iron") {
            soir = "Calcium le soir,\nloin du fer"
        }
        if ids.contains("magnesium") {
            soir = "Magnésium au dîner\npour la récupération"
        }
        if ids.contains("vitD") {
            matin = "Vitamine D au petit-déj\navec un peu de gras"
        }
        if kind == .objectif && nutrients.count < 2 {
            midi = "20 min de marche\naprès le déjeuner"
        }

        return [
            PlanRitualStep(slot: .matin, title: "Matin", detail: matin),
            PlanRitualStep(slot: .journee, title: kind == .objectif ? "Journée" : "Midi", detail: midi),
            PlanRitualStep(slot: .soir, title: "Soir", detail: soir)
        ]
    }

    /// Repère concret pour UN apport sur un créneau : quand le prendre et avec
    /// quoi. Les règles suivent l'absorption connue de chaque nutriment — aucun
    /// dosage n'est inventé, on parle aliments et moments.
    private func repereRituel(for n: EnrichedNutrient, slot: PlanRitualStep.Slot) -> String {
        let aliment = alimentConcret(n)
        switch n.id {
        case "vitD":      return "Vitamine D au petit-déj\navec un peu de gras"
        case "vitB12":    return "\(aliment)\nau petit-déjeuner"
        case "iron":      return "\(aliment)\navec de la vitamine C"
        case "calcium":   return "\(aliment)\nà distance du fer"
        case "magnesium": return "\(aliment)\nen fin de journée"
        case "omega3":    return "\(aliment)\nau repas principal"
        case "zinc":      return "\(aliment)\nau déjeuner"
        case "vitC":      return "\(aliment)\ncru, au repas"
        case "iodine":    return "\(aliment)\nau repas"
        case "fiber":     return "\(aliment)\nréparties sur la journée"
        default:
            // Moment renvoyé par l'analyse quand il existe, sinon repère neutre.
            if let quand = n.solution?.quand, !quand.isEmpty { return "\(aliment)\n\(quand)" }
            return "\(aliment)\nau repas"
        }
    }

    /// Premier aliment du catalogue qui couvre cet apport — ce que la personne
    /// doit réellement mettre dans son assiette.
    private func alimentConcret(_ n: EnrichedNutrient) -> String {
        Fluent3D.foodSources(for: n.id).first?.label ?? n.label
    }

    // MARK: - Solutions « Par la nutrition »
    // Sources concrètes du catalogue (Fluent3D.foodSources) pour chaque nutriment
    // ciblé. Combien / Quand / Préparation / Astuce : repères génériques bornés
    // (le dosage précis vit côté serveur / fiche bilan). cf. gaps.
    private func nutritionSolutions(for nutrients: [EnrichedNutrient]) -> [PlanNutritionSolution] {
        var out: [PlanNutritionSolution] = []
        var seen = Set<String>()
        for n in nutrients {
            for food in Fluent3D.foodSources(for: n.id) where !seen.contains(food.label) {
                seen.insert(food.label)
                out.append(PlanNutritionSolution(
                    asset: food.asset,
                    label: food.label,
                    note: "Riche en \(n.label.lowercased())",
                    // Rien d'inventé : un champ vide n'est pas affiché.
                    qty: "",
                    moment: n.solution?.quand ?? "",
                    cuisson: "",
                    astuce: n.synergie ?? ""
                ))
                if out.count >= 4 { return out }
            }
        }
        return out
    }

    // MARK: - Solutions « Par les habitudes »
    private func habitSolutions(for nutrients: [EnrichedNutrient], kind: PlanTopic.Kind) -> [PlanHabitSolution] {
        var out: [PlanHabitSolution] = [
            PlanHabitSolution(symbol: "sun.max.fill", text: "Un peu de lumière le matin",
                              note: "10 min dehors réveillent ton horloge interne"),
            PlanHabitSolution(symbol: "bed.double.fill", text: "Un sommeil régulier",
                              note: "Couche-toi à heure fixe pour mieux récupérer")
        ]
        if nutrients.contains(where: { $0.id == "iron" }) {
            out.append(PlanHabitSolution(symbol: "cup.and.saucer.fill", text: "Décale thé et café",
                                         note: "Loin des repas riches en fer pour mieux l'absorber"))
        }
        return Array(out.prefix(3))
    }

    // MARK: - Habitudes par objectif (leviers d'hygiène de vie)
    /// Habitudes affichées : pour un OBJECTIF, des leviers d'hygiène de vie ciblés
    /// par thème (sommeil, énergie, poids, stress, digestion) — jamais une reco
    /// nutriment hors-sujet. Pour un SYMPTÔME, comportement existant inchangé.
    private func habits(for nutrients: [EnrichedNutrient], kind: PlanTopic.Kind, objectifName: String) -> [PlanHabitSolution] {
        guard kind == .objectif else { return habitSolutions(for: nutrients, kind: kind) }
        return lifestyleHabits(forObjective: objectifName)
    }

    /// Leviers d'hygiène de vie par grand thème d'objectif. Conseils de bien-être
    /// génériques (jamais de l'ordre du soin) ; un apport n'apparaît que s'il est
    /// pertinent ET réellement insuffisant (cf. `focus`).
    private func lifestyleHabits(forObjective name: String) -> [PlanHabitSolution] {
        let key = name.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { key.contains($0) } }

        if has(["dorm", "sommeil", "endorm", "nuit"]) {
            return [
                PlanHabitSolution(symbol: "sun.max.fill", text: "Lumière le matin",
                                  note: "10 min dehors recalent ton horloge interne"),
                PlanHabitSolution(symbol: "bed.double.fill", text: "Un sommeil régulier",
                                  note: "Couche-toi à heure fixe pour mieux récupérer"),
                PlanHabitSolution(symbol: "cup.and.saucer.fill", text: "Décale la caféine",
                                  note: "Évite café et thé après 14h")
            ]
        }
        if has(["énerg", "energ", "fatigue", "forme", "vitalit", "tonus"]) {
            return [
                PlanHabitSolution(symbol: "figure.walk", text: "Bouge chaque jour",
                                  note: "20 min de marche relancent ton énergie"),
                PlanHabitSolution(symbol: "sun.max.fill", text: "Lumière le matin",
                                  note: "Elle cale ton rythme et ton réveil"),
                PlanHabitSolution(symbol: "drop.fill", text: "Bois régulièrement",
                                  note: "Le manque d'eau fatigue vite")
            ]
        }
        if has(["poids", "maigr", "mince", "ligne", "perdre", "affin"]) {
            return [
                PlanHabitSolution(symbol: "fork.knife", text: "Des portions repérées",
                                  note: "Sers-toi une fois, dans une assiette plus petite"),
                PlanHabitSolution(symbol: "figure.walk", text: "Marche après les repas",
                                  note: "10 min aident à rester actif au quotidien"),
                PlanHabitSolution(symbol: "drop.fill", text: "Bois avant de grignoter",
                                  note: "La soif se confond souvent avec la faim")
            ]
        }
        if has(["stress", "anxi", "calme", "sérén", "seren", "détente", "detente", "zen"]) {
            return [
                PlanHabitSolution(symbol: "wind", text: "Respire en conscience",
                                  note: "3 min de respiration lente apaisent le tempo"),
                PlanHabitSolution(symbol: "figure.walk", text: "Bouge pour décharger",
                                  note: "Une marche dehors aère la tête"),
                PlanHabitSolution(symbol: "moon.stars.fill", text: "Coupe les écrans le soir",
                                  note: "30 min sans écran avant le coucher")
            ]
        }
        if has(["digest", "ventre", "transit", "ballonn", "intestin"]) {
            return [
                PlanHabitSolution(symbol: "fork.knife", text: "Mange posément",
                                  note: "Mâche bien, sans précipiter le repas"),
                PlanHabitSolution(symbol: "figure.walk", text: "Marche après manger",
                                  note: "Quelques minutes facilitent la digestion"),
                PlanHabitSolution(symbol: "drop.fill", text: "Hydrate-toi dans la journée",
                                  note: "L'eau soutient un transit régulier")
            ]
        }
        // Objectif générique : leviers universels.
        return [
            PlanHabitSolution(symbol: "figure.walk", text: "Bouge chaque jour",
                              note: "20 min de marche, c'est déjà beaucoup"),
            PlanHabitSolution(symbol: "bed.double.fill", text: "Un sommeil régulier",
                              note: "Couche-toi à heure fixe pour mieux récupérer")
        ]
    }

    // MARK: - Solutions « Par les compléments »
    // Priorité dérivée du score de l'apport (plus le score est bas, plus c'est
    // prioritaire). Le détail timing/dose vit sur l'onglet Compléments.
    private func supplementSolutions(for nutrients: [EnrichedNutrient]) -> [PlanSupplementSolution] {
        nutrients.prefix(3).map { n in
            let strong = dashboardVM.statuts[n.id].map { $0 == .aRenforcer } ?? (n.score < 45)
            return PlanSupplementSolution(
                name: n.label,
                note: n.solution?.quand?.isEmpty == false ? n.solution!.quand! : "À envisager si l'alimentation ne suffit pas",
                tag: strong ? "Prioritaire" : "Si besoin",
                strong: strong
            )
        }
    }

    // MARK: - Textes d'intro
    private func symptomeIntro(_ s: SymptomeAnalyse) -> String {
        if let causes = s.causesProbables, !causes.isEmpty {
            // Deux causes recollées par un espace donnaient un pavé sans point
            // (« …énergie cellulaire Règles abondantes… ») : chaque cause
            // devient une phrase, majuscule et point compris.
            return KiwiProse.phrases(Array(causes.prefix(2)))
        }
        return "On regarde ce qui pourrait l'expliquer sur ton profil."
    }

    private func objectifIntro(impact: String?) -> String {
        if let impact, !impact.isEmpty { return impact }
        return "Voici sur quoi agir pour t'en rapprocher."
    }

    // MARK: - Helpers
    /// Détecte les apports cités dans un texte libre (cause, levier…).
    private func nutrientsMentioned(in text: String) -> [EnrichedNutrient] {
        guard !text.isEmpty else { return [] }
        return aTravailler.filter { text.localizedCaseInsensitiveContains($0.label) }
    }

    /// Rend une clé brute (« fatigue_persistante ») présentable.
    private func prettify(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        guard let first = cleaned.first else { return cleaned }
        return first.uppercased() + cleaned.dropFirst()
    }
}

#Preview {
    RecommendationsView()
        .environmentObject(DashboardViewModel())
}
