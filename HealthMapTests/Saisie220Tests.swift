import Supabase
import UIKit
import XCTest
@testable import HealthMap

/// Le parcours d'une photo, sans réseau ni analyse payante : le serveur est
/// joué par `ServeurEssai`. Ce qui est vérifié : quoi qu'il arrive, le Journal
/// ne reste jamais « occupé » (`occupeLEcran`).
@MainActor
final class Saisie220Tests: XCTestCase {

    @MainActor
    private final class ServeurEssai {
        var compte: String? = "personne-1"
        var rienNeCouvre = true
        private(set) var envois: [MealScanViewModel.MealAnalyzeRequest] = []
        private(set) var effaces: [String] = []
        private(set) var journalPrevenu = 0
        private var attentes: [CheckedContinuation<MealScanViewModel.EdgeMealResponse, Error>] = []

        var enAttente: Int { attentes.count }

        func services() -> ServicesScan {
            ServicesScan(
                compte: { self.compte },
                envoyer: { demande in
                    self.envois.append(demande)
                    return try await withCheckedThrowingContinuation { self.attentes.append($0) }
                },
                effacer: { id in self.effaces.append(id) },
                noter: { _ in },
                prevenirLeJournal: { self.journalPrevenu += 1 },
                rienNeCouvre: { self.rienNeCouvre }
            )
        }

        func repondre(dejaNote: Bool = false) throws {
            let json = """
            {"scan": {"id": "repas-essai", "detected_foods": [{"name_fr": "Riz", "portion_g": 150}],
                      "macros": {"calories": 200, "proteins": 4}}, "from_cache": \(dejaNote)}
            """
            let reponse = try JSONDecoder().decode(MealScanViewModel.EdgeMealResponse.self, from: Data(json.utf8))
            attentes.removeFirst().resume(returning: reponse)
        }

        func echouer(_ erreur: Error) {
            attentes.removeFirst().resume(throwing: erreur)
        }
    }

    override func tearDown() async throws {
        for cle in ["hm_scans_remaining", "hm_scan_daily_limit", "hm_scan_quota_date", "hm_scan_quota_compte"] {
            UserDefaults.standard.removeObject(forKey: cle)
        }
        MealThumbnailStore.clearAll()
    }

    // MARK: Outils

    private func photo() -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let taille = CGSize(width: 400, height: 300)
        return UIGraphicsImageRenderer(size: taille, format: format).jpegData(withCompressionQuality: 0.8) { contexte in
            UIColor.orange.setFill()
            contexte.fill(CGRect(origin: .zero, size: taille))
        }
    }

    private func attendre(_ quoi: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), quoi)
    }

    /// Une photo choisie, l'analyse lancée, le serveur qui réfléchit.
    private func analyseEnRoute(_ serveur: ServeurEssai) async throws -> MealScanViewModel {
        let modele = MealScanViewModel(services: serveur.services())
        modele.ecranLibre = true
        modele.recevoirPhoto(photo())
        try await attendre("La photo doit arriver") { modele.selectedImage != nil }
        relancer(modele)
        try await attendre("La demande doit partir") { serveur.enAttente == 1 }
        XCTAssertTrue(modele.isAnalyzing)
        XCTAssertTrue(modele.occupeLEcran)
        return modele
    }

    private func relancer(_ modele: MealScanViewModel) {
        Task { await modele.analyzePhoto(scores: ["iron": 40], alertes: ["iron"]) }
    }

    // MARK: Le Journal n'est jamais occupé pour toujours

    func testPresentationAvalee() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        try serveur.repondre()
        try await attendre("La feuille est demandée") { modele.presentation.demandee }

        // iOS ne l'a jamais montrée. Trop tôt, on lui laisse sa chance.
        modele.laPersonneReprendLaMain()
        XCTAssertTrue(modele.presentation.demandee)

        // Plus tard, sans rien à l'écran : elle rend sa place, puis revient.
        modele.laPersonneReprendLaMain(a: Date().addingTimeInterval(5))
        XCTAssertFalse(modele.presentation.demandee)
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertTrue(modele.resultatEnAttente)
        try await attendre("La feuille est redemandée") { modele.presentation.demandee }

        modele.fermerLeResultat()
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertNotNil(modele.analysisResult, "La feuille descend avec son contenu")
        modele.resultatSorti()
        XCTAssertNil(modele.selectedImage)
        XCTAssertNil(modele.analysisResult)
    }

    func testAnnulation() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        modele.annulerLAnalyse()
        XCTAssertFalse(modele.isAnalyzing)
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertNotNil(modele.selectedImage, "La photo est gardée")
        XCTAssertNil(modele.errorMessage)

        // La réponse arrive après : personne ne la voit.
        try serveur.repondre()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(modele.analysisResult)
        XCTAssertFalse(modele.occupeLEcran)
    }

    func testErreur() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        serveur.echouer(URLError(.notConnectedToInternet))
        try await attendre("L'erreur se dit") { modele.errorMessage != nil }
        XCTAssertFalse(modele.isAnalyzing)
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertNotNil(modele.selectedImage, "La photo est gardée")
        XCTAssertEqual(modele.suiteErreur, .reessayer)
    }

    func testChangementDOnglet() async throws {
        let serveur = ServeurEssai()
        let modele = MealScanViewModel(services: serveur.services())
        modele.ecranLibre = true
        modele.recevoirPhoto(photo())
        try await attendre("La photo doit arriver") { modele.selectedImage != nil }
        XCTAssertTrue(modele.occupeLEcran)
        modele.mettreEnPause()
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertNotNil(modele.selectedImage)

        // Parti pendant l'analyse : le résultat attend le retour sur l'onglet.
        relancer(modele)
        try await attendre("La demande doit partir") { serveur.enAttente == 1 }
        modele.ecranLibre = false
        try serveur.repondre()
        try await attendre("Le résultat est là") { modele.resultatEnAttente }
        XCTAssertFalse(modele.occupeLEcran)
        modele.ecranLibre = true
        XCTAssertTrue(modele.presentation.demandee)
    }

    func testRetourDansLApp() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        modele.ecranLibre = false
        serveur.echouer(URLError(.networkConnectionLost))
        try await attendre("L'erreur se dit") { modele.errorMessage != nil }
        modele.ecranLibre = true
        modele.laPersonneReprendLaMain()
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertGreaterThan(serveur.journalPrevenu, 0, "Le repas est peut-être déjà noté : le journal se relit")
    }

    func testDeconnexion() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        serveur.compte = nil
        try serveur.repondre()
        try await attendre("Tout est oublié") { modele.selectedImage == nil }
        XCTAssertFalse(modele.occupeLEcran)
        XCTAssertNil(modele.analysisResult, "Le repas d'un autre compte ne s'affiche pas")
        XCTAssertTrue(serveur.effaces.isEmpty)
    }

    // MARK: Le résultat attend son tour

    func testLeResultatAttendLaSortieDeLAutreFeuille() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        modele.ecranLibre = false
        try serveur.repondre()
        try await attendre("Le résultat est là") { modele.resultatEnAttente }

        // L'autre feuille se ferme, mais elle est encore à l'écran.
        serveur.rienNeCouvre = false
        modele.ecranLibre = true
        XCTAssertFalse(modele.presentation.demandee)
        // Elle en est sortie.
        modele.feuilleSortie()
        XCTAssertTrue(modele.presentation.demandee)
    }

    // MARK: Réessayer

    func testReessayerRenvoieExactementLaMemePhoto() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        serveur.echouer(URLError(.timedOut))
        try await attendre("L'erreur se dit") { modele.errorMessage != nil }
        relancer(modele)
        try await attendre("La demande repart") { serveur.enAttente == 1 }
        XCTAssertNil(modele.errorMessage)
        XCTAssertEqual(serveur.envois.count, 2)
        XCTAssertEqual(serveur.envois[0].image, serveur.envois[1].image,
                       "Le serveur reconnaît la photo à ses octets : il ne la compte pas deux fois")
        try serveur.repondre()
        try await attendre("Le résultat s'ouvre") { modele.presentation.demandee }
    }

    func testRelancerApresAnnulationNePaiePasUnSecondScan() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        modele.annulerLAnalyse()
        relancer(modele)
        try await attendre("L'attente reprend") { modele.isAnalyzing }
        try serveur.repondre()
        try await attendre("Le résultat s'ouvre") { modele.presentation.demandee }
        XCTAssertEqual(serveur.envois.count, 1)
    }

    func testAnnuleePuisRetireeNeLaissePasDeRepas() async throws {
        let serveur = ServeurEssai()
        let modele = try await analyseEnRoute(serveur)
        modele.annulerLAnalyse()
        modele.reset()
        try serveur.repondre()
        try await attendre("Le repas annulé est retiré") { serveur.effaces == ["repas-essai"] }

        // Un repas déjà noté avant cette demande, lui, ne bouge pas.
        let autre = ServeurEssai()
        let second = try await analyseEnRoute(autre)
        second.annulerLAnalyse()
        second.reset()
        try autre.repondre(dejaNote: true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(autre.effaces.isEmpty)
    }

    // MARK: Ce que la personne lit

    func testChaquePanneASaPhrase() {
        func http(_ code: Int) -> Error { FunctionsError.httpError(code: code, data: Data()) }
        XCTAssertEqual(MealScanViewModel.panne(http(429)), .quota)
        XCTAssertEqual(MealScanViewModel.panne(http(422)), .pasUnRepas)
        XCTAssertEqual(MealScanViewModel.panne(http(413)), .tropLourde)
        XCTAssertEqual(MealScanViewModel.panne(http(504)), .reponsePerdue)
        XCTAssertEqual(MealScanViewModel.panne(http(502)), .autre)
        XCTAssertEqual(MealScanViewModel.panne(URLError(.notConnectedToInternet)), .horsLigne)
        XCTAssertEqual(MealScanViewModel.panne(URLError(.timedOut)), .reponsePerdue)
        let emballee = NSError(domain: "essai", code: 1,
                               userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet) as NSError])
        XCTAssertEqual(MealScanViewModel.panne(emballee), .horsLigne)
    }

    func testLeNomDUnAlimentSAfficheEnFrancais() {
        XCTAssertEqual(NomAliment.affiche("Oeuf dur"), "Œuf dur")
        XCTAssertEqual(NomAliment.affiche("Steak de boeuf"), "Steak de bœuf")
        XCTAssertEqual(NomAliment.affiche("Yaourt nature"), "Yaourt nature")
        // Ce qui se cherche ne change pas : les deux écritures se valent.
        XCTAssertEqual(CatalogueRecherche.normaliser("œuf"), CatalogueRecherche.normaliser("oeuf"))
    }

    func testUnPaquetDePatesSeCompteSec() {
        func sec(_ nom: String, _ kcal: Double?, source: String = "off") -> Bool {
            ProduitSec.estCompteSec(nom: nom, source: source, kcal100g: kcal)
        }
        XCTAssertTrue(sec("Pâtes Penne Rigate", 359))
        XCTAssertTrue(sec("Riz basmati", 349))
        XCTAssertFalse(sec("Riz au lait", 130))
        XCTAssertFalse(sec("Galettes de riz", 380))
        XCTAssertFalse(sec("Tortillas de blé", 310))
        XCTAssertFalse(sec("Pâte à tartiner", 539))
        XCTAssertFalse(sec("Pâtes de fruits", 320))
        XCTAssertFalse(sec("Spaghetti", nil))
        XCTAssertFalse(sec("Pâtes sèches cuites", 300, source: "ciqual"))
    }

    func testLIllustrationSuitLeMotPasUnBoutDeMot() {
        XCTAssertEqual(MealScanFluent.asset(forFoodName: "Œuf au plat"), Fluent3D.egg)
        XCTAssertEqual(MealScanFluent.asset(forFoodName: "Oeufs brouillés"), Fluent3D.egg)
        XCTAssertNil(MealScanFluent.asset(forFoodName: "Laitue"))
        XCTAssertNil(MealScanFluent.asset(forFoodName: "Sirop d'érable"))
        XCTAssertEqual(MealScanFluent.asset(forFoodName: "Pain de blé"), Fluent3D.spaghetti)
    }

    func testLaFicheDitLeVraiJour() throws {
        XCTAssertEqual(PortionSheet.jour(Date()), "aujourd'hui")
        let ancien = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2025, month: 3, day: 12, hour: 12)))
        XCTAssertEqual(PortionSheet.jour(ancien), "12 mars")
    }

    func testLAttenteDitOuElleEnEst() {
        let etapes = [0, 10, 30, 90].map { AttenteAnalyse.message(apres: $0) }
        XCTAssertEqual(Set(etapes).count, 4)
    }

    func testLeCompteurDeScansNePassePasAUnAutreCompte() {
        let defaults = UserDefaults.standard
        defaults.set(0, forKey: "hm_scans_remaining")
        defaults.set(Date(), forKey: "hm_scan_quota_date")
        defaults.set("personne-1", forKey: "hm_scan_quota_compte")
        let serveur = ServeurEssai()
        XCTAssertEqual(MealScanViewModel(services: serveur.services()).scansRemaining, 0)
        serveur.compte = "personne-2"
        XCTAssertNil(MealScanViewModel(services: serveur.services()).scansRemaining)
    }
}
