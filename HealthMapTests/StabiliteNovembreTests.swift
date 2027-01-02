import XCTest
@testable import HealthMap

// MARK: - Stabilité et pertes de données (audit du 29 nov. 2026)

// MARK: Ce que la déconnexion garde

final class DonneesParCompteTests: XCTestCase {

    private let compte = "0F9B3C52-8D3E-4B0A-9C1F-1B2A3C4D5E6F"

    func testLesDonneesRangeesParCompteRestent() {
        XCTAssertTrue(DonneesParCompte.estRangeeParCompte("healthmap_suivi_checkin_\(compte)_2026-11-28"))
        XCTAssertTrue(DonneesParCompte.estRangeeParCompte("healthmap_eau_\(compte)"))
        XCTAssertTrue(DonneesParCompte.estRangeeParCompte("healthmap_plan_checked_\(compte.lowercased())"))
    }

    func testLeResteSEfface() {
        XCTAssertFalse(DonneesParCompte.estRangeeParCompte("healthmap_streak"))
        XCTAssertFalse(DonneesParCompte.estRangeeParCompte("healthmap_brief_repas"))
        // Sans compte connu au moment d'écrire : personne ne doit en hériter.
        XCTAssertFalse(DonneesParCompte.estRangeeParCompte("healthmap_suivi_checkin_anonyme_2026-11-28"))
        XCTAssertFalse(DonneesParCompte.estRangeeParCompte(EchelleApports.cle))
    }
}

// MARK: Une session ne se ferme que sur un refus du serveur

final class SessionGardeeTests: XCTestCase {

    private struct Erreur: LocalizedError {
        let texte: String
        var errorDescription: String? { texte }
    }

    func testUnReseauAbsentNEstPasUnRefus() {
        XCTAssertFalse(AuthService.estUnRefusDeSession(URLError(.notConnectedToInternet)))
        XCTAssertFalse(AuthService.estUnRefusDeSession(URLError(.timedOut)))
        XCTAssertFalse(AuthService.estUnRefusDeSession(CancellationError()))
        XCTAssertFalse(AuthService.estUnRefusDeSession(Erreur(texte: "Internal Server Error")))
    }

    func testUnJetonRefuseFermeLaSession() {
        XCTAssertTrue(AuthService.estUnRefusDeSession(Erreur(texte: "Invalid Refresh Token: Refresh Token Not Found")))
        XCTAssertTrue(AuthService.estUnRefusDeSession(Erreur(texte: "User not found")))
        XCTAssertTrue(AuthService.estUnRefusDeSession(Erreur(texte: "Auth session missing!")))
    }
}

// MARK: La copie de démarrage

final class CopieDeDemarrageTests: XCTestCase {

    private let compte = "11111111-2222-3333-4444-555555555555"

    override func tearDown() {
        CopieDeDemarrage.toutEffacer()
        CopieDeDemarrage.attendreLesEcritures()
        super.tearDown()
    }

    func testLeProfilRevientAvecSesScoresDeDepart() throws {
        var profil = UserProfile.empty
        profil.firstName = "Camille"
        profil.weight = "64"
        profil.completed = true
        profil.baselineNutrientScores = ["iron": 55]
        CopieDeDemarrage.memoriser(profil: profil, userId: compte)
        CopieDeDemarrage.attendreLesEcritures()

        let copie = try XCTUnwrap(CopieDeDemarrage.profil(userId: compte))
        XCTAssertEqual(copie.profil.firstName, "Camille")
        XCTAssertEqual(copie.profil.weight, "64")
        XCTAssertTrue(copie.profil.completed)
        XCTAssertEqual(copie.depart, ["iron": 55])
    }

    func testLesRepasReviennentIdentiques() {
        let repas = MealJournalService.MealRecord(
            id: "r1", consumedAt: Date(timeIntervalSince1970: 1_700_000_000), slot: .dinner,
            items: [MealJournalService.FoodEntry(
                name: "Riz", portionG: 150,
                macros: .init(calories: 200, proteins: 4, carbs: 44, fats: 0.5, fiber: 1),
                micros: [.init(id: "iron", pctRDA: 3, amount: 0.5, unit: "mg")],
                raw: MealJournalService.identite("ciqual:9104")
            )],
            macros: .init(calories: 200), micros: [.init(id: "iron", pctRDA: 3)]
        )
        CopieDeDemarrage.memoriser(repas: [repas], userId: compte)
        CopieDeDemarrage.attendreLesEcritures()

        let relus = CopieDeDemarrage.repas(userId: compte)
        XCTAssertEqual(relus.map(\.id), ["r1"])
        XCTAssertEqual(relus.first?.consumedAt, repas.consumedAt)
        XCTAssertEqual(relus.first?.slot, .dinner)
        XCTAssertEqual(relus.first?.items.first?.foodId, "ciqual:9104", "L'identifiant de l'aliment voyage avec lui")
        XCTAssertEqual(relus.first?.micros, repas.micros)
    }

    func testLaDernierePortionEstVisiblePendantLEcritureEtApresRelecture() {
        func diner(_ grammes: Double) -> MealJournalService.MealRecord {
            .init(id: "diner", consumedAt: Date(timeIntervalSince1970: 1_700_000_000),
                  slot: .dinner, items: [.init(name: "Riz", portionG: grammes)], macros: .init())
        }
        func portion() -> Double? {
            CopieDeDemarrage.repas(userId: compte).first?.items.first?.portionG
        }
        CopieDeDemarrage.memoriser(repas: [diner(80)], userId: compte)
        CopieDeDemarrage.attendreLesEcritures()
        CopieDeDemarrage.precharger()
        XCTAssertEqual(portion(), 80)
        for g in [120.0, 170.0, 140.0] {
            CopieDeDemarrage.memoriser(repas: [diner(g)], userId: compte)
            XCTAssertEqual(portion(), g)
        }
        XCTAssertTrue(CopieDeDemarrage.repas(userId: "autre-compte").isEmpty)
        CopieDeDemarrage.attendreLesEcritures()
        XCTAssertEqual(portion(), 140)
    }

    func testLaDeconnexionRetireAussiLesRepasEnAttente() {
        let repas = MealJournalService.MealRecord(
            id: "matin", consumedAt: Date(), slot: .breakfast, foods: ["Kiwi"], macros: .init()
        )
        CopieDeDemarrage.memoriser(repas: [repas], userId: compte)
        CopieDeDemarrage.toutEffacer()
        CopieDeDemarrage.attendreLesEcritures()
        CopieDeDemarrage.precharger()
        XCTAssertTrue(CopieDeDemarrage.repas(userId: compte).isEmpty)
    }

    func testUnAutreCompteNeLitRien() {
        CopieDeDemarrage.memoriser(profil: .empty, userId: compte)
        CopieDeDemarrage.attendreLesEcritures()
        XCTAssertNil(CopieDeDemarrage.profil(userId: "99999999-2222-3333-4444-555555555555"))
    }

    func testLaDeconnexionEffaceTout() {
        CopieDeDemarrage.memoriser(profil: .empty, userId: compte)
        CopieDeDemarrage.toutEffacer()
        CopieDeDemarrage.attendreLesEcritures()
        XCTAssertNil(CopieDeDemarrage.profil(userId: compte))
    }
}

// MARK: Le profil lu en base

@MainActor
final class ProfilLuTests: XCTestCase {

    func testLeProfilReunitLeQuestionnaireLePrenomEtLeDepart() throws {
        let json = #"{"id":"p1","first_name":"Léa","questionnaire_data":{"completed":true,"weight":"58"},"baseline_nutrient_scores":{"iron":40}}"#
        let ligne = try JSONDecoder().decode(ProfileRow.self, from: Data(json.utf8))
        let profil = DashboardViewModel.profil(depuis: ligne)
        XCTAssertEqual(profil.firstName, "Léa")
        XCTAssertEqual(profil.weight, "58")
        XCTAssertTrue(profil.completed)
        XCTAssertEqual(profil.baselineNutrientScores, ["iron": 40])
    }

    /// Tant que rien n'a été lu au serveur, le poids ne s'enregistre pas : il
    /// remplacerait le questionnaire par un profil vide.
    func testSansProfilLuLePoidsNeSEnregistrePas() async {
        let base = MockDatabaseService()
        let vm = DashboardViewModel(
            auth: MockAuthService(), database: base, subscription: AbonnementMuet(),
            analytics: MockAnalyticsService(), aiAnalysis: AnalyseMuette(),
            gamification: GamificationService.shared
        )
        XCTAssertFalse(vm.profilLu)
        await vm.enregistrerPoids(actuel: "70", souhaite: "65")
        XCTAssertEqual(base.saveProfileCount, 0)
        XCTAssertNotEqual(vm.profile.weight, "70")
    }

    func testUnQuestionnaireEnregistreFaitFoi() {
        let vm = DashboardViewModel(
            auth: MockAuthService(), database: MockDatabaseService(), subscription: AbonnementMuet(),
            analytics: MockAnalyticsService(), aiAnalysis: AnalyseMuette(),
            gamification: GamificationService.shared
        )
        var profil = UserProfile.empty
        profil.weight = "72"
        vm.adopterQuestionnaire(profil)
        XCTAssertTrue(vm.profilLu)
        XCTAssertEqual(vm.profile.weight, "72")
    }
}

// MARK: Une seule lecture du journal

@MainActor
final class LecturesDuJournalTests: XCTestCase {

    /// Compte les appels au serveur, sans MainActor.
    private actor Serveur {
        private(set) var appels = 0
        func repondre(_ repas: [MealJournalService.MealRecord]) -> [MealJournalService.MealRecord] {
            appels += 1
            return repas
        }
    }

    private func repas(_ id: String, _ date: Date) -> MealJournalService.MealRecord {
        MealJournalService.MealRecord(id: id, consumedAt: date, slot: .lunch, foods: ["Pomme"], macros: .init())
    }

    private let jour = Date(timeIntervalSince1970: 1_800_000_000)
    private func a(_ jours: Double) -> Date { jour.addingTimeInterval(jours * 86_400) }

    func testUnePlageCouverteNeRedemandePas() async throws {
        let lectures = LecturesDuJournal()
        let serveur = Serveur()
        let tous = [repas("vieux", a(-10)), repas("hier", a(-1)), repas("demain", a(1))]

        let large = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { await serveur.repondre(tous) }
        let etroite = try await lectures.lire(userId: "u", from: a(-2), to: a(0)) { await serveur.repondre(tous) }

        XCTAssertEqual(large.count, 3)
        XCTAssertEqual(etroite.map(\.id), ["hier"])
        let appels = await serveur.appels
        XCTAssertEqual(appels, 1)
    }

    func testUneEcritureFaitRelire() async throws {
        let lectures = LecturesDuJournal()
        let serveur = Serveur()
        _ = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { await serveur.repondre([]) }
        lectures.signalerEcriture()
        _ = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { await serveur.repondre([]) }
        let appels = await serveur.appels
        XCTAssertEqual(appels, 2)
    }

    func testUnAutreCompteOuUnePlagePlusLargeRelisent() async throws {
        let lectures = LecturesDuJournal()
        let serveur = Serveur()
        _ = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { await serveur.repondre([]) }
        _ = try await lectures.lire(userId: "autre", from: a(-14), to: a(7)) { await serveur.repondre([]) }
        _ = try await lectures.lire(userId: "u", from: a(-20), to: a(7)) { await serveur.repondre([]) }
        let appels = await serveur.appels
        XCTAssertEqual(appels, 3)
    }

    func testUnEchecNeSePartagePas() async throws {
        let lectures = LecturesDuJournal()
        let serveur = Serveur()
        do {
            _ = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { throw URLError(.timedOut) }
            XCTFail("L'échec doit remonter")
        } catch {}
        _ = try await lectures.lire(userId: "u", from: a(-14), to: a(7)) { await serveur.repondre([]) }
        let appels = await serveur.appels
        XCTAssertEqual(appels, 1)
    }
}

// MARK: Deux gestes de suite sur le même aliment

final class AlimentActuelTests: XCTestCase {

    private func aliment(_ nom: String, _ grammes: Double) -> MealJournalService.FoodEntry {
        MealJournalService.FoodEntry(name: nom, portionG: grammes, macros: .init(calories: Int(grammes)))
    }

    private func repas(_ items: [MealJournalService.FoodEntry]) -> MealJournalService.MealRecord {
        MealJournalService.MealRecord(id: "r", consumedAt: Date(), slot: .lunch, items: items, macros: .init())
    }

    func testLaQuantiteVientDeChanger() {
        let ligne = MealJournalRow(record: repas([aliment("Riz", 100)]), itemIndex: 0)
        let frais = repas([aliment("Riz", 150)])
        XCTAssertEqual(MealJournalViewModel.alimentActuel(ligne, dans: [frais])?.portionG, 150)
    }

    func testLAlimentExisteToujoursTelQuel() {
        let ligne = MealJournalRow(record: repas([aliment("Pain", 50), aliment("Riz", 100)]), itemIndex: 1)
        let frais = repas([aliment("Riz", 100)])
        XCTAssertEqual(MealJournalViewModel.alimentActuel(ligne, dans: [frais]), aliment("Riz", 100))
    }

    /// Déjà retiré ailleurs : on ne vise pas un autre aliment à sa place. Le
    /// service ne trouvera rien et n'écrira rien.
    func testUnAlimentDisparuNEnDesignePasUnAutre() {
        let ligne = MealJournalRow(record: repas([aliment("Riz", 100), aliment("Pain", 50)]), itemIndex: 0)
        let frais = repas([aliment("Pain", 50), aliment("Riz", 30)])
        XCTAssertEqual(MealJournalViewModel.alimentActuel(ligne, dans: [frais]), aliment("Riz", 100))
    }
}

// MARK: Les quantités au-delà du repère

final class PourcentageRameneTests: XCTestCase {
    private typealias Micro = MealJournalService.MicroPct

    /// 100 g de foie : 60 µg de B12, vingt-cinq fois le repère, enregistrés
    /// « 100 % ». 10 g en couvrent encore deux fois et demie.
    func testUnApportPlafonneRepartDeSaVraieQuantite() {
        let foie = Micro(id: "vitB12", pctRDA: 100, amount: 60, unit: "µg")
        XCTAssertEqual(foie.pctRamene(facteur: 0.1), 100)
        XCTAssertEqual(foie.pctRamene(facteur: 0.02), 50)
    }

    func testSousLePlafondRienNeChange() {
        XCTAssertEqual(Micro(id: "vitB12", pctRDA: 60, amount: 1.44, unit: "µg").pctRamene(facteur: 0.5), 30)
        XCTAssertEqual(Micro(id: "iron", pctRDA: 40).pctRamene(facteur: 2), 80)
    }

    /// Vieilles lignes : 15 µg de vitamine D face à un repère en UI. La quantité
    /// contredit le pourcentage, on garde le pourcentage.
    func testUneQuantiteIncoherenteEstIgnoree() {
        XCTAssertEqual(Micro(id: "vitD", pctRDA: 100, amount: 15, unit: "µg").pctRamene(facteur: 0.5), 50)
    }

    func testLaFicheDUnAlimentTresRicheSuitLaMemeRegle() throws {
        let fiche = MealJournalService.FoodDetail(
            id: "ciqual:40105", source: "ciqual", name: "Foie", kcal100g: 130,
            micros100g: [Micro(id: "vitB12", pctRDA: 100, amount: 60, unit: "µg")]
        )
        let item = try XCTUnwrap(MealJournalService.entry(for: fiche, grams: 10))
        XCTAssertEqual(item.micros?.first?.pctRDA, 100)
        XCTAssertEqual(item.micros?.first?.amount ?? 0, 6, accuracy: 0.001)
    }
}

// MARK: Une seule échelle de besoins

final class EchelleApportsTests: XCTestCase {

    private let facteurs = ["iron": 18.0 / 11.0, "vitB12": 2.4 / 4.0]

    func testLePourcentageSuitLeBesoinDeLaPersonne() {
        XCTAssertEqual(EchelleApports.pourcentage(55, id: "iron", facteurs: facteurs), 90)
        XCTAssertEqual(EchelleApports.pourcentage(50, id: "vitB12", facteurs: facteurs), 30)
        XCTAssertEqual(EchelleApports.pourcentage(50, id: "zinc", facteurs: facteurs), 50, "Sans facteur : inchangé")
    }

    func testUnPourcentagePlafonneNeBaissePas() {
        XCTAssertEqual(EchelleApports.pourcentage(100, id: "vitB12", facteurs: facteurs), 100)
        XCTAssertEqual(EchelleApports.pourcentage(130, id: "vitB12", facteurs: facteurs), 78, "Mesure exacte")
    }

    func testLeRepasGardeSaVraieQuantite() {
        let repas = MealJournalService.MealRecord(
            id: "r", consumedAt: Date(), slot: .lunch, foods: ["Lentilles"], macros: .init(calories: 200),
            micros: [.init(id: "iron", pctRDA: 55)]
        )
        let sortie = EchelleApports.repas([repas], compositions: [:], facteurs: facteurs)
        XCTAssertEqual(sortie.first?.micros.first?.pctRDA, 90)
        XCTAssertEqual(sortie.first?.micros.first?.amount ?? 0, 9.9, accuracy: 0.001)
        XCTAssertEqual(EchelleApports.repas([repas], compositions: [:], facteurs: [:]), [repas])
    }

    func testLesFacteursSuiventLeProfil() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EchelleApportsTests"))
        defer { defaults.removePersistentDomain(forName: "EchelleApportsTests") }
        var profil = UserProfile.empty
        profil.gender = .homme
        profil.age = "35"
        EchelleApports.memoriser(profil, defaults: defaults)
        XCTAssertTrue(EchelleApports.facteurs(defaults).isEmpty, "Pas de questionnaire : pas d'échelle")
        profil.completed = true
        EchelleApports.memoriser(profil, defaults: defaults)
        let fer = try XCTUnwrap(EchelleApports.facteurs(defaults)["iron"])
        XCTAssertEqual(fer, BesoinsDeReference.facteur(.iron, profil: profil), accuracy: 0.0001)
        XCTAssertGreaterThan(fer, 1, "Un homme a besoin de moins de fer que le repère générique")
    }
}

// MARK: Les fiches gardées

final class FichesAlimentsTests: XCTestCase {

    func testLaFicheRevientDuDisquePuisExpire() async throws {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("fiches-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dossier) }
        let json = Data(#"{"id":"ciqual:4008","source":"ciqual","nom":"Banane","kcal_100g":90}"#.utf8)
        let fiche = try JSONDecoder().decode(MealJournalService.FoodDetail.self, from: json)

        await FichesAliments(dossier: dossier).retenir(fiche, donnees: json, pour: "ciqual:4008")

        // Une instance neuve : seul le disque répond.
        let relue = await FichesAliments(dossier: dossier).connue("ciqual:4008")
        XCTAssertEqual(relue, fiche)
        let perimee = await FichesAliments(dossier: dossier)
            .connue("ciqual:4008", maintenant: Date().addingTimeInterval(FichesAliments.duree + 60))
        XCTAssertNil(perimee)
        let inconnue = await FichesAliments(dossier: dossier).connue("ciqual:1")
        XCTAssertNil(inconnue)
    }
}

// MARK: Doublures

private final class AbonnementMuet: SubscriptionServiceProtocol {
    var isPremium = false
    func checkPremiumStatus() async {}
    func loadOfferings() async {}
    func restorePurchases() async throws {}
    func identify(userId: String) async {}
}

private final class AnalyseMuette: AIAnalysisServiceProtocol {
    func fetchFullAnalysis(userId: String, profile: UserProfile, scores: [String: Int]?) async throws -> MergedAnalysis? { nil }
    func fetchBilanV2(userId: String, profileHash: String, scores: [String: Int], statuts: [String: String],
                      healthScore: Int, redFlags: [RedFlag], forceRefresh: Bool) async throws -> AIAnalysisV2 {
        AIAnalysisV2(contract: "v2")
    }
}
