import SwiftUI
import Combine

// MARK: - Progrès : « est-ce que ça avance ? »
//
// Une question, dans l'ordre : le héros répond (apports à ton besoin, chemin du
// score, jours notés), la toile montre les dix apports, « Ce que tu ressens »
// suit les symptômes en lignes compactes, « Ta semaine » lit les repas. Rien ne
// se répète, et l'absence de donnée se dit une seule fois.
//
// Tout se calcule à partir de données DÉJÀ chargées, sans appel d'IA à
// l'affichage :
//   • les scores d'apports   → DashboardViewModel.registre (un seul chiffre
//                              par apport dans toute l'app)
//   • l'évolution du score   → ScoreHistoryService.loadHistory (échelle
//                              actuelle seulement, un point par jour)
//   • le journal alimentaire → MealJournalViewModel.fortnight (14 derniers
//                              jours, repas prévus compris : on les écarte)
//   • les symptômes déclarés → DashboardViewModel.analysisV2?.bilan?.symptomes
//   • les ressentis locaux   → SuiviCheckinHistory (UserDefaults scopé jour)
//
// Frontière Premium inchangée : la tendance des symptômes, celle des apports et
// la trajectoire du score restent derrière leurs portes (`suivi_symptomes`,
// `suivi_micros`, `historique_score`). En gratuit la page nomme le sujet,
// jamais son sens, et ne rappelle Premium qu'une fois.
//
// Le point du jour s'ouvre quand on le touche, jamais tout seul : une feuille
// qui surgit à l'arrivée cachait la réponse qu'on venait chercher.
struct SuiviView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.estOngletActif) private var estOngletActif
    @Environment(\.scenePhase) private var scenePhase

    /// Journal alimentaire (14 derniers jours), chargé à l'affichage (lecture
    /// de meal_scans, pas d'IA). Détenu ici : `SuiviView` est monté avec le
    /// seul `dashboardVM` en environnement (cf. ContentView).
    @StateObject private var journal = MealJournalViewModel()
    @State private var journalLu = false

    /// La feuille ouverte. UNE seule `.sheet` : empilées sur la même vue, elles
    /// finissent par ne plus s'ouvrir.
    @State private var feuille: FeuilleProgres? = nil
    @State private var montreEvolution = false

    /// Les relevés du score, du plus récent au plus ancien (Premium).
    @State private var historique: [ScoreSnapshot] = []
    /// Les symptômes suivis, recalculés quand une réponse arrive.
    @State private var symptomes: [ProgresSymptomeSuivi] = []
    @State private var pointFait = false
    /// Le jour affiché : il change à minuit, au retour dans l'app.
    @State private var jourAffiche = Calendar.current.startOfDay(for: Date())

    /// Avancement de l'entrée de la toile, 0 → 1, et tracé de la courbe.
    @State private var toileAvancement: Double = 0
    @State private var trace = false
    /// iOS 18 et plus : la feuille Premium grandit depuis ce qu'on a touché.
    @Namespace private var espaceOffre

    private enum FeuilleProgres: Identifiable {
        case apport(EnrichedNutrient)
        case apports
        /// Le jour est figé à l'ouverture : finie après minuit, la réponse
        /// parle encore du jour où la question a été posée.
        case checkin(jour: Date)
        case symptome(ProgresSymptomeSuivi)
        case offre(zone: String, origine: String)
        case bilanSemaine(BilanSemaine)
        case calcul(ProgresDuJournal)
        case recette(IdeeJournal)

        var id: String {
            switch self {
            case .apport(let nutriment): return "apport-" + nutriment.id
            case .apports: return "apports"
            case .checkin: return "checkin"
            case .symptome(let symptome): return "symptome-" + symptome.id
            case .offre(let zone, let origine): return "offre-" + zone + "-" + origine
            case .bilanSemaine(let bilan): return "bilan-semaine-" + bilan.periode.fin
            case .calcul(let comparaison): return "calcul-" + comparaison.mesure.rawValue
            case .recette(let idee): return "recette-" + idee.id
            }
        }
    }

    /// Bilan de la semaine (14 oct. 2026) : le dernier, gardé sur le téléphone,
    /// et l'état de sa préparation.
    @State private var bilanSemaine: BilanSemaine? = BilanSemaineStore.dernier()
    @State private var bilanEnPreparation = false
    @State private var bilanErreur: String?
    /// La fonction du bilan ne répond pas encore (pas en ligne) : la carte se
    /// tait plutôt que d'afficher une erreur. Nouvel essai au prochain lancement.
    @State private var bilanAbsent = false

    private static let origineBilan = "progres.offre.bilan_semaine"
    private static let origineRessentis = "progres.offre.ressentis"
    private static let origineRappel = "progres.offre.rappel"

    /// Ce que la page affiche, calculé UNE fois par passe de rendu.
    private struct Donnees {
        let apports: [ProgresToileApport]
        let lecture: ProgresHerosLecture?
        let serie: [ScoreJour]
        let jours: [Date]
        let joursNotes: Set<Date>
        let mouvements: [ProgresDepuisLeDepart.Ligne]
        let verrouille: Bool

        /// La toile a une surface à dessiner.
        var aLaToile: Bool { apports.count >= ProgresToile.axesMinimum }
    }

    private var donnees: Donnees {
        let maintenant = Date()
        let verrouille = dashboardVM.premiumVisible
        let apports = apportsDeLaToile(scoresDuRegistre)
        let montreLaSerie = !verrouille && !apports.isEmpty
        return Donnees(
            apports: apports,
            lecture: ProgresHerosLecture(apports),
            serie: montreLaSerie
                ? ScoreCourbeCalcul.serie(historique, scoreDuJour: dashboardVM.healthScore, jours: 7, maintenant: maintenant)
                : [],
            jours: ProgresLecture.derniersJours(7, maintenant: maintenant),
            joursNotes: ProgresLecture.joursNotes(journal.fortnight + journal.enAttente, maintenant: maintenant),
            mouvements: verrouille
                ? []
                : ProgresDepuisLeDepart.lignes(apports: apports, depart: dashboardVM.baselineApports),
            verrouille: verrouille
        )
    }

    var body: some View {
        ecran
            .task { await premiereLecture() }
            // L'historique se lit dès qu'il a le droit de l'être (bilan fait,
            // Premium), et se relit si l'un des deux change.
            .task(id: historiquePermis) { await lireHistorique() }
            .onChange(of: clesSymptomes, initial: true) { _, _ in
                relireLesReponses()
                honorerLeRappel()
            }
            .onChange(of: estOngletActif) { _, actif in
                if actif { honorerLeRappel() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .kiwioOuvrirPointDuJour)) { _ in
                honorerLeRappel()
            }
            .signaleSesFeuilles("progres", ouverte: feuille != nil)
            // Un repas ajouté dans le Journal ne relance pas `.task` (l'onglet
            // reste vivant) : on recharge pour que la page l'intègre.
            .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in
                relireLesRepas()
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthmapTabDidChange)) { notification in
                guard notification.object as? String == NavCardDestination.suivi.rawValue else { return }
                arriveeSurLOnglet()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
                suivreLeJour()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { suivreLeJour() }
            }
            // Affichée d'emblée (aperçu, onglet déjà courant) : l'entrée se
            // joue sans attendre un changement d'onglet.
            .onAppear {
                if estOngletActif { jouerLEntree() }
            }
    }

    private var ecran: some View {
        NavigationStack {
            ZStack {
                DSPageBackground()
                ScrollView {
                    page(donnees)
                        .padding(.horizontal, DS.marge)
                        .padding(.bottom, 24)
                        // Verrou anti-dérive horizontale : la largeur du contenu
                        // est épinglée à celle du ScrollView.
                        .containerRelativeFrame(.horizontal)
                }
                // À minuit, la page repart en haut d'un jour neuf.
                .id(jourAffiche)
            }
            .kiwiTabBarBottomInset()
            // Le titre vit dans la page et défile sous le bord haut flouté : la
            // barre native est masquée. Il reste déclaré, c'est le nom de
            // l'écran dans la pile.
            .navigationTitle("Progrès")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $montreEvolution) {
                ScoreHistoryView()
                    .kiwiTabBarBottomInset()
                    .toolbar(.visible, for: .navigationBar)
            }
            .sheet(item: $feuille) { ouverte in
                contenu(de: ouverte)
            }
        }
    }

    // MARK: - La page

    private func page(_ d: Donnees) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSLargeTitle(titre: "Progrès")
                .padding(.top, DS.hautTitreOnglet)
                .padding(.bottom, 16)

            if d.lecture != nil || dashboardVM.isLoadingProfile {
                heros(d)
                if d.aLaToile { toile(d) }
                ressentis(d)
            } else {
                decouverte
            }

            semaine(d)
            depuisLeDepart(d)
        }
    }

    /// Sans questionnaire : un seul état, et la suite logique.
    private var decouverte: some View {
        VStack(spacing: DS.interCarte) {
            DSEtatVide(icone: "chart.line.uptrend.xyaxis",
                       titre: "Ton point de départ d'abord",
                       texte: "Réponds au questionnaire : tes apports, ta toile et ton évolution s'affichent ici.")
            // L'onglet ne déclenche AUCUN appel IA.
            BilanDoorButton(
                title: BilanDoorButton.Libelle.suivi,
                accessibilityText: "Suivre mes vrais chiffres, faire le bilan en 3 minutes",
                zone: .suivi
            ) {
                dashboardVM.demarrerBilan()
            }
        }
    }

    // MARK: - Le héros et l'action de l'écran

    private enum Action { case relireLesRepas, noterUnRepas, faireLePoint }

    /// La dernière lecture des repas a échoué et on n'en connaît aucun : on ne
    /// dit pas « aucun repas », on propose de relire.
    private func repasIllisibles(_ d: Donnees) -> Bool {
        journal.lectureEchouee && d.joursNotes.isEmpty
    }

    /// Une action principale, la plus utile maintenant.
    private func action(_ d: Donnees) -> Action? {
        guard d.lecture != nil else { return nil }
        if repasIllisibles(d) { return .relireLesRepas }
        if journalLu, d.joursNotes.isEmpty { return .noterUnRepas }
        return !symptomes.isEmpty && !pointFait ? .faireLePoint : nil
    }

    @ViewBuilder
    private func heros(_ d: Donnees) -> some View {
        ProgresHeros(
            lecture: d.lecture,
            serie: d.serie,
            score: dashboardVM.healthScore > 0 ? dashboardVM.healthScore : nil,
            jours: d.jours,
            joursNotes: d.joursNotes,
            lectureDesRepas: !journalLu && d.joursNotes.isEmpty,
            repasIllisibles: repasIllisibles(d),
            trace: trace
        ) {
            montreEvolution = true
        }
        .kiwiEntrance(0)

        switch action(d) {
        case .relireLesRepas:
            DSBarreEncre(titre: "Relire mes repas", icone: "arrow.clockwise",
                         chargement: journal.isLoading) { relireLesRepas() }
                .padding(.top, DS.interCarte)
        case .noterUnRepas:
            DSBarreEncre(titre: "Noter un repas", icone: "fork.knife") {
                NotificationCenter.default.post(name: .healthmapNavigateToTab,
                                                object: NavCardDestination.scanner.rawValue)
            }
            .padding(.top, DS.interCarte)
        case .faireLePoint:
            DSBarreEncre(titre: "Faire le point du jour", icone: "face.smiling") { ouvrirLePoint() }
                .padding(.top, DS.interCarte)
        case nil:
            EmptyView()
        }
    }

    // MARK: - La toile

    @ViewBuilder
    private func toile(_ d: Donnees) -> some View {
        DSSectionHeader(titre: "Ta toile", lien: "Détail") {
            HapticService.shared.tap()
            feuille = .apports
        }
        ProgresToileSection(apports: d.apports, origine: origineDeLaToile, avancement: toileAvancement) {
            ouvrirLaFiche($0.id)
        }
    }

    /// Ce que la toile montre. Avec l'estimation, une prise de sang change le
    /// statut d'un apport, pas son chiffre : elle compte dans la couleur.
    private var origineDeLaToile: String {
        ProgresLecture.origineDeLaToile(
            repasPrisEnCompte: !dashboardVM.journeesNotees.isEmpty || dashboardVM.observationsJournal != nil,
            priseDeSang: dashboardVM.priseDeSang != nil
        )
    }

    // MARK: - Ce que tu ressens

    @ViewBuilder
    private func ressentis(_ d: Donnees) -> some View {
        if !symptomes.isEmpty {
            // Le lien double la barre d'encre seulement quand elle dit autre
            // chose.
            let lien = !pointFait && action(d) != .faireLePoint ? "Répondre" : nil
            DSSectionHeader(titre: "Ce que tu ressens", lien: lien) { ouvrirLePoint() }
            ProgresRessentis(symptomes: symptomes, verrouille: d.verrouille) { symptome in
                toucher(symptome, verrouille: d.verrouille)
            }
            .premiumOrigine(Self.origineRessentis, dans: espaceOffre)
        } else if dashboardVM.isLoadingAnalysisV2 {
            DSSectionHeader(titre: "Ce que tu ressens")
            DSEtatVide(icone: "heart", titre: "Tes symptômes", texte: "Une réponse par jour suffit")
                .dsSquelette(true)
                .accessibilityLabel("Tes symptômes se chargent")
        }
    }

    /// Pas encore répondu aujourd'hui et rien à montrer : la question. Sinon la
    /// fiche, ou l'offre en gratuit (la tendance est ce qu'elle réserve).
    private func toucher(_ symptome: ProgresSymptomeSuivi, verrouille: Bool) {
        if !pointFait && (verrouille || symptome.reponses.isEmpty) {
            ouvrirLePoint()
        } else if verrouille {
            ouvrirOffre("suivi_symptomes", depuis: Self.origineRessentis)
        } else {
            feuille = .symptome(symptome)
        }
    }

    // MARK: - Ta semaine

    @ViewBuilder
    private func semaine(_ d: Donnees) -> some View {
        let etat = etatBilanSemaine
        let aDesRepas = journal.fortnight.contains { $0.consumedAt <= Date() }
        if etat != nil || aDesRepas {
            DSSectionHeader(titre: "Ta semaine")
            VStack(alignment: .leading, spacing: DS.interCarte) {
                if let etat { carteBilanSemaine(etat) }
                if aDesRepas {
                    ProgresJournal(repas: journal.fortnight) { feuille = .calcul($0) }
                }
                if let idee = ideeDeRepas {
                    PlanCarteRecette(idee: idee,
                                     rubrique: idee.jours > 0 ? "Une idée à reprendre" : "Une idée de repas",
                                     texte: idee.jours > 0 ? "Inspirée de tes repas notés." : idee.gestePlan,
                                     aube: true) {
                        feuille = .recette(idee)
                    }
                }
            }
        }
        if d.verrouille, !rappelDejaLa(etat) {
            // Le seul rappel de l'écran.
            DSRappelPremium(titre: "Vois le chemin parcouru",
                            texte: "Ton score jour après jour, et ce qui a bougé depuis ton premier bilan.") {
                feuille = .offre(zone: "suivi_micros", origine: Self.origineRappel)
            }
            .premiumOrigine(Self.origineRappel, dans: espaceOffre)
            .padding(.top, 24)
        }
    }

    /// La carte du bilan de la semaine, verrouillée, est déjà un rappel.
    private func rappelDejaLa(_ etat: BilanSemaineCarte.Etat?) -> Bool {
        if case .verrouille? = etat { return true }
        return false
    }

    /// Ce qui a bougé depuis le premier bilan : la même mesure des deux côtés.
    @ViewBuilder
    private func depuisLeDepart(_ d: Donnees) -> some View {
        if !d.mouvements.isEmpty {
            DSSectionHeader(titre: "Depuis ton premier bilan")
            ProgresDepuisLeDepart(lignes: d.mouvements) { ouvrirLaFiche($0.id) }
        }
    }

    private var ideeDeRepas: IdeeJournal? {
        guard dashboardVM.bilanComplete, AuthService.shared.cachedCurrentUserIdString != nil,
              journal.fortnight.contains(where: { $0.consumedAt <= Date() }) else { return nil }
        let idees = PlanRepas.idees(profil: dashboardVM.profile, repas: journal.fortnight, maintenant: Date())
        return idees.first { $0.jours > 0 } ?? idees.first
    }

    // MARK: - Les feuilles

    @ViewBuilder
    private func contenu(de ouverte: FeuilleProgres) -> some View {
        switch ouverte {
        case .apport(let nutriment):
            // La même fiche que depuis le Journal ou le Bilan.
            ApportV2DetailSheet(apport: .pourLaFiche(nutriment, bilan: dashboardVM.analysisV2?.bilan))
        case .apports:
            ProgresToileDetail(apports: apportsDeLaToile(scoresDuRegistre), origine: origineDeLaToile) {
                ouvrirLaFiche($0.id)
            }
        case .checkin(let jour):
            CheckinSymptomesSheet(symptomes: symptomes.map { (id: $0.id, nom: $0.nom, trend: $0.trend) }) { ressentis in
                enregistrer(ressentis, jour: jour)
            }
        case .symptome(let symptome):
            ProgresSymptomeDetail(symptome: symptome, apport: apportLie(symptome))
        case .offre(let zone, let origine):
            PaywallView(source: zone)
                .premiumDepuis(origine, dans: espaceOffre)
        case .bilanSemaine(let bilan):
            BilanSemaineSheet(bilan: bilan)
        case .calcul(let comparaison):
            ProgresCalculJournal(bilan: comparaison)
        case .recette(let idee):
            // La fiche revalide le profil et le compte à l'ouverture.
            PlanFicheRecette(idee: idee)
        }
    }

    /// Ouvre l'offre, depuis la zone qui l'a demandée (suivi de conversion)
    /// et depuis ce qui a été touché (la feuille en part, iOS 18 et plus).
    private func ouvrirOffre(_ zone: String, depuis origine: String) {
        feuille = .offre(zone: zone, origine: origine)
    }

    private func ouvrirLePoint() {
        guard !symptomes.isEmpty else { return }
        feuille = .checkin(jour: Date())
    }

    /// La personne vient de toucher le rappel du soir : la question s'ouvre dès
    /// que l'onglet est là et que les symptômes sont lus, une seule fois.
    private func honorerLeRappel() {
        guard DemandeDePoint.attend(), estOngletActif, feuille == nil, !symptomes.isEmpty else { return }
        DemandeDePoint.oublier()
        if !pointFait { ouvrirLePoint() }
    }

    private func ouvrirLaFiche(_ id: String) {
        guard let nutriment = dashboardVM.nutrients.first(where: { $0.id == id }) else { return }
        feuille = .apport(nutriment)
    }

    private func enregistrer(_ ressentis: [String: Int], jour: Date) {
        SuiviCheckinStore.saveToday(symptomFeels: ressentis, jour: jour)
        GamificationService.shared.recordCheckin()
        relireLesReponses()
        HapticService.shared.success()
        // Rappels quotidiens proposés ICI, au moment de valeur (1re réponse),
        // jamais au lancement.
        Task { await LocalNotificationService.enableReminders() }
    }

    // MARK: - Lire, relire

    private func premiereLecture() async {
        // Le suivi démarre tout seul à la première visite. Un compte avec
        // d'anciennes réponses garde son ancrage à la première d'entre elles.
        SuiviTrackingStore.startFromExistingCheckinsIfNeeded()
        SuiviTrackingStore.start()
        // Le départ vient peut-être de reculer : les réponses se relisent avec.
        relireLesReponses()
        // Idempotent, sans redemander la permission : couvre ceux qui
        // suivaient déjà avant l'arrivée des rappels quotidiens.
        await LocalNotificationService.scheduleDailyReminders()
        await journal.load()
        journalLu = true
        await preparerBilanSemaine()
    }

    private var historiquePermis: Bool { dashboardVM.bilanComplete && !dashboardVM.premiumVisible }

    private func lireHistorique() async {
        guard historiquePermis, let compte = AuthService.shared.sessionLocale?.user.id.uuidString else {
            historique = []
            return
        }
        let releves = await ScoreHistoryService.shared.loadHistory(userId: compte)
        guard AuthService.shared.sessionLocale?.user.id.uuidString == compte else { return }
        historique = releves
    }

    private func relireLesRepas() {
        Task {
            await journal.load()
            await preparerBilanSemaine()
        }
    }

    private func arriveeSurLOnglet() {
        jouerLEntree()
        suivreLeJour()
        // Le réseau est peut-être revenu depuis.
        if journalLu, journal.lectureEchouee, !journal.isLoading { relireLesRepas() }
    }

    /// Un nouveau jour : la semaine glisse, la question du jour revient.
    private func suivreLeJour() {
        let jour = Calendar.current.startOfDay(for: Date())
        guard jour != jourAffiche else { return }
        jourAffiche = jour
        relireLesReponses()
        Task {
            await journal.load()
            await lireHistorique()
            await preparerBilanSemaine()
        }
    }

    /// L'onglet vient d'être choisi pour la première fois : la toile monte et
    /// la courbe se trace. Sous « Réduire les animations », tout est là.
    private func jouerLEntree() {
        guard !trace else { return }
        trace = true
        withAnimation(reduceMotion ? nil : Animation.kiwiGauge.delay(0.15)) { toileAvancement = 1 }
    }

    // MARK: - Les symptômes suivis

    /// Symptômes déclarés, un par identifiant.
    private var symptomesDeclares: [(id: String, nom: String)] {
        let tous = (dashboardVM.analysisV2?.bilan?.symptomes ?? []).compactMap { s -> (id: String, nom: String)? in
            guard let nom = s.nom, !nom.isEmpty else { return nil }
            return (id: s.id ?? nom, nom: nom)
        }
        return ProgresLecture.sansDoublon(tous) { $0.id }
    }

    private var clesSymptomes: [String] { symptomesDeclares.map { $0.id + "|" + $0.nom } }

    /// Lit les réponses gardées sur le téléphone : à l'arrivée des symptômes,
    /// après chaque réponse et à chaque nouveau jour, pas à chaque rendu.
    private func relireLesReponses() {
        let declares = symptomesDeclares
        pointFait = SuiviCheckinStore.hasAnsweredToday()
        guard !declares.isEmpty else {
            symptomes = []
            return
        }
        let depart = SuiviTrackingStore.startDate() ?? Date()
        let reponses = SuiviCheckinHistory.reponsesParJour(symptomIds: declares.map { $0.id }, since: depart)
        let evolutions = SuiviEngineV4.symptomEvolutionsQuotidiennes(
            symptomes: dashboardVM.analysisV2?.bilan?.symptomes,
            reponsesById: reponses,
            depart: depart
        )
        symptomes = declares.map { declare in
            let trend = SymptomTrend.make(from: declare.nom)
            let siennes = reponses[declare.id] ?? []
            return ProgresSymptomeSuivi(
                id: declare.id,
                nom: declare.nom,
                trend: trend,
                reponses: siennes,
                serie: SuiviEngineV4.serieQuotidienne(depart: depart, reponses: siennes, dir: trend.dir,
                                                      step: 3, fenetre: ProgresCourbeSymptome.fenetre),
                evolution: evolutions.first { $0.id == declare.id }
            )
        }
    }

    /// L'apport que le bilan relie à ce symptôme (`SymptomeV2.causes`), et ce
    /// que les repas notés en ont apporté : un jour sans repas n'a pas de point.
    private func apportLie(_ symptome: ProgresSymptomeSuivi) -> ProgresApportLie? {
        let declare = (dashboardVM.analysisV2?.bilan?.symptomes ?? [])
            .first { ($0.id ?? $0.nom) == symptome.id }
        guard let cause = declare?.causes?.first,
              let apport = dashboardVM.nutrients.first(where: { $0.id == cause }) else { return nil }
        return ProgresApportLie(
            id: apport.id,
            label: apport.label,
            pct: max(0, min(100, scoresDuRegistre[apport.id] ?? apport.score)),
            valeurs: SuiviEngineV4.microDailySeries(fortnight: journal.quinzainePersonnelle, id: apport.id,
                                                    days: ProgresCourbeSymptome.fenetre).map(\.value)
        )
    }

    // MARK: - Bilan de la semaine

    /// Repas notés (créneaux distincts) et jours notés des 7 derniers jours.
    private var saisieDeLaSemaine: (repas: Int, jours: Int) {
        let semaine = BilanSemaineBuilder.repasDeLaSemaine(journal.fortnight)
        return (BilanSemaineBuilder.repasDistincts(semaine), BilanSemaineBuilder.joursNotes(semaine))
    }

    private var etatBilanSemaine: BilanSemaineCarte.Etat? {
        guard dashboardVM.hasCompletedQuestionnaire else { return nil }
        let saisie = saisieDeLaSemaine
        switch BilanSemaineRegle.etat(repas: saisie.repas, jours: saisie.jours, dernier: bilanSemaine) {
        case .pret(let bilan):
            return .pret(bilan)
        case .enCours(let repas):
            // Rien de noté cette semaine : la carte attend le premier repas.
            return repas == 0 ? nil : .enCours(repas: repas)
        case .aPreparer(let repas):
            if !SubscriptionService.shared.isPremium { return .verrouille(repas: repas) }
            if bilanAbsent { return nil }
            if bilanEnPreparation { return .enPreparation }
            if let bilanErreur { return .erreur(bilanErreur) }
            return .enPreparation
        }
    }

    private func carteBilanSemaine(_ etat: BilanSemaineCarte.Etat) -> some View {
        BilanSemaineCarte(etat: etat) {
            switch etat {
            case .pret(let bilan):
                HapticService.shared.tap()
                feuille = .bilanSemaine(bilan)
            case .verrouille:
                HapticService.shared.tap()
                ouvrirOffre("bilan_semaine", depuis: Self.origineBilan)
            case .erreur:
                bilanErreur = nil
                Task { await preparerBilanSemaine() }
            case .enCours, .enPreparation:
                break
            }
        }
        .premiumOrigine(Self.origineBilan, dans: espaceOffre)
    }

    /// Le même contexte que la carte Micronutriments du Journal : le bilan
    /// envoie les chiffres que la personne voit, rien d'autre.
    private var contexteMicros: ContexteMicros {
        let depense = Double(dashboardVM.physicalMetrics.tdee ?? Int(BesoinsMicros.depenseParDefaut))
        return ContexteMicros(
            besoins: BesoinsMicros.tous(profil: dashboardVM.profile, depense: depense),
            depense: depense,
            scores: dashboardVM.profile.completed ? dashboardVM.nutrientScores : [:],
            couvertureJournal: dashboardVM.observationsJournal?.couverture ?? [:],
            joursJournal: dashboardVM.observationsJournal?.jours ?? [:],
            symptomes: dashboardVM.profile.symptoms,
            estimations: dashboardVM.profile.completed ? (dashboardVM.estimation?.apports ?? [:]) : [:],
            statuts: dashboardVM.profile.completed ? dashboardVM.statuts : [:],
            profil: ProfilEstimation(profile: dashboardVM.profile)
        )
    }

    /// Prépare le bilan dès qu'il est dû, en Premium seulement (aucun appel
    /// d'IA en gratuit), une fois par semaine : la carte dit « prêt » sans
    /// attente quand on revient.
    private func preparerBilanSemaine() async {
        #if DEBUG
        // Captures : un bilan d'exemple, et aucun appel au serveur.
        if let exemple = BilanSemaineExemple.depuisLesArguments() {
            bilanSemaine = exemple
            return
        }
        #endif
        guard dashboardVM.hasCompletedQuestionnaire, SubscriptionService.shared.isPremium,
              !bilanEnPreparation, bilanErreur == nil, !bilanAbsent else { return }
        let saisie = saisieDeLaSemaine
        guard case .aPreparer = BilanSemaineRegle.etat(repas: saisie.repas, jours: saisie.jours, dernier: bilanSemaine) else { return }
        let compte = AuthService.shared.cachedCurrentUserIdString
        let profil = dashboardVM.profile
        guard let entree = BilanSemaineBuilder.construire(
            repas: journal.fortnight,
            tableau: journal.tableauMicros(contexteMicros) { dashboardVM.registre },
            metrics: dashboardVM.physicalMetrics,
            profil: profil,
            compositions: CompositionsStore.shared.connuesSansReseau(),
            profilAlimentaire: ProfilAlimentaire(regime: profil.dietType, allergies: profil.allergies,
                                                 enceinte: profil.pregnancyStatus == "pregnant")
        ) else { return }

        bilanEnPreparation = true
        defer { bilanEnPreparation = false }
        do {
            let bilan = try await BilanSemaineService.shared.generer(entree)
            // Compte changé pendant la préparation : ce bilan n'est pas à la
            // personne connectée maintenant.
            guard AuthService.shared.cachedCurrentUserIdString == compte else { return }
            BilanSemaineStore.enregistrer(bilan)
            bilanSemaine = bilan
            AnalyticsService.shared.track(.screenViewed, properties: ["screen": "bilan_semaine_pret", "repas": bilan.repasNotes])
        } catch BilanSemaineService.Erreur.absente {
            bilanAbsent = true
        } catch {
            bilanErreur = (error as? BilanSemaineService.Erreur)?.errorDescription
                ?? BilanSemaineService.Erreur.indisponible.errorDescription
        }
    }

    // MARK: - Les apports de la toile

    /// Le score de chaque apport, lu au registre : questionnaire, puis repas
    /// notés, puis prise de sang. C'est LE chiffre d'un apport, le même que
    /// sa fiche, quel que soit le moteur de score (questionnaire ou caddie).
    /// Vide tant que le bilan n'est pas fait : aucun score à montrer.
    private var scoresDuRegistre: [String: Int] {
        guard dashboardVM.profile.completed else { return [:] }
        return dashboardVM.registre.mapValues { max(0, min(100, $0.score)) }
    }

    /// Les apports de la toile, dans l'ordre du canon. Un apport sans score
    /// n'a pas d'axe : jamais un zéro inventé.
    private func apportsDeLaToile(_ scores: [String: Int]) -> [ProgresToileApport] {
        NutrientData.all.compactMap { definition in
            let id = definition.id.rawValue
            guard let score = scores[id] else { return nil }
            return ProgresToileApport(
                id: id,
                nom: definition.label,
                court: ProgresToile.libelleCourt(id, defaut: definition.label),
                pct: score,
                statut: dashboardVM.statuts[id]
            )
        }
    }

}

#Preview {
    SuiviView()
        .environmentObject(DashboardViewModel())
}
