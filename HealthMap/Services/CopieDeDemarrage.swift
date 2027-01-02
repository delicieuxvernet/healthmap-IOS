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

    // MARK: Lecture d'avance (2.2.0)
    //
    // Le bilan et quinze jours de repas se décodaient sur le fil principal, au
    // moment de dessiner le premier écran. Ils se lisent maintenant dès le
    // démarrage du processus, pendant qu'iOS prépare la fenêtre.

    private static let lecteur = DispatchQueue(label: "kiwio.copie-demarrage.lecture", qos: .userInitiated)
    /// Nom de fichier → valeur décodée. Touché seulement sur `lecteur`.
    private static var prets: [String: Any] = [:]
    /// La dernière valeur reçue reste lisible pendant son encodage. Une
    /// écriture précédente ne doit pas la retirer en terminant la première.
    private static var enAttente: [String: (id: UUID, valeur: Any)] = [:]

    /// À appeler au tout début du lancement. Le dossier ne contient que le
    /// compte connecté (il s'efface à la déconnexion) : pas besoin d'attendre
    /// de savoir qui c'est.
    static func precharger() {
        lecteur.async {
            let noms = (try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? []
            for nom in noms {
                if nom.hasSuffix("-\(Piece.profil.rawValue).json") {
                    preparer(Profil.self, nom)
                } else if nom.hasSuffix("-\(Piece.bilan.rawValue).json") {
                    preparer(AIAnalysisV2.self, nom)
                } else if nom.hasSuffix("-\(Piece.repas.rawValue).json") {
                    preparer([Repas].self, nom)
                }
            }
        }
    }

    private static func preparer<T: Decodable>(_ type: T.Type, _ nom: String) {
        guard let valeur = decoder(type, dossier.appendingPathComponent(nom)) else { return }
        prets[nom] = valeur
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
        lecteur.async {
            prets.removeAll()
            enAttente.removeAll()
        }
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
        let fichier = chemin(piece, userId)
        let nom = fichier.lastPathComponent
        // Si la lecture d'avance est en cours, on attend sa fin : elle a de
        // l'avance sur celle qu'on lancerait ici.
        if let pret = lecteur.sync(execute: { enAttente[nom]?.valeur ?? prets[nom] }) as? T { return pret }
        return decoder(type, fichier)
    }

    private static func decoder<T: Decodable>(_ type: T.Type, _ fichier: URL) -> T? {
        guard let donnees = try? Data(contentsOf: fichier) else { return nil }
        return try? JSONDecoder().decode(type, from: donnees)
    }

    private static func ecrire<T: Encodable & Sendable>(_ valeur: T, _ piece: Piece, _ userId: String) {
        let cible = chemin(piece, userId)
        let nom = cible.lastPathComponent
        let id = UUID()
        lecteur.async { enAttente[nom] = (id, valeur) }
        file.async {
            defer {
                lecteur.async {
                    guard enAttente[nom]?.id == id else { return }
                    enAttente[nom] = nil
                    prets[nom] = nil
                }
            }
            // Quinze jours de repas : l'encodage, comme l'écriture, se fait
            // hors du fil qui dessine la première page du Journal.
            guard let donnees = try? JSONEncoder().encode(valeur) else { return }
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
    static func attendreLesEcritures() {
        file.sync {}
        lecteur.sync {}
    }
    #endif
}
