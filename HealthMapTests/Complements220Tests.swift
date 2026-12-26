import XCTest
@testable import HealthMap

/// Refonte des Compléments (2.2.0) : un seul rituel, une série honnête, des
/// précautions qui ne rassurent pas à tort, une prise de sang qui dit ce qui
/// n'a pas marché.
final class Complements220Tests: XCTestCase {

    private func item(_ id: String, _ nom: String, _ moment: String) -> SuiviEngineV4.RituelItem {
        SuiviEngineV4.RituelItem(id: id, nom: nom, moment: moment, done: false)
    }

    // MARK: Une seule liste

    func testLeRituelReunitBilanEtChoixSansDoublon() {
        let prises = RituelDuJour.prises(
            bilan: [item("magnesium", "Magnésium", "soir"), item("vitD", "Vitamine D", "matin")],
            personnels: [.omega3, .vitD],
            cochees: ["vitD"]
        )
        XCTAssertEqual(prises.map(\.id), ["vitD", "magnesium", "omega3"], "Du matin au soir, puis sans moment")
        XCTAssertEqual(prises.filter(\.faite).map(\.id), ["vitD"])
        XCTAssertEqual(prises.map(\.duBilan), [true, true, false])
        XCTAssertEqual(prises.last?.precision, "Dans la journée", "Aucune heure n'est inventée")
    }

    func testSansBilanNiChoixIlNYAPasDeRituel() {
        XCTAssertTrue(RituelDuJour.prises(bilan: [], personnels: [], cochees: ["vitD"]).isEmpty)
    }

    func testLaPhraseEtLActionSuiventLeCompte() {
        XCTAssertEqual(RituelDuJour.phrase(faites: 0, total: 3), "Il te reste 3 prises.")
        XCTAssertEqual(RituelDuJour.phrase(faites: 2, total: 3), "Il te reste une prise.")
        XCTAssertEqual(RituelDuJour.phrase(faites: 3, total: 3), "Tout est pris pour aujourd'hui.")
        XCTAssertEqual(RituelDuJour.titreAction(faites: 0, total: 3), "J'ai tout pris")
        XCTAssertEqual(RituelDuJour.titreAction(faites: 1, total: 3), "J'ai pris le reste")
        XCTAssertEqual(RituelDuJour.titreAction(faites: 0, total: 1), "Noter ma prise")
        XCTAssertNil(RituelDuJour.titreAction(faites: 3, total: 3))
    }

    // MARK: La série

    private var paris: Calendar {
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        return calendrier
    }

    private func jour(_ n: Int) -> Date {
        paris.date(from: DateComponents(year: 2026, month: 12, day: n, hour: 10)) ?? Date()
    }

    private func serie(notes: [Int], le aujourdhui: Int) -> Int {
        let calendrier = paris
        let faits = Set(notes.map { calendrier.startOfDay(for: jour($0)) })
        return SerieRituel.jours(aujourdhui: jour(aujourdhui), calendrier: calendrier) { faits.contains($0) }
    }

    func testLaSerieNeCassePasAvantLaFinDuJour() {
        XCTAssertEqual(serie(notes: [23, 24, 25], le: 26), 3, "Rien de noté aujourd'hui : la série tient encore")
        XCTAssertEqual(serie(notes: [23, 24, 25, 26], le: 26), 4)
        XCTAssertEqual(serie(notes: [22, 23, 24], le: 26), 0, "Un jour entier sans prise la remet à zéro")
        XCTAssertEqual(serie(notes: [], le: 26), 0)
    }

    func testUneSerieCommenceADeuxJours() {
        XCTAssertNil(SerieRituel.libelle(0))
        XCTAssertNil(SerieRituel.libelle(1))
        XCTAssertEqual(SerieRituel.libelle(2), "2 jours de suite")
    }

    /// Le même instant n'est pas le même jour à Paris et à Auckland : la clé
    /// suit l'heure du téléphone.
    func testLaCleSuitLeFuseau() throws {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-26T20:00:00Z"))
        let ici = SerieRituel.formatDuJour(fuseau: try XCTUnwrap(TimeZone(identifier: "Europe/Paris")))
        let laBas = SerieRituel.formatDuJour(fuseau: try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland")))
        XCTAssertEqual(SerieRituel.cle(compte: "c", jour: instant, format: ici), "healthmap_rituel_checked_c_2026-12-26")
        XCTAssertEqual(SerieRituel.cle(compte: "c", jour: instant, format: laBas), "healthmap_rituel_checked_c_2026-12-27")
    }

    /// La série lit les mêmes coches que l'onglet : si `RituelStore` change de
    /// clé, ce test tombe.
    @MainActor
    func testLaSerieLitLesCochesDeLOnglet() {
        let id = "essai-\(UUID().uuidString)"
        RituelStore.toggle(id: id)
        defer { RituelStore.toggle(id: id) }
        XCTAssertTrue(RituelStore.todayChecked().contains(id))
        XCTAssertGreaterThanOrEqual(SerieRituel.actuelle(), 1)
    }

    // MARK: Précautions

    private func precaution(critique: Bool = false, decalable: Bool = false) -> SupplementPrecaution {
        SupplementPrecaution(icon: "clock.fill", critique: critique, title: "t", note: "n", decalable: decalable)
    }

    func testDecalerNeSuffitQuePourDesPrisesADecaler() {
        XCTAssertTrue(SupplementsV4.tip(for: [precaution(decalable: true)]).contains("suffisant"))
        // « Déconseillé en cas d'hypercalcémie », « Grossesse », un traitement.
        let melange = SupplementsV4.tip(for: [precaution(decalable: true), precaution()])
        XCTAssertFalse(melange.contains("suffisant"))
        XCTAssertTrue(melange.contains("médecin"))
        XCTAssertTrue(SupplementsV4.tip(for: [precaution(critique: true)]).contains("médecin"))
    }

    // MARK: Prise de sang

    func testLesErreursDeLecture() {
        typealias Erreur = PriseDeSangService.Erreur
        XCTAssertEqual(PriseDeSangService.erreur(code: 401, motif: nil), Erreur.sessionExpiree)
        XCTAssertEqual(PriseDeSangService.erreur(code: 403, motif: nil), Erreur.premiumRequis)
        XCTAssertEqual(PriseDeSangService.erreur(code: 413, motif: nil), Erreur.tropLourd)
        XCTAssertEqual(PriseDeSangService.erreur(code: 422, motif: "pas_une_analyse"), Erreur.pasUneAnalyse)
        XCTAssertEqual(PriseDeSangService.erreur(code: 422, motif: "aucune_valeur"), Erreur.aucuneValeur)
        XCTAssertEqual(PriseDeSangService.erreur(code: 500, motif: nil), Erreur.indisponible)
        XCTAssertEqual(PriseDeSangService.erreur(reseau: URLError(.notConnectedToInternet)), Erreur.horsLigne)
        XCTAssertEqual(PriseDeSangService.erreur(reseau: URLError(.badServerResponse)), Erreur.indisponible)
        XCTAssertFalse((Erreur.horsLigne.errorDescription ?? "").contains("nette"),
                       "Sans réseau, on n'accuse pas la photo")
    }

    /// Sans réseau, « Réessayer » renvoie le même document ; une photo qui
    /// n'est pas une analyse, elle, se remplace.
    func testOnNeRefaitPasLaPhotoPourUnePanneDeReseau() {
        XCTAssertFalse(PriseDeSangService.Erreur.horsLigne.tientAuDocument)
        XCTAssertFalse(PriseDeSangService.Erreur.indisponible.tientAuDocument)
        XCTAssertTrue(PriseDeSangService.Erreur.pasUneAnalyse.tientAuDocument)
        XCTAssertTrue(PriseDeSangService.Erreur.fichierIllisible.tientAuDocument)
    }

    // MARK: Produits gardés

    func testCompteDesProduitsGardes() {
        XCTAssertEqual(SupplementsView.compteGardes(1), "1 produit")
        XCTAssertEqual(SupplementsView.compteGardes(3), "3 produits")
    }
}
