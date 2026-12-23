import XCTest
import UserNotifications
@testable import HealthMap

@MainActor
final class RappelRituelTests: XCTestCase {
    func testLeRappelSuitLHeureLocaleEtSeRepeteChaqueJour() throws {
        let heure = try XCTUnwrap(HeureRituel(DateComponents(hour: 8, minute: 5)))
        let demande = heure.requete
        let declencheur = try XCTUnwrap(demande.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(declencheur.repeats)
        XCTAssertEqual(declencheur.dateComponents.hour, 8)
        XCTAssertEqual(declencheur.dateComponents.minute, 5)
        XCTAssertNil(declencheur.dateComponents.timeZone)
        XCTAssertNil(declencheur.dateComponents.day)
        XCTAssertNil(declencheur.dateComponents.weekday)
        XCTAssertEqual(HeureRituel(requete: demande), heure)
        XCTAssertEqual(heure.libelle, "8 h 05")
    }

    func testUneModificationRemplaceUniquementLeRappelPersonnel() throws {
        let matin = try XCTUnwrap(HeureRituel(DateComponents(hour: 0, minute: 0)))
        let soir = try XCTUnwrap(HeureRituel(DateComponents(hour: 23, minute: 59)))
        XCTAssertEqual(matin.requete.identifier, soir.requete.identifier)
        XCTAssertFalse(matin.requete.identifier.hasPrefix(RappelsPersonnalises.prefixe))
        XCTAssertEqual(matin.libelle, "0 h 00")
        XCTAssertEqual(soir.libelle, "23 h 59")

        let autre = UNNotificationRequest(identifier: "kiwio.rappel.brief.1",
                                           content: matin.requete.content, trigger: matin.requete.trigger)
        XCTAssertNil(HeureRituel(requete: autre))
    }

    func testLeContenuEstNeutreEtLeToucherOuvreLesComplements() throws {
        let heure = try XCTUnwrap(HeureRituel(DateComponents(hour: 12, minute: 30)))
        let contenu = heure.requete.content
        XCTAssertEqual(contenu.title, "Kiwio")
        XCTAssertEqual(contenu.body, "Un moment pour ton rituel du jour.")
        XCTAssertEqual(contenu.userInfo.count, 1)
        XCTAssertEqual(contenu.userInfo["screen"] as? String, "complements")
    }

    func testLesHorairesIncompletsEtHorsPlageSontIgnores() {
        XCTAssertNil(HeureRituel(DateComponents(minute: 10)))
        XCTAssertNil(HeureRituel(DateComponents(hour: 9)))
        XCTAssertNil(HeureRituel(DateComponents(hour: 24, minute: 0)))
        XCTAssertNil(HeureRituel(DateComponents(hour: 0, minute: 60)))
    }

    func testLeSilenceDansKiwioEtLeRefusSystemePriment() {
        typealias Acces = RappelRituel.Acces
        XCTAssertEqual(Acces.etat(statut: .authorized, actifs: false, zen: false), .coupeDansKiwio)
        XCTAssertEqual(Acces.etat(statut: .authorized, actifs: true, zen: true), .coupeDansKiwio)
        XCTAssertEqual(Acces.etat(statut: .denied, actifs: true, zen: false), .refuseParIOS)
        XCTAssertEqual(Acces.etat(statut: .notDetermined, actifs: true, zen: false), .aDemander)
        XCTAssertEqual(Acces.etat(statut: .provisional, actifs: true, zen: false), .autorise)
        XCTAssertEqual(Acces.etat(statut: .authorized, actifs: true, zen: false), .autorise)
    }
}
