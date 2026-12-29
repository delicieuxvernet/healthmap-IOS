import XCTest
@testable import HealthMap

/// Services 2.2.0 : rien ne se perd, rien ne compte double, rien ne sort du
/// compte. Tout ici est local : aucun appel réseau.
@MainActor
final class Services220Tests: XCTestCase {

    private final class StockageMemoire: StockagePartage {
        var contenu: [String: Data] = [:]
        func lire(_ cle: String) -> Data? { contenu[cle] }
        func ecrire(_ donnees: Data?, cle: String) { contenu[cle] = donnees }
    }

    private let compte = UUID().uuidString

    override func setUp() async throws {
        BoiteCommune.stockage = StockageMemoire()
    }

    override func tearDown() async throws {
        BoiteCommune.stockage = StockageTrousseau()
        SecureStorageService.shared.remove(forKey: FileDesRepas.prefixe + compte)
    }

    private func repas(_ nom: String, id: String = "ajout-\(UUID().uuidString)",
                       quand: Date = Date(timeIntervalSince1970: 1_798_000_000)) -> MealJournalService.MealRecord {
        MealJournalService.MealRecord(
            id: id, consumedAt: quand, slot: .lunch,
            items: [MealJournalService.FoodEntry(name: nom, portionG: 125)],
            macros: MealJournalService.MealMacros()
        )
    }

    // MARK: - La file des repas

    func testUnRepasAttendSurLeTelephoneEtEnSortUneFoisParti() {
        let yaourt = repas("Yaourt"), pomme = repas("Pomme")
        FileDesRepas.garder(yaourt, userId: compte)
        FileDesRepas.garder(pomme, userId: compte)
        FileDesRepas.garder(yaourt, userId: compte)
        XCTAssertEqual(FileDesRepas.lire(userId: compte).map(\.id), [yaourt.id, pomme.id], "Une fois, dans l'ordre")
        XCTAssertEqual(FileDesRepas.lire(userId: compte).first?.foods, ["Yaourt"])
        XCTAssertEqual(FileDesRepas.lire(userId: compte).first?.items.first?.portionG, 125)
        XCTAssertTrue(FileDesRepas.lire(userId: UUID().uuidString).isEmpty, "Un autre compte n'en voit rien")

        FileDesRepas.noterParti(yaourt.id, userId: compte)
        XCTAssertEqual(FileDesRepas.lire(userId: compte).map(\.id), [pomme.id])
        XCTAssertFalse(FileDesRepas.prendre(yaourt.id), "Déjà parti : jamais renvoyé")
    }

    func testUnRepasNePartQueParUnSeulChemin() {
        let id = "ajout-\(UUID().uuidString)"
        XCTAssertTrue(FileDesRepas.prendre(id))
        XCTAssertFalse(FileDesRepas.prendre(id))
        FileDesRepas.laisser(id)
        XCTAssertTrue(FileDesRepas.prendre(id))
        FileDesRepas.laisser(id)
    }

    func testLeMemeRepasSeReconnaitALaSecondePres() {
        let quand = Date(timeIntervalSince1970: 1_798_000_000.6)
        let attendu = repas("Yaourt", quand: quand)
        let auServeur = repas("Yaourt", id: "s1", quand: Date(timeIntervalSince1970: 1_798_000_000))
        let uneMinuteApres = repas("Yaourt", id: "s2", quand: quand.addingTimeInterval(60))
        XCTAssertTrue(FileDesRepas.contientLeMeme(attendu, dans: [auServeur]))
        XCTAssertFalse(FileDesRepas.contientLeMeme(attendu, dans: [uneMinuteApres]), "Deux yaourts, deux repas")
        XCTAssertFalse(FileDesRepas.contientLeMeme(attendu, dans: [auServeur], sauf: ["s1"]))
    }

    func testLaDeconnexionGardeLesRepasEnAttente() {
        XCTAssertTrue(DonneesParCompte.estRangeeParCompte("healthmap_secure_" + FileDesRepas.prefixe + compte))
    }

    // MARK: - La série rejouée

    func testUneVieilleSerieNEcrasePasCelleDuServeur() {
        func attente(_ jours: Int, _ jour: String?) -> StreakSyncPayload {
            StreakSyncPayload(userId: compte, currentStreak: jours, longestStreak: jours, lastActivityDate: jour)
        }
        XCTAssertFalse(OfflineQueueService.serieAEcrire(attente(4, "2026-12-20"), auServeur: (5, "2026-12-21")))
        XCTAssertFalse(OfflineQueueService.serieAEcrire(attente(4, "2026-12-21"), auServeur: (4, "2026-12-21")))
        XCTAssertTrue(OfflineQueueService.serieAEcrire(attente(6, "2026-12-22"), auServeur: (5, "2026-12-21")))
        XCTAssertTrue(OfflineQueueService.serieAEcrire(attente(1, "2026-12-22"), auServeur: (0, nil)))
    }

    // MARK: - L'historique du site

    func testUneLigneAbimeeNeFaitPasPerdreLHistoriqueDuSite() throws {
        let json = """
        [{"date":"2026-12-20","healthScore":71.6,"topDeficiencies":[{"id":"iron","score":35.4},{"id":"b12"}],"trigger":"web"},
         {"date":"2026-12-21"},
         {"date":"2026-12-22","healthScore":74,"timestamp":1798000000000}]
        """
        let lignes = try JSONDecoder().decode(LossyDecodableArray<WebScoreEntry>.self, from: Data(json.utf8)).elements
        XCTAssertEqual(lignes.map(\.healthScore), [72, 74])
        XCTAssertEqual(lignes.first?.topDeficiencies?.map(\.score), [35])
        XCTAssertNil(lignes.last?.topDeficiencies)
    }

    // MARK: - Les widgets

    private func journee(_ jour: String, _ prises: [(String, String)]) -> InstantaneJour {
        var etat = InstantaneJour.vide(jour: jour, connecte: true)
        etat.eau = InstantaneJour.Eau(verres: 2, objectif: 8, centilitres: 25)
        etat.rituel = prises.map { InstantaneJour.Prise(id: $0.0, nom: $0.0, moment: $0.1, fait: false) }
        return etat
    }

    func testUnComplementSansHeureSeMontreEtSeCoche() {
        BoiteCommune.ecrireInstantane(journee(BoiteCommune.cleDuJour(), [("iron", "matin"), ("omega3", "jour")]))
        XCTAssertEqual(BoiteCommune.etatAffiche()?.momentsAMontrer, [.matin, .jour])
        BoiteCommune.cocherProchainMoment()
        XCTAssertEqual(BoiteCommune.etatAffiche()?.prochainMoment, .jour)
        BoiteCommune.cocherProchainMoment()
        XCTAssertEqual(BoiteCommune.etatAffiche()?.prisesFaites, 2)
    }

    func testSansComplementSansHeureLesTroisMomentsRestent() {
        XCTAssertEqual(journee("2026-12-29", [("iron", "soir")]).momentsAMontrer, [.matin, .midi, .soir])
    }

    func testCeQuiEstCocheHierSoirNEstPasPerdu() throws {
        var hier = ActionsEnAttente(jour: "2026-12-28")
        hier.verres = 1
        hier.prisesBasculees = ["iron"]
        hier.route = "dicter"
        BoiteCommune.ecrireAttente(hier)

        XCTAssertNil(BoiteCommune.lireAttente(jour: "2026-12-29"), "Rien d'hier ne s'affiche aujourd'hui")
        let lue = try XCTUnwrap(BoiteCommune.attenteAAppliquer(jour: "2026-12-29"))
        XCTAssertEqual(lue.verres, 0)
        XCTAssertNil(lue.route, "L'écran demandé hier ne s'ouvre pas ce matin")
        XCTAssertEqual(lue.anterieures?.map(\.jour), ["2026-12-28"])
        XCTAssertEqual(lue.anterieures?.first?.prisesBasculees, ["iron"])
        XCTAssertTrue(lue.moins(lue).estVide)

        // Un geste de ce matin ne recouvre pas celui d'hier soir.
        var ceMatin = lue
        ceMatin.verres = 2
        XCTAssertEqual(ceMatin.moins(lue).verres, 2)
        XCTAssertNil(ceMatin.moins(lue).anterieures)
    }

    func testLaCleDUnJourSeRelit() throws {
        let midi = try XCTUnwrap(BoiteCommune.date(duJour: "2026-12-28"))
        XCTAssertEqual(BoiteCommune.cleDuJour(midi), "2026-12-28")
        XCTAssertNil(BoiteCommune.date(duJour: "hier"))
    }

    // MARK: - Rien de personnel ne sort

    func testLeScoreNePartPasDansLesStatistiques() {
        let sortie = AnalyticsService.sanitizeForTesting([
            "score": 72, "health_score": 72, "deficiencies_count": 3, "manques": 2,
            "cas": "manques", "colonnes": 4, "screen": "recap"
        ])
        XCTAssertEqual(sortie, ["screen": "recap"])
    }
}
