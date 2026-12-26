import AVFoundation
import SwiftUI
import XCTest
@testable import HealthMap

/// Le film de fin de questionnaire.
///
/// Le moteur Swift est un portage : `Fixtures/film-moteur.json` porte les
/// valeurs du moteur de référence (`kiwio-motion-3d/aube/moteur.js`) pour seize
/// films qui couvrent tous les raccords, image par image. Une valeur qui bouge
/// ici sans avoir bougé là-bas est une erreur de portage.
///
/// Régénérer : `node recit/fixture.mjs <ce fichier>` dans le dossier de référence.
final class FilmMoteurTests: XCTestCase {

    private struct Reference: Decodable {
        struct Texte: Decodable { let y: Double; let c: String; let l: [String]; let v: [Double] }
        struct Chapitre: Decodable { let nom: String; let v: [Double] }
        struct Film: Decodable {
            let film: FilmBilan
            let duree: Double
            let textes: [Texte]
            let chapitres: [Chapitre]
            let bouton: Double
            let etats: [[Double]]
        }
        let films: [Film]
    }

    private func reference() throws -> Reference {
        let bundle = Bundle(for: FilmMoteurTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "film-moteur", withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: "film-moteur", withExtension: "json"))
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    /// Les valeurs d'une image, nommées, dans l'ordre de la référence.
    private func vecteur(_ moteur: FilmMoteur, _ t: Double) -> [(nom: String, v: Double)] {
        let e = moteur.etat(a: t), c = FilmCadre(e), noms = FilmMoteur.filmes.keys.sorted()
        var L: [(nom: String, v: Double)] = [("t", t)]
        func pose(_ nom: String, _ valeurs: [Double]) { for (i, v) in valeurs.enumerated() { L.append(("\(nom)[\(i)]", v)) } }
        pose("camera", [e.vue.s, e.vue.x, e.vue.y, e.vue.rx, e.vue.ry, e.vue.rz])
        pose("cadre", [c.echelle] + c.inverse)
        pose("horizon", [e.horizon.x, e.horizon.y, e.horizon.z, e.horizon.w])
        pose("soleil", [e.soleil.x, e.soleil.y, e.soleil.z, e.soleil.w])
        pose("etendue, nuit, voile, bas", [e.etendue, e.nuit, e.voile, e.bas])
        pose("nombre d'anneaux", [Double(e.anneaux.count)])
        for a in e.anneaux {
            pose("anneau", [a.x, a.y, a.rayon, a.epaisseur, a.rotation, a.part, a.eclat, a.piste, a.teinte.x, a.teinte.y, a.teinte.z])
        }
        pose("nombre de clips", [Double(e.clips.count)])
        for k in e.clips {
            pose("clip \(k.nom)", [Double(noms.firstIndex(of: k.nom) ?? -1), k.u, k.op])
            pose("iris", k.iris.map { [1, $0.x, $0.y, $0.rayon] } ?? [0, 0, 0, 0])
        }
        pose("jauge", e.jauge.map { [1, $0.x, $0.y, Double($0.pct), $0.op, $0.vert] } ?? [0])
        pose("nombre de colonnes", [Double(e.colonnes.count)])
        for k in e.colonnes { pose("colonne", [Double(k.i), Double(k.pct), k.op, k.monte, k.z]) }
        pose("centre", e.centre.map { [1, Double($0.rang), Double($0.pct), $0.op, $0.petit ? 1 : 0] } ?? [0])
        pose("mois", e.mois.map { [1] + $0 } ?? [0])
        return L
    }

    func testLeMoteurSuitLaReference() throws {
        XCTAssertFalse(FilmRessources.reperes.isEmpty, "film-reperes.json manque dans l'app")
        var ecarts: [String] = []
        for (n, r) in try reference().films.enumerated() {
            let moteur = FilmMoteur(r.film, reperes: FilmRessources.reperes)
            XCTAssertEqual(moteur.duree, r.duree, accuracy: 1e-3)
            for attendu in r.etats {
                let lu = vecteur(moteur, attendu[0]), plan = moteur.plans.last { attendu[0] >= $0.t0 }?.v ?? "?"
                if let i = zip(lu, attendu).enumerated().first(where: { abs($0.element.0.v - $0.element.1) > max(3e-4, 2e-4 * abs($0.element.1)) })?.offset {
                    ecarts.append("film \(n), \(plan) à \(attendu[0]) s : \(lu[i].nom) = \(lu[i].v), attendu \(attendu[i])")
                } else if lu.count != attendu.count {
                    ecarts.append("film \(n), \(plan) à \(attendu[0]) s : \(lu.count) valeurs, attendu \(attendu.count)")
                }
            }
        }
        XCTAssertTrue(ecarts.isEmpty, "\(ecarts.count) images s'écartent :\n" + ecarts.prefix(40).joined(separator: "\n"))
    }

    func testLesTextesSuiventLaReference() throws {
        for (n, r) in try reference().films.enumerated() {
            let textes = FilmTextes(FilmMoteur(r.film, reperes: [:]))
            XCTAssertEqual(textes.blocs.count, r.textes.count, "film \(n)")
            for (lu, attendu) in zip(textes.blocs, r.textes) {
                XCTAssertEqual(lu.y, attendu.y)
                XCTAssertEqual(lu.taille.rawValue, attendu.c)
                XCTAssertEqual(lu.lignes.map { $0.map { ($0.accent ? "*" : "") + $0.texte }.joined(separator: " ") }, attendu.l)
                for (a, b) in zip([lu.entree, lu.sortie, lu.pas, lu.question ? 1 : 0], attendu.v) { XCTAssertEqual(a, b, accuracy: 1e-3) }
            }
            XCTAssertEqual(textes.chapitres.map(\.nom), r.chapitres.map(\.nom))
            XCTAssertEqual(textes.boutonEntree, r.bouton, accuracy: 1e-3)
        }
    }

    func testCeQueLeServeurEnvoieSeJoue() throws {
        for r in try reference().films {
            XCTAssertTrue(r.film.estJouable)
            XCTAssertFalse(r.film.scenes.contains { $0.enClair.contains("*") }, "Une étoile d'accent lue par VoiceOver")
        }
        let plusRecent = Data(#"{"version": 2, "scenes": []}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(FilmBilan.self, from: plusRecent).estJouable)
    }

    /// Une animation que cette version n'a pas se joue sur l'horizon.
    func testUnClipAbsentNeCassePasLeFilm() throws {
        let film = try XCTUnwrap(try reference().films.first).film
        let moteur = FilmMoteur(film, reperes: [:], clips: [])
        XCTAssertFalse(moteur.plans.contains { $0.film != nil })
        XCTAssertEqual(moteur.scenes.count, film.scenes.count)
        for i in stride(from: 0, to: moteur.duree, by: 0.25) { XCTAssertTrue(moteur.etat(a: i).clips.isEmpty) }
    }

    /// Des clips peuvent manquer : leur scène se joue alors sur un plan dessiné
    /// (`Accueil220FilmTests` joue chaque parcours avec les seuls clips
    /// présents). Ceux que rien ne remplace à l'identique, eux, sont exigés.
    func testLesClipsEtLaPoliceSontDansLApp() {
        XCTAssertTrue(FilmRessources.policeChargee)
        XCTAssertNotNil(UIFont(name: "Outfit-Regular", size: 12))
        XCTAssertNotNil(UIFont(name: "Outfit-Medium", size: 12))
        let socle: Set<String> = ["coureuse", "goutte", "vaisseau", "telephone", "droplet", "egg", "kiwi"]
        XCTAssertEqual(socle.subtracting(FilmRessources.clips), [], "Des clips déjà livrés ont disparu")
    }

    /// Tant que le film joue, ni l'écran d'attente ni le récap ne s'ouvrent.
    @MainActor
    func testLaSuiteAttendLaFinDuFilm() async throws {
        let vm = DashboardViewModel()
        vm.questionnaireOuvert = true
        vm.filmCommence()
        XCTAssertTrue(vm.gateContournee)
        vm.filmTermine()
        XCTAssertFalse(vm.questionnaireOuvert)
        XCTAssertTrue(vm.gateContournee, "L'attente ne s'ouvre qu'une fois les écrans sortis")
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(vm.gateContournee)
    }

    /// Le pourcentage sous la jauge se voit en entier, même sur le plus petit écran.
    func testLeChiffreDeLaJaugeResteALEcran() throws {
        let toile = FilmToile(ecran: CGSize(width: 375, height: 667))
        for essai in try reference().films {
            let moteur = FilmMoteur(essai.film, reperes: FilmRessources.reperes, clips: FilmRessources.clips)
            for t in stride(from: 0, to: moteur.duree, by: 0.25) {
                let etat = moteur.etat(a: t)
                let cadre = toile.cadre(etat, moteur, t)
                XCTAssertLessThanOrEqual(abs(cadre.vue.y - etat.vue.y) * FilmToile.large, toile.manque / 2 + 0.01)
                guard let j = etat.jauge, j.op > 0.99 else { continue }
                XCTAssertLessThanOrEqual(FilmToile.basDuChiffre(j, cadre), FilmToile.haut - toile.manque / 2, "à \(t) s")
            }
        }
    }

    // MARK: - Aperçus : la seule preuve visuelle sans appareil

    /// Des images entières du film, telles que l'app les compose (clips,
    /// lumière, textes, contrôles), en planches dans `build/apercus-widgets/`,
    /// que la CI publie déjà.
    @MainActor
    func testLeFilmSeRendEnImages() throws {
        let ciel = try XCTUnwrap(FilmCielMoteur.partage, "Le ciel ne se compile pas")
        let dossier = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/apercus-widgets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let films = try reference().films
        let essais: [(nom: String, film: Int, ecran: CGSize, haut: Double)] = [
            ("film-0", 0, CGSize(width: 393, height: 852), 59), ("film-1", 1, CGSize(width: 393, height: 852), 59),
            ("film-2", 2, CGSize(width: 393, height: 852), 59), ("film-se", 0, CGSize(width: 375, height: 667), 0),
        ]
        for essai in essais where essai.film < films.count {
            let moteur = FilmMoteur(films[essai.film].film, reperes: FilmRessources.reperes, clips: FilmRessources.clips)
            let textes = FilmTextes(moteur), mesures = FilmMesure.ajustements(textes), toile = FilmToile(ecran: essai.ecran)
            let instants = moteur.scenes.flatMap { [$0.t + $0.scene.d * 0.30, $0.t + $0.scene.d * 0.85] }
            var images: [UIImage] = []
            for t in instants {
                let etat = moteur.etat(a: t), cadre = toile.cadre(etat, moteur, t)
                let taille = CGSize(width: toile.largeur.rounded(), height: toile.hauteur.rounded())
                let lumiere = try XCTUnwrap(ciel.image(FilmCielMoteur.reglages(etat, cadre, taille: taille, largeur: taille.width, instant: t), taille: taille))
                let vue = ZStack {
                    FilmImage(moteur: moteur, textes: textes, mesures: mesures, etat: etat, t: t, toile: toile, calme: false) { clip in
                        if let image = self.image(du: clip) { Image(uiImage: image).resizable() } else { Color.gray }
                    } ciel: { _ in
                        Image(decorative: lumiere, scale: 1).resizable()
                    }
                    FilmControles(scenes: moteur.scenes, fin: textes.boutonEntree, bouton: "Voir mon bilan", t: t, toile: toile, haut: essai.haut, calme: false) { _ in }
                }
                .frame(width: essai.ecran.width, height: essai.ecran.height)
                .clipped()
                let rendu = ImageRenderer(content: vue)
                rendu.scale = 1
                images.append(try XCTUnwrap(rendu.uiImage))
            }
            try planche(images, colonnes: 8).pngData()?.write(to: dossier.appendingPathComponent("\(essai.nom).png"))
        }
    }

    private func image(du clip: FilmClip) -> UIImage? {
        guard let url = FilmRessources.url(duClip: clip.nom) else { return nil }
        let element = AVURLAsset(url: url), lecteur = AVAssetImageGenerator(asset: element)
        lecteur.requestedTimeToleranceBefore = .zero
        lecteur.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        lecteur.maximumSize = CGSize(width: 393, height: 852)
        // Après la fin du clip, sa dernière image reste : le film fait pareil.
        for recul in [0, 0.1, 0.3, 0.6, 1.2, 2.4] {
            if let image = try? lecteur.copyCGImage(at: CMTime(seconds: max(0, clip.u - recul), preferredTimescale: 600), actualTime: nil) { return UIImage(cgImage: image) }
        }
        return nil
    }

    private func planche(_ images: [UIImage], colonnes: Int) -> UIImage {
        let l = 230.0, h = l * images[0].size.height / images[0].size.width, lignes = (images.count + colonnes - 1) / colonnes
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: Double(colonnes) * (l + 4), height: Double(lignes) * (h + 4)), format: format).image { _ in
            for (i, image) in images.enumerated() {
                image.draw(in: CGRect(x: Double(i % colonnes) * (l + 4), y: Double(i / colonnes) * (h + 4), width: l, height: h))
            }
        }
    }
}
