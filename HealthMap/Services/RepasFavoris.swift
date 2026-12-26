import Foundation

// MARK: - Les repas favoris (26 décembre 2026)
//
// Une étoile sur un repas noté l'épingle ; un toucher le remet dans le repas
// en cours, avec exactement les mêmes aliments et les mêmes quantités. Rien
// n'est recalculé : ce sont les chiffres du repas noté.
//
// Les favoris d'ALIMENTS (`AlimentsHabituelsStore`) restent dans la recherche.
// Ici, c'est l'assiette entière. Tout vit sur le téléphone, rangé par compte :
// rien ne part au serveur.

struct RepasFavori: Codable, Identifiable, Equatable {
    /// Les aliments et leurs quantités, dans un ordre fixe : le même repas noté
    /// deux jours de suite est le même favori.
    let id: String
    let nom: String
    let kcal: Int
    let aliments: [MealJournalService.FoodEntry]

    /// nil : il n'y a rien à épingler.
    init?(repas: [MealJournalService.MealRecord]) {
        let aliments = repas.flatMap { Self.aliments(de: $0) }
        guard !aliments.isEmpty else { return nil }
        self.id = Self.signature(aliments)
        self.nom = FicheRepas.resume(aliments.map(\.name))
        self.kcal = repas.reduce(0) { $0 + $1.macros.calories }
        self.aliments = aliments
    }

    /// Les aliments du repas quand chacun porte ses chiffres. Sinon le repas
    /// entier, en un seul bloc : ses totaux sont connus, pas leur partage.
    static func aliments(de repas: MealJournalService.MealRecord) -> [MealJournalService.FoodEntry] {
        let detailles = repas.items.filter { !$0.name.isEmpty }
        let microsConnus = repas.micros.isEmpty || detailles.contains { $0.micros != nil }
        if repas.hasItemDetail, microsConnus, detailles.count == repas.items.count { return detailles }
        let nom = FicheRepas.resume(repas.foods)
        return [MealJournalService.FoodEntry(
            name: nom.isEmpty ? repas.slot.titreJournal : nom,
            macros: repas.macros,
            micros: repas.micros.isEmpty ? nil : repas.micros
        )]
    }

    static func signature(_ aliments: [MealJournalService.FoodEntry]) -> String {
        aliments.map { aliment in
            let nom = aliment.name.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                           locale: Locale(identifier: "fr_FR"))
            let grammes = aliment.portionG.map { "\(Int($0.rounded()))" } ?? "-"
            return "\(nom)|\(grammes)"
        }
        .sorted()
        .joined(separator: ";")
    }
}

@MainActor
final class RepasFavorisStore: ObservableObject {
    static let shared = RepasFavorisStore()

    @Published private(set) var favoris: [RepasFavori] = []

    /// Une rangée se parcourt du pouce : au-delà, ce n'est plus un raccourci.
    static let maximum = 20

    private let defaults: UserDefaults
    private var compte: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Relit les favoris du compte connecté (un autre compte sur le même
    /// téléphone ne les voit pas).
    func charger() {
        charger(compte: AuthService.shared.cachedCurrentUserIdString)
    }

    func charger(compte: String?) {
        self.compte = compte
        favoris = lire()
    }

    func contient(_ favori: RepasFavori) -> Bool {
        favoris.contains { $0.id == favori.id }
    }

    /// Épingle en tête, ou retire.
    func basculer(_ favori: RepasFavori) {
        if let index = favoris.firstIndex(where: { $0.id == favori.id }) {
            favoris.remove(at: index)
        } else {
            favoris.insert(favori, at: 0)
            if favoris.count > Self.maximum { favoris.removeLast(favoris.count - Self.maximum) }
        }
        ecrire()
    }

    // MARK: Stockage

    nonisolated static func cle(compte: String) -> String { "healthmap_repas_favoris_\(compte)" }

    private func lire() -> [RepasFavori] {
        guard let compte, let data = defaults.data(forKey: Self.cle(compte: compte)) else { return [] }
        return (try? JSONDecoder().decode([RepasFavori].self, from: data)) ?? []
    }

    private func ecrire() {
        guard let compte, let data = try? JSONEncoder().encode(favoris) else { return }
        defaults.set(data, forKey: Self.cle(compte: compte))
    }
}
