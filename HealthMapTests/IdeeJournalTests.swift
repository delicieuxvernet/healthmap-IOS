import XCTest
@testable import HealthMap

@MainActor
final class IdeeJournalTests: XCTestCase {
    func testLaSuggestionSuitLeJournalLeProfilEtLeCreneau() throws {
        let journal = MealJournalViewModel()
        journal.selectedDay = maintenant
        XCTAssertEqual(journal.ideePourLeRepas(.dinner, profil: .inconnu, courses: [:])?.plat, .pates)
        journal.fortnight = [try repas("Lentilles", ilYA: 2)]
        XCTAssertEqual(journal.ideePourLeRepas(.dinner, profil: .inconnu, courses: [:])?.plat, .lentilles)
        XCTAssertEqual(journal.ideePourLeRepas(.dinner, profil: .inconnu, courses: ["pates": 1])?.plat, .pates)
        XCTAssertNil(journal.ideePourLeRepas(.dinner, profil: .init(allergies: ["milk"]), courses: ["pates": 1]))
        XCTAssertEqual(journal.ideePourLeRepas(.breakfast, profil: .inconnu, courses: [:])?.plat, .bol)
        journal.selectedDay = maintenant.addingTimeInterval(-4 * 86_400)
        XCTAssertEqual(journal.ideePourLeRepas(.dinner, profil: .inconnu, courses: [:])?.jours, 0)
    }

    private let maintenant = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendrier: Calendar {
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = .gmt
        return calendrier
    }

    private func repas(_ nom: String, ilYA jours: Int) throws -> MealJournalService.MealRecord {
        let objet: [String: Any] = ["name_fr": nom, "macros": ["calories": 120]]
        let data = try JSONSerialization.data(withJSONObject: objet)
        let aliment = try JSONDecoder().decode(MealJournalService.FoodEntry.self, from: data)
        let date = try XCTUnwrap(calendrier.date(byAdding: .day, value: -jours, to: maintenant))
        return MealJournalService.MealRecord(id: UUID().uuidString, consumedAt: date,
                                             slot: .dinner, items: [aliment], macros: .init())
    }

    private func idee(_ slot: MealJournalService.MealSlot, profil: ProfilAlimentaire = .inconnu,
                      courses: [String: Int] = [:], repas: [MealJournalService.MealRecord] = []) -> IdeeJournal? {
        IdeeJournal.choisir(creneau: slot, profil: profil, courses: courses,
                            repas: repas, maintenant: maintenant, calendrier: calendrier)
    }

    func testSansHistoriqueSelonLeCreneau() {
        XCTAssertEqual(idee(.breakfast)?.plat, .bol)
        XCTAssertEqual(idee(.lunch)?.plat, .lentilles)
        XCTAssertEqual(idee(.snack)?.plat, .kiwi)
        XCTAssertEqual(idee(.dinner)?.plat, .pates)
        XCTAssertEqual(idee(.dinner)?.jours, 0)
        XCTAssertEqual(idee(.dinner)?.dansLesCourses, false)
    }

    func testLesCoursesOriententLeChoixSansInventerDeRepas() {
        let recommandation = idee(.lunch, courses: ["pates": 2])
        XCTAssertEqual(recommandation?.plat, .pates)
        XCTAssertEqual(recommandation?.dansLesCourses, true)
        XCTAssertEqual(recommandation?.jours, 0)
        XCTAssertEqual(idee(.lunch, courses: ["pates": 0])?.plat, .lentilles)
    }

    func testChaqueJourCompteUneFoisSurLesQuatorzeJoursPrecedents() throws {
        let historique = try [repas("Lentilles", ilYA: 1), repas("Lentilles cuites", ilYA: 1),
                              repas("Salade de lentilles", ilYA: 14), repas("Lentilles", ilYA: 15),
                              repas("Lentilles", ilYA: 0), repas("PÂTES", ilYA: 5)]
        let suggestion = idee(.dinner, repas: historique)
        XCTAssertEqual(suggestion?.plat, .lentilles)
        XCTAssertEqual(suggestion?.jours, 2)
        XCTAssertEqual(idee(.lunch, repas: [try repas("PÂTES", ilYA: 2)])?.plat, .pates)
    }

    func testLesRestrictionsPrimentSurLesPreferences() {
        for regime in ["vegan", "sans_gluten"] {
            let profil = ProfilAlimentaire(regime: regime)
            XCTAssertEqual(idee(.dinner, profil: profil, courses: ["pates": 3])?.plat, .lentilles)
            XCTAssertEqual(idee(.breakfast, profil: profil)?.plat, .kiwi)
        }
        for slot in MealJournalService.MealSlot.allCases {
            XCTAssertNil(idee(slot, profil: .init(allergies: ["milk"])))
            XCTAssertNil(idee(slot, profil: .init(regime: "autre")))
        }
    }
}
