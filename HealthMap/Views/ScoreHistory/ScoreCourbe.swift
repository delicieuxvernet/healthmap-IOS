import SwiftUI

// MARK: - La courbe du score : une case par jour, une échelle fixe
//
// Une seule courbe pour deux écrans : le héros de Progrès (sept jours) et
// « Évolution du score ». Les règles tiennent ici, pures et testées :
//   • un jour = une case ; un jour sans relevé n'a pas de point ;
//   • l'échelle va toujours de 0 à 100 : une petite hausse reste petite ;
//   • deux relevés qui se suivent sont reliés par un trait plein ; un trou est
//     enjambé en pointillé, parce qu'on ne sait pas ce qui s'y est passé ;
//   • seuls les relevés de l'échelle actuelle entrent (`ScoreHistoryService.echelle`).

/// Un jour de la courbe. `score` nil : aucun relevé ce jour-là.
struct ScoreJour: Identifiable, Equatable {
    let jour: Date
    let score: Int?
    var id: Date { jour }
}

/// L'écart entre le premier et le dernier relevé d'une période.
struct ScoreTendance: Equatable {
    let ecart: Int
    /// Jours entre les deux relevés (au moins 1).
    let jours: Int

    /// « +4 points », « −1 point », « Stable ».
    var points: String {
        guard ecart != 0 else { return "Stable" }
        let valeur = abs(ecart)
        return (ecart > 0 ? "+" : "\u{2212}") + "\(valeur) point\(valeur > 1 ? "s" : "")"
    }

    /// « depuis hier », « en 6 jours », « en 3 semaines ».
    var duree: String {
        if jours <= 1 { return "depuis hier" }
        guard jours >= 14 else { return "en \(jours) jours" }
        return "en \(jours / 7) semaines"
    }

    var pastille: String { ecart == 0 ? points : points + " " + duree }

    /// La réponse à « est-ce que ça avance ? ». Un point d'écart est du bruit.
    var reponse: String {
        if ecart > 1 { return "Oui, ça avance." }
        if ecart < -1 { return "Ça baisse un peu." }
        return "C'est stable."
    }
}

enum ScoreCourbeCalcul {

    /// Les `jours` derniers jours, aujourd'hui en dernier. Le score du jour est
    /// celui que l'app affiche en ce moment : le relevé du matin s'efface.
    static func serie(_ releves: [ScoreSnapshot],
                      scoreDuJour: Int?,
                      jours: Int,
                      maintenant: Date = Date(),
                      calendrier: Calendar = .current) -> [ScoreJour] {
        guard jours > 0 else { return [] }
        let aujourdHui = calendrier.startOfDay(for: maintenant)
        var parJour: [Date: Int] = [:]
        for releve in releves where releve.source == ScoreHistoryService.echelle {
            let jour = calendrier.startOfDay(for: releve.date)
            // Les relevés arrivent du plus récent au plus ancien : le premier gagne.
            if parJour[jour] == nil { parJour[jour] = min(100, max(0, releve.score)) }
        }
        if let scoreDuJour, scoreDuJour > 0 { parJour[aujourdHui] = min(100, scoreDuJour) }
        return (0..<jours).compactMap { rang in
            guard let jour = calendrier.date(byAdding: .day, value: rang - (jours - 1), to: aujourdHui) else { return nil }
            return ScoreJour(jour: jour, score: parJour[jour])
        }
    }

    /// La longueur utile d'une période : jamais plus longue que l'historique,
    /// jamais moins d'une semaine (deux points ne se perdent pas au bout d'un
    /// axe de trois mois).
    static func joursUtiles(_ releves: [ScoreSnapshot], periode: Int,
                            maintenant: Date = Date(), calendrier: Calendar = .current) -> Int {
        let dates = releves.filter { $0.source == ScoreHistoryService.echelle }.map(\.date)
        guard let premier = dates.min() else { return 7 }
        let ecoules = calendrier.dateComponents([.day], from: calendrier.startOfDay(for: premier),
                                                to: calendrier.startOfDay(for: maintenant)).day ?? 0
        return max(7, min(periode, ecoules + 1))
    }

    static func releves(_ serie: [ScoreJour]) -> [Int] {
        serie.indices.filter { serie[$0].score != nil }
    }

    /// `nil` tant qu'il n'y a pas deux relevés : un point seul n'a pas de sens.
    static func tendance(_ serie: [ScoreJour]) -> ScoreTendance? {
        let mesures = releves(serie)
        guard let premier = mesures.first, let dernier = mesures.last, dernier > premier,
              let avant = serie[premier].score, let apres = serie[dernier].score else { return nil }
        return ScoreTendance(ecart: apres - avant, jours: dernier - premier)
    }

    /// Les paires de relevés à relier : `plein` quand les jours se suivent.
    static func liaisons(_ serie: [ScoreJour]) -> [(de: Int, a: Int, plein: Bool)] {
        let mesures = releves(serie)
        guard mesures.count >= 2 else { return [] }
        return (1..<mesures.count).map { rang in
            let de = mesures[rang - 1], a = mesures[rang]
            return (de: de, a: a, plein: a - de == 1)
        }
    }

    /// Les suites de jours reliés d'un trait plein (pour le voile dessous).
    static func suites(_ serie: [ScoreJour]) -> [[Int]] {
        var suites: [[Int]] = []
        for index in releves(serie) {
            if let dernier = suites.last?.last, index - dernier == 1 {
                suites[suites.count - 1].append(index)
            } else {
                suites.append([index])
            }
        }
        return suites
    }
}

// MARK: - Dessin

/// Où se pose un jour et un score dans un cadre donné.
enum ScoreGeometrie {
    /// La place du plus gros point, en haut et en bas.
    static let retrait: CGFloat = 9

    static func point(_ index: Int, score: Int, sur total: Int, dans cadre: CGRect) -> CGPoint {
        let pas = cadre.width / CGFloat(max(1, total))
        let utile = max(0, cadre.height - 2 * retrait)
        return CGPoint(x: cadre.minX + pas * (CGFloat(index) + 0.5),
                       y: cadre.maxY - retrait - utile * CGFloat(min(100, max(0, score))) / 100)
    }

    /// Tangentes à plat aux deux bouts : la courbe est douce et ne dépasse
    /// jamais les valeurs qu'elle relie.
    static func relier(_ chemin: inout Path, a: CGPoint, b: CGPoint) {
        let milieu = (a.x + b.x) / 2
        chemin.addCurve(to: b, control1: CGPoint(x: milieu, y: a.y), control2: CGPoint(x: milieu, y: b.y))
    }
}

/// Les traits de la courbe : pleins, ou les ponts en pointillé.
private struct ScoreTraits: Shape {
    let serie: [ScoreJour]
    let pleins: Bool

    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        for liaison in ScoreCourbeCalcul.liaisons(serie) where liaison.plein == pleins {
            guard let avant = serie[liaison.de].score, let apres = serie[liaison.a].score else { continue }
            let a = ScoreGeometrie.point(liaison.de, score: avant, sur: serie.count, dans: rect)
            let b = ScoreGeometrie.point(liaison.a, score: apres, sur: serie.count, dans: rect)
            chemin.move(to: a)
            ScoreGeometrie.relier(&chemin, a: a, b: b)
        }
        return chemin
    }
}

/// Le voile sous les traits pleins.
private struct ScoreVoile: Shape {
    let serie: [ScoreJour]

    func path(in rect: CGRect) -> Path {
        var chemin = Path()
        for suite in ScoreCourbeCalcul.suites(serie) where suite.count >= 2 {
            let points = suite.compactMap { index in
                serie[index].score.map { ScoreGeometrie.point(index, score: $0, sur: serie.count, dans: rect) }
            }
            guard let premier = points.first, let dernier = points.last, points.count >= 2 else { continue }
            chemin.move(to: CGPoint(x: premier.x, y: rect.maxY))
            chemin.addLine(to: premier)
            for rang in 1..<points.count {
                ScoreGeometrie.relier(&chemin, a: points[rang - 1], b: points[rang])
            }
            chemin.addLine(to: CGPoint(x: dernier.x, y: rect.maxY))
            chemin.closeSubpath()
        }
        return chemin
    }
}

/// La courbe. Elle se trace de gauche à droite quand `trace` passe à vrai.
struct ScoreCourbe: View {
    let serie: [ScoreJour]
    var hauteur: CGFloat = 92
    /// Repères 0, 50 et 100, avec leurs chiffres.
    var repere = false
    var trace = true
    /// Le jour choisi au doigt (rang dans la série).
    var choisi: Int? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Au-delà, un point par jour ferait un chapelet : on ne garde que ceux
    /// qui sont seuls, le jour choisi et le dernier.
    private static let maximumDePoints = 14

    private var trait: Animation? { reduceMotion ? nil : .kiwiGauge }

    var body: some View {
        GeometryReader { geo in
            let cadre = CGRect(origin: .zero, size: geo.size)
            ZStack(alignment: .topLeading) {
                if repere { lignesDeRepere(cadre) }
                ScoreVoile(serie: serie)
                    .fill(LinearGradient(colors: [Color.dsAccentVif.opacity(0.28), Color.dsAccentVif.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .opacity(trace ? 1 : 0)
                    .animation(trait, value: trace)
                ScoreTraits(serie: serie, pleins: false)
                    .trim(from: 0, to: trace ? 1 : 0)
                    .stroke(Color.dsAccentVif.opacity(0.55),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 6]))
                    .animation(trait, value: trace)
                ScoreTraits(serie: serie, pleins: true)
                    .trim(from: 0, to: trace ? 1 : 0)
                    .stroke(Color.dsAccentVif, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .animation(trait, value: trace)
                points(cadre)
            }
        }
        .frame(height: hauteur)
    }

    private func lignesDeRepere(_ cadre: CGRect) -> some View {
        ForEach([0, 50, 100], id: \.self) { score in
            let y = ScoreGeometrie.point(0, score: score, sur: 1, dans: cadre).y
            Path { chemin in
                chemin.move(to: CGPoint(x: 0, y: y))
                chemin.addLine(to: CGPoint(x: cadre.width, y: y))
            }
            .stroke(Color.dsSeparateur, lineWidth: 1)
            Text("\(score)")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .position(x: 12, y: max(8, y - 9))
        }
    }

    private func points(_ cadre: CGRect) -> some View {
        let mesures = ScoreCourbeCalcul.releves(serie)
        let seuls = Set(ScoreCourbeCalcul.suites(serie).filter { $0.count == 1 }.compactMap(\.first))
        let visibles = mesures.filter { index in
            serie.count <= Self.maximumDePoints || seuls.contains(index) || index == choisi || index == mesures.last
        }
        return ForEach(visibles, id: \.self) { index in
            let fort = index == (choisi ?? mesures.last)
            Circle()
                .fill(fort ? Color.white : Color.dsAccentVif)
                .overlay(Circle().strokeBorder(Color.dsAccentVif, lineWidth: fort ? 4 : 0))
                .frame(width: fort ? 16 : 8, height: fort ? 16 : 8)
                .position(ScoreGeometrie.point(index, score: serie[index].score ?? 0, sur: serie.count, dans: cadre))
                .opacity(trace ? 1 : 0)
                .animation(reduceMotion ? nil : Animation.kiwiSoft.delay(0.4), value: trace)
        }
    }
}
