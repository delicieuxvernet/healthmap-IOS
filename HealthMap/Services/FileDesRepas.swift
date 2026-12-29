import Foundation

// MARK: - La file hors ligne des repas
//
// Un repas que le serveur n'avait pas pris ne vivait qu'en mémoire : fermer
// l'app le perdait. Il est maintenant rangé sur le téléphone AVANT de partir,
// et n'en sort qu'une fois au serveur (ou retiré par la personne).
//
// Pourquoi pas dans `OfflineQueueService` : cette file-là garde cent éléments
// de 10 Ko au plus, jette les plus anciens et s'efface à la déconnexion. C'est
// très bien pour des statistiques, pas pour le dîner de quelqu'un. Elle reste
// le déclencheur commun : `flush()` fait partir les deux.
//
// Rangée par compte et chiffrée (`SecureStorageService`, `DonneesParCompte`) :
// un autre compte ne la lit pas, et son propriétaire la retrouve.

@MainActor
enum FileDesRepas {
    typealias Repas = MealJournalService.MealRecord

    private struct Garde: Codable {
        let id: String
        let consumedAt: Date
        let slot: MealJournalService.MealSlot
        let items: [MealJournalService.FoodEntry]
        let macros: MealJournalService.MealMacros
        let micros: [MealJournalService.MicroPct]

        init(_ repas: Repas) {
            id = repas.id
            consumedAt = repas.consumedAt
            slot = repas.slot
            items = repas.items
            macros = repas.macros
            micros = repas.micros
        }

        var repas: Repas {
            Repas(id: id, consumedAt: consumedAt, slot: slot, items: items, macros: macros, micros: micros)
        }
    }

    nonisolated static let prefixe = "repas_en_attente_"

    /// Les repas dont l'envoi est en route : le Journal et le renvoi
    /// automatique ne doivent jamais envoyer le même.
    private static var enRoute: Set<String> = []
    /// Déjà au serveur dans ce lancement, même si l'écriture de la file a raté.
    private static var partis: Set<String> = []
    private static var renvoiEnCours = false

    // MARK: Ce qui est rangé

    static func lire(userId: String) -> [Repas] {
        let gardes: [Garde] = SecureStorageService.shared.load(forKey: prefixe + userId) ?? []
        return gardes.map(\.repas)
    }

    static func garder(_ repas: Repas, userId: String) {
        let gardes = lire(userId: userId)
        guard !gardes.contains(where: { $0.id == repas.id }) else { return }
        ecrire(gardes + [repas], userId: userId)
    }

    static func retirer(_ ids: Set<String>, userId: String) {
        let gardes = lire(userId: userId)
        let restants = gardes.filter { !ids.contains($0.id) }
        guard restants.count != gardes.count else { return }
        ecrire(restants, userId: userId)
    }

    private static func ecrire(_ repas: [Repas], userId: String) {
        guard !repas.isEmpty else {
            SecureStorageService.shared.remove(forKey: prefixe + userId)
            return
        }
        SecureStorageService.shared.save(repas.map { Garde($0) }, forKey: prefixe + userId)
    }

    // MARK: Un seul envoi à la fois

    /// Réserve l'envoi d'un repas. Faux : il est déjà en route, ou déjà parti.
    static func prendre(_ id: String) -> Bool {
        guard !partis.contains(id) else { return false }
        return enRoute.insert(id).inserted
    }

    static func laisser(_ id: String) {
        enRoute.remove(id)
    }

    static func estPris(_ id: String) -> Bool {
        enRoute.contains(id) || partis.contains(id)
    }

    /// Le serveur l'a : il sort de la file.
    static func noterParti(_ id: String, userId: String) {
        partis.insert(id)
        retirer([id], userId: userId)
    }

    // MARK: Le serveur

    static func envoyer(_ repas: Repas, userId: String) async throws {
        let service = MealJournalService.shared
        guard repas.items.count == 1, let seul = repas.items.first else {
            _ = try await service.insertFoods(userId: userId, entries: repas.items,
                                              slot: repas.slot, consumedAt: repas.consumedAt)
            return
        }
        try await service.insertFood(userId: userId, entry: seul,
                                     slot: repas.slot, consumedAt: repas.consumedAt)
    }

    /// Le premier envoi a pu arriver malgré l'erreur (réponse perdue en route,
    /// app fermée au milieu) : on regarde avant de renvoyer, sinon le repas
    /// compterait double. Une lecture qui échoue se propage : dans le doute, on
    /// n'envoie rien.
    static func estAuServeur(_ repas: Repas, userId: String, sauf dejaLies: Set<String> = []) async throws -> Bool {
        LecturesDuJournal.partage.signalerEcriture()
        let autour = try await MealJournalService.shared.loadRange(
            userId: userId,
            from: repas.consumedAt.addingTimeInterval(-60),
            to: repas.consumedAt.addingTimeInterval(60)
        )
        return contientLeMeme(repas, dans: autour, sauf: dejaLies)
    }

    /// Même créneau, mêmes aliments, à la seconde près (`consumed_at` part sans
    /// fraction) : deux yaourts notés à une minute d'écart restent deux repas.
    nonisolated static func contientLeMeme(_ repas: Repas, dans autres: [Repas],
                                           sauf dejaLies: Set<String> = []) -> Bool {
        autres.contains {
            !dejaLies.contains($0.id) && $0.slot == repas.slot && $0.foods == repas.foods
                && abs($0.consumedAt.timeIntervalSince(repas.consumedAt)) < 2
        }
    }

    // MARK: Renvoi automatique

    /// Fait partir ce qui attend, dans l'ordre. Appelé au retour du réseau et à
    /// chaque ouverture (`OfflineQueueService.flush`).
    static func renvoyer() async {
        guard !renvoiEnCours, let userId = AuthService.shared.cachedCurrentUserIdString else { return }
        let aPartir = lire(userId: userId)
        guard !aPartir.isEmpty else { return }
        renvoiEnCours = true
        defer { renvoiEnCours = false }

        var envoyes = 0
        for repas in aPartir {
            guard AuthService.shared.cachedCurrentUserIdString == userId else { break }
            // Retiré par la personne pendant qu'un autre partait, ou pris par le Journal.
            guard lire(userId: userId).contains(where: { $0.id == repas.id }), prendre(repas.id) else { continue }
            defer { laisser(repas.id) }
            do {
                let dejaLa = try await estAuServeur(repas, userId: userId)
                if !dejaLa {
                    try await TacheProtegee.executer("Renvoi d'un repas") {
                        try await envoyer(repas, userId: userId)
                    }
                }
                noterParti(repas.id, userId: userId)
                envoyes += 1
                if Calendar.current.isDateInToday(repas.consumedAt) {
                    GamificationService.shared.recordCheckin()
                }
            } catch {
                AppLogger.database.notice("Repas en attente non renvoyé : \(error.localizedDescription, privacy: .public)")
                // Sans réseau, les suivants échoueraient aussi : au prochain retour.
                if PanneReseau.estReseau(error) { break }
            }
        }
        guard envoyes > 0 else { return }
        LecturesDuJournal.partage.signalerEcriture()
        NotificationCenter.default.post(name: .healthmapMealScanned, object: nil)
    }
}
