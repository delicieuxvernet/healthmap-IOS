import Foundation

/// Un jour sans saisie ne compte ni pour ni contre une habitude.
/// Une même assiette peut être enregistrée en plusieurs fois.
struct LectureRepasPlan {
    let notes: Int
    let avec: Int
    let fatigue: Bool
    let fer: Bool
    let observation: String
    let raison: String

    static func pisteFer(_ plat: IdeeJournal.Plat, scores: [String: Int]) -> Bool {
        guard plat == .lentilles || plat == .kiwi, let score = scores["iron"] else { return false }
        return (0..<70).contains(score)
    }

    static func proposer(_ idees: [IdeeJournal], profil: UserProfile, scores: [String: Int],
                         apercu: String?) -> IdeeJournal? {
        if let autre = idees.first(where: { $0.id == apercu }) { return autre }
        if profil.symptoms.contains("fatigue_chronic"),
           let cible = idees.first(where: { pisteFer($0.plat, scores: scores) && ($0.jours > 0 || $0.dansLesCourses) }) {
            return cible
        }
        return idees.first
    }

    init(idee: IdeeJournal, profil: UserProfile, scores: [String: Int],
         repas: [MealJournalService.MealRecord], maintenant: Date, calendrier: Calendar = .current) {
        fer = Self.pisteFer(idee.plat, scores: scores)
        fatigue = fer && profil.symptoms.contains("fatigue_chronic")
        let fin = calendrier.startOfDay(for: maintenant)
        let debut = calendrier.date(byAdding: .day, value: -7, to: fin) ?? fin
        var tous = Set<String>()
        var retenus = Set<String>()
        for ligne in repas where ligne.consumedAt >= debut && ligne.consumedAt < fin {
            let aliments = ligne.foods.flatMap { PortionJournal.mots($0) }
            guard !aliments.isEmpty else { continue }
            let cle = "\(calendrier.startOfDay(for: ligne.consumedAt).timeIntervalSince1970)-\(ligne.slot.rawValue)"
            tous.insert(cle)
            if !idee.plat.mots.isDisjoint(with: aliments) { retenus.insert(cle) }
        }
        notes = tous.count
        avec = retenus.count
        if avec == 1 && notes == 1 {
            observation = "Tu as noté \(idee.plat.ingredientNote) dans le seul repas renseigné ces 7 derniers jours."
        } else if avec > 0 {
            observation = "Tu as noté \(idee.plat.ingredientNote) dans \(avec) des \(notes) repas renseignés ces 7 derniers jours."
        } else if idee.jours > 0 || idee.dansLesCourses {
            observation = idee.raison
        } else if notes == 0 {
            observation = "Note ton prochain repas pour que les idées tiennent compte de tes habitudes."
        } else {
            observation = "Une idée compatible avec les préférences que tu as indiquées."
        }
        switch idee.plat {
        case .lentilles: raison = "La vitamine C du poivron aide à absorber le fer des lentilles."
        case .pates: raison = "80 g de petits pois cuits ajoutent environ 4 g de fibres à ton assiette."
        case .bol: raison = "Le kiwi apporte de la vitamine C et du croquant à ton bol d’avoine."
        case .kiwi: raison = "Sa vitamine C aide à absorber le fer des végétaux au même repas."
        }
    }
}
