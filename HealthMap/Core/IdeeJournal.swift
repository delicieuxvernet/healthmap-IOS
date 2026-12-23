import Foundation

/// Une suggestion ne devient jamais un repas par elle-même. La recherche
/// propose la fiche de l'ingrédient, avec sa portion modifiable.
struct IdeeJournal: Equatable, Identifiable {
    var id: String { plat.rawValue }

    enum Plat: String, Equatable {
        case pates = "JournalPates"
        case lentilles = "JournalLentilles"
        case bol = "JournalMuesli"
        case kiwi = "JournalKiwi"

        var titre: String {
            switch self {
            case .pates: return "Pâtes aux petits pois"
            case .lentilles: return "Salade de lentilles"
            case .bol: return "Muesli au kiwi"
            case .kiwi: return "Un kiwi frais"
            }
        }

        var composition: String {
            switch self {
            case .pates: return "Pâtes de blé, tomate, parmesan et petits pois"
            case .lentilles: return "Lentilles, tomates, radis et salade verte"
            case .bol: return "Flocons d’avoine, yaourt au lait de vache, kiwi et fruits rouges"
            case .kiwi: return "Kiwi vert"
            }
        }

        var geste: String {
            switch self {
            case .pates: return "Avec 80 g de petits pois dans la sauce tomate."
            case .lentilles: return "Ajoute des radis pour le croquant."
            case .bol: return "Coupe le kiwi sur tes flocons d’avoine."
            case .kiwi: return "À la cuillère, avec ta collation."
            }
        }

        var recherche: String {
            switch self {
            case .pates: return "Petits pois cuits"
            case .lentilles: return "Lentilles cuites"
            case .bol, .kiwi: return "Kiwi"
            }
        }

        var courses: Set<String> {
            switch self {
            case .pates: return ["pates", "petits_pois"]
            case .lentilles: return ["lentilles"]
            case .bol: return ["flocons_avoine", "kiwis"]
            case .kiwi: return ["kiwis"]
            }
        }

        var ingredientNote: String {
            switch self {
            case .pates: return "des pâtes"
            case .lentilles: return "des lentilles"
            case .bol: return "de l’avoine ou du muesli"
            case .kiwi: return "du kiwi"
            }
        }

        var mots: Set<String> {
            switch self {
            case .pates: return ["pates", "spaghetti", "spaghettis", "penne", "rigatoni", "macaronis"]
            case .lentilles: return ["lentille", "lentilles"]
            case .bol: return ["avoine", "muesli", "porridge"]
            case .kiwi: return ["kiwi", "kiwis"]
            }
        }

        var repere: String {
            switch self {
            case .pates: return "Environ 4 g de fibres en plus"
            case .lentilles: return "Fibres et protéines végétales"
            case .bol: return "Avoine et fruits frais"
            case .kiwi: return "Un fruit riche en vitamine C"
            }
        }

        var detail: String {
            switch self {
            case .pates:
                return "À portion de pâtes identique, 80 g de petits pois bouillis ajoutent environ 4 g de fibres. L’estimation porte sur les pois seuls."
            case .lentilles:
                return "Les lentilles apportent des protéines et des fibres. Si elles sont déjà cuites, utilise leur poids égoutté et choisis la fiche « lentilles cuites »."
            case .bol:
                return "Le croquant vient des flocons et l’acidité du kiwi. Ajoute le fruit au dernier moment pour garder les textures distinctes."
            case .kiwi:
                return "La vitamine C aide à absorber le fer des végétaux. Essaie le kiwi à la fin d’un repas qui contient des lentilles."
            }
        }
    }

    let plat: Plat
    let jours: Int
    let dansLesCourses: Bool

    var raison: String {
        if jours > 0 {
            return "Tu as noté \(plat.ingredientNote) \(jours) jour\(jours == 1 ? "" : "s") sur les deux dernières semaines."
        }
        if dansLesCourses { return "Un des ingrédients figure dans les aliments que tu as renseignés." }
        return "Tu peux adapter cette idée à tes goûts."
    }

    /// Les mots du journal orientent le choix sans déduire une préférence.
    /// Pour une allergie déclarée, une composition simplifiée ne suffit pas.
    static func choisir(creneau: MealJournalService.MealSlot, profil: ProfilAlimentaire,
                        courses: [String: Int], repas: [MealJournalService.MealRecord],
                        maintenant: Date, calendrier: Calendar = .current) -> IdeeJournal? {
        let candidats: [Plat]
        switch creneau {
        case .breakfast: candidats = [.bol, .kiwi]
        case .snack: candidats = [.kiwi, .bol]
        case .lunch: candidats = [.lentilles, .pates]
        case .dinner: candidats = [.pates, .lentilles]
        }
        return classement(candidats: candidats, profil: profil, courses: courses, repas: repas,
                          maintenant: maintenant, calendrier: calendrier).first
    }

    static func suggestionsAutorisees(_ profil: ProfilAlimentaire) -> Bool {
        profil.allergies.allSatisfy { $0 == "none" } &&
        ["omnivore", "flexitarian", "vegetarien", "vegetarian", "vegan", "sans_gluten", "halal"].contains(profil.regime)
    }

    /// Les trois onglets partagent le filtre et les mêmes jours distincts.
    /// En cas d'égalité, l'ordre de départ conserve la priorité du créneau.
    static func classement(candidats: [Plat], profil: ProfilAlimentaire,
                           courses: [String: Int], repas: [MealJournalService.MealRecord],
                           maintenant: Date, calendrier: Calendar = .current) -> [IdeeJournal] {
        guard suggestionsAutorisees(profil) else { return [] }
        let debut = calendrier.startOfDay(for: maintenant)
        guard let limite = calendrier.date(byAdding: .day, value: -14, to: debut) else { return [] }
        var historique: [Date: Set<String>] = [:]
        for ligne in repas where ligne.consumedAt >= limite && ligne.consumedAt < debut {
            let jour = calendrier.startOfDay(for: ligne.consumedAt)
            for aliment in ligne.foods {
                let mots = aliment.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                           locale: Locale(identifier: "fr_FR"))
                    .split { !$0.isLetter }.map(String.init)
                historique[jour, default: []].formUnion(mots)
            }
        }
        var idees: [IdeeJournal] = []
        for plat in candidats where GardeFousAliments.compatible(plat.composition, profil: profil) {
            let jours = historique.values.filter { !$0.isDisjoint(with: plat.mots) }.count
            let declare = plat.courses.contains { (courses[$0] ?? 0) > 0 }
            idees.append(IdeeJournal(plat: plat, jours: jours, dansLesCourses: declare))
        }
        return idees.sorted { $0.score > $1.score }
    }

    private var score: Int { jours + (dansLesCourses ? 2 : 0) }
}
