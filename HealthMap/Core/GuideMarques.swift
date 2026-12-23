import Foundation
import Combine

/// Un catalogue commun, indépendant du profil, des apports et du suivi des prises.
/// Les fiches s'ouvrent directement sur le site français du fabricant.
enum GuideMarques {
    struct Format: Identifiable, Equatable {
        let nombre: Int
        let centimes: Int
        var id: Int { nombre }
        var pourCent: Int { (centimes * 100 + nombre / 2) / nombre }
        var libelle: String { "\(nombre) gélules" }
    }

    static let magnesium = "magnesium-bisglycinate-dynveo"
    static let gouttes = "vitd3-gouttes-nutrico"
    static let vitamineC = "vitc-qualic-nutripure"
    static let reperes = [gouttes, magnesium, vitamineC].compactMap { id in
        SupplementEngine.catalog.first { $0.id == id }
    }

    static func formats(_ p: SupplementProduct) -> [Format] {
        guard p.id == magnesium else { return [] }
        // Relevé du 23 décembre 2026 pour les deux variantes de la même fiche.
        return [Format(nombre: 60, centimes: 1190), Format(nombre: 180, centimes: 2990)]
    }

    static func prix(_ centimes: Int) -> String {
        (Double(centimes) / 100).formatted(.currency(code: "EUR").locale(Locale(identifier: "fr_FR")))
    }

    static func lien(_ p: SupplementProduct) -> URL? {
        let domaines = ["www.dynveo.fr", "nutriandco.com", "www.nutripure.fr",
                        "www.aroma-zone.com", "www.argalys.com", "www.nutrixeal.fr"]
        guard let url = URL(string: p.productURL), url.scheme == "https",
              let hote = url.host, domaines.contains(hote),
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    static func image(_ id: NutrientID) -> String {
        switch id {
        case .omega3: return "RituelCapsules"
        case .vitD: return "RituelGouttes"
        case .magnesium, .calcium, .fiber: return "RituelPot"
        default: return "RituelFlacon"
        }
    }

    static func titre(_ p: SupplementProduct) -> String {
        switch p.id {
        case gouttes: return "Vitamine D3"
        case vitamineC: return "Vitamine C"
        default: return SupplementEngine.nutrientLabel(for: p.nutrientID)
        }
    }

    static func forme(_ p: SupplementProduct) -> String {
        switch p.id {
        case gouttes: return "Gouttes végétales"
        case magnesium: return "Bisglycinate"
        case vitamineC: return "Quali-C®"
        case "vitd3-k2-dynveo": return "D3 et K2"
        case "b12-methylcobalamine-nutrico": return "Méthylcobalamine"
        case "b12-3-formes-dynveo": return "B12 active"
        case "fer-bisglycinate-nutrico": return "Bisglycinate"
        case "fer-bisglycinate-aromazone": return "Bisglycinate et vitamine C"
        case "omega3-dha-nutrico": return "EPAX"
        case "omega3-algue-dynveo": return "Huile d’algue"
        case "vitc-liposomale-dynveo": return "Liposomale"
        case "calcium-d3-k2-argalys": return "Avec vitamines D3 et K2"
        case "calcium-lithothamne-nutrixeal": return "Lithothamne"
        case "zinc-bisglycinate-nutrico": return "Bisglycinate"
        case "iode-puresea-nutrico": return "Algue"
        case "fibres-trio-nutrico": return "Fibres bio"
        case "psyllium-blond-aromazone": return "Psyllium blond bio"
        default: return p.brand
        }
    }

    static func etiquette(_ p: SupplementProduct) -> String {
        switch p.nutrientID {
        case .magnesium:
            return "Le poids du bisglycinate inclut la glycine. Pour comparer deux références, regarde le magnésium élémentaire pour un même nombre de gélules."
        case .omega3:
            return "Distingue le poids total d’huile des lignes EPA et DHA. Vérifie aussi si l’huile vient de poisson ou d’algues."
        case .vitD where p.id == gouttes:
            return "Deux flacons de même volume peuvent avoir des concentrations différentes. Compare la quantité par goutte et le nombre de gouttes par flacon."
        case .fiber:
            return "Vérifie le poids net et la quantité de fibres pour 100 g de poudre. Ils peuvent différer si la préparation contient d’autres ingrédients."
        case .calcium:
            return "Repère la ligne calcium dans le tableau. La masse de la matière première peut aussi inclure d’autres minéraux."
        default:
            return "Vérifie si les quantités indiquées correspondent à une unité ou à plusieurs. Compare les produits sur la même base et vérifie les ingrédients et allergènes."
        }
    }
}

/// Les favoris n'activent jamais de prise. La liste du rituel est renseignée séparément.
@MainActor
final class ChoixRituel: ObservableObject {
    static let partage = ChoixRituel()
    @Published private(set) var gardes: Set<String> = []
    @Published private(set) var personnels: [NutrientID] = []
    private var compte: String?

    func actualiser() {
        let courant = AuthService.shared.cachedCurrentUserIdString
        guard courant != compte else { return }
        compte = courant
        gardes = []
        personnels = []
        guard let courant else { return }
        let base = UserDefaults.standard
        gardes = Set(base.stringArray(forKey: "healthmap_favoris_marques_" + courant) ?? [])
            .intersection(SupplementEngine.catalog.map(\.id))
        personnels = (base.stringArray(forKey: "healthmap_rituel_perso_" + courant) ?? [])
            .compactMap { NutrientID(rawValue: $0) }
    }

    func garder(_ produit: SupplementProduct) {
        actualiser()
        guard let compte else { return }
        if !gardes.insert(produit.id).inserted { gardes.remove(produit.id) }
        UserDefaults.standard.set(gardes.sorted(), forKey: "healthmap_favoris_marques_" + compte)
    }

    func basculer(_ id: NutrientID) {
        actualiser()
        guard let compte else { return }
        if personnels.contains(id) { personnels.removeAll { $0 == id } }
        else { personnels.append(id) }
        UserDefaults.standard.set(personnels.map(\.rawValue), forKey: "healthmap_rituel_perso_" + compte)
    }
}
