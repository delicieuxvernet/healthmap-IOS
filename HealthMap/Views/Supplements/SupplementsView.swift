import SwiftUI

// MARK: - Supplements View (onglet « Compléments »)
//
// Refonte 2.2.0 (26 décembre 2026). La page se lit de haut en bas, sans
// sélecteur : une seule réponse par section.
//
//   1. suggestions et raisons issues du bilan
//   2. comparateur indépendant et accès au rituel
//   3. alternatives alimentaires et guide des marques.
//
// Les tuiles partent des APPORTS DU BILAN, jamais d'une liste de produits figée :
// si un apport disparaît du bilan, sa tuile disparaît. Toute la profondeur
// (calcul, prise, précautions, l'autre voie) vit dans la fiche.
//
// Le chiffre affiché est le SCORE DÉTERMINISTE du registre
// (`HealthCalculator.registreApports`) : le seul dont les parts de l'anneau
// ferment à 100 et dont on sait montrer le calcul ligne à ligne. Le pourcentage
// rédigé par le bilan (`ApportV2.pctBesoin`) n'est qu'un dernier repli.
//
// Sources : `SupplementEngine` (produits, prix, interactions) et le bilan v2
// déjà chargé (`AIAnalysisV2`). Aucun appel réseau ici.
struct SupplementsView: View {
    @Binding var demandeRituel: Bool
    @State private var rituelOuvert = false
    @State private var defilementRituel: Int?

    init(demandeRituel: Binding<Bool> = .constant(false)) {
        _demandeRituel = demandeRituel
    }

    @EnvironmentObject var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Qualité des produits chiffrés dans le budget mensuel.
    @State private var premium = true
    /// Compléments mis au panier (ids de nutriment).
    @State private var taken: Set<String> = []

    /// Fiche ouverte au toucher d'une tuile.
    @State private var fiche: FicheApportContexte?

    /// Feuille « Ma sélection » (qualité des formes + cases à cocher).
    @State private var showSelection = false
    /// Idée de repas ouverte depuis « Côté assiette ».
    @State private var recette: IdeeJournal?
    @State private var toutesLesMarques = false
    @State private var produitsGardes = false

    // Moteur (scores + profil) — source des produits, prix et interactions.
    private var engineResult: SupplementEngineResult? {
        let scores = dashboardVM.nutrientScores
        guard !scores.isEmpty else { return nil }
        return SupplementEngine.generateRecommendations(scores: scores, profile: dashboardVM.profile,
                                                        statuts: dashboardVM.statuts)
    }

    private var aiSchedule: SupplementsSchedule? {
        dashboardVM.aiAnalysis?.supplementsSchedule
    }

    private var hasAISchedule: Bool {
        guard let schedule = aiSchedule else { return false }
        return !(schedule.morning ?? []).isEmpty
            || !(schedule.afternoon ?? []).isEmpty
            || !(schedule.evening ?? []).isEmpty
    }

    // MARK: - Les chaînes (bilan → recommandation)

    /// Une chaîne par apport du bilan v2 (source canonique, exactement 3), jointe
    /// aux recommandations du moteur. Repli : les recommandations seules, quand
    /// le bilan v2 n'est pas encore disponible.
    private var chains: [ComplementChain] {
        let recs = engineResult?.topRecommendations ?? []
        let apports = dashboardVM.analysisV2?.bilan?.apports ?? []

        guard apports.isEmpty else {
            return apports.compactMap { apport in
                guard let id = apport.id, !id.isEmpty else { return nil }
                let rec = recs.first { $0.nutrientID.rawValue == id }
                return ComplementChain(
                    id: id,
                    nom: apport.nom ?? rec?.nutrientLabel ?? id,
                    symbol: Fluent3D.symbol(for: id),
                    tint: Color.nutrientColor(for: id),
                    rec: rec,
                    apport: apport
                )
            }
        }

        return recs.map { rec in
            ComplementChain(
                id: rec.id,
                nom: rec.nutrientLabel,
                symbol: Fluent3D.symbol(for: rec.nutrientID.rawValue),
                tint: rec.nutrientColor,
                rec: rec,
                apport: nil
            )
        }
    }

    // MARK: - Les tuiles (chaîne + détail du registre)

    /// Une tuile prête à dessiner : la chaîne, et le calcul de son apport.
    private struct Tuile: Identifiable {
        let chain: ComplementChain
        let detail: DetailApport
        var id: String { chain.id }
    }

    /// Le registre donne le score ET ses facteurs nommés. Quand il se tait
    /// (profil hors bornes), on garde le score connu, sans facteur nommé :
    /// l'anneau se réduit à « couvert » + « autres facteurs ». Sans aucun
    /// score, pas de tuile — on n'affiche pas un zéro inventé.
    private func tuiles(_ chains: [ComplementChain]) -> [Tuile] {
        let registre = dashboardVM.registre
        let statuts = dashboardVM.statuts
        return chains.compactMap { chain -> Tuile? in
            // « Recommandés pour toi » : seulement un apport à renforcer ou à
            // surveiller (8 oct. 2026) — jamais un apport couvert ni « à
            // affiner », que le rituel du jour ne recommande pas non plus.
            if let statut = statuts[chain.id], !statut.estASuivre { return nil }
            if let detail = registre[chain.id] {
                return Tuile(chain: chain, detail: detail)
            }
            guard let score = dashboardVM.nutrientScores[chain.id]
                    ?? chain.rec?.score
                    ?? chain.apport?.pctBesoin else { return nil }
            return Tuile(chain: chain, detail: DetailApport(contributions: [], score: max(0, min(100, score))))
        }
    }

    // MARK: - Panier

    /// Chaînes avec un produit chiffrable : le panier en dérive.
    private func chiffrables(_ chains: [ComplementChain]) -> [ComplementChain] {
        chains.filter { chain in
            guard let rec = chain.rec else { return false }
            return product(for: rec) != nil
        }
    }

    /// Ce qui est coché dans « Ma sélection » : le nombre et le total du mois.
    private func panier(_ chiffrables: [ComplementChain]) -> (nombre: Int, total: String) {
        let pris = chiffrables.filter { taken.contains($0.id) }
        let total = pris.reduce(0.0) { somme, chain in
            guard let rec = chain.rec else { return somme }
            return somme + SupplementsV4.monthlyPrice(rec, premium: premium)
        }
        return (pris.count, String(format: "%.0f", total) + "\(DS.fine)€")
    }

    private func product(for rec: SupplementRecommendation) -> SupplementProduct? {
        SupplementsV4.product(rec, premium: premium)
    }

    private func priceLabel(for rec: SupplementRecommendation) -> String {
        String(format: "%.0f €", SupplementsV4.monthlyPrice(rec, premium: premium))
    }

    // MARK: - Body

    /// Change quand le rappel du rituel ramène à la racine de l'onglet. Un
    /// chemin vidé n'y suffisait pas : les fiches s'ouvrent par des liens
    /// directs, que le chemin ne connaît pas, et la fiche restait devant.
    @State private var racine = 0
    @ObservedObject private var choix = ChoixRituel.partage

    var body: some View {
        // Le moteur de compléments tourne une fois par rendu, pas une fois par
        // section.
        let enChaine = dashboardVM.bilanComplete ? chains : []
        return NavigationStack {
            ZStack {
                DSPageBackground()
                contenuOnglet(enChaine)
            }
            .kiwiTabBarBottomInset()
            .onAppear { choix.actualiser() }
            .navigationTitle("Compléments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $toutesLesMarques) { ToutesLesMarquesView() }
            .navigationDestination(isPresented: $produitsGardes) { FavorisMarquesView() }
            .signaleSesFeuilles("complements", ouverte: fiche != nil || recette != nil || showSelection)
            .sheet(item: $fiche) { contexte in
                FicheApportSheet(
                    contexte: contexte,
                    nutrimentDetail: nutrientDetail(for: contexte.id),
                    surAlternative: { changerDeVoie(contexte) }
                )
                // L'autre voie repart du haut, avec ses propres animations.
                .id(contexte.voie)
            }
            .sheet(item: $recette) { PlanFicheRecette(idee: $0) }
            .sheet(isPresented: $showSelection) { feuilleSelection(chiffrables(tuiles(enChaine).map(\.chain))) }
        }
        .id(racine)
        .onChange(of: demandeRituel, initial: true) { _, demande in
            guard demande else { return }
            demandeRituel = false
            toutesLesMarques = false
            produitsGardes = false
            fiche = nil
            recette = nil
            showSelection = false
            rituelOuvert = true
            racine += 1
            defilementRituel = racine
        }
    }

    private func contenuOnglet(_ enChaine: [ComplementChain]) -> some View {
        let items = tuiles(enChaine)
        return ScrollViewReader { lecteur in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DSLargeTitle(titre: "Compléments")
                    suggestions(enChaine, items: items)
                    if !items.isEmpty {
                        Button { toutesLesMarques = true } label: {
                            LigneRituel(titre: "Comparer les références",
                                        precision: "Guide des marques · Sans commission",
                                        image: "RituelFlacon")
                        }
                        .buttonStyle(.dsPress)
                        .padding(.top, DS.interCarte)
                    }
                    accesRituel
                        .padding(.top, DS.interCarte)
                        .id("mon-rituel")
                    mentions
                    coteAssiette(items)
                    guideDesMarques
                }
                .padding(.horizontal, DS.marge)
                .padding(.top, DS.hautTitreOnglet)
                .padding(.bottom, DS.paddingCarte)
                .containerRelativeFrame(.horizontal, alignment: .leading)
            }
            .task(id: defilementRituel) {
                guard let demande = defilementRituel else { return }
                await Task.yield()
                guard !Task.isCancelled, defilementRituel == demande else { return }
                lecteur.scrollTo("mon-rituel", anchor: .top)
                defilementRituel = nil
            }
        }
        .scrollIndicators(.hidden)
        .background(alignment: .topTrailing) {
            RadialGradient(colors: [Color.teinteIode.opacity(0.23), .clear], center: .topTrailing,
                           startRadius: 0, endRadius: 395)
                .frame(height: 410).ignoresSafeArea().allowsHitTesting(false)
        }
    }

    private var accesRituel: some View {
        VStack(spacing: DS.interCarte) {
            Button {
                HapticService.shared.selection()
                withAnimation(reduceMotion ? nil : .kiwiSnap) { rituelOuvert.toggle() }
            } label: {
                LigneRituel(titre: "Mon rituel", precision: "Suivre ce que je prends déjà",
                            symbole: "clock", fin: rituelOuvert ? "chevron.up" : "chevron.down")
                    .background(Color.dsAccentPale, in: RoundedRectangle(cornerRadius: DS.rayonCarte))
            }
            .buttonStyle(.dsPress)
            .accessibilityValue(rituelOuvert ? "Ouvert" : "Fermé")
            .accessibilityIdentifier("complements.rituel")
            if rituelOuvert { MonRituelView() }
        }
    }

    // MARK: - Suggéré par ton bilan

    @ViewBuilder
    private func suggestions(_ enChaine: [ComplementChain], items: [Tuile]) -> some View {
        DSSectionHeader(titre: "Selon ton bilan")
        if !dashboardVM.bilanComplete {
            ComplementsTeaserCard { dashboardVM.demarrerBilan() }
        } else if !items.isEmpty {
            mosaique(items)
            piedDesSuggestions(enChaine.filter { chaine in items.contains { $0.id == chaine.id } })
        } else if dashboardVM.isLoadingAnalysis {
            squeletteMosaique
        } else if dashboardVM.statuts.isEmpty && hasAISchedule {
            aiFallbackSection
        } else {
            rienASuggerer(actualisable: enChaine.isEmpty)
        }
    }

    /// Sous les tuiles : ce qu'on y trouve en les touchant, puis le budget.
    @ViewBuilder
    private func piedDesSuggestions(_ enChaine: [ComplementChain]) -> some View {
        let chiffrees = chiffrables(enChaine)
        if !chiffrees.isEmpty {
            let budget = panier(chiffrees)
            ComplementsSelectionLine(nombre: budget.nombre, totalLabel: budget.total) {
                HapticService.shared.tap()
                showSelection = true
            }
        }
    }

    private func feuilleSelection(_ chiffrees: [ComplementChain]) -> some View {
        ComplementsSelectionSheet(
            premium: $premium,
            produits: chiffrees.compactMap { chain in
                guard let rec = chain.rec, let prod = product(for: rec) else { return nil }
                return ComplementsSelectionSheet.Produit(
                    id: chain.id,
                    nom: prod.name,
                    apport: "\(chain.nom) · \(precisionLabel(for: prod))",
                    prixLabel: priceLabel(for: rec),
                    pris: taken.contains(chain.id)
                )
            },
            totalLabel: panier(chiffrees).total,
            onToggle: { toggleCart($0) }
        )
    }

    /// Le bilan ne suggère rien : une phrase calme, qui ne contredit ni le
    /// rituel au-dessus ni le guide des marques en dessous.
    private func rienASuggerer(actualisable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                DSTuileIcone(icone: "leaf")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aucun complément suggéré")
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(actualisable
                         ? "Si tu viens de répondre au questionnaire, actualise ton bilan."
                         : "Ton bilan n'en propose pas en ce moment. Ceux que tu prends déjà se notent dans ton rituel.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if actualisable {
                Button {
                    HapticService.shared.tap()
                    Task { await dashboardVM.triggerAnalysis() }
                } label: {
                    Text("Actualiser mon bilan")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.dsAccent)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                        .background(Color.dsAccentPale, in: Capsule(style: .continuous))
                }
                .buttonStyle(.dsPress)
            }
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    // MARK: - Côté assiette

    private var idee: IdeeJournal? {
        guard dashboardVM.hasCompletedQuestionnaire else { return nil }
        return PlanRepas.idees(profil: dashboardVM.profile, repas: [], maintenant: Date()).first
    }

    @ViewBuilder
    private func coteAssiette(_ items: [Tuile]) -> some View {
        DSSectionHeader(titre: "Côté assiette", lien: "Mon plan", action: allerAuPlan)
        VStack(spacing: DS.interCarte) {
            if !items.isEmpty {
                ComplementsAssietteCarte(lignes: lignesAssiette(items)) { id in
                    guard let item = items.first(where: { $0.id == id }) else { return }
                    ouvrir(item, parAssiette: true)
                }
            }
            if let idee {
                Button { recette = idee } label: {
                    LigneRituel(titre: idee.titrePlan,
                                precision: idee.plat == .lentilles ? "Pourquoi les associer ?" : idee.plat.repere,
                                image: idee.imagePlan)
                        .dsCard()
                }
                .buttonStyle(.dsPress)
            } else {
                Button(action: allerAuPlan) {
                    LigneRituel(titre: "Mes pistes alimentaires", precision: "Ouvrir mon plan", symbole: "leaf")
                        .dsCard()
                }
                .buttonStyle(.dsPress)
            }
        }
    }

    private func allerAuPlan() {
        NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.plan.rawValue)
    }

    // MARK: - Guide des marques

    @ViewBuilder
    private var guideDesMarques: some View {
        DSSectionHeader(titre: "Guide des marques", lien: "Tout voir") { toutesLesMarques = true }
        RayonMarques()
        Button { produitsGardes = true } label: {
            LigneRituel(titre: "Mes produits gardés",
                        precision: choix.gardes.isEmpty ? "Touche le cœur d'une fiche pour la garder"
                                                        : Self.compteGardes(choix.gardes.count),
                        symbole: choix.gardes.isEmpty ? "heart" : "heart.fill")
                .dsCard()
        }
        .buttonStyle(.dsPress)
        .padding(.top, DS.interCarte)
    }

    nonisolated static func compteGardes(_ nombre: Int) -> String {
        nombre > 1 ? "\(nombre) produits" : "\(nombre) produit"
    }

    /// Les mentions qui valent pour toute la page, une seule fois.
    private var mentions: some View {
        Text("Les suggestions viennent de ton bilan et ne remplacent pas l'avis d'un médecin. Visuels illustratifs. Liens directs, sans commission.")
            .font(.dsLegende)
            .tracking(DSTracking.legende)
            .foregroundStyle(Color.dsSecondaire)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 20)
    }

    // MARK: - Les tuiles

    #if targetEnvironment(simulator)
    var exempleB12: some View {
        let apport = ComplementChain(id: "vitB12", nom: "Vitamine B12", symbol: "leaf",
                                      tint: Color.dsAccent, rec: nil, apport: nil)
        return heros(Tuile(chain: apport, detail: DetailApport(contributions: [], score: 45)))
            .allowsHitTesting(false)
    }
    #endif

    /// Trois apports : un héros et une rangée de deux. Deux apports : un héros
    /// et une tuile pleine largeur, en ligne. Un seul : le héros. Jamais de trou.
    private func mosaique(_ items: [Tuile]) -> some View {
        let reste = Array(items.dropFirst())
        let rangs = Array(stride(from: 0, to: reste.count, by: 2))
        return VStack(spacing: 10) {
            if let premier = items.first {
                heros(premier)
            }
            ForEach(rangs, id: \.self) { rang in
                if rang + 1 < reste.count {
                    HStack(alignment: .top, spacing: 10) {
                        tuile(reste[rang])
                        tuile(reste[rang + 1])
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    tuile(reste[rang], enLigne: true)
                }
            }
        }
    }

    /// Une ligne par apport : son premier aliment en titre (le même que celui
    /// de sa fiche), les suivants en précision. Sans autre aliment, la ligne
    /// dit l'apport qu'elle sert. Ni portion ni fréquence : la donnée n'existe
    /// pas par aliment.
    private func lignesAssiette(_ items: [Tuile]) -> [LigneAssiette] {
        items.map { item in
            let autres = aliments(for: item.chain).dropFirst().map { LectureApport.enCoursDePhrase($0) }
            let precision = autres.isEmpty
                ? "pour \(item.chain.avecArticle)"
                : "ou " + autres.joined(separator: ", ")
            return LigneAssiette(
                id: item.id,
                symbole: item.chain.symbol,
                iconeAliment: iconeAliment(for: item.chain),
                teinte: item.chain.tint,
                teinteTexte: Color.teinteApportTexte(for: item.chain.id),
                titre: titreAliment(item),
                sousTitre: precision,
                apport: item.chain.nom
            )
        }
    }

    private func heros(_ item: Tuile) -> some View {
        let nom = item.chain.nom
        let image = NutrientID(rawValue: item.id).map { GuideMarques.image($0) } ?? "RituelFlacon"
        let appel = item.id == NutrientID.vitB12.rawValue ? "Pourquoi la B12 ?" : "Pourquoi cet apport ?"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("À vérifier avec un professionnel")
                        .font(.dsLegendeMoyenne)
                        .foregroundStyle(Color.dsAccent)
                    Text(nom)
                        .dsPolice(24, .bold)
                        .foregroundStyle(Color.dsTexte)
                        .accessibilityAddTraits(.isHeader)
                    Text(LectureApport.verdict(id: item.id, nom: nom, detail: item.detail))
                        .font(.dsSousTitre)
                        .foregroundStyle(Color.dsTexte)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(image)
                    .resizable().scaledToFit().frame(width: 68, height: 92)
                    .rotationEffect(.degrees(9))
                    .shadow(color: Color.dsEncre.opacity(0.13), radius: 5, y: 7)
                    .accessibilityHidden(true)
            }
            DSBarreEncre(titre: appel) { ouvrir(item) }
                .accessibilityIdentifier("complements.pourquoi")
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }

    private func tuile(_ item: Tuile, enLigne: Bool = false) -> some View {
        TuileApport(
            nom: item.chain.nom,
            symbole: item.chain.symbol,
            couleur: item.chain.tint,
            statutLigne: raisonCourte(item),
            parts: item.detail.parts,
            score: item.detail.score,
            enLigne: enLigne,
            statutMot: FicheApportContexte.statutMot(detail: item.detail),
            cadence: .ongletArrivee
        ) { ouvrir(item) }
    }

    /// Sur une petite tuile : la quantité estimée, sinon la première cause.
    /// « 2 sources » ou « 3 causes » ne disaient pas pourquoi.
    private func raisonCourte(_ item: Tuile) -> String {
        if let estimee = quantite(item.id, score: item.detail.score) { return estimee }
        return item.detail.freins.first?.libelle ?? FicheApportContexte.statutMot(detail: item.detail)
    }

    /// Le premier aliment qui couvre l'apport ; sans aliment connu, l'apport.
    private func titreAliment(_ item: Tuile) -> String {
        aliments(for: item.chain).first?.capitalizedFirstLetter ?? item.chain.nom
    }

    /// L'illustration du premier aliment (celui qui donne son titre à la
    /// ligne) : l'icône rédigée par le bilan, sinon celle du catalogue. Gardée
    /// seulement si l'asset existe dans le bundle — sinon, le symbole de l'apport.
    private func iconeAliment(for chain: ComplementChain) -> String? {
        let brute: String?
        if let aliments = chain.apport?.aliments, !aliments.isEmpty {
            brute = aliments.first { !($0.nom ?? "").isEmpty }?.icone
        } else {
            brute = Fluent3D.foodSources(for: chain.id).first?.asset
        }
        // Un autre nom que `brute` : un `guard let` ne peut pas redéclarer une
        // constante de la même portée.
        guard let nom = brute, !nom.isEmpty else { return nil }
        let asset = nom.hasPrefix("fluent_") ? nom : "fluent_\(nom)"
        return UIImage(named: asset) == nil ? nil : asset
    }

    // MARK: - La fiche (contexte assemblé depuis les sources existantes)

    private func ouvrir(_ item: Tuile, parAssiette: Bool = false) {
        fiche = contexte(for: item, enAssiette: parAssiette)
    }

    private func contexte(for item: Tuile, enAssiette: Bool) -> FicheApportContexte {
        let chain = item.chain
        let produit = chain.rec.flatMap { product(for: $0) }
        let aliments = aliments(for: chain)

        let specs: [FicheApportContexte.Spec]
        let note: String?
        let precautions: [SupplementPrecaution]
        let alternatives: [FicheApportContexte.Alternative]
        let cta: String?

        if enAssiette {
            // Pas de portion ni de pourcentage par aliment : la donnée n'existe
            // pas. On donne les autres aliments et le conseil rédigé du bilan ;
            // quantités et moments vivent dans la fiche existante, liée depuis ici.
            let autres = aliments.dropFirst().map(\.capitalizedFirstLetter)
            specs = autres.isEmpty
                ? []
                : [FicheApportContexte.Spec(cle: "aussi", valeur: autres.joined(separator: ", "))]
            let pratique = practiceText(for: chain)
            let pourquoi = KiwiProse.lisible(chain.apport?.why ?? "")
            note = [pratique, pourquoi].first { !$0.isEmpty }
            precautions = []
            if let produit {
                alternatives = [FicheApportContexte.Alternative(
                    id: produit.id,
                    symbole: "pills",
                    nom: produit.name,
                    sousTitre: precisionLabel(for: produit)
                )]
                cta = "Voir le complément"
            } else {
                alternatives = []
                cta = nil
            }
        } else {
            if let produit {
                // La forme et le moment, jamais la dose : on conseille le
                // complément, la posologie appartient au fabricant et à la
                // personne (doctrine du 20 septembre 2026). La maquette prévoyait
                // une colonne « dose » : elle n'est pas reprise.
                specs = [
                    FicheApportContexte.Spec(cle: "forme", valeur: produit.name),
                    FicheApportContexte.Spec(cle: "prise", valeur: precisionLabel(for: produit)),
                ]
                // Pourquoi CETTE forme. Le « pourquoi toi » du moteur n'est pas
                // repris ici : les freins (« Ce qui pèse le plus ») et
                // l'éclairage le disent déjà, et il porte la même phrase sur
                // les symptômes.
                let forme = KiwiProse.lisible(produit.whyBrand)
                note = forme.isEmpty ? nil : forme
            } else {
                specs = []
                note = Self.noteSansComplement(statut: dashboardVM.statuts[chain.id])
            }
            precautions = chain.rec.map {
                SupplementsV4.precautions(for: $0, warnings: engineResult?.warnings ?? [])
            } ?? []
            alternatives = aliments.map {
                FicheApportContexte.Alternative(id: $0, symbole: "fork.knife", nom: $0.capitalizedFirstLetter, sousTitre: nil)
            }
            cta = "Voir la voie par l'assiette"
        }

        return FicheApportContexte(
            id: chain.id,
            voie: enAssiette ? .assiette : .complements,
            titre: enAssiette ? titreAliment(item) : chain.nom,
            apportAvecArticle: chain.avecArticle,
            symbole: chain.symbol,
            couleur: chain.tint,
            statutMot: FicheApportContexte.statutMot(detail: item.detail),
            detail: item.detail,
            eclairage: eclairage(for: chain.id),
            role: ApportRole.role(for: chain.id),
            specs: specs,
            noteDePrise: note,
            precautions: precautions,
            conseilPrecautions: precautions.isEmpty ? nil : SupplementsV4.tip(for: precautions),
            alternatives: alternatives,
            ctaAlternative: cta,
            // La quantité dit l'APPORT : sous le nom d'un aliment (voie
            // assiette), elle se lirait comme celle de l'aliment.
            quantite: enAssiette ? nil : quantite(chain.id, score: item.detail.score),
            // Voie assiette : le conseil du bilan est déjà la note de « Comment
            // l'intégrer », on ne le redit pas dans les gestes.
            conseil: enAssiette ? nil : texteOuNil(chain.apport?.tipBold),
            conseilSuite: enAssiette ? nil : texteOuNil(chain.apport?.tipRest)
        )
    }

    /// « ≈ 332 sur 380 mg par jour » : l'apport estimé quand il existe, comme
    /// sur la fiche du Bilan.
    private func quantite(_ id: String, score: Int) -> String? {
        if let e = dashboardVM.estimation?.apports[id] { return LectureEstimation.quantite(id, e) }
        return QuantiteApport.libelle(id: id, score: score, profil: dashboardVM.profile)
    }

    /// Pourquoi aucun complément n'est proposé, selon le statut estimé : le
    /// chiffre ne dit pas « petit écart » (une vitamine D à 13 % le disait).
    static func noteSansComplement(statut: StatutApport?) -> String {
        switch statut {
        case .peuPrecise?:
            return "Ton apport reste à préciser : pas de complément à envisager pour l'instant. Coche plus d'aliments ou note quelques repas."
        case .aSurveiller?:
            return "Ton apport semble un peu juste : l'assiette suffit pour le renforcer, sans gélule."
        case .couvert?, .couvertParComplement?, .sousLaLimite?:
            return "Ton apport couvre ta référence : pas besoin de complément."
        default:
            return "Ton écart est petit : l'alimentation le comble seule, sans gélule."
        }
    }

    /// Un texte du bilan, nettoyé ; `nil` s'il est vide.
    private func texteOuNil(_ texte: String?) -> String? {
        let propre = KiwiProse.lisible(texte ?? "")
        return propre.isEmpty ? nil : propre
    }

    /// Ce que les symptômes déclarés permettent d'éclairer sur cet apport bas,
    /// d'après la table déterministe `SymptomesApports` — jamais le texte libre
    /// du bilan. Le score a déjà décidé ; la phrase explique, et se tait quand
    /// rien de solide ne se dit.
    private func eclairage(for id: String) -> String? {
        guard let nutriment = NutrientID(rawValue: id) else { return nil }
        // Seulement pour un apport à renforcer ou à surveiller (statut estimé).
        if let statut = dashboardVM.statuts[id], !statut.estASuivre { return nil }
        return SymptomesApports.explication(pour: nutriment, symptomes: dashboardVM.profile.symptoms)
    }

    /// « Le matin à jeun » : ce qui complète le produit, sous lui.
    ///
    /// La dose n'y figure plus (20 septembre 2026) : on conseille le
    /// complément, la posologie appartient au fabricant et à la personne. Le
    /// moment reste — ce n'est pas une posologie mais un conseil d'absorption.
    private func precisionLabel(for product: SupplementProduct) -> String {
        momentPhrase(product.timing).capitalizedFirstLetter
    }

    /// Formulation parlée du moment de prise. `TimingSlot.label` est écrit sans
    /// accents et sur un ton d'étiquette (« Soir avec diner ») ; ici on
    /// s'adresse à quelqu'un.
    private func momentPhrase(_ slot: TimingSlot) -> String {
        switch slot {
        case .matinAJeun: return "le matin à jeun"
        case .matinRepas: return "le matin au petit-déjeuner"
        case .midiRepas: return "le midi, pendant le repas"
        case .soirRepas: return "le soir, pendant le dîner"
        case .coucher: return "au coucher"
        case .entreRepas: return "entre deux repas"
        }
    }

    /// Aliments de l'apport : ceux du bilan v2 (personnalisés) en priorité,
    /// sinon les sources canoniques du catalogue. Aucune donnée inventée.
    private func aliments(for chain: ComplementChain) -> [String] {
        if let aliments = chain.apport?.aliments, !aliments.isEmpty {
            return aliments.compactMap { aliment -> String? in
                guard let nom = aliment.nom, !nom.isEmpty else { return nil }
                return nom
            }
        }
        return Fluent3D.foodSources(for: chain.id).map(\.label)
    }

    /// Bloc « en pratique » du bilan (conseil court + suite), sans rien inventer.
    private func practiceText(for chain: ComplementChain) -> String {
        let bold = KiwiProse.lisible(chain.apport?.tipBold ?? "")
        let rest = KiwiProse.lisible(chain.apport?.tipRest ?? "")
        return [bold, rest].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Fiche détaillée de l'apport (aliments, quantités, moments), si l'analyse
    /// l'a produite. `nil` → la fiche ne propose pas le lien.
    private func nutrientDetail(for id: String) -> EnrichedNutrient? {
        dashboardVM.nutrients.first { $0.id == id }
    }

    // MARK: - Actions

    private func toggleCart(_ id: String) {
        HapticService.shared.selection()
        withAnimation(reduceMotion ? .none : Animation.kiwiVif) {
            if taken.contains(id) { taken.remove(id) } else { taken.insert(id) }
        }
    }

    /// Le lien de fin de fiche : la même fiche, vue par l'autre voie.
    private func changerDeVoie(_ contexte: FicheApportContexte) {
        guard let item = tuiles(chains).first(where: { $0.id == contexte.id }) else {
            fiche = nil
            return
        }
        fiche = self.contexte(for: item, enAssiette: contexte.voie == .complements)
    }

    // MARK: - Repli planning IA (rare : moteur vide mais analyse présente)

    @ViewBuilder
    private var aiFallbackSection: some View {
        // Apports estimés : le planning rédigé par l'ancienne analyse ne
        // suit pas les statuts ; rien à ajouter plutôt qu'une contradiction.
        if dashboardVM.statuts.isEmpty, let schedule = aiSchedule {
            let blocks: [(String, String, [SupplementEntry])] = [
                ("Matin", "sunrise.fill", schedule.morning ?? []),
                ("Midi", "sun.max.fill", schedule.afternoon ?? []),
                ("Soir", "moon.fill", schedule.evening ?? []),
            ]
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    let entries = block.2
                    if !entries.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: block.1)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.dsSecondaire)
                                    .accessibilityHidden(true)
                                Text(block.0)
                                    .font(.dsSousTitreFort)
                                    .tracking(DSTracking.sousTitre)
                                    .foregroundStyle(Color.dsSecondaire)
                                Spacer()
                            }
                            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(Color.dsRemplissage)
                                            .frame(width: 40, height: 40)
                                        Image(systemName: "pills.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(Verre.iconeNeutre)
                                    }
                                    .accessibilityHidden(true)
                                    Text(entry.displayText)
                                        .font(.dsSousTitreFort)
                                        .tracking(DSTracking.sousTitre)
                                        .foregroundStyle(Color.dsTexte)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                }
                            }
                        }
                        .padding(DS.paddingCarte)
                        .frame(maxWidth: .infinity)
                        .dsCard()
                    }
                }
            }
        }
    }

    // MARK: - Chargement

    /// Quatre tuiles de verre qui respirent à la place de la mosaïque : la page
    /// garde sa forme, rien ne saute à l'arrivée.
    private var squeletteMosaique: some View {
        VStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 12) {
                    ForEach(0..<2, id: \.self) { _ in
                        VStack(spacing: 12) {
                            Circle()
                                .fill(Color.dsRemplissage)
                                .frame(width: 64, height: 64)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.dsRemplissage)
                                .frame(width: 72, height: 12)
                        }
                        .frame(maxWidth: .infinity, minHeight: 148)
                        .verreCarte()
                    }
                }
            }
        }
        .dsSquelette(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chargement de tes suggestions")
    }
}

#Preview {
    SupplementsView()
        .environmentObject(DashboardViewModel())
}
