import Foundation

// MARK: - Le film de fin de questionnaire : ce que le serveur écrit (23 déc. 2026)
//
// `film-bilan` lit les réponses, calcule, et rend une suite de scènes : un
// texte, une animation de la banque, des chiffres, une durée. L'app ne décide
// d'aucun mot ni d'aucun chiffre : elle joue. Un texte se corrige donc sans
// repasser par l'App Store, et chacun a son film sans rien stocker de plus.

struct FilmBilan: Decodable, Equatable, Identifiable {
    /// La forme des scènes que cette version sait jouer. Plus récente : on
    /// saute le film, le bilan s'ouvre comme avant.
    static let versionConnue = 1

    let version: Int
    let scenes: [FilmScene]

    var id: Int { scenes.count }

    /// Le film se joue-t-il sans surprise ? Un accueil, un constat, une fin.
    var estJouable: Bool {
        version <= Self.versionConnue && scenes.count >= 3 && scenes[1].visuel == "anneaux"
            && scenes.allSatisfy { !$0.phrase.isEmpty && $0.d.isFinite && $0.d >= 1 && $0.d <= 20 }
    }
}

struct FilmScene: Decodable, Equatable {
    struct Anneau: Decodable, Equatable {
        let id: String
        let nom: String
        let pct: Double
    }

    let visuel: String
    /// Les lignes à l'écran ; un mot entre étoiles prend l'accent.
    let phrase: [String]
    /// Secondes à l'écran.
    let d: Double
    var apport: String?
    var chapitre: String?
    var question: String?
    var petit: String?
    var bouton: String?
    var chiffre: Double?
    var sous: String?
    var anneaux: [Anneau]?
    /// La jauge d'un geste : de `de` % à `a` %, un palier par aliment.
    var de: Double?
    var a: Double?
    var paliers: [Double]?
    var familles: [String]?

    /// La même scène sans les étoiles : ce que lit VoiceOver.
    var enClair: String {
        var morceaux: [String] = []
        if let question { morceaux.append(question) }
        morceaux.append(phrase.joined(separator: " "))
        if let chiffre, let sous { morceaux.append("\(Int(chiffre)) % \(sous).") }
        if let anneaux, !anneaux.isEmpty, phrase.contains(where: { $0.contains(where: \.isNumber) }) {
            morceaux.append(anneaux.map { "\($0.nom) : \(Int($0.pct)) %" }.joined(separator: ", ") + ".")
        }
        if let petit { morceaux.append(petit.replacingOccurrences(of: "\n", with: " ")) }
        return morceaux.joined(separator: " ").replacingOccurrences(of: "*", with: "")
    }
}
