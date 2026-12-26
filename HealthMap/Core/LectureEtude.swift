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

    /// Pourquoi ce geste : la réponse du questionnaire à laquelle il répond. Un
    /// geste qui remplace un aliment le dit déjà dans sa sous-ligne.
    static func raison(_ geste: GesteEtude) -> String? {
        guard let contexte = geste.contexte, !contexte.hasPrefix("À la place") else { return nil }
        return contexte
    }

    /// « +6 % de ton repère ».
    static func effet(_ geste: GesteEtude, pour id: String) -> String? {
        let points = gain(geste, pour: id)
        return points > 0 ? "+\(DS.pourcent(points)) de ton repère" : nil
    }

    // MARK: Les causes

    /// La réponse de la personne, redite dans ses mots. Un conseil qui en
    /// croise plusieurs les dit à la suite.
    static func reponse(_ preuve: PreuveConseil) -> String? {
        if let seule = preuve.reponse { return seule }
        let toutes = (preuve.reponses ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let premiere = toutes.first else { return nil }
        return ([premiere] + toutes.dropFirst().map { LectureEstimation.enMinuscule($0) }).joined(separator: ", ")
    }

    /// Ce qui joue : les causes de l'étude, puis les réponses qui ont compté et
    /// que l'étude ne racontait pas déjà. Vide quand le serveur n'en envoie pas.
    static func causes(_ etude: EtudeApport?, preuves: [PreuveConseil]? = nil) -> [FacteurEtude] {
        var dites = Set<String>()
        let deLEtude = (etude?.facteurs ?? []).filter { !$0.id.isEmpty && dites.insert($0.id.lowercased()).inserted }
        var constats = Set(deLEtude.compactMap { $0.constat })
        let desReponses = (preuves ?? []).compactMap { preuve -> FacteurEtude? in
            guard let dit = reponse(preuve), !dites.contains(dit.lowercased()) else { return nil }
            if let constat = preuve.constat, !constats.insert(constat).inserted { return nil }
            dites.insert(dit.lowercased())
            return FacteurEtude(dit: dit, icone: nil, constat: preuve.constat, portee: preuve.portee, source: preuve.source)
        }
        return deLEtude + desReponses
    }

    /// « Morck et coll. 1983, essai contrôlé ».
    static func citation(_ source: SourceEtude) -> String? {
        guard let auteurs = source.auteurs, !auteurs.isEmpty else { return nil }
        let qui = source.annee.map { "\(auteurs) \($0)" } ?? auteurs
        guard let type = source.type, !type.isEmpty else { return qui }
        return "\(qui), \(LectureEstimation.enMinuscule(type))"
    }

    /// Le lien d'une source : du https, rien d'autre.
    static func lien(_ source: SourceEtude) -> URL? { lien(source.url) }

    static func lien(_ adresse: String?) -> URL? {
        guard let url = adresse.flatMap({ URL(string: $0) }), url.scheme == "https" else { return nil }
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

    /// L'apport auquel un geste rend le plus, et ce qu'il devient. nil quand le
    /// bilan n'a pas pu estimer les apports : l'écran n'affiche alors aucun
    /// chiffre. Un apport déjà à son repère n'y gagne rien.
    static func principal(_ geste: GesteEtude, etude: EtudeProfil, scores: [String: Int]) -> Ligne? {
        var meilleure: Ligne?
        for p in etude.projection ?? [] {
            guard let id = p.id, let nom = p.nom, !nom.isEmpty, let depart = scores[id] ?? p.avant else { continue }
            let arrivee = apres(depart: depart, gestes: [geste], coches: [geste.id], pour: id)
            let record = meilleure.map { $0.apres - $0.avant } ?? 0
            guard arrivee - depart > record else { continue }
            meilleure = Ligne(id: id, nom: NomNutriment.majusculeInitiale(nom), avant: depart, apres: arrivee)
        }
        return meilleure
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
                let ligne = Ligne(id: id, nom: NomNutriment.majusculeInitiale(nom), avant: depart,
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
