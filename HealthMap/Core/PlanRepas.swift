import Foundation

/// Une seule intention sur cet appareil. Rien n'est ajouté au journal,
/// ni déduit des objectifs, tant qu'un repas n'est pas réellement noté.
enum PlanRepas {
    static func cle(compte: String) -> String {
        "healthmap_plan_repas_\(compte)"
    }

    static func profil(_ profil: UserProfile) -> ProfilAlimentaire {
        ProfilAlimentaire(regime: profil.dietType, allergies: profil.allergies,
                          enceinte: profil.pregnancyStatus == "pregnant")
    }

    static func idees(profil: UserProfile, repas: [MealJournalService.MealRecord],
                      maintenant: Date, calendrier: Calendar = .current) -> [IdeeJournal] {
        let contraintes = self.profil(profil)
        return IdeeJournal.classement(
            candidats: [.lentilles, .pates, .bol, .kiwi], profil: contraintes, courses: profil.groceries,
            repas: repas, maintenant: maintenant, calendrier: calendrier
        ).filter { GardeFousAliments.compatible($0.compositionPlan, profil: contraintes) }
    }

    /// Une ancienne sélection ne prime jamais sur les restrictions du jour.
    static func priorite(_ idees: [IdeeJournal], choix: String, apercu: String?) -> IdeeJournal? {
        idees.first { $0.id == choix } ?? idees.first { $0.id == apercu } ?? idees.first
    }

    static func suivante(apres idee: IdeeJournal, dans idees: [IdeeJournal]) -> IdeeJournal? {
        guard idees.count > 1, let i = idees.firstIndex(where: { $0.id == idee.id }) else { return nil }
        return idees[(i + 1) % idees.count]
    }
}

extension IdeeJournal {
    // La variante du Plan a son propre visuel. Le Journal conserve sa salade de radis.
    var titrePlan: String { plat == .lentilles ? "Lentilles et poivron" : plat.titre }
    var imagePlan: String { plat == .lentilles ? "PlanLentillesPoivron" : plat.rawValue }
    var compositionPlan: String {
        plat == .lentilles ? "Lentilles, poivron rouge et citron" : plat.composition
    }

    var gestePlan: String {
        switch plat {
        case .lentilles: return "Ajoute du poivron cru pour sa vitamine C."
        case .pates: return "Glisse les petits pois dans la sauce tomate."
        case .bol: return "Ajoute le kiwi juste avant de servir."
        case .kiwi: return "Essaie le kiwi en fin de repas."
        }
    }

    var explicationPlan: String {
        if jours > 0 {
            return "Tu as noté \(plat.ingredientNote) \(jours) jour\(jours == 1 ? "" : "s") sur 14. \(gestePlan)"
        }
        if dansLesCourses { return "Tu as déjà choisi un des ingrédients. \(gestePlan)" }
        return gestePlan
    }

    var occasionPlan: String {
        switch plat {
        case .lentilles: return "Pour ton déjeuner"
        case .pates: return "Pour ton dîner"
        case .bol: return "Pour demain matin"
        case .kiwi: return "Pour une pause"
        }
    }

    var recettePlan: String {
        switch plat {
        case .lentilles:
            return "Rince et égoutte les lentilles cuites. Lave le poivron rouge, coupe-le en dés et ajoute-le avec un filet de jus de citron."
        case .pates:
            return "Fais cuire les pâtes de blé. Réchauffe les petits pois déjà cuits dans la sauce tomate. Mélange avec les pâtes égouttées et parsème de parmesan."
        case .bol:
            return "Mélange le yaourt au lait de vache et les flocons d’avoine. Ajoute les dés de kiwi et les fruits rouges lavés juste avant de servir."
        case .kiwi:
            return "Lave le kiwi puis coupe-le en deux dans la largeur. Passe une petite cuillère entre la chair et la peau pour le déguster."
        }
    }

    var detailPlan: String {
        if plat == .lentilles {
            return "La vitamine C du poivron cru aide à absorber le fer des lentilles. Ajoute les dés après la cuisson pour garder leur croquant."
        }
        return plat.detail
    }
}
