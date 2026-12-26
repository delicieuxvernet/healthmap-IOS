import XCTest
@testable import HealthMap

// MARK: - Réglages 2.2.0
//
// Ce qui se vérifie sans réseau ni App Store : la saisie d'un champ du profil,
// les textes légaux livrés avec l'app, l'heure du rappel gardée pendant une
// coupure, et les identifiants de rappels que la déconnexion doit effacer.

final class Reglages220Tests: XCTestCase {

    // MARK: Poids (74,5 s'enregistrait 75)

    func testLePoidsGardeSaDecimale() {
        XCTAssertEqual(SaisieProfil.decimal("74,5", min: 30, max: 250), "74.5")
        XCTAssertEqual(SaisieProfil.decimal("74.5", min: 30, max: 250), "74.5")
        XCTAssertEqual(SaisieProfil.decimal(" 74 ", min: 30, max: 250), "74")
    }

    func testUnPoidsHorsBornesNeSEnregistrePas() {
        for saisie in ["", "0", "29", "251", "7 4 5 0", "abc", "74,5,5", "nan", "inf"] {
            XCTAssertNil(SaisieProfil.decimal(saisie, min: 30, max: 250), saisie)
        }
    }

    func testUnNombreEntierLeReste() {
        XCTAssertEqual(SaisieProfil.entier("34", min: 16, max: 100), "34")
        XCTAssertNil(SaisieProfil.entier("34,5", min: 16, max: 100))
        XCTAssertNil(SaisieProfil.entier("", min: 16, max: 100))
        XCTAssertNil(SaisieProfil.entier("12", min: 16, max: 100))
    }

    func testUnPrenomVideNeSEnregistrePas() {
        XCTAssertEqual(SaisieProfil.prenom("  Léa "), "Léa")
        XCTAssertNil(SaisieProfil.prenom("   "))
    }

    // MARK: Choix multiples (« Aucun » exclut le reste)

    func testAucunExclutLesAutresReponses() {
        XCTAssertEqual(SaisieProfil.bascule("none", dans: ["gluten", "lait"], aucunPropose: true), ["none"])
        XCTAssertEqual(SaisieProfil.bascule("gluten", dans: ["none"], aucunPropose: true), ["gluten"])
        XCTAssertEqual(SaisieProfil.bascule("lait", dans: ["gluten"], aucunPropose: true), ["gluten", "lait"])
    }

    func testUneListeVideRedevientAucun() {
        XCTAssertEqual(SaisieProfil.bascule("gluten", dans: ["gluten"], aucunPropose: true), ["none"])
        XCTAssertEqual(SaisieProfil.bascule("gluten", dans: ["gluten"], aucunPropose: false), [])
        XCTAssertEqual(SaisieProfil.reponses(["none"]), [])
        XCTAssertEqual(SaisieProfil.reponses(["none", "gluten"]), ["gluten"])
    }

    func testUneReponseNeChangeQueSonChamp() {
        var profil = UserProfile()
        profil.firstName = "Léa"
        profil.allergies = ["gluten"]
        var attendu = profil
        attendu.weight = "74.5"
        EditProfileView.appliquer("weight", ["74.5"], a: &profil)
        XCTAssertEqual(profil, attendu)
        EditProfileView.appliquer("champ inconnu", ["x"], a: &profil)
        XCTAssertEqual(profil, attendu)
    }

    // MARK: Essai gratuit

    func testLEssaiSAccorde() {
        XCTAssertEqual(TexteAchat.titre(essai: "1 mois"), "Essayer 1 mois gratuit")
        XCTAssertEqual(TexteAchat.gratuit("7 jours"), "7 jours gratuits")
        XCTAssertEqual(TexteAchat.gratuit("1 jour"), "1 jour gratuit")
    }

    /// Le prix du comparatif vient de l'App Store, l'essai n'est dit que s'il
    /// existe, et rien ne s'affiche avant la réponse d'Apple.
    func testLeComparatifNAnnonceQueCeQuAppleDit() {
        XCTAssertNil(TexteAchat.apercu(annuel: nil, semaine: nil, essai: "7 jours"))
        XCTAssertEqual(TexteAchat.apercu(annuel: "30,00 €", semaine: "0,99 €", essai: "7 jours"),
                       "7 jours gratuits, puis 30,00 € par an. Ou 0,99 € par semaine.")
        XCTAssertEqual(TexteAchat.apercu(annuel: "30,00 €", semaine: nil, essai: nil), "30,00 € par an.")
    }

    // MARK: Textes légaux, dans l'app

    func testLesTroisTextesLegauxSontLivresAvecLApp() {
        for document in DocumentLegal.allCases {
            let texte = TexteLegal.tous[document]
            XCTAssertNotNil(texte, document.rawValue)
            XCTAssertFalse(texte?.titre.isEmpty ?? true, document.rawValue)
            XCTAssertGreaterThan(texte?.blocs.count ?? 0, 10, document.rawValue)
        }
    }

    func testLesTextesLegauxSontComposesEtDonnentLAdresse() {
        for (document, texte) in TexteLegal.tous {
            let lu = texte.blocs.map { String($0.texte.characters) }.joined(separator: "\n")
            XCTAssertFalse(lu.contains("{contact}"), document.rawValue)
            XCTAssertFalse(lu.contains("**"), document.rawValue)
            XCTAssertFalse(lu.contains("]("), document.rawValue)
            XCTAssertTrue(lu.contains(ReglagesLiens.contact), document.rawValue)
        }
    }

    func testUnLienEntreNosTextesResteDansLApp() {
        XCTAssertEqual(DocumentLegal.depuis(ReglagesLiens.confidentialite), .confidentialite)
        XCTAssertNil(DocumentLegal.depuis(ReglagesLiens.eulaApple))
    }

    func testUnFichierIllisibleNeFaitRienTomber() {
        XCTAssertTrue(TexteLegal.lire(Data("pas du json".utf8)).isEmpty)
    }

    // MARK: Rappels

    /// La déconnexion efface les rappels par leur identifiant : si le
    /// planificateur en posait un autre, il survivrait au compte.
    func testLaDeconnexionConnaitTousLesRappelsPosables() {
        let connus = Set(RappelsPersonnalises.tousLesIdentifiants)
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        let jours = (0..<7).compactMap {
            calendrier.date(from: DateComponents(year: 2026, month: 12, day: 14 + $0, hour: 6))
        }
        XCTAssertEqual(jours.count, 7)
        for maintenant in jours {
            for journalConnu in [true, false] {
                var contexte = ContexteRappels()
                contexte.journalConnu = journalConnu
                contexte.repasSemaine = 5
                contexte.joursNotesSemaine = 3
                contexte.priseDeSang = calendrier.date(byAdding: .month, value: -6, to: maintenant)
                let poses = RappelsPersonnalises.planifier(contexte: contexte, maintenant: maintenant,
                                                           calendar: calendrier)
                XCTAssertFalse(poses.isEmpty)
                XCTAssertEqual(Set(poses.map(\.id)).subtracting(connus), [])
            }
        }
    }

    func testLHeureDuRappelEstRendueUneSeuleFois() throws {
        let nom = "reglages220.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: nom))
        defer { defaults.removePersistentDomain(forName: nom) }

        XCTAssertNil(HeureRituelGardee.reprendre(dans: defaults))
        HeureRituelGardee.garder(HeureRituel(DateComponents(hour: 7, minute: 45)), dans: defaults)
        let rendue = try XCTUnwrap(HeureRituelGardee.reprendre(dans: defaults))
        let lue = Calendar.current.dateComponents([.hour, .minute], from: rendue)
        XCTAssertEqual(lue.hour, 7)
        XCTAssertEqual(lue.minute, 45)
        XCTAssertNil(HeureRituelGardee.reprendre(dans: defaults))
        // Le préfixe que la déconnexion efface.
        XCTAssertTrue(HeureRituelGardee.cle.hasPrefix("healthmap_"))
    }

    // MARK: Enregistrement

    func testUnEchecDEnregistrementSeDit() {
        XCTAssertNil(EnregistrementProfil.Issue.enregistre.probleme)
        XCTAssertNil(EnregistrementProfil.Issue.inchange.probleme)
        XCTAssertNotNil(EnregistrementProfil.Issue.echec.probleme)
        XCTAssertNotNil(EnregistrementProfil.Issue.profilChange.probleme)
    }
}
