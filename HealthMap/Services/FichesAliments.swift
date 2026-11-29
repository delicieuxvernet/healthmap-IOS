import Foundation

// MARK: - Les fiches d'aliments déjà demandées (29 nov. 2026)
//
// La fiche 100 g d'un aliment ne change pas d'un jour à l'autre. Elle est
// gardée un mois sur l'appareil, au format exact de `get_food` : la feuille
// d'ajout s'ouvre sans réseau pour les aliments habituels.

actor FichesAliments {
    static let partage = FichesAliments()

    /// Au-delà, la fiche se redemande (un produit a pu être corrigé).
    static let duree: TimeInterval = 30 * 24 * 3600

    private var enMemoire: [String: MealJournalService.FoodDetail] = [:]
    private let dossier: URL

    init(dossier: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("fiches-aliments-v1", isDirectory: true)) {
        self.dossier = dossier
    }

    func connue(_ id: String, maintenant: Date = Date()) -> MealJournalService.FoodDetail? {
        if let fiche = enMemoire[id] { return fiche }
        let fichier = chemin(id)
        guard let date = (try? FileManager.default.attributesOfItem(atPath: fichier.path))?[.modificationDate] as? Date,
              maintenant.timeIntervalSince(date) < Self.duree,
              let donnees = try? Data(contentsOf: fichier),
              let fiche = try? JSONDecoder().decode(MealJournalService.FoodDetail.self, from: donnees)
        else { return nil }
        enMemoire[id] = fiche
        return fiche
    }

    func retenir(_ fiche: MealJournalService.FoodDetail, donnees: Data, pour id: String) {
        enMemoire[id] = fiche
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try? donnees.write(to: chemin(id), options: .atomic)
    }

    /// « ciqual:4008 » → « ciqual_4008.json ». Rien d'autre que lettres et chiffres.
    private func chemin(_ id: String) -> URL {
        let nom = id.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return dossier.appendingPathComponent("\(nom).json")
    }
}
