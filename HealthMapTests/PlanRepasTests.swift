import XCTest
@testable import HealthMap

@MainActor
final class PlanRepasTests: XCTestCase {
    private let jour = Date(timeIntervalSince1970: 1_800_000_000)

    private func repas(_ nom: String, jours: Int) throws -> MealJournalService.MealRecord {
        let data = try JSONSerialization.data(withJSONObject: ["name_fr": nom, "macros": ["calories": 100]])
        let aliment = try JSONDecoder().decode(MealJournalService.FoodEntry.self, from: data)
        let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -jours, to: jour))
        return .init(id: UUID().uuidString, consumedAt: date, slot: .lunch, items: [aliment], macros: .init())
    }

    private func propositions(_ profil: UserProfile = UserProfile()) -> [IdeeJournal] {
        PlanRepas.idees(profil: profil, repas: [], maintenant: jour)
    }

    func testLeClassementTientCompteDesJoursDistinctsEtDuPanier() throws {
        let repasNotes = try [repas("Pâtes", jours: 2), repas("Penne", jours: 2),
                              repas("Pâtes", jours: 0), repas("Pâtes", jours: 15),
                              repas("Muesli", jours: 4), repas("Muesli", jours: 14)]
        var profil = UserProfile()
        profil.groceries = ["lentilles": 1]
        let liste = PlanRepas.idees(profil: profil, repas: repasNotes, maintenant: jour)
        XCTAssertEqual(liste.map(\.plat), [.lentilles, .bol, .pates, .kiwi])
        XCTAssertEqual(liste.map(\.jours), [0, 2, 1, 0])
        let premiere = try XCTUnwrap(liste.first)
        XCTAssertTrue(premiere.dansLesCourses)
        XCTAssertFalse(premiere.explicationPlan.contains("noté"))
    }

    func testChoixPuisRetraitEtRotationSansOublierLeDernierPlat() throws {
        let liste = propositions()
        let premier = try XCTUnwrap(liste.first)
        let dernier = try XCTUnwrap(liste.last)
        XCTAssertEqual(PlanRepas.priorite(liste, choix: dernier.id, apercu: premier.id), dernier)
        XCTAssertEqual(PlanRepas.priorite(liste, choix: "", apercu: premier.id), premier)
        XCTAssertEqual(PlanRepas.suivante(apres: dernier, dans: liste), premier)
        XCTAssertNil(PlanRepas.suivante(apres: dernier, dans: [dernier]))
    }

    func testUnAncienChoixNeContournePasLesRestrictions() {
        var profil = UserProfile()
        profil.groceries = ["pates": 8, "flocons_avoine": 4]
        for regime in ["vegan", "sans_gluten"] {
            profil.dietType = regime
            let valides = propositions(profil)
            XCTAssertEqual(valides.map(\.plat), [.lentilles, .kiwi])
            XCTAssertEqual(PlanRepas.priorite(valides, choix: "JournalPates", apercu: "JournalMuesli")?.plat, .lentilles)
        }
        profil.dietType = "autre"
        XCTAssertTrue(propositions(profil).isEmpty)
        profil.dietType = "omnivore"
        profil.allergies = ["milk"]
        XCTAssertTrue(propositions(profil).isEmpty)
    }

    func testLePlanEtLeJournalGardentLeurPropreRecette() throws {
        let lentilles = try XCTUnwrap(propositions().first { $0.plat == .lentilles })
        XCTAssertEqual(lentilles.imagePlan, "PlanLentillesPoivron")
        XCTAssertTrue(lentilles.recettePlan.contains("poivron"))
        XCTAssertEqual(lentilles.plat.rawValue, "JournalLentilles")
        XCTAssertTrue(lentilles.plat.composition.contains("radis"))
    }

    func testLaSelectionEstLocaleEtIsoleeParCompte() {
        let a = PlanRepas.cle(compte: UUID().uuidString)
        let b = PlanRepas.cle(compte: UUID().uuidString)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(DonneesParCompte.estRangeeParCompte(a))
        XCTAssertFalse(DonneesParCompte.estRangeeParCompte(PlanRepas.cle(compte: "")))
    }
}
