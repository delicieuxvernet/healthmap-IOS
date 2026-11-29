import Foundation

// MARK: - La copie de démarrage (29 nov. 2026)
//
// L'app attendait sept requêtes à la suite (jeton, identifiant, profil, repas,
// compositions, prise de sang, bilan) avant de montrer son premier écran : 3,5
// à 9 secondes relevées dans les journaux, et un Journal vide hors-ligne.
//
// Le dernier profil, le dernier bilan et les repas récents sont donc gardés sur
// l'appareil : l'app s'ouvre dessus, puis les relit au serveur, qui fait
// toujours foi. Rien ne s'ÉCRIT au serveur à partir de cette copie.
//
// Fichiers protégés par iOS, hors sauvegarde iCloud, effacés à la déconnexion.

enum CopieDeDemarrage {

    struct Profil: Codable {
        let profil: UserProfile
        /// Colonne sœur du questionnaire, pas dedans (`UserProfile` ne l'encode pas).
        let depart: [String: Int]?
    }

    /// Un repas tel que le Journal l'affiche.
    struct Repas: Codable {
        let id: String
        let consumedAt: Date
        let slot: MealJournalService.MealSlot
        let items: [MealJournalService.FoodEntry]
        let macros: MealJournalService.MealMacros
        let micros: [MealJournalService.MicroPct]

        init(_ record: MealJournalService.MealRecord) {
            id = record.id
            consumedAt = record.consumedAt
            slot = record.slot
            items = record.items
            macros = record.macros
            micros = record.micros
        }

        var record: MealJournalService.MealRecord {
            MealJournalService.MealRecord(id: id, consumedAt: consumedAt, slot: slot,
                                          items: items, macros: macros, micros: micros)
        }
    }

    // MARK: Lecture (à l'ouverture, sans réseau)

    static func profil(userId: String) -> Profil? { lire(Profil.self, .profil, userId) }

    static func bilan(userId: String) -> AIAnalysisV2? { lire(AIAnalysisV2.self, .bilan, userId) }

    static func repas(userId: String) -> [MealJournalService.MealRecord] {
        (lire([Repas].self, .repas, userId) ?? []).map(\.record)
    }

    // MARK: Écriture (après chaque lecture réussie du serveur)

    static func memoriser(profil: UserProfile, userId: String) {
        ecrire(Profil(profil: profil, depart: profil.baselineNutrientScores), .profil, userId)
    }

    static func memoriser(bilan: AIAnalysisV2, userId: String) {
        ecrire(bilan, .bilan, userId)
    }

    static func memoriser(repas: [MealJournalService.MealRecord], userId: String) {
        ecrire(repas.map(Repas.init), .repas, userId)
    }

    /// Déconnexion ou compte supprimé : plus rien du compte sur le disque.
    static func toutEffacer() {
        file.async { try? FileManager.default.removeItem(at: dossier) }
    }

    // MARK: Fichiers

    enum Piece: String { case profil, bilan, repas }

    /// Une seule file : une écriture ne croise jamais un effacement.
    private static let file = DispatchQueue(label: "kiwio.copie-demarrage", qos: .utility)

    private static var dossier: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Demarrage", isDirectory: true)
    }

    private static func chemin(_ piece: Piece, _ userId: String) -> URL {
        dossier.appendingPathComponent("\(userId.lowercased())-\(piece.rawValue).json")
    }

    private static func lire<T: Decodable>(_ type: T.Type, _ piece: Piece, _ userId: String) -> T? {
        guard let donnees = try? Data(contentsOf: chemin(piece, userId)) else { return nil }
        return try? JSONDecoder().decode(type, from: donnees)
    }

    private static func ecrire<T: Encodable>(_ valeur: T, _ piece: Piece, _ userId: String) {
        guard let donnees = try? JSONEncoder().encode(valeur) else { return }
        let cible = chemin(piece, userId)
        file.async {
            var racine = dossier
            try? FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
            var reglages = URLResourceValues()
            reglages.isExcludedFromBackup = true
            try? racine.setResourceValues(reglages)
            try? donnees.write(to: cible, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    #if DEBUG
    /// Tests : attend que les écritures en file soient passées.
    static func attendreLesEcritures() { file.sync {} }
    #endif
}
