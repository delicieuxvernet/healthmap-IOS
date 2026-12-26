import XCTest
@testable import HealthMap

/// Le Journal de la 2.2.0 : la liste « Tes repas », l'ajout qui s'affiche tout
/// de suite, les gestes appliqués à l'écran avant d'être enregistrés.
final class Journal220Tests: XCTestCase {

    private typealias Aliment = MealJournalService.FoodEntry
    private typealias Repas = MealJournalService.MealRecord

    private func aliment(_ nom: String, kcal: Int, grammes: Double? = 100, fer: Int? = nil) -> Aliment {
        Aliment(
            name: nom,
            portionG: grammes,
            macros: MealJournalService.MealMacros(calories: kcal, proteins: 10, carbs: 20, fats: 5, fiber: 2),
            micros: fer.map { [MealJournalService.MicroPct(id: "iron", pctRDA: $0)] }
        )
    }

    private func repas(_ id: String, _ slot: MealJournalService.MealSlot, _ aliments: [Aliment]) -> Repas {
        let totaux = MealJournalService.aggregatesFromItems(aliments)
        return Repas(id: id, consumedAt: Date(), slot: slot, items: aliments,
                     macros: totaux.macros, micros: totaux.micros)
    }

    // MARK: Tes repas

    func testUneLigneParMomentDansLOrdreDeLaJournee() {
        let lignes = RepasDuCreneau.lignes([
            repas("c", .dinner, [aliment("Soupe", kcal: 180)]),
            repas("a", .breakfast, [aliment("Pain", kcal: 250)]),
            repas("b", .breakfast, [aliment("Café", kcal: 5)]),
        ])
        XCTAssertEqual(lignes.map(\.slot), [.breakfast, .dinner])
        XCTAssertEqual(lignes.first?.kcal, 255)
        XCTAssertEqual(lignes.first?.nom, "Pain, Café")
        XCTAssertEqual(lignes.first?.saisies.map(\.id), ["a", "b"])
    }

    func testUnRepasSansNomPrendCeluiDeSonMoment() {
        let lignes = RepasDuCreneau.lignes([repas("a", .lunch, [])])
        XCTAssertEqual(lignes.first?.nom, "Déjeuner")
    }

    func testUneJourneeVideNaAucuneLigne() {
        XCTAssertTrue(RepasDuCreneau.lignes([]).isEmpty)
    }

    // MARK: L'ajout visible tout de suite

    func testUnAlimentSeulGardeSesPropresChiffres() {
        let banane = aliment("Banane", kcal: 107, grammes: 120, fer: 4)
        let quand = Date(timeIntervalSince1970: 1_800_000_000)
        let provisoire = MealJournalViewModel.provisoire([banane], slot: .snack, quand: quand)
        XCTAssertTrue(provisoire.id.hasPrefix(MealJournalViewModel.prefixeProvisoire))
        XCTAssertEqual(provisoire.macros, banane.macros)
        XCTAssertEqual(provisoire.micros, banane.micros)
        XCTAssertEqual(provisoire.consumedAt, quand)
        XCTAssertEqual(provisoire.slot, .snack)
    }

    func testPlusieursAlimentsFontUnSeulRepasAuxTotauxDeLEnregistrement() {
        let aliments = [aliment("Riz", kcal: 200, fer: 5), aliment("Lentilles", kcal: 150, fer: 30)]
        let provisoire = MealJournalViewModel.provisoire(aliments, slot: .lunch, quand: Date())
        let attendus = MealJournalService.aggregatesFromItems(aliments)
        XCTAssertEqual(provisoire.items.count, 2)
        XCTAssertEqual(provisoire.macros, attendus.macros)
        XCTAssertEqual(provisoire.micros, attendus.micros)
    }

    // MARK: Retirer, corriger une quantité

    func testRetirerUnAlimentRefaitLesTotaux() {
        let base = repas("r", .lunch, [aliment("Riz", kcal: 200), aliment("Poulet", kcal: 220)])
        let reste = MealJournalViewModel.sans(MealJournalRow(record: base, itemIndex: 0))
        XCTAssertEqual(reste?.id, "r")
        XCTAssertEqual(reste?.foods, ["Poulet"])
        XCTAssertEqual(reste?.macros.calories, 220)
    }

    func testRetirerLeDernierAlimentRetireLeRepas() {
        let base = repas("r", .lunch, [aliment("Riz", kcal: 200)])
        XCTAssertNil(MealJournalViewModel.sans(MealJournalRow(record: base, itemIndex: 0)))
        XCTAssertNil(MealJournalViewModel.sans(MealJournalRow(record: base, itemIndex: nil)))
    }

    func testDoublerUneQuantiteDoubleSesCalories() {
        let base = repas("r", .lunch, [aliment("Riz", kcal: 200), aliment("Poulet", kcal: 220)])
        let double = MealJournalViewModel.avec(MealJournalRow(record: base, itemIndex: 0), grammes: 200)
        XCTAssertEqual(double?.items.first?.portionG, 200)
        XCTAssertEqual(double?.macros.calories, 620)
    }

    func testSansPortionDeBaseLaQuantiteNeSInventePas() {
        let base = repas("r", .lunch, [aliment("Riz", kcal: 200, grammes: nil)])
        XCTAssertNil(MealJournalViewModel.avec(MealJournalRow(record: base, itemIndex: 0), grammes: 150))
    }
}
