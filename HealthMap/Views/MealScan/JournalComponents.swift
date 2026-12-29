import SwiftUI
import Observation

/// Un état par fenêtre. On signale le début et la fin, jamais le décalage
/// en pixels. Seuls les fonds observent cet état pendant le rendu.
@Observable
final class ActiviteJournal {
    var defilementEnCours = false
    /// Le Journal est occupé : photo en route, dictée, ou une de ses feuilles
    /// ouverte. L'accueil n'ouvre rien par-dessus (tutoriel, brief, offre) : le
    /// voile du tutoriel couvrait « Analyser ce repas », et une offre pouvait
    /// prendre la place du repas qu'on venait de dicter.
    var saisieEnCours = false
    /// Les autres onglets dont une feuille est ouverte. Rien d'automatique ne se
    /// présente par-dessus : deux présentations à la fois figent l'écran.
    var feuillesDesOnglets: Set<String> = []
}

struct DefilementJournal: ViewModifier {
    @Environment(ActiviteJournal.self) private var activite: ActiviteJournal?
    @Environment(\.estOngletActif) private var actif

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { ancienne, nouvelle in
                    guard actif, (ancienne == .idle) != (nouvelle == .idle) else { return }
                    activite?.defilementEnCours = nouvelle != .idle
                }
                .onDisappear { activite?.defilementEnCours = false }
        } else {
            content
        }
    }
}

// MARK: - Journal : sous-vues (maquette « Motion v3 - Verre liquide », 2 octobre 2026)
//
// Habillage pur : aucune logique, aucun calcul. Les bindings et les
// ViewModels restent dans `JournalView`. Tokens : `KiwiDS.swift` pour les
// neutres et la typographie, `KiwiVerre.swift` pour les matières et les teintes.
//
// La dictée et les quatre raccourcis restent disponibles dans tous les parcours.

// MARK: - Créneaux : libellés et symboles du Journal

extension MealJournalService.MealSlot {
    /// Ordre de lecture de la liste « Aujourd'hui ».
    static let ordreJournal: [MealJournalService.MealSlot] = [.breakfast, .lunch, .dinner, .snack]

    /// Libellé du Journal (maquette) ; `label` (Matin / Midi / Soir / Encas)
    /// reste celui des feuilles d'édition.
    var titreJournal: String {
        switch self {
        case .breakfast: return "Petit-déjeuner"
        case .lunch:     return "Déjeuner"
        case .dinner:    return "Dîner"
        case .snack:     return "Collation"
        }
    }

    /// SF Symbol du moment (plus d'emoji dans l'interface).
    var symboleJournal: String {
        switch self {
        case .breakfast: return "sunrise"
        case .lunch:     return "sun.max"
        case .dinner:    return "moon"
        case .snack:     return "birthday.cake"
        }
    }

    /// Teinte du moment dans la mosaïque : ambre le matin, kiwi le midi,
    /// indigo le soir, framboise pour l'encas (palette du verre).
    var teinteJournal: Color {
        switch self {
        case .breakfast: return .teinteVitamineD
        case .lunch:     return .teinteKiwi
        case .dinner:    return .teinteIode
        case .snack:     return .teinteSymptomes
        }
    }

    /// « Déjeuner ajouté · 3 aliments » : la sous-ligne de la carte Énergie
    /// juste après un ajout. Sans compte d'aliments connu, le repas seul.
    func phraseAjout(aliments: Int) -> String {
        let tete: String
        switch self {
        case .breakfast: tete = "Petit-déjeuner ajouté"
        case .lunch:     tete = "Déjeuner ajouté"
        case .dinner:    tete = "Dîner ajouté"
        case .snack:     tete = "Collation ajoutée"
        }
        guard aliments > 0 else { return tete }
        return "\(tete) · \(aliments) aliment\(aliments > 1 ? "s" : "")"
    }
}

// MARK: - Anneau du Journal

/// Un anneau qui tient DANS sa boîte (le trait ne déborde pas, contrairement à
/// `DSRing`) et qui se TRACE en 1 s quand l'entrée de la page se joue : la
/// maquette retrace les anneaux à chaque arrivée sur l'onglet et à chaque
/// changement de jour (`trace` repasse à faux, puis à vrai). Une valeur qui
/// change sous les yeux, elle, suit un ressort.
struct JournalAnneau: View {
    /// Fraction 0...1.
    let fraction: Double
    var couleur: Color = .teinteKiwi
    /// Seconde couleur du dégradé. nil : une teinte à plat.
    var fin: Color? = nil
    var taille: CGFloat = 72
    var epaisseur: CGFloat = 8
    /// Retard du tracé (les trois apports partent à 0,1 s d'écart).
    var delai: Double = 0
    /// L'entrée de la page est jouée. À faux, l'anneau se vide d'un coup.
    var trace: Bool = true
    /// À faux, l'anneau est posé plein dès l'apparition et ne bouge qu'avec
    /// sa valeur : c'est l'anneau de la carte Énergie, que la maquette ne
    /// retrace pas (seuls ceux des apports suivent l'entrée de la page).
    var traceALApparition: Bool = true

    @State private var apparu = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cible: CGFloat { CGFloat(min(1, max(0, fraction))) }

    private var rempli: Bool { reduceMotion || !traceALApparition || (trace && apparu) }

    /// `cubic-bezier(.3,.85,.3,1)` sur 1 s : la courbe de la maquette.
    private var courbe: Animation {
        Animation.timingCurve(0.3, 0.85, 0.3, 1, duration: 1).delay(delai)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Verre.pisteAnneau, lineWidth: epaisseur)
            Circle()
                .trim(from: 0, to: rempli ? cible : 0)
                .stroke(LinearGradient(colors: [fin ?? couleur, couleur], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: epaisseur, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation((trace && !reduceMotion) ? courbe : nil, value: trace)
                .animation(reduceMotion ? nil : Animation.kiwiFluide, value: fraction)
        }
        .padding(epaisseur / 2)
        .frame(width: taille, height: taille)
        .onAppear {
            guard !apparu else { return }
            if reduceMotion {
                apparu = true
            } else {
                withAnimation(courbe) { apparu = true }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Macros du jour

/// Les protéines, glucides, lipides et fibres du jour, avec leur objectif : ce
/// que lisent le héros du Journal et la feuille de dictée.
///
/// Le surplus se lit selon l'objectif de la personne, jamais en alerte par
/// défaut : dépasser ses protéines en prise de muscle est une bonne nouvelle
/// (hachures vertes), dépasser ses glucides en perte de poids est un frein
/// (hachures orangées). Sans objectif calculable : la valeur seule, sans barre.
enum JournalMacrosCard {

    struct Ligne: Identifiable, Equatable {
        let id: String
        let nom: String
        let grammes: Double
        let cible: Double?
        /// Teinte de la barre, de gauche à droite (la même aux deux bouts : la
        /// palette du verre donne UNE couleur par macro).
        let teintes: [Color]
        /// Le dépassement de cette macro sert-il l'objectif de la personne ?
        let surplusFavorable: Bool
    }

    /// Les quatre lignes du jour. Les fibres suivent la référence
    /// canonique (`NutrientData`, 30 g) ; les trois macros, les cibles calculées
    /// du profil. Un dépassement n'est une bonne nouvelle que pour les protéines
    /// de quelqu'un qui veut prendre du muscle, et pour les fibres ; partout
    /// ailleurs il se lit comme un frein.
    static func lignesDuJour(
        proteines: Double, glucides: Double, lipides: Double, fibres: Double,
        cibleProteines: Int?, cibleGlucides: Int?, cibleLipides: Int?,
        veutDuMuscle: Bool
    ) -> [Ligne] {
        [
            Ligne(id: "proteines", nom: "Protéines", grammes: proteines,
                  cible: cibleProteines.map(Double.init),
                  teintes: [Color.teinteProteines, Color.teinteProteines], surplusFavorable: veutDuMuscle),
            Ligne(id: "glucides", nom: "Glucides", grammes: glucides,
                  cible: cibleGlucides.map(Double.init),
                  teintes: [Color.teinteGlucides, Color.teinteGlucides], surplusFavorable: false),
            Ligne(id: "lipides", nom: "Lipides", grammes: lipides,
                  cible: cibleLipides.map(Double.init),
                  teintes: [Color.teinteLipides, Color.teinteLipides], surplusFavorable: false),
            Ligne(id: "fibres", nom: "Fibres", grammes: fibres,
                  cible: NutrientData.definition(for: "fiber")?.rda,
                  teintes: [Color.teinteFibres, Color.teinteFibres], surplusFavorable: true),
        ]
    }
}

/// Barre d'une macro : sa teinte jusqu'à l'objectif, puis le surplus en
/// hachures posé par-dessus depuis la gauche (sa largeur dit de combien on
/// dépasse, plafonnée à une fois l'objectif). Elle est posée pleine dès
/// l'apparition, comme dans la maquette : seul un repas ajouté la fait bouger.
struct BarreMacro: View {
    let fraction: Double
    let surplus: Double
    let teintes: [Color]
    let surplusFavorable: Bool
    var hauteur: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hachures: (fond: Color, raie: Color) {
        surplusFavorable
            ? (Color.surplusFavorableFond, Color.surplusFavorableRaie)
            : (Color.surplusAlerteFond, Color.surplusAlerteRaie)
    }

    var body: some View {
        GeometryReader { geo in
            let largeur = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Verre.remplissage)
                Capsule()
                    .fill(LinearGradient(colors: teintes, startPoint: .leading, endPoint: .trailing))
                    .frame(width: largeur * fraction)
                if surplus > 0 {
                    Hachures(fond: hachures.fond, raie: hachures.raie)
                        .frame(width: largeur * surplus)
                        .clipShape(Capsule())
                }
            }
        }
        .frame(height: hauteur)
        // La barre suit le repas ajouté en ressort.
        .animation(reduceMotion ? nil : Animation.kiwiFluide, value: fraction)
        .animation(reduceMotion ? nil : Animation.kiwiFluide, value: surplus)
        .accessibilityHidden(true)
    }
}

/// Raies obliques de 5 pt : le motif du surplus.
private struct Hachures: View {
    let fond: Color
    let raie: Color

    var body: some View {
        Canvas { contexte, taille in
            let pas: CGFloat = 5
            var x = -taille.height
            while x < taille.width {
                var chemin = Path()
                chemin.move(to: CGPoint(x: x, y: taille.height))
                chemin.addLine(to: CGPoint(x: x + taille.height, y: 0))
                chemin.addLine(to: CGPoint(x: x + taille.height + pas, y: 0))
                chemin.addLine(to: CGPoint(x: x + pas, y: taille.height))
                chemin.closeSubpath()
                contexte.fill(chemin, with: .color(raie))
                x += pas * 2
            }
        }
        .background(fond)
    }
}

// MARK: - Apports à renforcer (l'interaction, trois anneaux, une sortie)

/// Ce que personne d'autre ne fait : détecter les interactions entre habitudes
/// et apports. La phrase de l'interaction en tête, puis les trois apports en
/// anneaux (chacun garde sa couleur), puis UNE sortie verte vers le plan.
struct JournalApportsCard: View {
    let bilan: BilanV2
    /// Scores du registre : le chiffre affiché partout ailleurs. Le
    /// pourcentage rédigé par le bilan ne sert que de repli.
    var scores: [String: Int] = [:]
    let isPremium: Bool
    /// L'entrée de la page est jouée : les trois anneaux se tracent, à 0,1 s
    /// d'écart. Repasse à faux puis à vrai à chaque arrivée sur l'onglet.
    var entree: Bool = true
    let onApport: (ApportV2) -> Void
    let onRemonter: () -> Void

    private var apports: [ApportV2] {
        Array((bilan.apports ?? []).prefix(3))
    }

    /// Première interaction exploitable du contrat v2.
    private var interaction: InteractionV2? {
        (bilan.interactions ?? []).first {
            !($0.tipBold ?? "").isEmpty || !($0.tipRest ?? "").isEmpty
        }
    }

    /// L'interaction détectée, en une phrase. Le titre IA (`tipBold`) est un
    /// conseil actionnable réservé au premium ; en gratuit, le catalogue nomme
    /// le problème sans donner le geste (même règle que le Bilan).
    private var titre: String {
        if let interaction {
            if isPremium, let bold = interaction.tipBold, !bold.isEmpty { return bold }
            return AttentionMechanismCatalog.freeTitle(for: interaction)
        }
        if let insight = bilan.apportsInsight, !insight.isEmpty { return insight }
        if let premier = apports.first, let nom = premier.nom, !nom.isEmpty {
            return BilanV7Nutrient.prioritySentence(id: premier.id, nom: nom)
        }
        return "Tes apports sont au vert aujourd'hui."
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(titre)
                .font(.dsHeadline)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.paddingCarte)
                .padding(.top, DS.paddingCarte)

            if !apports.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(apports.enumerated()), id: \.offset) { index, apport in
                        anneau(apport, delai: 0.15 + Double(index) * 0.1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 16)
                .padding(.bottom, 12)
            }

            DSSeparator()
            DSLinkRow(titre: "Renforcer mes apports", action: onRemonter)
        }
        .dsCard()
    }

    private func anneau(_ apport: ApportV2, delai: Double) -> some View {
        let pct = max(0, min(100, apport.id.flatMap { scores[$0] } ?? apport.pctBesoin ?? 0))
        let nom = apport.nom ?? apport.id.flatMap { NutrientData.definition(for: $0)?.label } ?? "Apport"
        let couleur = apport.id.map { Color.nutrientColor(for: $0) } ?? Color.dsSecondaire
        return Button {
            onApport(apport)
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    JournalAnneau(
                        fraction: Double(pct) / 100,
                        couleur: couleur,
                        taille: 74,
                        epaisseur: 7,
                        delai: delai,
                        trace: entree
                    )
                    Text(DS.pourcent(pct))
                        .font(.system(.callout, design: .default).weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.dsTexte)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 10)
                        .contentTransition(.numericText())
                }
                .frame(width: 74, height: 74)
                Text(nom)
                    .font(.dsLegendeMoyenne)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        // VoiceOver : la valeur, jamais la couleur.
        .accessibilityLabel("\(nom), \(pct) pour cent de tes besoins")
        .accessibilityHint("Ouvre la fiche de cet apport")
    }
}

// MARK: - Apports : en attente du bilan (questionnaire fait)

struct JournalApportsAttenteCard: View {
    let enCours: Bool
    let erreur: String?
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let erreur, !enCours {
                Text("Ton bilan n'a pas pu être préparé.")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text(erreur)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onRetry) {
                    HStack(spacing: 6) {
                        Text("Réessayer")
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                        DSChevron(couleur: .dsAccent)
                    }
                    .frame(minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
            } else {
                Text("Ton bilan arrive.")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text("On croise tes réponses avec tes habitudes. Compte deux à trois minutes.")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

// MARK: - Avant le questionnaire : la porte (maquette « Journal · avant questionnaire »)

/// « On ne connaît pas encore tes besoins » : pourquoi, le bouton, la
/// promesse de durée. Le tap passe par `BilanDoorButton` (haptique + funnel
/// découverte + `demarrerBilan`), comme toutes les portes bilan de l'app.
struct JournalAvantQuestionnaireCard: View {
    /// Où en est un bilan commencé et pas terminé. `nil` : rien n'est
    /// commencé, la carte invite à répondre.
    var reprise: RepriseBilan? = nil
    let onStart: () -> Void

    var body: some View {
        Group {
            if let reprise {
                enCours(reprise)
            } else {
                invitation
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("On ne connaît pas encore tes besoins")
                .font(.dsSection)
                .tracking(DSTracking.section)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
            Text("Ils dépendent de ton âge, de ton poids, de ton activité et de ce que tu manges déjà. Quatre étapes suffisent à les calculer.")
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            BilanDoorButton(
                title: BilanDoorButton.Libelle.journal,
                accessibilityText: "Répondre au questionnaire, trois minutes",
                zone: .bilanApports,
                action: onStart
            )
            .padding(.top, 16)
            Text("Trois minutes. Tu peux t'arrêter et reprendre.")
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .frame(maxWidth: .infinity)
                .padding(.top, 9)
        }
    }

    /// Un bilan attend : où il en est, ce qu'il reste, et de quoi reprendre
    /// là où on s'est arrêté (refonte du questionnaire, 1er octobre 2026).
    private func enCours(_ reprise: RepriseBilan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ton bilan t'attend")
                .font(.dsLegendeMoyenne)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
            Text(reprise.titre)
                .font(.dsSection)
                .tracking(DSTracking.section)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            BilanSegmentsDEtapes(avancements: reprise.avancements)
                .padding(.top, 12)
            Text(reprise.reste.isEmpty ? "Tes réponses sont gardées." : "Tes réponses sont gardées. \(reprise.reste)")
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            BilanDoorButton(
                title: BilanDoorButton.Libelle.journalReprise,
                accessibilityText: "Reprendre mon bilan là où je me suis arrêté",
                zone: .bilanApports,
                action: onStart
            )
            .padding(.top, 16)
        }
    }
}

/// « En attendant, en France » : deux ordres de grandeur issus du catalogue
/// canonique (`TeaserStatsCatalog`, études publiques, jamais un chiffre
/// inventé), avec leur mention de source et la réserve « pas sur toi ».
struct JournalPopulationCard: View {
    private struct Ligne: Identifiable {
        let id: String
        let fraction: String
        let texte: String
    }

    /// Deux nutriments dont le catalogue porte un chiffre national robuste.
    private var lignes: [Ligne] {
        let phrases: [(id: String, texte: String)] = [
            ("vitD", "adultes ont un apport en vitamine D sous les repères"),
            ("iron", "femmes en âge d'avoir des enfants ont un apport en fer insuffisant"),
        ]
        return phrases.compactMap { item in
            guard let fraction = TeaserStatsCatalog.stat(for: item.id).fraction else { return nil }
            return Ligne(id: item.id, fraction: fraction.replacingOccurrences(of: " sur ", with: "/"), texte: item.texte)
        }
    }

    private var sources: String {
        let noms = lignes.map { TeaserStatsCatalog.stat(for: $0.id).source }
        let uniques = noms.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return "Études \(uniques.joined(separator: " et ")) · repères ANSES. Ces chiffres portent sur la population, pas sur toi."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSGroupedList {
                ForEach(Array(lignes.enumerated()), id: \.element.id) { index, ligne in
                    if index > 0 { DSSeparator() }
                    HStack(alignment: .center, spacing: 14) {
                        Text(ligne.fraction)
                            .dsPolice(26, .bold, design: .rounded, chiffres: true)
                            .tracking(-0.9)
                            .foregroundStyle(Color.dsTexte)
                            .frame(minWidth: 74, alignment: .leading)
                        Text(ligne.texte)
                            .font(.dsSousTitre)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsTexte)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, DS.paddingCarte)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(TeaserStatsCatalog.stat(for: ligne.id).fraction ?? "") \(ligne.texte), source \(TeaserStatsCatalog.stat(for: ligne.id).source)")
                }
            }
            Text(sources)
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 9)
        }
    }
}

/// « À la fin du questionnaire » : ce que le bilan va donner, en trois lignes.
struct JournalFinQuestionnaireCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("À la fin du questionnaire")
                .font(.dsHeadline)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
            promesse("testtube.2", "Tes dix apports, classés par priorité")
                .padding(.top, 11)
            promesse("arrow.triangle.swap", "Les interactions de tes habitudes")
                .padding(.top, 9)
            promesse("map", "Ton plan, avec les gains chiffrés")
                .padding(.top, 9)
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private func promesse(_ symbole: String, _ texte: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbole)
                .font(.system(size: 19, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.dsAccent)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(texte)
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Saisie vocale et accès directs

// MARK: - L'appui maintenu sur « Dicter »

/// Ce que le bouton raconte à la page pendant un appui maintenu.
enum AppuiDicter: Equatable {
    case debut
    case glisse(CGSize)
    case fin

    /// En dessous, c'est un toucher : dictée mains libres.
    static let delaiDeMaintien: Duration = .milliseconds(220)
    /// Au-delà, le doigt fait défiler la page : ce n'est pas un appui.
    static let toleranceDeBouge: CGFloat = 14

    static func estUnDefilement(_ translation: CGSize) -> Bool {
        abs(translation.width) >= toleranceDeBouge || abs(translation.height) >= toleranceDeBouge
    }
}

/// Les quatre modes secondaires restent visibles, y compris avant le bilan.
struct JournalSaisieBloc: View {
    let creneau: MealJournalService.MealSlot
    /// Compteur de scans photo (info neutre dès le bilan fait).
    let compteur: String?
    /// Un toucher bref : dictée mains libres (c'est aussi le chemin VoiceOver).
    let onDicter: () -> Void
    /// Un appui maintenu : la bulle d'écoute vit tant que le doigt tient.
    let onAppuiLong: (AppuiDicter) -> Void
    let onPhotographier: () -> Void
    let onRechercher: () -> Void
    let onCodeBarres: () -> Void
    /// « Écrire » : ouvre la feuille de saisie (le clavier y est chez lui).
    let onEcrire: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var tailleTexte
    /// La scène d'écoute : c'est elle qui dit quand le bouton est « parti »
    /// en bulle. Ne publie qu'aux changements de phase, jamais au rythme du micro.
    @ObservedObject private var ecoute = EcouteCentre.partage

    /// Le doigt est sur « Dicter ». `@GestureState` retombe tout seul à `false`
    /// quand le geste finit OU est annulé (le défilement qui reprend la main) :
    /// la dictée ne peut pas rester ouverte sans doigt.
    @GestureState private var doigtPose = false
    /// L'appui a duré : la dictée maintenue a démarré.
    @State private var maintenu = false
    @State private var minuterie: Task<Void, Never>?
    @State private var aDefile = false

    static let rayonDicter: CGFloat = Verre.hauteurSaisie / 2

    var body: some View {
        VStack(spacing: DS.interCarte) {
            boutonDicter
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: tailleTexte.isAccessibilitySize ? 2 : 4), spacing: 8) {
                option("magnifyingglass", "Chercher", "Rechercher", action: onRechercher)
                option("camera", "Photo", "Photographier mon plat", action: onPhotographier)
                    .accessibilityIdentifier("journal.photographier")
                option("barcode.viewfinder", "Scanner", "Code-barres", action: onCodeBarres)
                option("square.and.pencil", "Écrire", "Écrire", action: onEcrire)
            }

            if let compteur {
                Text(compteur)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Dicter

    /// Le doigt a posé, ou levé.
    private func doigtChange(_ pose: Bool) {
        if pose {
            minuterie?.cancel()
            minuterie = Task { @MainActor in
                try? await Task.sleep(for: AppuiDicter.delaiDeMaintien)
                // Toujours posé, et pas en train de faire défiler la page.
                guard !Task.isCancelled, !maintenu, !aDefile else { return }
                maintenu = true
                onAppuiLong(.debut)
            }
        } else {
            minuterie?.cancel()
            minuterie = nil
            if maintenu {
                maintenu = false
                onAppuiLong(.fin)
            } else if !aDefile {
                // Un toucher bref, sans glisser : la dictée mains libres.
                onDicter()
            }
            aDefile = false
        }
    }

    private var formeDicter: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.rayonDicter, style: .continuous)
    }

    private var boutonDicter: some View {
        ZStack {
            // Pendant l'écoute, le bouton DEVIENT la bulle : la scène part de
            // son cadre exact. Il s'efface d'un coup sous elle, reste caché
            // pendant le calcul et sous la feuille de résultats, et revient en
            // fondu de 0,2 s une fois la scène au repos (maquette : `dicterOp`).
            boutonDicterVisuel
                .opacity(ecoute.boutonCache ? 0 : 1)
                .animation(ecoute.boutonCache ? nil : Animation.kiwiSnap, value: ecoute.boutonCache)
            // La cible du geste ne dépend PAS du visuel : une vue invisible
            // n'est plus touchable, et l'appui maintenu serait coupé à
            // l'instant où le bouton s'efface sous la bulle.
            Color.clear
                .contentShape(formeDicter)
        }
        .scaleEffect(doigtPose && !reduceMotion ? KiwiEchelle.appui : 1)
        .animation(reduceMotion ? nil : Animation.kiwiVif, value: doigtPose)
        // Simultané : la page défile toujours si le doigt part en glissant.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($doigtPose) { _, pose, _ in pose = true }
                .onChanged { valeur in
                    if maintenu {
                        onAppuiLong(.glisse(valeur.translation))
                    } else if !aDefile && AppuiDicter.estUnDefilement(valeur.translation) {
                        // Une fois le geste confié au défilement, le retour du
                        // doigt sur le bouton ne doit pas ouvrir le micro.
                        aDefile = true
                        minuterie?.cancel()
                    }
                }
        )
        .onChange(of: doigtPose) { _, pose in doigtChange(pose) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dicter mon repas")
        .accessibilityHint("Le plus rapide : parle, on identifie tes aliments. Touche pour dicter les mains libres, ou maintiens pour dicter tant que tu appuies.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onDicter() }
        .accessibilityIdentifier("journal.dicter")
    }

    private var boutonDicterVisuel: some View {
        FaceBoutonDicter(creneau: creneau)
            .background(FondBoutonDicter(rayon: Self.rayonDicter))
            .contentShape(formeDicter)
            .cibleTutoriel(.boutonDicter)
    }

    private func option(_ symbole: String, _ titre: String, _ label: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbole)
                    .font(.system(size: 21, weight: .medium))
                    .frame(height: 24)
                    .accessibilityHidden(true)
                Text(titre)
                    .font(.dsLegendeMoyenne)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(Color.dsTexte)
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 64)
            .verreClair(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel(label)
    }
}

/// Conserve le même rayon que la bulle d'écoute à son départ.
struct FondBoutonDicter: View {
    let rayon: CGFloat

    var body: some View {
        let forme = RoundedRectangle(cornerRadius: rayon, style: .continuous)
        forme.fill(Color.dsTexte)
            .overlay {
                forme.fill(LinearGradient(colors: [.dicteeFondClair.opacity(0.16), .clear],
                                          startPoint: .topTrailing, endPoint: .center))
            }
            .overlay(forme.strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: Color.dsTexte.opacity(0.16), radius: 8, y: 5)
    }
}

struct FaceBoutonDicter: View {
    let creneau: MealJournalService.MealSlot
    @Environment(\.dynamicTypeSize) private var taille
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var accorde = false

    private var titre: String {
        switch creneau {
        case .breakfast: return "Dicter mon petit-déj"
        case .lunch: return "Dicter mon déjeuner"
        case .snack: return "Dicter ma collation"
        case .dinner: return "Dicter mon dîner"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic.fill")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
                .frame(width: 48, height: 48)
                .background(LinearGradient(colors: [.dsVoile, .dicteeFondClair],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1))
            Text(titre)
                .font(.dsHeadline)
                .tracking(DSTracking.corps)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 0)
            if taille <= .large {
                HStack(spacing: 3) {
                    ForEach(Array([8, 15, 23, 12, 30, 18, 10, 20, 7].enumerated()), id: \.offset) { index, hauteur in
                        Capsule().fill(Color.dicteeFondClair)
                            .frame(width: 3, height: CGFloat(hauteur))
                            .scaleEffect(y: reduire || accorde ? 1 : 0.3)
                            .animation(reduire ? nil : Animation.kiwiVif.delay(0.025 * Double(index)), value: accorde)
                    }
                }
                .accessibilityHidden(true)
                .onAppear { accorde = true }
            }
        }
        .padding(.leading, DS.interCarte)
        .padding(.trailing, DS.marge)
        .padding(.vertical, DS.interCarte)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
    }
}

// MARK: - Activité (énergie active du jour, Apple Santé)

/// L'activité n'est pas saisie : Kiwio la lit dans Apple Santé pour élargir
/// le budget du jour. La feuille montre ce qui est lu, et propose de lier
/// Apple Santé si ce n'est pas encore fait (même geste que le profil).
struct ActiviteSheet: View {
    let kcalActives: Int?
    let lie: Bool
    let onLier: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var liaisonEnCours = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Activité")
                .font(.dsTitreInline)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 4) {
                Text(kcalActives.map { DS.entier($0) } ?? "\u{2014}")
                    .dsPolice(48, .bold, design: .rounded, chiffres: true)
                    .tracking(DSTracking.heros48)
                    .foregroundStyle(kcalActives == nil ? Color.dsTertiaire : Color.dsTexte)
                Text("kcal dépensées aujourd'hui")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                Text("Kiwio lit ton énergie active dans Apple Santé et élargit ton budget du jour d'autant. Rien n'est saisi à la main.")
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            .padding(.top, 22)

            if lie {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.dsSecondaire)
                        .accessibilityHidden(true)
                    Text("Apple Santé est connecté.")
                        .font(.dsLegende)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .padding(.top, 20)
            } else if HealthKitService.shared.isAvailable {
                DSCapsuleButton(titre: "Lier Apple Santé", chargement: liaisonEnCours) {
                    guard !liaisonEnCours else { return }
                    liaisonEnCours = true
                    Task {
                        await onLier()
                        liaisonEnCours = false
                    }
                }
                .padding(.top, 20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.marge)
        .presentationDetents([.height(360)])
        .presentationDragIndicator(.visible)
        // Fond de verre et coins de 38 : la feuille ne peint plus d'aplat.
        .verreFeuille()
    }
}
