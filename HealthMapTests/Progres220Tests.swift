import XCTest
@testable import HealthMap

/// Progrès 2.2.0 : ce que l'écran dit, et ce qu'il refuse de dire.
@MainActor
final class Progres220Tests: XCTestCase {

    private var calendrier: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris") ?? .current
        c.firstWeekday = 2
        return c
    }()

    private func date(_ jour: Int, _ heure: Int = 12, _ minute: Int = 0) -> Date {
        calendrier.date(from: DateComponents(year: 2026, month: 12, day: jour, hour: heure, minute: minute)) ?? Date()
    }

    private func releve(_ jour: Int, _ score: Int, source: String = ScoreHistoryService.echelle) -> ScoreSnapshot {
        ScoreSnapshot(date: date(jour), score: score, source: source)
    }

    private func apport(_ id: String, _ pct: Int, _ statut: StatutApport?) -> ProgresToileApport {
        ProgresToileApport(id: id, nom: id, court: id, pct: pct, statut: statut)
    }

    private func repas(_ jour: Date) -> MealJournalService.MealRecord {
        MealJournalService.MealRecord(id: UUID().uuidString, consumedAt: jour, slot: .lunch, foods: ["test"],
                                      macros: MealJournalService.MealMacros(),
                                      micros: [MealJournalService.MicroPct(id: "iron", pctRDA: 80)])
    }

    // MARK: - Le héros : « à affiner » n'est pas zéro

    func testDixApportsAAffinerNeDisentPasZero() throws {
        let lecture = try XCTUnwrap(ProgresHerosLecture((0..<10).map { apport("a\($0)", 45, .peuPrecise) }))
        XCTAssertEqual(lecture.legende, "Apports à affiner")
        XCTAssertEqual(lecture.valeur, 10)
        XCTAssertEqual(lecture.total, 10)
        XCTAssertTrue(lecture.estAAffiner)
        XCTAssertNotNil(lecture.precision)
    }

    func testLeHerosCompteLesApportsAuBesoin() throws {
        let lecture = try XCTUnwrap(ProgresHerosLecture([
            apport("a", 100, .couvert), apport("b", 90, .couvert),
            apport("c", 40, .aRenforcer), apport("d", 50, .peuPrecise),
        ]))
        XCTAssertEqual(lecture.legende, "Apports à ton besoin")
        XCTAssertEqual(lecture.valeur, 2)
        XCTAssertEqual(lecture.precision, "1 autre à affiner avec tes repas.")
        XCTAssertFalse(lecture.estAAffiner)
    }

    func testAucunApportAuBesoinDitCeQuiEstARenforcer() throws {
        let lecture = try XCTUnwrap(ProgresHerosLecture([
            apport("a", 40, .aRenforcer), apport("b", 50, .aSurveiller), apport("c", 50, .peuPrecise),
        ]))
        XCTAssertEqual(lecture.legende, "Apports à renforcer")
        XCTAssertEqual(lecture.valeur, 2)
    }

    func testSansApportPasDeHeros() {
        XCTAssertNil(ProgresHerosLecture([]))
    }

    // MARK: - Les jours notés

    func testUnRepasPrevuNEstPasUnJourNote() {
        let notes = ProgresLecture.joursNotes([repas(date(26, 8)), repas(date(26, 20)), repas(date(28)), repas(date(19))],
                                              maintenant: date(26, 12), calendrier: calendrier)
        XCTAssertEqual(notes, [calendrier.startOfDay(for: date(26))])
    }

    func testLesSeptJoursFinissentAujourdhui() {
        let jours = ProgresLecture.derniersJours(7, maintenant: date(26, 0, 5), calendrier: calendrier)
        XCTAssertEqual(jours.count, 7)
        XCTAssertEqual(jours.last, calendrier.startOfDay(for: date(26)))
        XCTAssertEqual(jours.first, calendrier.startOfDay(for: date(20)))
        XCTAssertEqual(ProgresLecture.initiale(jours[6], calendrier: calendrier), "S")
    }

    func testLaSemaineDuMoteurIgnoreLesRepasPrevus() {
        // Jeudi 24 décembre 2026 ; un repas noté, un prévu samedi.
        let resultat = SuiviEngineV4.nutrientCoverage(fortnight: [repas(date(24, 9)), repas(date(26))],
                                                      focusIds: ["iron"], now: date(24, 12), calendar: calendrier)
        let seul = SuiviEngineV4.nutrientCoverage(fortnight: [repas(date(24, 9))],
                                                  focusIds: ["iron"], now: date(24, 12), calendar: calendrier)
        XCTAssertEqual(resultat, seul)
    }

    // MARK: - L'origine de la toile

    func testLaToileDitDOuElleVient() {
        XCTAssertEqual(ProgresLecture.origineDeLaToile(repasPrisEnCompte: false, priseDeSang: false),
                       "D'après ton questionnaire.")
        XCTAssertEqual(ProgresLecture.origineDeLaToile(repasPrisEnCompte: true, priseDeSang: false),
                       "D'après ton questionnaire et tes repas notés.")
        XCTAssertEqual(ProgresLecture.origineDeLaToile(repasPrisEnCompte: true, priseDeSang: true),
                       "D'après ton questionnaire, tes repas notés et ta prise de sang.")
    }

    // MARK: - La courbe du score

    func testUnSeulReleveNAPasDeTendance() {
        let serie = ScoreCourbeCalcul.serie([], scoreDuJour: 62, jours: 7, maintenant: date(26), calendrier: calendrier)
        XCTAssertEqual(serie.count, 7)
        XCTAssertEqual(serie.last?.score, 62)
        XCTAssertNil(ScoreCourbeCalcul.tendance(serie))
        XCTAssertTrue(ScoreCourbeCalcul.liaisons(serie).isEmpty)
    }

    func testDeuxRelevesDonnentUneTendance() {
        let serie = ScoreCourbeCalcul.serie([releve(25, 58)], scoreDuJour: 62, jours: 7,
                                            maintenant: date(26), calendrier: calendrier)
        XCTAssertEqual(ScoreCourbeCalcul.tendance(serie)?.pastille, "+4 points depuis hier")
        XCTAssertEqual(ScoreCourbeCalcul.tendance(serie)?.reponse, "Oui, ça avance.")
    }

    func testUnTrouEstUnPontJamaisUnTraitPlein() {
        let serie = ScoreCourbeCalcul.serie([releve(24, 60), releve(21, 58), releve(20, 57)], scoreDuJour: nil,
                                            jours: 7, maintenant: date(26), calendrier: calendrier)
        XCTAssertEqual(ScoreCourbeCalcul.liaisons(serie).map { $0.plein }, [true, false])
        XCTAssertEqual(ScoreCourbeCalcul.suites(serie), [[0, 1], [4]])
        XCTAssertNil(serie.last?.score, "aucun relevé aujourd'hui : pas de point")
    }

    func testUneAutreEchelleNEntreJamaisDansLaCourbe() {
        let serie = ScoreCourbeCalcul.serie([releve(25, 81, source: "analysis"), releve(24, 60)], scoreDuJour: 61,
                                            jours: 7, maintenant: date(26), calendrier: calendrier)
        XCTAssertEqual(ScoreCourbeCalcul.releves(serie).compactMap { serie[$0].score }, [60, 61])
    }

    func testLeScoreDuJourRemplaceLeReleveDuMatin() {
        let serie = ScoreCourbeCalcul.serie([releve(26, 55)], scoreDuJour: 63, jours: 7,
                                            maintenant: date(26, 20), calendrier: calendrier)
        XCTAssertEqual(serie.last?.score, 63)
    }

    func testLaPeriodeNeDepassePasLHistorique() {
        let deux = [releve(26, 60), releve(24, 58)]
        XCTAssertEqual(ScoreCourbeCalcul.joursUtiles(deux, periode: 90, maintenant: date(26), calendrier: calendrier), 7)
        XCTAssertEqual(ScoreCourbeCalcul.joursUtiles([releve(6, 58)], periode: 90,
                                                     maintenant: date(26), calendrier: calendrier), 21)
        XCTAssertEqual(ScoreCourbeCalcul.joursUtiles([releve(6, 58)], periode: 7,
                                                     maintenant: date(26), calendrier: calendrier), 7)
    }

    func testLEchelleVaDeZeroACent() {
        let cadre = CGRect(x: 0, y: 0, width: 70, height: 118)
        let bas = ScoreGeometrie.point(0, score: 0, sur: 7, dans: cadre)
        let haut = ScoreGeometrie.point(6, score: 100, sur: 7, dans: cadre)
        XCTAssertEqual(bas.y - haut.y, 100, accuracy: 0.001)
        XCTAssertEqual(bas.x, 5, accuracy: 0.001)
        XCTAssertEqual(haut.x, 65, accuracy: 0.001)
    }

    func testStableNAnnonceNiHausseNiDuree() {
        XCTAssertEqual(ScoreTendance(ecart: 0, jours: 6).pastille, "Stable")
        XCTAssertEqual(ScoreTendance(ecart: 1, jours: 6).reponse, "C'est stable.")
        XCTAssertEqual(ScoreTendance(ecart: 5, jours: 21).pastille, "+5 points en 3 semaines")
        XCTAssertEqual(ScoreTendance(ecart: -3, jours: 6).reponse, "Ça baisse un peu.")
    }

    // MARK: - Les ressentis

    func testLaCourbeAttendTroisReponses() {
        func phrase(_ n: Int, verrouille: Bool = false) -> String {
            ProgresLecture.phraseRessenti(reponses: n, depuis: "12 déc.", verdict: "Mieux", mieux: true,
                                          libelleMieux: "Moins de fatigue", verrouille: verrouille)
        }
        XCTAssertEqual(phrase(1), "Encore 2 réponses et ta courbe apparaît")
        XCTAssertEqual(phrase(2), "Encore 1 réponse et ta courbe apparaît")
        XCTAssertEqual(phrase(3), "Moins de fatigue depuis le 12 déc.")
        // En gratuit : un compte, jamais un sens ni une courbe promise.
        XCTAssertEqual(phrase(3, verrouille: true), "3 réponses notées")
        XCTAssertEqual(phrase(1, verrouille: true), "1 réponse notée")
    }

    func testVersLeHautVeutToujoursDireMieux() throws {
        let depart = date(24)
        func hauteurs(_ dir: SymptomDir, _ mieux: Bool) -> [CGFloat] {
            let serie = SuiviEngineV4.serieQuotidienne(depart: depart,
                                                       reponses: [(jour: date(24), ressenti: 0), (jour: date(25), ressenti: 0),
                                                                  (jour: date(26), ressenti: 0)],
                                                       dir: dir, now: date(26), calendar: calendrier)
            return ProgresReponses.hauteurs(serie, mieuxVersLeHaut: mieux)
        }
        let probleme = hauteurs(.lowerBetter, false)
        let objectif = hauteurs(.higherBetter, true)
        XCTAssertGreaterThan(try XCTUnwrap(probleme.last), try XCTUnwrap(probleme.first))
        XCTAssertGreaterThan(try XCTUnwrap(objectif.last), try XCTUnwrap(objectif.first))
    }

    func testLesSemainesDeReponsesComptentLesJours() {
        let reponses = [(jour: date(26), ressenti: 0), (jour: date(20), ressenti: 1), (jour: date(19), ressenti: 0)]
        let semaines = ProgresReponses.semaines(reponses, nombre: 2, maintenant: date(26), calendrier: calendrier)
        XCTAssertEqual(semaines.map(\.repondus), [1, 2])
        XCTAssertEqual(semaines.map(\.mieux), [1, 1])
    }

    func testUnSymptomeEnDoubleNEstPoseQuUneFois() {
        XCTAssertEqual(ProgresLecture.sansDoublon(["a", "b", "a"]) { $0 }, ["a", "b"])
    }

    func testDesCheveuxCassantsNeParlentPasDeChute() {
        XCTAssertEqual(SymptomTrend.make(from: "Cheveux cassants").betterLabel, "Plus solides")
        XCTAssertEqual(SymptomTrend.make(from: "Chute de cheveux").betterLabel, "Moins de chute")
    }

    func testLesMotsCourtsSeLisentEnEntier() {
        // « las » se cachait dans « classique ».
        XCTAssertNotEqual(SymptomTrend.make(from: "Migraine classique").noun, "ta fatigue")
        XCTAssertEqual(SymptomTrend.make(from: "Toujours las").noun, "ta fatigue")
    }

    // MARK: - Le jour, le fuseau, l'horloge

    func testLaCleDuJourSuitLeFuseau() throws {
        let paris = try XCTUnwrap(TimeZone(identifier: "Europe/Paris"))
        let sydney = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let soir = date(26, 23, 58)
        XCTAssertEqual(CleDuJour.texte(soir, fuseau: paris), "2026-12-26")
        XCTAssertEqual(CleDuJour.texte(soir, fuseau: sydney), "2026-12-27")
    }

    // MARK: - Depuis le premier bilan

    func testSeulsLesVraisMouvementsSeMontrent() {
        let apports = [apport("fer", 58, nil), apport("zinc", 42, nil), apport("calcium", 70, nil), apport("iode", 50, nil)]
        let lignes = ProgresDepuisLeDepart.lignes(apports: apports, depart: ["fer": 42, "zinc": 40, "calcium": 90])
        XCTAssertEqual(lignes.map(\.id), ["calcium", "fer"])
        XCTAssertTrue(ProgresDepuisLeDepart.lignes(apports: apports, depart: nil).isEmpty)
    }

    // MARK: - Le rappel du soir

    func testLeRappelDuSoirNAttendQuUnMoment() {
        let touche = date(26, 19, 30)
        DemandeDePoint.poser(a: touche)
        XCTAssertTrue(DemandeDePoint.attend(a: touche.addingTimeInterval(5)))
        // Une minute plus tard, la question ne surgit plus sous le doigt.
        XCTAssertFalse(DemandeDePoint.attend(a: touche.addingTimeInterval(60)))
        DemandeDePoint.oublier()
        XCTAssertFalse(DemandeDePoint.attend(a: touche))
    }

    func testUneFeuilleOuverteGardeLesAutresFenetresPourApres() {
        var ecran = EcranCourant()
        ecran.surLeJournal = false
        XCTAssertTrue(ecran.accepte(.brief))
        ecran.feuilleOuverte = true
        XCTAssertFalse(ecran.accepte(.brief))
        XCTAssertFalse(ecran.accepte(.recapBilan))
    }
}
