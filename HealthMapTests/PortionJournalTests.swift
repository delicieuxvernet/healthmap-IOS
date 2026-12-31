import XCTest
@testable import HealthMap

final class PortionJournalTests: XCTestCase {
    func testLeClavierAccepteLesDeuxSeparateursSansGonflerLaPortion() {
        XCTAssertEqual(PortionJournal.grammes("1,2"), 1.2)
        XCTAssertEqual(PortionJournal.grammes("2.4"), 2.4)
        XCTAssertEqual(PortionJournal.grammes("1500"), 1500)
        for valeur in ["0", "", "-40", "1500,1", "25 g", "1.22", "2,3.4", "1e2"] {
            XCTAssertNil(PortionJournal.grammes(valeur))
        }
    }

    func testPhotoDePlatUniquementSiLeLibelleCorrespond() {
        XCTAssertNil(PhotoPortion.nom(pour: "Pâtes crues à la tomate"))
        XCTAssertNil(PhotoPortion.nom(pour: "Farine de lentilles"))
        XCTAssertEqual(PhotoPortion.nom(pour: "Pâtes aux petits pois"), "JournalPates")
        XCTAssertEqual(PhotoPortion.nom(pour: "Salade de lentilles et poivrons"), "PlanLentillesPoivron")
    }
}
