import XCTest
@testable import HealthMap

// MARK: - HealthKit mapping tests
// Vérifie que les mesures Apple Santé sont traduites vers des valeurs d'option
// EXACTES du questionnaire (le scoring health.js en dépend). Fonctions pures,
// statiques — aucun runtime HealthKit requis.
final class HealthKitMappingTests: XCTestCase {

    func testActivityLevel_buckets() {
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 0), "none")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 2999), "none")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 3000), "light")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 5999), "light")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 6000), "moderate")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 8999), "moderate")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 9000), "regular")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 11999), "regular")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 12000), "intense")
        XCTAssertEqual(HealthKitService.activityLevel(forSteps: 30000), "intense")
    }

    func testMoyenneDesJoursMesures() {
        XCTAssertEqual(HealthKitService.moyenne([4000, 8000, 12000]), 8000)
        XCTAssertNil(HealthKitService.moyenne([]))
    }

    func testSleepBucket_buckets() {
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 4.0), "4")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 4.9), "4")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 5.0), "5.5")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 5.9), "5.5")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 6.5), "6.5")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 7.2), "7.5")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 8.4), "8.5")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 9.0), "10")
        XCTAssertEqual(HealthKitService.sleepBucket(forHours: 11.0), "10")
    }

    func testWeightString_usesDotAndTrimsWholeNumbers() {
        XCTAssertEqual(HealthKitService.weightString(forKilograms: 72.5), "72.5")
        XCTAssertEqual(HealthKitService.weightString(forKilograms: 70.0), "70")
        XCTAssertEqual(HealthKitService.weightString(forKilograms: 80.04), "80")
        XCTAssertEqual(HealthKitService.weightString(forKilograms: 65.96), "66")
        XCTAssertFalse(HealthKitService.weightString(forKilograms: 72.5).contains(","),
                       "Le poids ne doit jamais contenir de virgule (Double(_:) exige le point)")
    }

    /// Toute heure plausible doit mapper vers une option `sleepHours` valide.
    func testSleepBucket_alwaysValidOption() {
        let valid: Set<String> = ["4", "5.5", "6.5", "7.5", "8.5", "10"]
        for tenths in stride(from: 30, through: 120, by: 1) {
            let hours = Double(tenths) / 10.0
            XCTAssertTrue(valid.contains(HealthKitService.sleepBucket(forHours: hours)), "hours=\(hours)")
        }
    }

    /// Tout nombre de pas doit mapper vers un niveau d'activité valide.
    func testActivityLevel_alwaysValidOption() {
        let valid: Set<String> = ["none", "light", "moderate", "regular", "intense"]
        for steps in stride(from: 0, through: 25000, by: 500) {
            XCTAssertTrue(valid.contains(HealthKitService.activityLevel(forSteps: steps)))
        }
    }

    /// La montre et une app de sommeil notent la même nuit : 8 h, pas 16 h.
    func testSommeil_uneNuitNoteeDeuxFoisNeDoublePas() {
        let coucher = Date(timeIntervalSince1970: 1_766_000_000)
        func a(_ heures: Double) -> Date { coucher.addingTimeInterval(heures * 3600) }

        let nuitDeLaMontre = [(debut: a(0), fin: a(3)), (debut: a(3), fin: a(8))]
        XCTAssertEqual(HealthKitService.secondesSansDoublon(nuitDeLaMontre), 8 * 3600)

        let avecUneApp = nuitDeLaMontre + [(debut: a(0.5), fin: a(8))]
        XCTAssertEqual(HealthKitService.secondesSansDoublon(avecUneApp), 8 * 3600)

        // Un réveil d'une heure n'est pas du sommeil.
        let avecReveil = [(debut: a(4), fin: a(8)), (debut: a(0), fin: a(3))]
        XCTAssertEqual(HealthKitService.secondesSansDoublon(avecReveil), 7 * 3600)
        XCTAssertEqual(HealthKitService.secondesSansDoublon([]), 0)
    }

    /// Sans liaison, aucune lecture : ni données du propriétaire du téléphone
    /// chez un autre compte, ni feuille d'autorisation que personne n'a demandée.
    @MainActor
    func testRienNeSeLitSansLiaison() async {
        let defaults = UserDefaults.standard
        let avant = defaults.object(forKey: HealthKitService.cleLiaison)
        defer { defaults.set(avant, forKey: HealthKitService.cleLiaison) }
        defaults.removeObject(forKey: HealthKitService.cleLiaison)
        let lue = await HealthKitService.shared.todayActiveEnergyKcal()
        XCTAssertNil(lue)
    }
}
