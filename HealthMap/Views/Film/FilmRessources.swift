import CoreText
import SwiftUI
import UIKit

// MARK: - Ce que le film embarque : clips, repères, police, teintes

enum FilmRessources {
    /// Le centre et le rayon de ce qu'on suit dans un clip (`jaune`,
    /// `cuillere`, `goutte`), 15 fois par seconde, écrits par la 3D.
    static let reperes: [String: [[Double]]] = {
        guard let url = Bundle.main.url(forResource: "film-reperes", withExtension: "json"),
              let donnees = try? Data(contentsOf: url),
              let lus = try? JSONDecoder().decode([String: [[Double]]].self, from: donnees) else { return [:] }
        return lus
    }()

    static func url(duClip nom: String) -> URL? {
        Bundle.main.url(forResource: "film-\(nom)", withExtension: "mp4")
    }

    /// Les clips présents dans l'app, lus dans le bundle : un `film-<nom>.mp4`
    /// ajouté à `Resources/Film` est pris en compte sans toucher au code. Une
    /// scène qui en demande un autre se joue sur un plan dessiné
    /// (`FilmMoteur.remplacant`).
    static let clips = Set(FilmMoteur.filmes.keys.filter { url(duClip: $0) != nil })

    /// Outfit, la police du film, n'est déclarée que pour lui et au moment où
    /// il se joue : le reste de l'app garde la police d'iOS.
    static let policeChargee: Bool = {
        let urls = ["film-outfit-400", "film-outfit-500"].compactMap { Bundle.main.url(forResource: $0, withExtension: "ttf") }
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        return urls.count == 2
    }()

    static func police(_ taille: CGFloat, moyenne: Bool = false) -> Font {
        .custom(moyenne ? "Outfit-Medium" : "Outfit-Regular", fixedSize: taille)
    }

    static func policeUIKit(_ taille: CGFloat) -> UIFont {
        _ = policeChargee
        return UIFont(name: "Outfit-Regular", size: taille) ?? .systemFont(ofSize: taille)
    }
}

/// Les teintes du film : celles de la vidéo de référence, sur fond de nuit.
/// Elles ne servent qu'à lui (l'app, elle, vit sur le fond clair d'Aube).
enum FilmTeintes {
    static let nuit = Color(hex: "050201")
    static let voile = Color(hex: "080301")
    static let texte = Color(hex: "FFF7EE")
    static let premier = Color(hex: "FF8A2E")
    static let deuxieme = Color(hex: "FFC24A")
    static let troisieme = Color(hex: "FF6A5A")
    static let jauge = Color(hex: "FFD98A")
    static let atteint = Color(hex: "A6E07E")
    static let arc = Color(hex: "FFE2BC")
    static let arcHalo = Color(hex: "FFA04A")
    static let accentClair = Color(hex: "FFD08A")
    static let accentVif = Color(hex: "FF9340")
    static let accentFonce = Color(hex: "FF6E14")
    static let boutonBas = Color(hex: "F2701F")

    /// Un chiffre porte la couleur de son anneau : du plus bas (dehors) au
    /// moins bas (dedans).
    static func anneau(_ rang: Int) -> Color {
        [premier, deuxieme, troisieme][max(0, min(2, rang))]
    }
}
