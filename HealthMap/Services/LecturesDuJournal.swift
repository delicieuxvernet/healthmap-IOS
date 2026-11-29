import Foundation

// MARK: - Une seule lecture pour tous les écrans (29 nov. 2026)
//
// Le Journal, Progrès, le Bilan, les rappels et le tableau de bord lisent
// chacun les repas des 14 derniers jours. Chaque ajout, chaque retrait et
// chaque démarrage partait en trois ou quatre requêtes identiques.
//
// Une lecture en vol est partagée par ceux dont la plage est couverte. Une
// lecture qui vient de finir sert encore quelques secondes. Dans les deux cas,
// jamais si une écriture est passée depuis son départ : elle ne la verrait pas.

@MainActor
final class LecturesDuJournal {
    static let partage = LecturesDuJournal()

    /// Combien de temps une lecture finie sert encore.
    private let duree: TimeInterval

    init(duree: TimeInterval = 5) {
        self.duree = duree
    }

    private struct Lecture {
        let userId: String
        let from: Date
        let to: Date
        let depart: Date
        let tache: Task<[MealJournalService.MealRecord], Error>
        var fin: Date?
    }

    private var lectures: [Lecture] = []

    /// Dernière écriture connue du journal (repas enregistré, quantité modifiée,
    /// ligne supprimée). Une requête PARTIE AVANT ne peut pas la contenir.
    private var derniereEcriture = Date.distantPast

    func signalerEcriture(_ maintenant: Date = Date()) {
        derniereEcriture = maintenant
        lectures.removeAll { $0.depart <= maintenant }
    }

    /// Les repas de `[from, to)` : une lecture partagée si elle couvre la plage,
    /// une neuve sinon.
    func lire(
        userId: String,
        from: Date,
        to: Date,
        auServeur: @escaping @Sendable () async throws -> [MealJournalService.MealRecord]
    ) async throws -> [MealJournalService.MealRecord] {
        let maintenant = Date()
        lectures.removeAll { lecture in
            lecture.fin.map { maintenant.timeIntervalSince($0) > duree } ?? false
        }
        if let partagee = lectures.last(where: {
            $0.userId == userId && $0.from <= from && $0.to >= to && $0.depart > derniereEcriture
        }) {
            return try await partagee.tache.value.filter { $0.consumedAt >= from && $0.consumedAt < to }
        }

        let tache = Task { try await auServeur() }
        lectures.append(Lecture(userId: userId, from: from, to: to, depart: maintenant, tache: tache, fin: nil))
        do {
            let repas = try await tache.value
            if let index = lectures.firstIndex(where: { $0.tache == tache }) { lectures[index].fin = Date() }
            return repas
        } catch {
            // Un échec ne se partage pas après coup : la suivante réessaie.
            lectures.removeAll { $0.tache == tache }
            throw error
        }
    }
}
