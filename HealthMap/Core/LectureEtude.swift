import Foundation

// MARK: - Lire l'étude du profil (fiche d'un apport et « Ton plan »)
//
// Maquette validée par Arthur le 23 déc. 2026. Le serveur chiffre chaque geste
// (portion, fréquence, points du repère gagnés) ; l'app additionne ceux qui
// sont cochés sur le chiffre qu'elle affiche déjà. Aucun chiffre n'est inventé
// ici. Pur, testable phrase par phrase.
enum LectureEtude {

    /// À partir de là, l'apport est dit « atteint » : le seul vert des écrans.
    static let seuilAtteint = 90

    static func atteint(_ pourcentage: Int) -> Bool { pourcentage >= seuilAtteint }

    // MARK: Les gestes

    /// Ce qu'un geste ajoute à un apport, en points du repère.
    static func gain(_ geste: GesteEtude, pour id: String) -> Int {
        max(0, geste.gains?[id] ?? geste.effets?.first { $0.id == id }?.points ?? 0)
    }

    /// Le chiffre de départ, plus les gestes cochés, plafonné à 100.
    static func apres(depart: Int, gestes: [GesteEtude], coches: Set<String>, pour id: String) -> Int {
        min(100, gestes.filter { coches.contains($0.id) }.reduce(depart) { $0 + gain($1, pour: id) })
    }

    /// Les gestes qu'on peut montrer : un titre, un seul par titre.
    static func montrables(_ gestes: [GesteEtude]?) -> [GesteEtude] {
        var vus = Set<String>()
        return (gestes ?? []).filter { !$0.id.isEmpty && vus.insert($0.id).inserted }
    }

    /// « 40 g, au petit-déjeuner, avec du lait ou un yaourt ». Quand le geste
    /// remplace un aliment, il le dit : son effet est calculé ainsi.
    static func sousLigne(_ geste: GesteEtude) -> String {
        let idee = (geste.idee ?? "").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        var ligne = [geste.portion ?? "", geste.portion?.isEmpty == false ? LectureEstimation.enMinuscule(idee) : idee]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        if let contexte = geste.contexte, contexte.hasPrefix("À la place") {
            ligne = ligne.isEmpty ? contexte : "\(ligne). \(contexte)"
        }
        return ligne
    }

    /// « +6 % de ton repère ».
    static func effet(_ geste: GesteEtude, pour id: String) -> String? {
        let points = gain(geste, pour: id)
        return points > 0 ? "+\(DS.pourcent(points)) de ton repère" : nil
    }

    // MARK: Les causes

    /// « Morck et coll. 1983, essai contrôlé ».
    static func citation(_ source: SourceEtude) -> String? {
        guard let auteurs = source.auteurs, !auteurs.isEmpty else { return nil }
        let qui = source.annee.map { "\(auteurs) \($0)" } ?? auteurs
        guard let type = source.type, !type.isEmpty else { return qui }
        return "\(qui), \(LectureEstimation.enMinuscule(type))"
    }

    /// Le lien d'une source : du https, rien d'autre.
    static func lien(_ source: SourceEtude) -> URL? {
        guard let url = source.url.flatMap(URL.init(string:)), url.scheme == "https" else { return nil }
        return url
    }

    // MARK: Le plan

    /// Le plan s'affiche s'il a des gestes et si rien ne demande d'abord l'avis
    /// d'un soignant.
    static func gestesDuPlan(_ etude: EtudeProfil?) -> [GesteEtude] {
        guard let etude, etude.avis == nil else { return [] }
        return montrables(etude.gestes)
    }

    static func promesse(gestes n: Int) -> String {
        switch n {
        case 1: return "Le geste qui comble le plus de besoins"
        case 2: return "Les deux gestes qui comblent le plus de besoins ensemble"
        case 3: return "Les trois gestes qui comblent le plus de besoins ensemble"
        default: return "Les gestes qui comblent le plus de besoins ensemble"
        }
    }

    struct Ligne: Identifiable, Equatable {
        let id: String
        let nom: String
        let avant: Int
        let apres: Int
    }

    /// Ce que le plan change : les apports qui y gagnent le plus. L'ordre et la
    /// liste sont ceux du plan entier, pour que rien ne saute quand on décoche.
    /// `scores` : les chiffres de l'app, qui priment sur ceux du bilan.
    static func lignes(_ etude: EtudeProfil, scores: [String: Int], coches: Set<String>, max nombre: Int = 6) -> [Ligne] {
        let gestes = gestesDuPlan(etude)
        let tous = Set(gestes.map(\.id))
        return (etude.projection ?? [])
            .compactMap { p -> (ligne: Ligne, promis: Int)? in
                guard let id = p.id, let nom = p.nom, let depart = scores[id] ?? p.avant else { return nil }
                let promis = apres(depart: depart, gestes: gestes, coches: tous, pour: id) - depart
                guard promis >= 3 else { return nil }
                let ligne = Ligne(id: id, nom: nom.prefix(1).uppercased() + nom.dropFirst(), avant: depart,
                                  apres: apres(depart: depart, gestes: gestes, coches: coches, pour: id))
                return (ligne, promis)
            }
            .sorted { $0.promis != $1.promis ? $0.promis > $1.promis : $0.ligne.id < $1.ligne.id }
            .prefix(nombre)
            .map { $0.ligne }
    }

    /// Les apports que l'assiette rattrape mal, et qu'un soignant peut suivre.
    private static let aSuivreAvecUnMedecin = ["iron", "vitD", "vitB12"]

    /// « Estimation d'après tes courses. Le fer et la vitamine D restent bas :
    /// parles-en à ton médecin. »
    static func pied(_ etude: EtudeProfil, scores: [String: Int], statuts: [String: StatutApport], coches: Set<String>) -> String {
        let base = "Estimation d'après tes courses."
        let gestes = gestesDuPlan(etude)
        let bas = aSuivreAvecUnMedecin.filter { id in
            guard let depart = scores[id] ?? etude.projection?.first(where: { $0.id == id })?.avant else { return false }
            return statuts[id]?.estASuivre != false
                && apres(depart: depart, gestes: gestes, coches: coches, pour: id) < 60
        }
        guard !bas.isEmpty else { return base }
        let noms = bas.map { NomApport.avecArticle(id: $0, repli: $0) }
        let liste = noms.count == 1 ? noms[0] : noms.dropLast().joined(separator: ", ") + " et " + (noms.last ?? "")
        let verbe = bas.count == 1 ? "reste" : "restent"
        // Un seul masculin (le fer) suffit à accorder au masculin.
        let accord = bas.contains("iron") ? "bas" : (bas.count == 1 ? "basse" : "basses")
        return "\(base) \(liste.prefix(1).uppercased() + liste.dropFirst()) \(verbe) \(accord) : parles-en à ton médecin."
    }
}
