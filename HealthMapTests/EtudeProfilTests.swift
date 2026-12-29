import XCTest
@testable import HealthMap

/// L'étude du profil, lue dans la vraie réponse du serveur (`etude-lea.json`,
/// 23 déc. 2026) : ce qu'on décode, ce qu'on montre, et ce qui ne doit jamais
/// casser quand un champ manque.
final class EtudeProfilTests: XCTestCase {

    // MARK: Outils

    private func bilanDeLea() throws -> AIAnalysisV2 {
        let bundle = Bundle(for: EtudeProfilTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "etude-lea", withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: "etude-lea", withExtension: "json"))
        return try JSONDecoder().decode(AIAnalysisV2.self, from: Data(contentsOf: url))
    }

    private func lire(_ json: String) throws -> AIAnalysisV2 {
        try JSONDecoder().decode(AIAnalysisV2.self, from: Data(json.utf8))
    }

    private func apport(_ id: String, dans bilan: AIAnalysisV2) throws -> ApportV2 {
        try XCTUnwrap(bilan.bilan?.apports?.first { $0.id == id })
    }

    // MARK: Le décodage

    func testLaReponseDuServeurSeLitEnEntier() throws {
        let bilan = try bilanDeLea()
        XCTAssertTrue(bilan.isValidV2)
        // Cet exemple date du 23 décembre, avant les garde-fous : il se redemande.
        XCTAssertTrue(bilan.attendSonEtude)

        let etude = try XCTUnwrap(bilan.etude)
        XCTAssertNil(etude.avis)
        XCTAssertEqual(etude.gestes?.count, 3)
        XCTAssertEqual(etude.projection?.count, 10)
        XCTAssertEqual(etude.gestes?.first?.gains?["omega3"], 60)
        XCTAssertEqual(etude.gestes?.first?.repere?.texte, "Les fruits à coque : une petite poignée par jour")

        let fer = try apport("iron", dans: bilan)
        XCTAssertEqual(fer.etude?.facteurs?.count, 3)
        XCTAssertEqual(fer.preuves?.count, 3)
        XCTAssertNotNil(fer.etude?.besoin)
        XCTAssertNil(try apport("vitD", dans: bilan).etude?.besoin)
    }

    /// L'app enregistre le bilan qu'elle a lu : rien ne doit s'y perdre.
    func testLeBilanRelitCeQuIlAEcrit() throws {
        let bilan = try bilanDeLea()
        let relu = try JSONDecoder().decode(AIAnalysisV2.self, from: JSONEncoder().encode(bilan))
        XCTAssertEqual(relu.etude?.gestes, bilan.etude?.gestes)
        XCTAssertEqual(relu.etude?.projection, bilan.etude?.projection)
        XCTAssertEqual(try apport("iron", dans: relu).preuves, try apport("iron", dans: bilan).preuves)
    }

    /// Une seule valeur illisible faisait perdre tous les gains d'un geste.
    func testUnGainIllisibleNeFaitPerdreQueLeSien() throws {
        let bilan = try lire("""
        {"etude": {"gestes": [{"titre": "Des noix", "gains": {"omega3": 59.6, "zinc": null, "fiber": "4", "iron": "?"}}]}}
        """)
        XCTAssertEqual(bilan.etude?.gestes?.first?.gains, ["omega3": 60, "fiber": 4])
    }

    /// Un avis vide bloquait le plan entier.
    func testUnAvisVideNeBloquePasLePlan() throws {
        let vide = try lire(#"{"etude": {"avis": "  ", "gestes": [{"titre": "Des noix"}]}}"#)
        XCTAssertEqual(LectureEtude.gestesDuPlan(vide.etude).count, 1)
        let vrai = try lire(#"{"etude": {"avis": "Vois ton médecin.", "gestes": [{"titre": "Des noix"}]}}"#)
        XCTAssertTrue(LectureEtude.gestesDuPlan(vrai.etude).isEmpty)
    }

    func testUnBilanSansEtudeResteLisible() throws {
        let ancien = try lire(#"{"contract": "v2", "bilan": {"apports": [{"id": "iron"}]}, "meta": {"schema_version": "v2.0"}}"#)
        XCTAssertTrue(ancien.isValidV2)
        XCTAssertTrue(ancien.attendSonEtude)
        XCTAssertTrue(LectureEtude.gestesDuPlan(ancien.etude).isEmpty)
        let fer = try apport("iron", dans: ancien)
        XCTAssertTrue(LectureEtude.causes(fer.etude, preuves: fer.preuves).isEmpty)
        // Neuf bilans portent « v2.1 » : le serveur sait aussi les relire.
        XCTAssertTrue(try lire(#"{"meta": {"schema_version": "v2.1"}}"#).attendSonEtude)
        // Un format plus ancien se garde tel quel : le serveur referait tout.
        XCTAssertFalse(try lire(#"{"meta": {"schema_version": "v1"}}"#).attendSonEtude)
    }

    func testUneEtudeDAvantLesGardeFousSeRedemande() throws {
        func attend(_ version: String) throws -> Bool {
            try lire(#"{"etude": {"version": "\#(version)"}, "meta": {"schema_version": "v2.0"}}"#).attendSonEtude
        }
        XCTAssertTrue(try attend("2026-12-22.3"))
        XCTAssertFalse(try attend(AIAnalysisV2.etudeMinimale))
        // Les plus récentes, dixième du jour comprise, ne se redemandent pas.
        XCTAssertFalse(try attend("2026-12-26.10"))
        XCTAssertFalse(try attend("2027-01-04.1"))
    }

    func testDesChampsDUnAutreTypeNeCassentRien() throws {
        let bilan = try lire(#"{"etude": {"gestes": "aucun", "projection": [3, {"id": "iron", "avant": "24"}], "avis": 4}}"#)
        XCTAssertNil(bilan.etude?.gestes)
        XCTAssertNil(bilan.etude?.avis)
        XCTAssertEqual(bilan.etude?.projection?.first?.avant, 24)
    }

    // MARK: Le plan

    func testLePlanMetDAbordLeGesteQueLeServeurAChoisiEnPremier() throws {
        let etude = try XCTUnwrap(try bilanDeLea().etude)
        let gestes = LectureEtude.gestesDuPlan(etude)
        XCTAssertEqual(gestes.map(\.id), ["Des noix, chaque jour", "Une orange, chaque jour", "Du comté, chaque jour"])
        XCTAssertEqual(LectureEtude.raison(gestes[0]), "Tu ne manges pas de fruits à coque")

        let noix = try XCTUnwrap(LectureEtude.principal(gestes[0], etude: etude, scores: [:]))
        XCTAssertEqual(noix, .init(id: "omega3", nom: "Oméga-3", avant: 31, apres: 91))
        // Le chiffre de l'app prime sur celui du bilan, et rien ne dépasse 100.
        let deja = try XCTUnwrap(LectureEtude.principal(gestes[0], etude: etude, scores: ["omega3": 98]))
        XCTAssertEqual(deja, .init(id: "magnesium", nom: "Magnésium", avant: 71, apres: 79))
    }

    func testSansEstimationAucunChiffre() throws {
        var etude = try XCTUnwrap(try bilanDeLea().etude)
        etude.projection = []
        let premier = try XCTUnwrap(LectureEtude.gestesDuPlan(etude).first)
        XCTAssertNil(LectureEtude.principal(premier, etude: etude, scores: ["omega3": 31]))
        XCTAssertTrue(LectureEtude.lignes(etude, scores: [:], coches: [premier.id]).isEmpty)
    }

    func testDecocherUnGesteRefaitLEffetSansChangerLOrdre() throws {
        let etude = try XCTUnwrap(try bilanDeLea().etude)
        let tous = Set(LectureEtude.gestesDuPlan(etude).map(\.id))
        let plein = LectureEtude.lignes(etude, scores: [:], coches: tous)
        XCTAssertEqual(plein.map(\.id), ["omega3", "vitC", "vitB12", "calcium", "zinc", "fiber"])
        XCTAssertEqual(plein.map(\.apres), [91, 92, 70, 100, 66, 70])

        let sansComte = LectureEtude.lignes(etude, scores: [:], coches: tous.subtracting(["Du comté, chaque jour"]))
        XCTAssertEqual(sansComte.map(\.id), plein.map(\.id))
        XCTAssertEqual(sansComte.map(\.apres), [91, 92, 45, 91, 52, 70])
    }

    func testDeuxFoisLeMemeGesteNEnFaitQuUn() {
        let geste = GesteEtude(titre: "Des noix")
        XCTAssertEqual(LectureEtude.montrables([geste, geste, GesteEtude()]).count, 1)
    }

    // MARK: Les réponses qui ont compté

    /// L'étude raconte déjà les trois réponses du fer : rien en double.
    func testUneReponseDejaRaconteeNeRevientPas() throws {
        let fer = try apport("iron", dans: try bilanDeLea())
        let causes = LectureEtude.causes(fer.etude, preuves: fer.preuves)
        XCTAssertEqual(causes.map(\.id), fer.etude?.facteurs?.map(\.id))
    }

    func testSansEtudeLesReponsesEtLeurSourceSuffisent() throws {
        let fer = try apport("iron", dans: try bilanDeLea())
        let causes = LectureEtude.causes(nil, preuves: fer.preuves)
        XCTAssertEqual(causes.map(\.id), ["Tes règles sont abondantes", "Tu bois ton café pendant les repas", "Tu manges sans viande"])
        let cafe = causes[1]
        XCTAssertEqual(cafe.portee, "Mesuré sur un repas test.")
        let source = try XCTUnwrap(cafe.source)
        XCTAssertEqual(LectureEtude.citation(source), "Morck et coll. 1983, essai contrôlé")
        XCTAssertEqual(LectureEtude.lien(source)?.host, "pubmed.ncbi.nlm.nih.gov")
    }

    func testPlusieursReponsesCroiseesTiennentSurUneLigne() {
        let preuve = PreuveConseil(reponses: ["Tu manges sans viande", " ", "Tes règles sont abondantes"])
        XCTAssertEqual(LectureEtude.reponse(preuve), "Tu manges sans viande, tes règles sont abondantes")
        XCTAssertNil(LectureEtude.reponse(PreuveConseil(constat: "Une étude sans réponse")))
        XCTAssertTrue(LectureEtude.causes(nil, preuves: [PreuveConseil(constat: "Seul")]).isEmpty)
    }

    func testSeulUnLienSurEstOuvert() {
        XCTAssertNil(LectureEtude.lien("http://exemple.org"))
        XCTAssertNil(LectureEtude.lien("javascript:alert(1)"))
        XCTAssertNotNil(LectureEtude.lien("https://www.anses.fr/fr"))
    }
}
