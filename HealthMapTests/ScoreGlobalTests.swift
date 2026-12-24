import XCTest
@testable import HealthMap

/// Le score global dit la part des besoins couverte par l'assiette — plus un
/// total de points où le sport, le poids et le stress pesaient plus que les repas.
final class ScoreGlobalTests: XCTestCase {

    private func couvertures(_ valeur: Int, _ exceptions: [NutrientID: Int] = [:]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: NutrientID.allCases.map { ($0.rawValue, exceptions[$0] ?? valeur) })
    }

    private func score(_ profil: UserProfile) throws -> Int {
        let resultat = try XCTUnwrap(EstimateurApports.partage?.estimer(ProfilEstimation(profile: profil), journees: []))
        let dix = resultat.apports.filter { NutrientID(rawValue: $0.key) != nil }
        return try XCTUnwrap(ScoreGlobal.valeur(couvertures: dix.mapValues { LectureEstimation.couverture($0) },
                                                statuts: dix.mapValues(\.statut)))
    }

    private var thomas: UserProfile {
        var p = UserProfile.empty
        p.completed = true
        p.age = "28"; p.gender = .homme; p.height = "180"; p.weight = "75"
        p.strengthTraining = "regular"; p.dietType = "omnivore"
        p.stressLevel = "relaxed"; p.wakeFeeling = "great"; p.sleepHours = "7.5"; p.screenBeforeBed = "short"
        p.caffeineIntake = "light"; p.waterIntake = "2.25"; p.alcohol = "rarely"; p.mealsPerDay = "3"
        p.groceries = Dictionary(uniqueKeysWithValues: [
            "saumon", "sardines", "escalopes_poulet", "boeuf", "oeufs", "riz_blanc", "pates", "brocoli",
            "epinards", "tomates", "courgettes", "amandes", "noix", "pois_chiches", "fromage_blanc", "yaourt_nature",
        ].map { ($0, 3) })
        return p
    }

    // MARK: - La moyenne

    func testLeScoreEstLaMoyenneDesDixApports() {
        XCTAssertEqual(ScoreGlobal.valeur(couvertures: couvertures(60)), 60)
        XCTAssertEqual(ScoreGlobal.valeur(couvertures: couvertures(100, [.vitD: 10])), 91)
    }

    func testUnApportManquantNeDonnePasDeScore() {
        var neuf = couvertures(80)
        neuf["iron"] = nil
        XCTAssertNil(ScoreGlobal.valeur(couvertures: neuf))
        XCTAssertNil(ScoreGlobal.valeur(couvertures: [:]))
    }

    func testUnBesoinComblePeseCentMemeParUnComplement() {
        let bas = couvertures(50)
        XCTAssertEqual(ScoreGlobal.valeur(couvertures: bas, statuts: ["vitB12": .couvertParComplement]), 55)
        XCTAssertEqual(ScoreGlobal.valeur(couvertures: bas, statuts: ["vitB12": .couvert]), 55)
        for statut in [StatutApport.aSurveiller, .aRenforcer, .peuPrecise] {
            XCTAssertEqual(ScoreGlobal.valeur(couvertures: bas, statuts: ["vitB12": statut]), 50, statut.rawValue)
        }
        XCTAssertEqual(ScoreGlobal.couverts(["vitB12": .couvertParComplement, "iron": .couvert, "zinc": .aSurveiller,
                                             "potassium": .couvert]), 2, "les dix apports du bilan, pas les autres")
    }

    // MARK: - L'assiette, et elle seule

    /// L'ancien calcul rendait 100 à l'un et 48 à l'autre, à assiette égale.
    func testLeStressLeSommeilEtLesEcransNeChangentPasLeScore() throws {
        var stresse = thomas
        stresse.stressLevel = "explode"; stresse.wakeFeeling = "terrible"
        stresse.sleepHours = "5.5"; stresse.screenBeforeBed = "very_long"; stresse.bloating = "yes"
        XCTAssertEqual(try score(stresse), try score(thomas))
        XCTAssertGreaterThan(HealthCalculator.calculateHealthScore(profile: thomas),
                             HealthCalculator.calculateHealthScore(profile: stresse) + 20, "l'ancien calcul, lui, bougeait")
    }

    func testMieuxMangerFaitMonterLeScore() throws {
        var pauvre = thomas
        pauvre.groceries = Dictionary(uniqueKeysWithValues: [
            "baguette", "pates", "riz_blanc", "jambon_blanc", "nuggets_poulet", "beurre", "ketchup", "mayonnaise",
            "biscottes", "cereales_petit_dej", "pop_corn", "barre_cereales", "confiture", "pate_tartiner", "miel",
        ].map { ($0, 3) })
        XCTAssertLessThan(try score(pauvre), try score(thomas) - 10)
    }
}
