import XCTest
@testable import HealthMap

final class GuideMarquesTests: XCTestCase {
    func testComparaisonMemeReferenceEtArrondiAuCentime() throws {
        let p = try XCTUnwrap(GuideMarques.reperes.first { $0.id == GuideMarques.magnesium })
        let formats = GuideMarques.formats(p)
        XCTAssertEqual(formats.map(\.nombre), [60, 180])
        XCTAssertEqual(formats.map(\.pourCent), [1983, 1661])
        let petit = try XCTUnwrap(formats.first)
        let grand = try XCTUnwrap(formats.last)
        XCTAssertEqual(petit.centimes * 3 - grand.centimes, 580)
        for autre in SupplementEngine.catalog where autre.id != p.id {
            XCTAssertTrue(GuideMarques.formats(autre).isEmpty)
        }
    }

    func testLiensDirectsSansParametres() throws {
        XCTAssertEqual(GuideMarques.reperes.count, 3)
        XCTAssertEqual(Set(SupplementEngine.catalog.map(\.id)).count, SupplementEngine.catalog.count)
        for produit in SupplementEngine.catalog {
            let url = try XCTUnwrap(GuideMarques.lien(produit))
            XCTAssertNil(url.query)
            XCTAssertNil(url.fragment)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertFalse(url.path.hasPrefix("/en/"))
            XCTAssertFalse(GuideMarques.forme(produit).isEmpty)
        }
    }

    func testSelectionIsoleeParCompte() {
        for prefixe in ["healthmap_favoris_marques_", "healthmap_rituel_perso_", "healthmap_plan_repas_"] {
            XCTAssertTrue(DonneesParCompte.estRangeeParCompte(prefixe + UUID().uuidString))
            XCTAssertFalse(DonneesParCompte.estRangeeParCompte(prefixe + "anonymous"))
        }
    }
}
