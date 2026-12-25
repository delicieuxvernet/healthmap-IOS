import Foundation

// MARK: - Les textes du film : quand chaque bloc entre et sort, et où
//
// Porté depuis `textes()` du moteur de référence, comparé à lui dans
// `FilmMoteurTests`. Les hauteurs sont dans le repère de la maquette
// (1080 × 2340), depuis le haut.

struct FilmMot: Equatable { let texte: String; let accent: Bool }

struct FilmBloc: Equatable {
    enum Taille: String { case grand = "L", moyen = "M", petit = "XS" }

    let y: Double
    let taille: Taille
    let lignes: [[FilmMot]]
    let entree: Double
    let sortie: Double
    /// Le temps entre deux mots.
    let pas: Double
    /// La question s'efface un peu quand la réponse arrive, sans quitter l'écran.
    let question: Bool
}

struct FilmChapitre: Equatable { let nom: String; let apport: String?; let entree: Double; let sortie: Double }

struct FilmTextes {
    let blocs: [FilmBloc]
    let chapitres: [FilmChapitre]
    let bouton: String
    let boutonEntree: Double

    init(_ moteur: FilmMoteur) {
        let S = moteur.scenes
        var blocs: [FilmBloc] = [], chapitres: [FilmChapitre] = []
        func pose(_ y: Double, _ taille: FilmBloc.Taille, _ texte: String, _ e: Double, _ s: Double, pas: Double? = nil, question: Bool = false) {
            blocs.append(FilmBloc(y: y, taille: taille, lignes: Self.mots(texte), entree: e, sortie: s,
                                  pas: pas ?? (taille == .petit ? 0.02 : 0.055), question: question))
        }
        for (i, x) in S.enumerated() {
            let s = x.scene, avant = i > 0 ? S[i - 1].scene : nil, e = x.t, f = x.fin, derniere = i == S.count - 1
            if let nom = s.chapitre, nom != avant?.chapitre {
                var j = i
                while j + 1 < S.count, S[j + 1].scene.chapitre == nom { j += 1 }
                chapitres.append(FilmChapitre(nom: nom, apport: s.apport, entree: e + 0.3, sortie: S[j].fin + 0.05))
            }
            if derniere, moteur.reste {
                pose(380, .grand, s.phrase[0], e + 0.45, e + 2.45)
                pose(420, .grand, s.phrase.dropFirst().joined(separator: "\n").replacingOccurrences(of: "C’est dans", with: "C’est dans\n"), e + 2.6, 999)
                continue
            }
            guard let question = s.question else {
                let zoom = s.visuel == "zoom"
                var texte = s.phrase.joined(separator: "\n")
                if zoom, s.phrase.count == 1 {
                    texte = Self.remplacer(Self.remplacer(s.phrase[0], " : ", " :\n"), ", ", ",\n")
                } else if derniere, s.phrase.count > 1, s.phrase[1].utf16.count > 18 {
                    texte = s.phrase[0] + "\npar *ton prochain\nrepas* ?"
                }
                pose(zoom ? 336 : 400, zoom ? .moyen : .grand, texte, e + (i > 0 ? 0.1 : 0.25), derniere ? 999 : f + 0.05)
                continue
            }
            let neuve = question != avant?.question
            if neuve {
                var j = i
                while j + 1 < S.count, S[j + 1].scene.question == question { j += 1 }
                pose(336, .moyen, question, e + 0.1, S[j].fin + 0.05, question: true)
            }
            let r = e + (neuve ? 0.62 : 0.06)
            let nombre = s.phrase.joined(separator: " ").components(separatedBy: " ").count
            pose(440, .moyen, s.phrase.joined(separator: "\n"), r, f + 0.05, pas: fBorne((f - r - 1.1) / Double(nombre), 0.05, 0.15))
            if let petit = s.petit { pose(2190, .petit, petit, r + 0.4, f + 0.05) }
        }
        self.blocs = blocs
        self.chapitres = chapitres
        bouton = S[S.count - 1].scene.bouton ?? ""
        boutonEntree = S[S.count - 1].t + (moteur.reste ? 2.3 : 0.1) + 0.55
    }

    /// Une seule fois, comme `String.replace` du moteur de référence.
    private static func remplacer(_ texte: String, _ quoi: String, _ par: String) -> String {
        guard let place = texte.range(of: quoi) else { return texte }
        return texte.replacingCharacters(in: place, with: par)
    }

    /// « *deux mots* » : l'accent court d'une étoile à l'autre.
    static func mots(_ texte: String) -> [[FilmMot]] {
        var accent = false
        return texte.components(separatedBy: "\n").map { ligne in
            ligne.components(separatedBy: " ").filter { !$0.isEmpty }.map { brut in
                var mot = brut, a = accent
                if mot.hasPrefix("*") { a = true; accent = true; mot.removeFirst() }
                let ponctuation = mot.last.map { ".,?!".contains($0) } ?? false ? String(mot.removeLast()) : ""
                if mot.hasSuffix("*") { mot.removeLast(); accent = false }
                return FilmMot(texte: mot + ponctuation, accent: a)
            }
        }
    }
}
