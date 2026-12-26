import Foundation

// MARK: - L'étude du profil (serveur, `generate-analysis/etude.ts`)
//
// Le serveur croise les réponses du questionnaire entre elles et avec des
// études publiées, puis calcule des gestes dont l'effet est chiffré. Rien ici
// n'est rédigé par l'IA. L'app affiche ces textes tels quels et refait la
// projection quand on coche ou décoche un geste (`Core/LectureEtude.swift`).
//
// Champs tous optionnels et décodage tolérant, comme `AIAnalysisV2.swift` : un
// serveur plus ancien ou plus récent ne casse jamais le bilan.

/// L'étude à l'échelle du profil : le plan de gestes et ce qu'il change.
struct EtudeProfil: Codable {
    var version: String?
    /// Trois gestes au plus, choisis pour ce qu'ils comblent ensemble.
    var gestes: [GesteEtude]?
    /// Les dix apports avant et après le plan ; vide si trop peu d'aliments
    /// sont cochés dans les courses pour une estimation.
    var projection: [ProjectionEtude]?
    /// Reins fragiles, traitement, chirurgie : aucun geste, un renvoi.
    var avis: String?

    enum CodingKeys: String, CodingKey { case version, gestes, projection, avis }
}

/// L'étude d'un apport.
struct EtudeApport: Codable {
    /// Pourquoi le repère de cette personne est plus haut que la moyenne.
    var besoin: String?
    var facteurs: [FacteurEtude]?
    var gestes: [GesteEtude]?
    /// Ce que l'assiette ne rattrape pas, et vers qui se tourner.
    var limite: String?

    enum CodingKeys: String, CodingKey { case besoin, facteurs, gestes, limite }
}

/// Une cause : « ton café au repas en laisse passer moins », et l'étude ou le
/// repère officiel qui la porte.
struct FacteurEtude: Codable, Hashable, Identifiable {
    var dit: String?
    var icone: String?
    var constat: String?
    /// Chez qui l'étude a été faite, et ce qu'elle ne prouve pas.
    var portee: String?
    var source: SourceEtude?

    var id: String { dit ?? "" }

    enum CodingKeys: String, CodingKey { case dit, icone, constat, portee, source }
}

struct SourceEtude: Codable, Hashable {
    var auteurs: String?
    var annee: Int?
    var type: String?
    var url: String?

    enum CodingKeys: String, CodingKey { case auteurs, annee, type, url }
}

/// Une réponse du questionnaire qui a compté dans un conseil : ce que des
/// chercheurs ont vu, chez qui, et la source. Champ facultatif du serveur.
struct PreuveConseil: Codable, Hashable {
    /// « Tu bois ton café pendant les repas ».
    var reponse: String?
    /// Quand le conseil croise plusieurs réponses.
    var reponses: [String]?
    var constat: String?
    /// Chez qui, et ce que l'étude ne prouve pas.
    var portee: String?
    var source: SourceEtude?

    enum CodingKeys: String, CodingKey { case reponse, reponses, constat, portee, source }
}

/// Le repère public derrière un geste : « Les fruits à coque : une petite
/// poignée par jour », et sa page.
struct RepereEtude: Codable, Hashable {
    var texte: String?
    var url: String?

    enum CodingKeys: String, CodingKey { case texte, url }
}

/// Un geste chiffré : « Des noix, chaque jour », 20 g, +60 % du repère.
struct GesteEtude: Codable, Hashable, Identifiable {
    var titre: String?
    /// La phrase entière : « Ajoute des noix chaque jour ».
    var texte: String?
    var contexte: String?
    var idee: String?
    var icone: String?
    var portion: String?
    /// Les effets marquants, le plus fort d'abord.
    var effets: [EffetEtude]?
    /// Tous les effets, par apport : seulement sur les gestes du plan.
    var gains: [String: Int]?
    var repere: RepereEtude?

    var id: String { titre ?? texte ?? "" }

    enum CodingKeys: String, CodingKey { case titre, texte, contexte, idee, icone, portion, effets, gains, repere }
}

struct EffetEtude: Codable, Hashable {
    var id: String?
    /// En points du repère de la personne.
    var points: Int?

    enum CodingKeys: String, CodingKey { case id, points }
}

struct ProjectionEtude: Codable, Hashable {
    var id: String?
    var nom: String?
    var avant: Int?
    var apres: Int?

    enum CodingKeys: String, CodingKey { case id, nom, avant, apres }
}

extension AIAnalysisV2 {
    /// L'étude la plus ancienne que l'app accepte sans la redemander. Celle du
    /// 26 décembre 2026 apporte les garde-fous (allergie, grossesse, traitement).
    static let etudeMinimale = "2026-12-26.1"

    /// Les formats que le serveur relit sans rappeler l'IA. Pour un autre, il
    /// referait tout : on garde alors le bilan tel qu'il est.
    private static let formatsRelus: Set<String> = ["v2.0", "v2.1"]

    /// Un bilan enregistré sans l'étude du profil, ou avec une étude d'avant les
    /// garde-fous actuels : le serveur le met à jour gratuitement.
    var attendSonEtude: Bool {
        guard let format = meta?.schemaVersion, Self.formatsRelus.contains(format) else { return false }
        guard let version = etude?.version else { return true }
        return version.compare(Self.etudeMinimale, options: .numeric) == .orderedAscending
    }
}

// MARK: - Décodage tolérant

extension EtudeProfil {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.v2Lenient(.version)
        gestes = c.v2LenientArray(.gestes)
        projection = c.v2LenientArray(.projection)
        avis = c.v2LenientTexte(.avis)
    }
}

extension EtudeApport {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        besoin = c.v2LenientTexte(.besoin)
        facteurs = c.v2LenientArray(.facteurs)
        gestes = c.v2LenientArray(.gestes)
        limite = c.v2LenientTexte(.limite)
    }
}

extension FacteurEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dit = c.v2LenientTexte(.dit)
        icone = c.v2Lenient(.icone)
        constat = c.v2LenientTexte(.constat)
        portee = c.v2LenientTexte(.portee)
        source = c.v2Lenient(.source)
    }
}

extension PreuveConseil {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reponse = c.v2LenientTexte(.reponse)
        reponses = c.v2LenientArray(.reponses)
        constat = c.v2LenientTexte(.constat)
        portee = c.v2LenientTexte(.portee)
        source = c.v2Lenient(.source)
    }
}

extension RepereEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        texte = c.v2LenientTexte(.texte)
        url = c.v2LenientTexte(.url)
    }
}

extension SourceEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        auteurs = c.v2LenientTexte(.auteurs)
        annee = c.v2LenientInt(.annee)
        type = c.v2Lenient(.type)
        url = c.v2Lenient(.url)
    }
}

extension GesteEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titre = c.v2LenientTexte(.titre)
        texte = c.v2LenientTexte(.texte)
        contexte = c.v2LenientTexte(.contexte)
        idee = c.v2LenientTexte(.idee)
        icone = c.v2Lenient(.icone)
        portion = c.v2LenientTexte(.portion)
        effets = c.v2LenientArray(.effets)
        gains = c.v2LenientPoints(.gains)
        repere = c.v2Lenient(.repere)
    }
}

extension EffetEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v2Lenient(.id)
        points = c.v2LenientInt(.points)
    }
}

extension ProjectionEtude {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v2Lenient(.id)
        nom = c.v2Lenient(.nom)
        avant = c.v2LenientInt(.avant)
        apres = c.v2LenientInt(.apres)
    }
}
