import SwiftUI

// MARK: - « Ce que tu ressens » : une ligne par symptôme, le détail au toucher

/// Un symptôme suivi et tout ce que sa ligne et sa fiche affichent. Calculé
/// quand les réponses changent, pas à chaque passe de rendu.
struct ProgresSymptomeSuivi: Identifiable {
    let id: String
    let nom: String
    let trend: SymptomTrend
    let reponses: [(jour: Date, ressenti: Int)]
    let serie: [SuiviEngineV4.PointJour]
    let evolution: SuiviEngineV4.SymptomEvolution?

    /// Assez de réponses pour que la courbe veuille dire quelque chose.
    var aSaCourbe: Bool { reponses.count >= ProgresLecture.reponsesPourLaCourbe }
}

/// L'apport que le bilan relie à un symptôme, pour la fiche.
struct ProgresApportLie {
    let id: String
    let label: String
    let pct: Int
    /// Une valeur par jour, aujourd'hui en dernier ; nil sans repas noté.
    let valeurs: [Double?]
}

// MARK: Les réponses, jour par jour et semaine par semaine (pur, testé)

enum ProgresReponses {

    /// Premier jour d'un axe de `jours` jours, aujourd'hui en dernier.
    static func debut(_ jours: Int, maintenant: Date = Date(), calendrier: Calendar = .current) -> Date {
        let aujourdHui = calendrier.startOfDay(for: maintenant)
        return calendrier.date(byAdding: .day, value: -(max(1, jours) - 1), to: aujourdHui) ?? aujourdHui
    }

    /// Plusieurs réponses le même jour : la dernière fait foi.
    private static func parJour(_ reponses: [(jour: Date, ressenti: Int)], _ calendrier: Calendar) -> [Date: Int] {
        var sortie: [Date: Int] = [:]
        for reponse in reponses { sortie[calendrier.startOfDay(for: reponse.jour)] = reponse.ressenti }
        return sortie
    }

    /// Une entrée par jour ; `ressenti` nil : pas de réponse, jamais inventée.
    static func jours(_ reponses: [(jour: Date, ressenti: Int)], axe: Int,
                      maintenant: Date = Date(), calendrier: Calendar = .current) -> [ProgresJourCheckin] {
        let connues = parJour(reponses, calendrier)
        let premier = debut(axe, maintenant: maintenant, calendrier: calendrier)
        return (0..<max(0, axe)).map { rang in
            let jour = calendrier.date(byAdding: .day, value: rang, to: premier)
            return ProgresJourCheckin(id: rang, ressenti: jour.flatMap { connues[$0] })
        }
    }

    /// Les `nombre` dernières semaines GLISSANTES (la dernière finit
    /// aujourd'hui), de la plus ancienne à la plus récente.
    static func semaines(_ reponses: [(jour: Date, ressenti: Int)], nombre: Int,
                         maintenant: Date = Date(), calendrier: Calendar = .current) -> [ProgresSemaineReponses] {
        let connues = parJour(reponses, calendrier)
        let premier = debut(7 * nombre, maintenant: maintenant, calendrier: calendrier)
        return (0..<max(0, nombre)).map { rang in
            let lundi = calendrier.date(byAdding: .day, value: 7 * rang, to: premier) ?? premier
            let ressentis = (0..<7).compactMap { decalage -> Int? in
                calendrier.date(byAdding: .day, value: decalage, to: lundi).flatMap { connues[$0] }
            }
            return ProgresSemaineReponses(id: rang, debut: lundi, repondus: ressentis.count,
                                          mieux: ressentis.filter { $0 == 0 }.count)
        }
    }

    /// La mini-courbe : 0 = le plus bas, 1 = le plus haut, et le HAUT veut
    /// toujours dire « mieux », quel que soit le symptôme.
    static func hauteurs(_ serie: [SuiviEngineV4.PointJour], mieuxVersLeHaut: Bool) -> [CGFloat] {
        guard let depart = serie.first?.niveau, serie.count >= 2 else { return [] }
        let ecarts = serie.map { Double($0.niveau - depart) * (mieuxVersLeHaut ? 1 : -1) }
        let amplitude = max(12, ecarts.map { abs($0) }.max() ?? 0)
        return ecarts.map { CGFloat(0.5 + $0 / (2 * amplitude)) }
    }
}

// MARK: - La carte à lignes compactes

struct ProgresRessentis: View {
    let symptomes: [ProgresSymptomeSuivi]
    let verrouille: Bool
    let toucher: (ProgresSymptomeSuivi) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(symptomes) { symptome in
                Button {
                    HapticService.shared.tap()
                    toucher(symptome)
                } label: {
                    ligne(symptome)
                }
                .buttonStyle(.dsPress)
                if symptome.id != symptomes.last?.id {
                    DSSeparator(retrait: 76)
                }
            }
        }
        .dsCard()
    }

    private func phrase(_ symptome: ProgresSymptomeSuivi) -> String {
        ProgresLecture.phraseRessenti(
            reponses: symptome.reponses.count,
            depuis: symptome.reponses.map { $0.jour }.min().map { ProgresDates.jourCourt($0) },
            verdict: symptome.evolution?.verdict ?? "Stable",
            mieux: symptome.evolution?.improving ?? false,
            libelleMieux: symptome.trend.betterLabel,
            verrouille: verrouille
        )
    }

    private func ligne(_ symptome: ProgresSymptomeSuivi) -> some View {
        HStack(spacing: 12) {
            DSTuileIcone(icone: symptome.trend.symbole,
                         teinte: .teinteSymptomes, encre: .teinteSymptomesTexte, taille: 48)
            VStack(alignment: .leading, spacing: 0) {
                Text(ProgresVerdict.majuscule(symptome.nom))
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text(phrase(symptome))
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessoire(symptome)
        }
        .padding(DS.paddingCarte)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func accessoire(_ symptome: ProgresSymptomeSuivi) -> some View {
        if verrouille {
            DSChevron()
        } else if symptome.aSaCourbe {
            ProgresMiniCourbe(hauteurs: ProgresReponses.hauteurs(symptome.serie,
                                                                 mieuxVersLeHaut: symptome.trend.dir == .higherBetter))
        } else {
            ProgresTroisPoints(remplis: symptome.reponses.count)
        }
    }
}

/// Trois points à remplir : la courbe apparaît au troisième.
struct ProgresTroisPoints: View {
    let remplis: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<ProgresLecture.reponsesPourLaCourbe, id: \.self) { rang in
                Circle()
                    .fill(rang < remplis ? Color.teinteSymptomes : Color.dsRemplissage)
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

/// La tendance en un coup d'œil : vers le haut, ça va mieux.
struct ProgresMiniCourbe: View {
    let hauteurs: [CGFloat]

    var body: some View {
        GeometryReader { geo in
            let points = placer(dans: geo.size)
            ZStack {
                SuiviCurveMath.smoothPath(points)
                    .stroke(Color.teinteSymptomes, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                if let dernier = points.last {
                    Circle()
                        .fill(Color.teinteSymptomes)
                        .frame(width: 8, height: 8)
                        .position(dernier)
                }
            }
        }
        .frame(width: 64, height: 32)
        .accessibilityHidden(true)
    }

    private func placer(dans taille: CGSize) -> [CGPoint] {
        let pas = (taille.width - 8) / CGFloat(max(1, hauteurs.count - 1))
        return hauteurs.enumerated().map { rang, hauteur in
            CGPoint(x: 4 + pas * CGFloat(rang),
                    y: 4 + (taille.height - 8) * (1 - min(1, max(0, hauteur))))
        }
    }
}

// MARK: - La fiche d'un symptôme

/// Un objectif qui doit monter (énergie, concentration) se lit en courbe, avec
/// l'apport que le bilan lui relie ; un problème qui doit reculer se compte en
/// jours, semaine par semaine. Ouverte en Premium seulement : c'est la
/// tendance que la porte `suivi_symptomes` réserve.
struct ProgresSymptomeDetail: View {
    let symptome: ProgresSymptomeSuivi
    let apport: ProgresApportLie?

    @Environment(\.dismiss) private var fermer
    @State private var trace = false

    private var teintes: ProgresTeintes.Paire { ProgresTeintes.symptome(symptome.trend) }

    /// Une semaine au moins, quatre au plus.
    private var axe: Int {
        min(ProgresCourbeSymptome.fenetre, max(ProgresCourbeSymptome.axeMinimum, symptome.serie.count))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                entete
                VStack(alignment: .leading, spacing: DS.paddingCarte) {
                    if symptome.trend.dir == .higherBetter {
                        courbe
                    } else {
                        ProgresBarresSemaines(semaines: ProgresReponses.semaines(symptome.reponses, nombre: 4),
                                              teinte: teintes.courbe, trace: trace, gatee: false)
                    }
                }
                .padding(DS.paddingCarte)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
                .padding(.top, 24)

                ProgresEncart(symbole: "info.circle", texte: explication)
                    .padding(.top, DS.interCarte)
            }
            .padding(DS.marge)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .verreFeuille()
        .onAppear { trace = true }
    }

    private var entete: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ProgresVerdict.majuscule(symptome.nom))
                    .font(.dsSousTitreMoyen)
                    .foregroundStyle(teintes.texte)
                Text(verdict)
                    .dsPolice(28, .bold)
                    .tracking(-0.8)
                    .foregroundStyle(Color.dsTexte)
                    .accessibilityAddTraits(.isHeader)
                Text(phraseSemaine)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            DSCloseButton { fermer() }
        }
    }

    private var verdict: String {
        guard symptome.aSaCourbe, let evolution = symptome.evolution else { return "Ton suivi démarre" }
        return evolution.improving ? symptome.trend.betterLabel : evolution.verdict
    }

    /// « Moins cassants 2 jours sur 7 cette semaine. »
    private var phraseSemaine: String {
        guard let semaine = ProgresReponses.semaines(symptome.reponses, nombre: 1).last, semaine.repondus > 0 else {
            return "Pas encore de réponse cette semaine."
        }
        guard semaine.mieux > 0 else { return "\(symptome.trend.betterLabel) : pas encore cette semaine." }
        return "\(symptome.trend.betterLabel) \(semaine.mieux) jour\(semaine.mieux > 1 ? "s" : "") sur 7 cette semaine."
    }

    private var explication: String {
        guard symptome.trend.dir == .higherBetter, apport != nil else {
            return "Ce sont tes réponses, jour après jour. Rien n'est ajouté entre deux."
        }
        return "Tes réponses et tes repas notés, sur le même axe. Kiwio les met côte à côte, sans affirmer que l'un explique l'autre."
    }

    // MARK: Le mode courbe

    @ViewBuilder
    private var courbe: some View {
        if let apport {
            DSLigneOuColonne(espacement: 12) {
                reperes(teintes.courbe, ProgresVerdict.majuscule(symptome.trend.noun))
                reperes(Color.nutrientColor(for: apport.id),
                        NomNutriment.majusculeInitiale(NomNutriment.possessif(id: apport.id, nom: apport.label))
                            + ", \(DS.pourcent(apport.pct)) de ton besoin")
            }
        }
        ProgresCourbeSymptome(
            jours: symptome.serie,
            axe: axe,
            mieuxVersLeHaut: true,
            libelleHaut: symptome.trend.betterLabel.lowercased(),
            libelleBas: symptome.trend.worseLabel.lowercased(),
            teinte: teintes.courbe,
            apport: apport.map { lie in
                ProgresCourbeApport(valeurs: Array(lie.valeurs.suffix(axe)),
                                    teinte: Color.nutrientColor(for: lie.id),
                                    nom: NomNutriment.possessif(id: lie.id, nom: lie.label))
            },
            trace: trace,
            gatee: false
        )
        VStack(spacing: 8) {
            Text("Tes réponses, en haut : \(symptome.trend.betterLabel.lowercased())")
                .frame(maxWidth: .infinity, alignment: .leading)
            ProgresBarresCheckin(jours: ProgresReponses.jours(symptome.reponses, axe: axe),
                                 teinte: teintes.courbe, trace: trace, gatee: false)
            HStack {
                Text(ProgresDates.jourCourt(ProgresReponses.debut(axe)))
                Spacer(minLength: 8)
                Text("Aujourd'hui")
            }
        }
        .font(.dsLegende)
        .foregroundStyle(Color.dsSecondaire)
    }

    private func reperes(_ teinte: Color, _ texte: String) -> some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(teinte)
                .frame(width: 16, height: 4)
                .accessibilityHidden(true)
            Text(texte)
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
