import SwiftUI

/// La photo illustre le plat. Elle ne sert jamais de base pour le poids ou les apports.
enum PhotoPortion {
    static func nom(pour nom: String) -> String? {
        let mots = PortionJournal.mots(nom)
        guard let premier = mots.first else { return nil }
        switch premier {
        case "kiwi", "kiwis":
            return mots.contains("seche") || mots.contains("jus") ? nil : IdeeJournal.Plat.kiwi.rawValue
        case "muesli", "musli":
            return IdeeJournal.Plat.bol.rawValue
        case "pates", "rigatoni", "penne":
            guard !mots.contains(where: { $0.hasPrefix("cru") || $0 == "seches" }) else { return nil }
            return mots.contains("pois") || mots.contains("tomate") ? IdeeJournal.Plat.pates.rawValue : nil
        case "lentilles", "salade":
            guard mots.contains("lentilles") else { return nil }
            if mots.contains(where: { $0.hasPrefix("poivron") }) { return "PlanLentillesPoivron" }
            return mots.contains("salade") ? IdeeJournal.Plat.lentilles.rawValue : nil
        default:
            return nil
        }
    }
}

enum PortionJournal {
    static func mots(_ nom: String) -> [String] {
        nom.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .split { !$0.isLetter }.map(String.init)
    }

    /// Ne pas afficher « 1 œuf » si les grammes libres ne correspondent pas au calibre.
    static func libelle(grammes: Double, unite: UnitPortionCatalog.Unite, taille: Int?) -> String {
        let poids = unite.poids(taille: taille)
        let n = UnitPortionCatalog.nombre(grammes: grammes, poidsUnite: poids)
        if n > 0, abs(n * poids - grammes) < 0.051 { return unite.libelle(nombre: n) }
        return "\(UnitPortionCatalog.formater(grammes)) g"
    }

    /// Clavier français ou international. Un collage invalide ne doit pas se
    /// transformer en un autre poids, par exemple « 1,2 » en « 12 ».
    static func grammes(_ texte: String) -> Double? {
        let valeur = texte.replacingOccurrences(of: ",", with: ".")
        let parties = valeur.components(separatedBy: ".")
        guard parties.count <= 2, parties[0].count <= 4,
              parties.count == 1 || parties[1].count <= 1,
              parties.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let poids = Double(valeur), poids > 0, poids <= 1500 else { return nil }
        return poids
    }

    /// La fiche inverse se CHERCHE. Ni ratio de cuisson inventé, ni changement
    /// silencieux de la composition d'un produit de marque.
    struct Pesee: Equatable {
        let crue: Bool
        let recherche: String

        init?(detail: MealJournalService.FoodDetail) {
            let mots = PortionJournal.mots(detail.name)
            let riz = mots.first == "riz" && !mots.contains("lait")
            guard riz || mots.first == "pates" else { return nil }
            let sec = ProduitSec.estCompteSec(nom: detail.name,
                                              source: detail.id.hasPrefix("off:") ? "off" : detail.source,
                                              kcal100g: detail.kcal100g)
            let cru = mots.contains { ["cru", "crues", "sec", "seches"].contains($0) }
            let cuit = mots.contains { ["cuit", "cuites"].contains($0) }
            guard (sec || cru) != cuit else { return nil }
            crue = !cuit
            recherche = riz ? (cuit ? "Riz cru" : "Riz cuit") : (cuit ? "Pâtes crues" : "Pâtes cuites")
        }
    }
}

/// À l'ouverture d'une fiche seulement. La photo du produit reste prioritaire.
struct VisuelPortion: View {
    let photo: String?
    let repere: RepereAliment
    let cote: CGFloat

    var body: some View {
        Group {
            if let photo {
                Image(photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: cote, height: cote)
                    .clipShape(Circle())
            } else if case .illustration(let asset) = repere {
                Fluent3DIcon(name: asset, size: cote * 0.84)
            } else {
                VignetteAliment(repere: repere, cote: cote * 0.8)
            }
        }
        .shadow(color: Color.dsEncre.opacity(0.17), radius: 9, y: 9)
        .accessibilityHidden(true)
    }
}
