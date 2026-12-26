import Foundation

// MARK: - Progrès : ce que l'écran dit, calculé hors des vues
//
// Tout ici est pur : mêmes données, mêmes mots. Les règles qui comptent :
//   • une estimation peu précise n'est pas un zéro : on dit « à affiner » ;
//   • une donnée absente se dit une seule fois, avec la suite à faire ;
//   • la tendance n'est jamais livrée en gratuit.

/// Le chiffre héros et sa phrase.
struct ProgresHerosLecture: Equatable {
    let legende: String
    let valeur: Int
    let total: Int
    /// La précision sous le chiffre ; nil quand le chiffre dit tout.
    let precision: String?
    /// Vrai quand le chiffre compte des apports encore à affiner.
    let estAAffiner: Bool

    init?(_ apports: [ProgresToileApport]) {
        guard !apports.isEmpty else { return nil }
        let couverts = ProgresToile.couverts(apports)
        let affiner = apports.filter(\.estAAffiner).count
        let renforcer = apports.count - couverts - affiner
        total = apports.count
        if couverts > 0 {
            legende = couverts > 1 ? "Apports à ton besoin" : "Apport à ton besoin"
            valeur = couverts
            estAAffiner = false
            precision = affiner > 0
                ? "\(affiner) autre\(affiner > 1 ? "s" : "") à affiner avec tes repas."
                : nil
        } else if renforcer == 0 {
            legende = affiner > 1 ? "Apports à affiner" : "Apport à affiner"
            valeur = affiner
            estAAffiner = true
            precision = "Ton questionnaire donne une première idée. Chaque repas noté la précise."
        } else {
            legende = renforcer > 1 ? "Apports à renforcer" : "Apport à renforcer"
            valeur = renforcer
            estAAffiner = false
            precision = affiner > 0
                ? "\(affiner) autre\(affiner > 1 ? "s" : "") à affiner avec tes repas."
                : nil
        }
    }
}

enum ProgresLecture {

    /// Les jours (début de journée) des `nombre` derniers où un repas a été
    /// noté. Un repas prévu pour plus tard n'est pas un repas noté.
    static func joursNotes(_ repas: [MealJournalService.MealRecord], nombre: Int = 7,
                           maintenant: Date = Date(), calendrier: Calendar = .current) -> Set<Date> {
        let semaine = Set(derniersJours(nombre, maintenant: maintenant, calendrier: calendrier))
        let notes = repas.filter { $0.consumedAt <= maintenant }.map { calendrier.startOfDay(for: $0.consumedAt) }
        return semaine.intersection(notes)
    }

    /// Les `nombre` derniers jours, aujourd'hui en dernier.
    static func derniersJours(_ nombre: Int, maintenant: Date = Date(), calendrier: Calendar = .current) -> [Date] {
        let aujourdHui = calendrier.startOfDay(for: maintenant)
        return (0..<max(0, nombre)).compactMap {
            calendrier.date(byAdding: .day, value: $0 - (nombre - 1), to: aujourdHui)
        }
    }

    static func phraseJoursNotes(_ nombre: Int) -> String {
        switch nombre {
        case ..<1: return "Aucun repas noté ces 7 jours"
        case 1: return "1 jour noté sur 7"
        default: return "\(nombre) jours notés sur 7"
        }
    }

    /// D'où vient la forme de la toile. Sans repas noté elle existe quand
    /// même : c'est l'estimation du questionnaire, et il faut le dire.
    static func origineDeLaToile(repasPrisEnCompte: Bool, priseDeSang: Bool) -> String {
        var sources = ["ton questionnaire"]
        if repasPrisEnCompte { sources.append("tes repas notés") }
        if priseDeSang { sources.append("ta prise de sang") }
        let debut = sources.dropLast().joined(separator: ", ")
        let fin = sources[sources.count - 1]
        return "D'après " + (debut.isEmpty ? fin : debut + " et " + fin) + "."
    }

    /// Initiale du jour : L, M, M, J, V, S, D.
    static func initiale(_ jour: Date, calendrier: Calendar = .current) -> String {
        let rang = calendrier.component(.weekday, from: jour) - 1
        let initiales = ["D", "L", "M", "M", "J", "V", "S"]
        return initiales.indices.contains(rang) ? initiales[rang] : ""
    }

    // MARK: Ressentis

    /// Trois réponses pour une courbe : en dessous, deux points se touchent et
    /// n'apprennent rien.
    static let reponsesPourLaCourbe = 3

    /// La phrase d'une ligne de « Ce que tu ressens ».
    static func phraseRessenti(reponses combien: Int, depuis: String?, verdict: String, mieux: Bool,
                               libelleMieux: String, verrouille: Bool) -> String {
        guard combien > 0 else { return "Une réponse par jour suffit" }
        // En gratuit : combien de réponses, jamais dans quel sens, et pas de
        // courbe promise.
        if verrouille { return "\(combien) réponse\(combien > 1 ? "s" : "") notée\(combien > 1 ? "s" : "")" }
        let reste = reponsesPourLaCourbe - combien
        if reste > 0 {
            return "Encore \(reste) réponse\(reste > 1 ? "s" : "") et ta courbe apparaît"
        }
        let suite = depuis.map { " depuis le " + $0 } ?? ""
        if verdict == "Stable" { return "Stable" + suite }
        return (mieux ? libelleMieux : "À surveiller") + suite
    }

    /// Un symptôme par identifiant : la liste vient de l'IA, un doublon ferait
    /// répondre deux fois à la même question.
    static func sansDoublon<T>(_ liste: [T], id: (T) -> String) -> [T] {
        var vus: Set<String> = []
        return liste.filter { vus.insert(id($0)).inserted }
    }
}
