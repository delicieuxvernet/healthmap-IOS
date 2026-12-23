import Foundation

/// Deux fenêtres glissantes, alignées sur le bilan hebdomadaire du Journal.
/// Un jour vide reste distinct d'un repas noté à zéro pour la mesure choisie.
struct ProgresDuJournal {
    typealias Mesure = SuiviEngineV4.MacroKind
    typealias Creneau = MealJournalService.MealSlot
    typealias Repas = MealJournalService.MealRecord

    struct Semaine {
        let jours: [SuiviEngineV4.DayPoint]
        let repas: [Repas]
        let nombreRepas: Int
        let nombreJours: Int
        let total: Double
        let parCreneau: [Creneau: Double]

        var moyenne: Double? { nombreJours > 0 ? total / Double(nombreJours) : nil }

        @MainActor
        init(jours: [SuiviEngineV4.DayPoint], repas: [Repas], mesure: Mesure, calendrier: Calendar) {
            self.jours = jours
            let dates = Set(jours.map(\.date))
            let lignes = repas.filter { dates.contains(calendrier.startOfDay(for: $0.consumedAt)) }
            self.repas = lignes
            nombreRepas = BilanSemaineBuilder.repasDistincts(lignes, calendrier: calendrier)
            nombreJours = SuiviEngineV4.joursMesures(jours)
            total = jours.compactMap(\.value).reduce(0, +)
            parCreneau = lignes.reduce(into: [Creneau: Double]()) { cumul, ligne in
                cumul[ligne.slot, default: 0] += mesure.value(ligne.macros)
            }
        }

        func aliments(le date: Date, calendrier: Calendar = .current) -> String? {
            let lignes = repas.filter { calendrier.isDate($0.consumedAt, inSameDayAs: date) }
            let noms = lignes.flatMap(\.foods)
            let liste = noms.prefix(2).joined(separator: ", ")
            if liste.isEmpty { return lignes.first?.slot.titreJournal }
            return noms.count > 2 ? liste + "…" : liste
        }
    }

    let mesure: Mesure
    let recente: Semaine
    let precedente: Semaine
    let maximum: Double

    @MainActor
    init(repas: [Repas], mesure: Mesure, maintenant: Date = Date(), calendrier: Calendar = .current) {
        self.mesure = mesure
        // Le service charge aussi les repas prévus dans les prochains jours.
        let notes = repas.filter { $0.consumedAt <= maintenant }
        let points = SuiviEngineV4.macroDailySeries(fortnight: notes, macro: mesure,
                                                    days: 14, now: maintenant, calendar: calendrier)
        recente = Semaine(jours: Array(points.suffix(7)), repas: notes, mesure: mesure, calendrier: calendrier)
        precedente = Semaine(jours: Array(points.prefix(7)), repas: notes, mesure: mesure, calendrier: calendrier)
        maximum = points.compactMap(\.value).max() ?? 0
    }

    /// Même seuil de trois jours que la comparaison des apports dans Progrès.
    var ecart: Double? {
        guard recente.nombreJours >= 3, precedente.nombreJours >= 3,
              let apres = recente.moyenne, let avant = precedente.moyenne else { return nil }
        return apres - avant
    }

    /// Décompose l'écart de moyenne en parts additives par créneau. Aucun lien
    /// de cause à effet déduit, un écart peut simplement refléter la saisie.
    func variation(_ creneau: Creneau) -> Double? {
        guard ecart != nil else { return nil }
        return (recente.parCreneau[creneau] ?? 0) / Double(recente.nombreJours)
             - (precedente.parCreneau[creneau] ?? 0) / Double(precedente.nombreJours)
    }

    var variationPrincipale: (creneau: Creneau, valeur: Double)? {
        guard let ecart, ecart != 0 else { return nil }
        var principale: (creneau: Creneau, valeur: Double)?
        for creneau in Creneau.ordreJournal {
            guard let valeur = variation(creneau), valeur * ecart > 0,
                  abs(valeur) > abs(principale?.valeur ?? 0) else { continue }
            principale = (creneau, valeur)
        }
        return principale
    }
}
