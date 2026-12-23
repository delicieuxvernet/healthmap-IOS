import XCTest
@testable import HealthMap

@MainActor
final class ProgresDuJournalTests: XCTestCase {
    private var calendrier: Calendar {
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
        return calendrier
    }

    // Le dimanche du changement d'heure fait partie de la semaine récente.
    private var maintenant: Date {
        calendrier.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 14))!
    }

    private func repas(_ recul: Int, _ creneau: MealJournalService.MealSlot, _ fibres: Double,
                       nom: String = "Pâtes") -> MealJournalService.MealRecord {
        let date = calendrier.date(byAdding: .day, value: -recul, to: maintenant)!
        return .init(id: UUID().uuidString, consumedAt: date, slot: creneau, foods: [nom],
                     macros: .init(calories: 130, proteins: 6.5, fiber: fibres))
    }

    private func comparer(_ repas: [MealJournalService.MealRecord],
                          mesure: SuiviEngineV4.MacroKind = .fiber) -> ProgresDuJournal {
        ProgresDuJournal(repas: repas, mesure: mesure, maintenant: maintenant, calendrier: calendrier)
    }

    func testJournalVideSansMoyenneNiEcart() {
        let bilan = comparer([])
        XCTAssertNil(bilan.recente.moyenne)
        XCTAssertNil(bilan.precedente.moyenne)
        XCTAssertNil(bilan.ecart)
        XCTAssertNil(bilan.variationPrincipale)
        XCTAssertEqual(bilan.recente.jours.count, 7)
        XCTAssertEqual(bilan.precedente.jours.count, 7)
    }

    func testFenetreGlissanteDistingueZeroEtJourVideEtExclutLesRepasPrevus() {
        let futur = MealJournalService.MealRecord(id: "futur", consumedAt: maintenant.addingTimeInterval(60),
                                                 slot: .dinner, foods: [], macros: .init(fiber: 100))
        let bilan = comparer([repas(14, .lunch, 77), repas(13, .lunch, 9), repas(7, .lunch, 6),
                              repas(6, .lunch, 8), repas(0, .lunch, 0), futur, repas(-1, .dinner, 99)])
        XCTAssertEqual(bilan.precedente.jours.map(\.value), [9, nil, nil, nil, nil, nil, 6])
        XCTAssertEqual(bilan.recente.jours.map(\.value), [8, nil, nil, nil, nil, nil, 0])
        XCTAssertEqual(bilan.recente.moyenne, 4)
        XCTAssertEqual(bilan.precedente.moyenne, 7.5)
        XCTAssertEqual(bilan.maximum, 9)
        XCTAssertNil(bilan.ecart)
    }

    func testAdditionneLesAlimentsEtCompteUneFoisLeCreneau() {
        let lignes = [repas(1, .dinner, 2), repas(1, .dinner, 3, nom: "Petits pois")]
        let jour = comparer(lignes).recente
        XCTAssertEqual(jour.nombreRepas, 1)
        XCTAssertEqual(jour.nombreJours, 1)
        XCTAssertEqual(jour.moyenne, 5)
        XCTAssertEqual(jour.aliments(le: lignes[0].consumedAt, calendrier: calendrier), "Pâtes, Petits pois")
        XCTAssertNil(jour.aliments(le: maintenant, calendrier: calendrier))
        XCTAssertEqual(comparer(lignes, mesure: .proteins).recente.moyenne, 13)
        XCTAssertEqual(comparer(lignes, mesure: .calories).recente.moyenne, 260)
    }

    func testExpliqueLaVariationAvecDesJoursNotesEnNombreDifferent() throws {
        var lignes = (0...3).map { repas($0, .lunch, 6) }
        lignes += (7...9).map { repas($0, .lunch, 2) }
        lignes.append(repas(8, .dinner, 3))
        let bilan = comparer(lignes)
        XCTAssertEqual(bilan.ecart, 3)
        let part = try XCTUnwrap(bilan.variationPrincipale)
        XCTAssertEqual(part.creneau, .lunch)
        XCTAssertEqual(part.valeur, 4)
        XCTAssertEqual(bilan.variation(.dinner), -1)
        XCTAssertEqual(MealJournalService.MealSlot.allCases.compactMap { bilan.variation($0) }.reduce(0, +), 3)
    }

    func testBaisseEtStabilite() {
        let lignes = (0...13).map { repas($0, .breakfast, $0 < 7 ? 1 : 3) }
        let bilan = comparer(lignes)
        XCTAssertEqual(bilan.variationPrincipale?.valeur, -2)
        XCTAssertEqual(bilan.variationPrincipale?.creneau, .breakfast)
        XCTAssertNil(comparer(lignes, mesure: .proteins).variationPrincipale)
    }
}
