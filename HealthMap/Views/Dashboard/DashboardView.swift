import SwiftUI

// MARK: - Dashboard View (Bilan complet — refonte « v7 dashboard », 22 juillet 2026)
//
// Refonte 23 août 2026 : le Bilan n'est plus un onglet. Il a fusionné dans le
// Journal, qui en porte l'essentiel (apports à renforcer, interaction
// détectée). Cet écran reste le BILAN COMPLET, présenté en feuille depuis
// « Tout afficher » : score, apports, points d'attention, symptômes, série,
// repas, sources. Il ne vend plus rien : la carte et la pill Premium ont
// quitté le Bilan (le paywall vit uniquement dans Réglages).
//
// Ordre de lecture (2.2.0) :
//   1 en-tête « Ton bilan » + date
//   2 le premier apport à suivre, en HÉROS (les deux suivants dessous)
//   3 « Voir mon plan », l'action principale de la feuille
//   4 score du jour, points d'attention, alertes non urgentes, prise de sang
//   5 symptômes suivis, série, derniers repas
//   puis sources scientifiques (exigence App Review 1.4.1).
//
// Source de données : `DashboardViewModel.analysisV2` (contrat API v2) +
// journal `meal_scans` + `WeekScoreEngine` + `SuiviEngineV4` +
// `GamificationService`. Aucune valeur n'est inventée : une section sans
// donnée réelle est simplement masquée.
//
// Inchangé côté sécurité : les red flags URGENTS passent TOUJOURS au-dessus
// du contenu (une alerte ne doit pas attendre l'IA).

/// Ce que le journal dit du score et des repas : calculé une fois par
/// chargement, jamais pendant le dessin de l'écran.
private struct LectureJournalBilan {
    /// Vrai quand le score affiché est bien celui d'aujourd'hui (sinon c'est
    /// la moyenne de la semaine, et la carte le dit).
    let duJour: Bool
    let score: Int?
    let delta: Int?
    let repas: [BilanV7RepasLine]
}

struct DashboardView: View {
    @EnvironmentObject var viewModel: DashboardViewModel
    @ObservedObject var gamification = GamificationService.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared

    /// Journal du jour (table `meal_scans`) — nourrit le score du jour et
    /// « Tes derniers repas ». Lecture seule, aucun calcul touché.
    @StateObject private var journal = MealJournalViewModel()

    @State private var selectedApport: ApportV2?
    @State private var selectedAttention: InteractionV2?
    @State private var showTrophies = false
    @State private var showScoreDetail = false
    @State private var showPriseDeSang = false
    @State private var lecture: LectureJournalBilan?
    /// L'onglet à ouvrir une fois la feuille refermée.
    @State private var destination: NavCardDestination?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                // Le Bilan complet est une page présentée en feuille : le fond
                // de l'app, sous un voile de verre presque opaque.
                VerrePageFond()
                content
            }
            // Recharge le journal dès qu'un scan est persisté ailleurs (onglet
            // Scanner) — posé ICI (pas dans mainContent) pour rester vivant même
            // si le bilan v2 n'est pas encore chargé/valide (mainContent n'est
            // alors pas monté). journal/viewModel sont au niveau de la struct.
            .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in
                Task { await relireJournal() }
            }
            .onChange(of: viewModel.apportsEnAlerte) { _, _ in
                if lecture != nil { lecture = lireJournal() }
            }
            // L'en-tête de l'écran fait office de titre ; la barre ne porte
            // que le bouton de fermeture de la feuille.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .kiwiNavigationBarBackground()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Rond de verre clair, libellé VoiceOver « Fermer ».
                    DSCloseButton { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showScoreDetail) {
                ScoreHistoryView()
                    .environmentObject(viewModel)
            }
            // Pop-up détail d'un apport (contrat v2). .sheet(item:) garantit que
            // la feuille reçoit toujours l'apport courant.
            .sheet(item: $selectedApport) { apport in
                ApportV2DetailSheet(apport: apport)
            }
            // Pop-up détail d'un point d'attention (maquette V2a) : le tap
            // ouvre une sheet limpide au lieu de basculer sèchement vers Plan.
            .sheet(item: $selectedAttention) { interaction in
                AttentionDetailSheet(interaction: interaction) {
                    selectedAttention = nil
                    openTab(.plan)
                }
                .healthMapSheet()
            }
            // Trophées de la récolte (feuille existante, alimentée par la série).
            .sheet(isPresented: $showPriseDeSang) {
                PriseDeSangSheet()
                    .environmentObject(viewModel)
                    .healthMapFullSheet()
            }
            .sheet(isPresented: $showTrophies) {
                RecolteDetailSheet(streak: gamification.currentStreak)
            }
        }
        // L'onglet demandé s'ouvre quand la feuille est VRAIMENT partie, pas
        // après un délai deviné.
        .onDisappear {
            guard let destination else { return }
            NotificationCenter.default.post(name: .healthmapNavigateToTab, object: destination.rawValue)
        }
    }

    // MARK: - Contenu (v7 si bilan v2 dispo, sinon attente ou découverte)
    // Route extraite dans `DashboardViewModel.bilanAffichage` (testable sans
    // UI) — même logique que le switch historique.
    @ViewBuilder
    private var content: some View {
        switch viewModel.bilanAffichage {
        case .bilan:
            if let v2 = viewModel.analysisV2 {
                mainContent(v2)
            }
        case .attente:
            VStack(spacing: 0) {
                if !immediateRedFlags.isEmpty {
                    RedFlagsCardView(flags: immediateRedFlags)
                        .padding(.horizontal, Theme.spacingLG)
                        .padding(.top, Theme.spacingMD)
                }
                if viewModel.isLoadingAnalysisV2 {
                    FullAnalysisLoadingView()
                } else if let errorMessageV2 = viewModel.errorMessageV2 {
                    // Le bilan RÉELLEMENT affiché (v2) a échoué sans repli en
                    // cache. Gardé sur errorMessageV2 (pas aiAnalysis/errorMessage,
                    // v7) depuis l'incident du 4 juillet : un échec v7 seul ne
                    // doit jamais bloquer l'affichage du vrai bilan v2.
                    AnalysisErrorRetryView(
                        message: errorMessageV2,
                        isRetrying: viewModel.isLoadingAnalysisV2,
                        onRetry: { Task { await viewModel.retryBilanV2() } }
                    )
                } else if viewModel.isLoadingAnalysis {
                    FullAnalysisLoadingView()
                } else {
                    // Rien ne tourne et rien n'a échoué : l'écran d'attente
                    // restait là sans fin. On le dit, et on propose la suite.
                    Spacer(minLength: 0)
                    DSEtatVide(
                        icone: "doc.text.magnifyingglass",
                        titre: "Ton bilan n'est pas encore prêt",
                        texte: "Tes réponses sont enregistrées. Il ne reste qu'à lancer ton analyse.",
                        bouton: "Préparer mon bilan"
                    ) {
                        Task { await viewModel.triggerAnalysis() }
                    }
                    .padding(.horizontal, BilanV7.gutter)
                    Spacer(minLength: 0)
                }
            }
        case .decouverte:
            // Mode découverte (V12b) : le VRAI dashboard v7 en teaser in-situ
            // — remplace l'écran d'invitation provisoire de V12a.
            discoveryContent
        }
    }

    // MARK: - Mode découverte (V12b — pas encore de bilan)
    /// Le dashboard v7 en mode teaser : structure, sections et cartes
    /// STRICTEMENT identiques à `mainContent` ; seuls les emplacements de
    /// données changent (stats France sourcées + un CTA bilan par zone à
    /// forte valeur — Z3 apports et Z4 points d'attention). Les zones sans
    /// donnée réelle (symptômes, repas vides) restent masquées comme dans le
    /// dashboard réel ; la carte Premium Z7 et la pill restent masquées
    /// (`premiumVisible`, décision V12a). À la complétion du bilan,
    /// `bilanAffichage` bascule et le dashboard passe aux vraies données
    /// sans relance.
    private var discoveryContent: some View {
        ScrollView {
            VStack(spacing: BilanV7.cardGap) {
                // Sécurité : même garde que mainContent (vide sans profil).
                if !immediateRedFlags.isEmpty {
                    RedFlagsCardView(flags: immediateRedFlags)
                }

                // Z1 · En-tête (plus de pill Premium : le paywall vit dans Réglages)
                BilanV7Header(date: Date(), showsPremiumPill: false) { }
                    .staggeredAppear(index: 0)

                // Z2 · Hero : l'anneau attend le bilan (aucun bouton ici —
                // un CTA géant par zone, jamais trois empilés)
                BilanV7ScoreTeaserCard()
                    .staggeredAppear(index: 1)

                // Z3 · Grille des apports en stats France + CTA bilan
                BilanV7ApportsTeaserCard {
                    viewModel.demarrerBilan()
                }
                .staggeredAppear(index: 2)

                // Z4 · Points d'attention : exemple générique + CTA bilan
                BilanV7AttentionTeaserCard {
                    viewModel.demarrerBilan()
                }
                .staggeredAppear(index: 3)

                // Z5 · Ta série — état existant (donnée réelle du journal,
                // indépendante du bilan ; masquée en mode zen comme ailleurs)
                if !gamification.isZenMode {
                    BilanV7SerieCard(streak: gamification.currentStreak) {
                        showTrophies = true
                    }
                    .staggeredAppear(index: 4)
                }

                // Z6 · Tes derniers repas — état vide existant (masquée si vide)
                if let repas = lecture?.repas, !repas.isEmpty {
                    BilanV7RepasCard(lines: repas)
                        .staggeredAppear(index: 5)
                }

                // Z7 · Premium : jamais avant le bilan (`premiumVisible`, V12a)

                // Sources scientifiques (App Store guideline 1.4.1)
                BilanV7SourcesFooter()
                    .padding(.top, 4)
            }
            .padding(.horizontal, BilanV7.gutter)
            .padding(.top, Theme.spacingXS)
            .padding(.bottom, Theme.spacingLG)
            // Même verrou anti-dérive horizontale que mainContent.
            .containerRelativeFrame(.horizontal)
        }
        .task { await relireJournal() }
        // Funnel découverte (V12f) : 1er affichage du dashboard sans bilan —
        // one-shot, dédupliqué par DecouverteFunnel (UserDefaults).
        .onAppear {
            DecouverteFunnel.arriveeDashboard(bilanComplete: viewModel.bilanComplete)
        }
    }

    // MARK: - Main Content (langage v7)
    private func mainContent(_ v2: AIAnalysisV2) -> some View {
        ScrollView {
            VStack(spacing: BilanV7.cardGap) {
                hautDuBilan(v2)
                suiteDuBilan(v2)
                // Sources scientifiques (App Store guideline 1.4.1)
                BilanV7SourcesFooter()
            }
            .padding(.horizontal, BilanV7.gutter)
            .padding(.top, Theme.spacingXS)
            .padding(.bottom, Theme.spacingLG)
            // Verrou anti-dérive horizontale (même correctif que Suivi #134 et
            // Scan #120) : la largeur du contenu est épinglée à celle du
            // ScrollView → plus de slide latéral vers une marge vide.
            .containerRelativeFrame(.horizontal)
        }
        .task { await relireJournal() }
        .refreshable {
            await viewModel.triggerAnalysis()
            await relireJournal()
        }
    }

    /// Ce qu'on voit sans défiler : le titre, une alerte urgente s'il y en a,
    /// l'apport par lequel commencer, et l'action qui en découle.
    @ViewBuilder
    private func hautDuBilan(_ v2: AIAnalysisV2) -> some View {
        BilanV7Header(
            date: Date(),
            showsPremiumPill: false,
            miseAJour: viewModel.isLoadingAnalysis || viewModel.isLoadingAnalysisV2
        ) { }
        .staggeredAppear(index: 0)

        if !immediateRedFlags.isEmpty {
            RedFlagsCardView(flags: immediateRedFlags)
        }

        if let apports = v2.bilan?.apports, !apports.isEmpty {
            BilanV7ApportsCard(
                apports: Array(apports.prefix(3)),
                total: NutrientData.all.count
            ) { apport in
                selectedApport = apport
            }
            .staggeredAppear(index: 1)
        }

        DSCapsuleButton(titre: "Voir mon plan", hauteur: Verre.hauteurAction) {
            openTab(.plan)
        }
        .staggeredAppear(index: 2)
    }

    @ViewBuilder
    private func suiteDuBilan(_ v2: AIAnalysisV2) -> some View {
        // `scoreInsight` commente le score GLOBAL du bilan (« 52/100 »), pas le
        // score du jour de l'anneau (couverture du journal) : les deux côte à
        // côte se contredisaient (audit captures 23 août).
        BilanV7ScoreCard(
            titre: lecture?.duJour == false ? "Ta moyenne de la semaine" : "Ton score du jour",
            score: lecture?.score,
            delta: lecture?.delta
        ) {
            HapticService.shared.tap()
            showScoreDetail = true
        }
        .dsSquelette(lecture == nil)
        .staggeredAppear(index: 3)

        // Points d'attention (interactions du contrat). isPremium : en gratuit
        // la carte nomme le problème (teasing déterministe), le titre-solution
        // IA reste premium.
        if !attentionItems.isEmpty {
            BilanV7AttentionCard(
                items: attentionItems,
                isPremium: subscriptionService.isPremium
            ) { item in
                selectedAttention = item
            }
            .staggeredAppear(index: 4)
        }

        // Alertes non urgentes : avec les points d'attention, plus en bas de page.
        if !otherRedFlags.isEmpty {
            RedFlagsCardView(flags: otherRedFlags)
                .staggeredAppear(index: 4)
        }

        // Ta prise de sang (Premium, 30 sept. 2026) : ce qui a été mesuré, ou
        // l'invitation à l'importer.
        PriseDeSangCarte(
            prise: viewModel.priseDeSang,
            effets: viewModel.effetsPriseDeSang(),
            premium: subscriptionService.isPremium
        ) {
            showPriseDeSang = true
        }
        .staggeredAppear(index: 5)

        // Tes symptômes suivis + lien vers les solutions
        let rows = symptomRows(v2)
        if !rows.isEmpty {
            BilanV7SymptomesCard(
                rows: rows,
                solutionsCount: solutionsCount(v2),
                onTapSymptom: { _ in openTab(.suivi) },
                onSolutions: { openTab(.plan) }
            )
            .staggeredAppear(index: 5)
        }

        // Ta série (masquée en mode zen, comme la récolte v6)
        if !gamification.isZenMode {
            BilanV7SerieCard(streak: gamification.currentStreak) {
                showTrophies = true
            }
            .staggeredAppear(index: 6)
        }

        // Tes derniers repas (bilan du journal, masqué si vide)
        if let repas = lecture?.repas, !repas.isEmpty {
            BilanV7RepasCard(lines: repas)
                .staggeredAppear(index: 6)
        }
    }

    // MARK: - Lecture du journal (déterministe, repas scannés)
    private func relireJournal() async {
        await journal.load()
        lecture = lireJournal()
    }

    /// Un seul passage du moteur hebdo et de la couverture, sur le journal
    /// 14 jours et les apports à renforcer du profil.
    private func lireJournal() -> LectureJournalBilan {
        let faibles = viewModel.apportsEnAlerte.sorted()
        let semaine = WeekScoreEngine.compute(
            meals: journal.quinzainePersonnelle,
            weakNutrients: faibles
        )
        let aujourdhui = semaine.days.first(where: { $0.isToday })?.score
        return LectureJournalBilan(
            duJour: aujourdhui != nil || semaine.score == nil,
            score: aujourdhui ?? semaine.score,
            delta: semaine.delta,
            repas: lignesDesRepas(focus: faibles)
        )
    }

    // MARK: - Points d'attention (interactions du contrat v2, ≤2)
    private var attentionItems: [InteractionV2] {
        guard let interactions = viewModel.analysisV2?.bilan?.interactions else { return [] }
        return Array(
            interactions
                .filter { ($0.tipBold?.isEmpty == false) || ($0.tipRest?.isEmpty == false) }
                .prefix(2)
        )
    }

    // MARK: - Symptômes suivis (mêmes verdicts que l'onglet Suivi)
    /// La tendance n'est affichée QUE si le suivi a réellement démarré :
    /// sinon `SuiviEngineV4` renvoie une courbe d'exemple, qu'on ne présente
    /// jamais comme une évolution vécue.
    /// ET que l'utilisateur est premium : le verdict d'évolution (« en
    /// amélioration ») est la trajectoire — exactement ce que les portes
    /// `suivi_symptomes` / `historique_score` vendent. En gratuit, la ligne
    /// nomme le symptôme (le problème), jamais son évolution.
    private func symptomRows(_ v2: AIAnalysisV2) -> [BilanV7SymptomRow] {
        let symptomes = v2.bilan?.symptomes ?? []
        guard !symptomes.isEmpty else { return [] }

        let isTracking = SuiviTrackingStore.isStarted()
        let ids = symptomes.compactMap { $0.id ?? $0.nom }
        let feelingsById = isTracking
            ? SuiviCheckinHistory.feelingsById(
                symptomIds: ids,
                since: SuiviTrackingStore.startDate() ?? Date()
            )
            : [:]

        return SuiviEngineV4.symptomEvolutions(
            symptomes: symptomes,
            feelingsById: feelingsById,
            isTracking: isTracking
        ).map { evolution in
            BilanV7SymptomRow(
                id: evolution.id,
                nom: capitalizedFirst(evolution.nom),
                verdict: evolution.verdict,
                improving: evolution.improving,
                showsTrend: !evolution.isExample && subscriptionService.isPremium
            )
        }
    }

    /// Badge bleu du CTA : nombre de solutions réellement présentes dans le plan.
    private func solutionsCount(_ v2: AIAnalysisV2) -> Int {
        (v2.plan?.sections ?? []).reduce(0) { total, section in
            let solutions = section.solutions
            return total
                + (solutions?.nutrition?.count ?? 0)
                + (solutions?.habitudes?.count ?? 0)
                + (solutions?.complements?.count ?? 0)
        }
    }

    // MARK: - Bilan des derniers repas (dérivé du journal réel)
    /// Deux lignes maximum, construites sur la couverture 7 jours calculée par
    /// `SuiviEngineV4` : l'apport le mieux couvert et celui qui manque le plus.
    /// Aucune phrase inventée, les chiffres viennent des repas notés.
    private func lignesDesRepas(focus: [String]) -> [BilanV7RepasLine] {
        guard !journal.fortnight.isEmpty else { return [] }
        let coverage = SuiviEngineV4.nutrientCoverage(
            fortnight: journal.quinzainePersonnelle,
            focusIds: focus
        )
        guard !coverage.isEmpty else { return [] }

        var lines: [BilanV7RepasLine] = []
        let best = coverage.max(by: { $0.pct < $1.pct })
        let worst = coverage.min(by: { $0.pct < $1.pct })

        if let best, best.pct >= 60 {
            lines.append(BilanV7RepasLine(id: "positif-\(best.id)", positive: true, text: phrase("Le mieux couvert", best)))
        }
        if let worst, worst.pct < 60, worst.id != best?.id || lines.isEmpty {
            lines.append(BilanV7RepasLine(id: "manque-\(worst.id)", positive: false, text: phrase("Le moins couvert", worst)))
        }
        return lines
    }

    /// « Le moins couvert ces 7 derniers jours : l'iode, 38 % de ton besoin. »
    private func phrase(_ rang: String, _ apport: SuiviEngineV4.NutrientCoverage7d) -> String {
        let nom = NomApport.avecArticle(id: apport.id, repli: apport.nom)
        return "\(rang) ces 7 derniers jours : \(nom), \(DS.pourcent(apport.pct)) de ton besoin."
    }

    private func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    // MARK: - Red flags (sécurité — inchangé)
    private var immediateRedFlags: [RedFlag] {
        viewModel.redFlags.filter { $0.urgency == .immediate }
    }

    private var otherRedFlags: [RedFlag] {
        viewModel.redFlags.filter { $0.urgency != .immediate }
    }

    // MARK: - Navigation onglets (mécanisme existant)
    /// Le Bilan est une feuille : on la referme d'abord, l'onglet visé s'ouvre
    /// quand elle a disparu (voir `onDisappear`).
    private func openTab(_ cible: NavCardDestination) {
        HapticService.shared.tap()
        destination = cible
        dismiss()
    }
}

// MARK: - Staggered Appear (loi 17)
/// Apparition des sections en cascade : fondu de 0,4 s et remontée de 10 pt
/// sur un ressort (`verreCascade`), 50 ms entre deux cartes — les délais de la
/// maquette « Verre liquide » (0,08 + i × 0,05). Plafonné au 7ᵉ élément : le
/// bas de la page ne se fait pas attendre. Sous « Réduire les animations »,
/// le socle ne garde que le fondu.
private struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var appeared = false

    private var delai: Double { 0.08 + Double(min(max(index, 0), 6)) * 0.05 }

    func body(content: Content) -> some View {
        content
            .verreCascade(appeared, delai: delai, decalage: 10)
            .onAppear {
                guard !appeared else { return }
                appeared = true
            }
    }
}

private extension View {
    func staggeredAppear(index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}

// MARK: - Écran de chargement plein (flux du 20 juin — inchangé)
// Tant que le bilan IA n'est pas prêt, on n'affiche AUCUN résultat : juste le
// signe Kiwio et ses pépins qui chargent + un message qui tourne. Référencé par
// ContentView (AnalysisGateView) : NE PAS retirer.
// 7 octobre 2026 : une carte d'astuces tourne en bas (`AstucesAttente.swift`) —
// mises en garde d'abord, puis Kiwio Premium, une toutes les 17 s.
struct FullAnalysisLoadingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @State private var messageIndex = 0
    @State private var progress: Double = 0

    private let messages = [
        "On croise tes symptômes, ton alimentation et ton mode de vie.",
        "On cherche ce qui peut expliquer tes symptômes.",
        "On repère tes points forts et tes vraies priorités.",
        "On prépare des conseils personnalisés, rien que pour toi.",
    ]

    var body: some View {
        VStack(spacing: Theme.spacingLG) {
            Spacer()

            enAttente

            Spacer()

            // Les astuces de l'attente : mises en garde d'abord, puis Premium.
            AstucesAttenteCarte(astuces: AstucesAttente.suite(estPremium: subscriptionService.isPremium))
                .padding(.bottom, Theme.spacingMD)
        }
        .padding(.horizontal, Theme.spacingLG)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // Progression calibrée sur la durée réelle (~2-3 min) : montée douce qui
            // plafonne vers 90 % et n'atteint JAMAIS 100 % — la barre disparaît quand
            // le vrai bilan arrive (la vue est remplacée par le contenu). Fini le
            // « 95 % figé en 25 s » suivi d'une fausse erreur réseau.
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                if Task.isCancelled { break }
                ticks += 1
                progress = min(0.9, progress + (0.9 - progress) * 0.012)
                if !reduceMotion && ticks % 8 == 0 {
                    withAnimation(.kiwiEntrance) {
                        messageIndex = (messageIndex + 1) % messages.count
                    }
                }
            }
        }
    }

    /// Le signe qui charge, le message qui tourne, la barre et la durée : un
    /// seul élément VoiceOver, la carte d'astuces reste lisible à part.
    private var enAttente: some View {
        VStack(spacing: Theme.spacingLG) {
            KiwiLoader(size: 72)

            VStack(spacing: Theme.spacingSM) {
                Text("On analyse ton profil…")
                    .font(.dsSection)
                    .tracking(DSTracking.section)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.center)

                Text(messages[messageIndex])
                    .font(.dsCorps)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 48)
                    .id(messageIndex)
                    .transition(.opacity)
            }

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Color.dsAccent)
                .frame(maxWidth: 200)
                .animation(.kiwiEntrance, value: progress)

            VStack(spacing: Theme.spacingSM) {
                // Une étiquette, pas un bouton : le vert foncé du texte, sur
                // la teinte kiwi à 12 %.
                Text("Compte 2 à 3 minutes")
                    .font(.dsLegende.weight(.semibold))
                    .foregroundStyle(Color.teinteKiwiTexte)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.teinteKiwi.opacity(0.12), in: Capsule())

                Text("Tu peux laisser l'app ouverte, on s'occupe de tout.")
                    .font(Theme.captionFont)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Analyse de ton profil en cours. Compte deux à trois minutes.")
    }
}

#Preview {
    DashboardView()
        .environmentObject(DashboardViewModel())
}
