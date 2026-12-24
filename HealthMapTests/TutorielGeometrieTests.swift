import CoreGraphics
import XCTest
@testable import HealthMap

/// Le tutoriel ne doit jamais laisser un écran sans issue (24 déc. 2026 : la
/// carte visée était passée sous l'écran, tout était voilé et bloqué, et
/// « Passer » se trouvait hors du téléphone).
final class TutorielGeometrieTests: XCTestCase {

    /// iPhone 16 Plus, SE, et un écran bas avec une barre d'onglets haute.
    private let zones = [
        CGRect(x: 0, y: 0, width: 430, height: 764),
        CGRect(x: 0, y: 0, width: 375, height: 573),
        CGRect(x: 0, y: 0, width: 320, height: 430),
    ]

    func testLaBulleResteEntiereQuelleQueSoitLaCible() {
        for zone in zones {
            for hauteur in stride(from: CGFloat(120), through: zone.height - 24, by: 40) {
                for y in stride(from: CGFloat(-900), through: 2400, by: 60) {
                    let cible = CGRect(x: 16, y: y, width: zone.width - 32, height: 260)
                    for cote in [TutorielGeometrie.Cote.dessus, .dessous] {
                        let vue = TutorielGeometrie.cibleVisible(cible, dans: zone)
                        for visee in [cible, vue, nil] {
                            let haut = TutorielGeometrie.hautDeLaBulle(
                                hauteur: hauteur, cible: visee, dans: zone, prefere: cote)
                            XCTAssertGreaterThanOrEqual(haut, zone.minY)
                            XCTAssertLessThanOrEqual(haut + hauteur, zone.maxY)
                        }
                    }
                }
            }
        }
    }

    /// Une bulle plus haute que l'écran (très grands textes) se cale en haut :
    /// « Passer » est dans son en-tête.
    func testUneBulleTropHauteGardePasserALEcran() {
        let zone = zones[1]
        let cible = CGRect(x: 16, y: 300, width: 340, height: 200)
        let haut = TutorielGeometrie.hautDeLaBulle(hauteur: 900, cible: cible, dans: zone, prefere: .dessous)
        XCTAssertEqual(haut, zone.minY + TutorielGeometrie.margeDuBord)
    }

    /// Le cas du 24 décembre : la carte des apports à 1 900 pt du haut.
    func testUneCibleHorsDeLEcranNeVoileEtNeBloqueRien() {
        let zone = zones[0]
        let carte = CGRect(x: 16, y: 1900, width: 398, height: 260)
        XCTAssertNil(TutorielGeometrie.cibleVisible(carte, dans: zone))
        XCTAssertTrue(TutorielGeometrie.bloqueurs(autour: carte, dans: zone).isEmpty)
        // À peine entamée par le bas : pas encore touchable non plus.
        XCTAssertNil(TutorielGeometrie.cibleVisible(carte.offsetBy(dx: 0, dy: -1200), dans: zone))
        XCTAssertNil(TutorielGeometrie.cibleVisible(nil, dans: zone))
    }

    func testUneCibleVisibleEstRogneeALaZoneEtResteTouchable() throws {
        let zone = zones[0]
        let carte = CGRect(x: 16, y: 600, width: 398, height: 260)
        let vue = try XCTUnwrap(TutorielGeometrie.cibleVisible(carte, dans: zone))
        XCTAssertEqual(vue.maxY, zone.maxY)
        let milieu = CGPoint(x: vue.midX, y: vue.midY)
        let bloqueurs = TutorielGeometrie.bloqueurs(autour: vue, dans: zone)
        XCTAssertFalse(bloqueurs.contains { $0.contains(milieu) })
        // Tout le reste de l'écran est bien bloqué.
        XCTAssertTrue(bloqueurs.contains { $0.contains(CGPoint(x: 200, y: 100)) })
    }

    /// La carte de bienvenue voile tout l'écran : elle porte ses deux boutons.
    func testSansTrouToutLEcranEstCouvert() {
        XCTAssertEqual(TutorielGeometrie.bloqueurs(autour: nil, dans: zones[0]), [zones[0]])
    }

    func testLaBulleNeCouvrePasLaCibleQuandLaPlaceExiste() {
        let zone = zones[0]
        let dicter = CGRect(x: 16, y: 420, width: 398, height: 72)
        let dessus = TutorielGeometrie.hautDeLaBulle(hauteur: 190, cible: dicter, dans: zone, prefere: .dessus)
        XCTAssertLessThan(dessus + 190, dicter.minY)
        // Tout en haut de la page, elle passe dessous.
        let enHaut = CGRect(x: 16, y: 60, width: 398, height: 72)
        let dessous = TutorielGeometrie.hautDeLaBulle(hauteur: 190, cible: enHaut, dans: zone, prefere: .dessus)
        XCTAssertGreaterThan(dessous, enHaut.maxY)
    }

    /// Les personnes déjà bloquées à l'étape 5 sont libérées au lancement.
    func testLaRepriseNeRejoueJamaisLEtapeDeLaCarte() {
        XCTAssertEqual(TutorielService.reprise(depuis: .valeur), .suite)
        XCTAssertEqual(TutorielService.reprise(depuis: .verifier), .bouton)
        XCTAssertEqual(TutorielService.reprise(depuis: .dicter), .bouton)
        XCTAssertEqual(TutorielService.reprise(depuis: .bienvenue), .bienvenue)
        XCTAssertEqual(TutorielService.reprise(depuis: .bouton), .bouton)
        XCTAssertEqual(TutorielService.reprise(depuis: .suite), .suite)
    }
}
