import Foundation

// MARK: - Le score global : la part de tes besoins que ton assiette couvre
//
// Jusqu'au 23 déc. 2026, le score du récap, de la carte partagée et du PDF
// restait en points : 50 au départ, +20 pour le sport, +15 pour l'IMC, +10 pour
// un bon réveil, −10 pour le stress… Avec la même assiette, une personne
// détendue et sportive lisait « 100 · Optimal », une personne stressée « 48 ».
// L'audit du 8 oct. 2026 avait remplacé les points par de vraies quantités pour
// chaque apport ; le score global en est maintenant la moyenne, sur les dix
// apports du bilan.
//
// Un apport que l'app affirme couvert (alimentation, prise de sang ou
// complément) vaut 100 : sinon une personne végane qui prend sa B12 garderait
// un score bas pour un besoin déjà comblé.

enum ScoreGlobal {

    /// Le jour où le score a changé de sens. Un score d'avant ne se compare pas
    /// à un score d'après : l'historique ne les met pas sur la même courbe.
    static let depuis: Date = {
        var jour = DateComponents()
        jour.year = 2026; jour.month = 12; jour.day = 23
        return Calendar(identifier: .gregorian).date(from: jour) ?? .distantPast
    }()

    /// La moyenne des dix apports, 0-100. `nil` s'il en manque un : une moyenne
    /// sur une partie des apports ne dirait pas la même chose.
    static func valeur(couvertures: [String: Int], statuts: [String: StatutApport] = [:]) -> Int? {
        var total = 0
        for apport in NutrientID.allCases {
            guard let couverture = couvertures[apport.rawValue] else { return nil }
            total += estCouvert(statuts[apport.rawValue]) ? 100 : max(0, min(100, couverture))
        }
        return Int((Double(total) / Double(NutrientID.allCases.count)).rounded())
    }

    /// Combien des dix apports l'app affirme couverts.
    static func couverts(_ statuts: [String: StatutApport]) -> Int {
        NutrientID.allCases.filter { estCouvert(statuts[$0.rawValue]) }.count
    }

    private static func estCouvert(_ statut: StatutApport?) -> Bool {
        statut == .couvert || statut == .couvertParComplement
    }
}
