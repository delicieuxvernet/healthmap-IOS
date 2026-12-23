import Foundation
import Supabase

// MARK: - Le film de fin de questionnaire : l'appel à `film-bilan`
//
// Le serveur relit les réponses qu'il vient d'enregistrer et écrit les scènes,
// par un calcul (aucune IA, aucun coût). L'app lui donne les pourcentages et
// les statuts qu'elle affiche : le film et le bilan disent les mêmes chiffres.
//
// Le film est un plus : trop lent, absent, illisible, on s'en passe et le
// bilan s'ouvre comme avant. Jamais une erreur à l'écran.

@MainActor
final class FilmBilanService {
    static let shared = FilmBilanService()

    /// Au-delà, on n'attend plus.
    nonisolated private static let patience: Duration = .seconds(4)

    private struct Entree: Encodable {
        let scores: [String: Int]
        let statuts: [String: String]
    }

    func film(scores: [String: Int], statuts: [String: String]) async -> FilmBilan? {
        // Le ciel se compile pendant que la réponse arrive, hors du fil principal :
        // l'écran d'attente ne se fige pas.
        let ciel = Task.detached(priority: .userInitiated) { FilmCielMoteur.partage != nil }
        guard FilmRessources.policeChargee else { return nil }
        let entree = Entree(scores: scores, statuts: statuts)
        let recu = await withTaskGroup(of: FilmBilan?.self) { groupe in
            groupe.addTask { await Self.demander(entree) }
            groupe.addTask {
                try? await Task.sleep(for: Self.patience)
                return nil
            }
            let premier = await groupe.next() ?? nil
            groupe.cancelAll()
            return premier
        }
        guard await ciel.value, let recu, recu.estJouable else {
            AnalyticsService.shared.track(.filmUnavailable, properties: nil)
            return nil
        }
        return recu
    }

    nonisolated private static func demander(_ entree: Entree) async -> FilmBilan? {
        do {
            return try await SupabaseService.shared.functions.invoke("film-bilan", options: .init(body: entree))
        } catch {
            AppLogger.analysis.error("film-bilan a échoué: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
