import Combine
import XCTest
@testable import HealthMap

/// La file des surcouches (2.2.0). Deux bugs vécus par de vraies personnes sont
/// à l'origine de ces règles : un écran flou qu'on ne pouvait plus quitter, et
/// le voile du tutoriel posé sur une photo en cours.
final class Socle220Tests: XCTestCase {

    private let journal = EcranCourant(tutorielAMontrer: true)

    private func ecran(_ change: (inout EcranCourant) -> Void) -> EcranCourant {
        var copie = journal
        change(&copie)
        return copie
    }

    /// Tous les écrans possibles : 2^6.
    private var tousLesEcrans: [EcranCourant] {
        (0..<64).map { n in
            EcranCourant(
                surLeJournal: n & 1 != 0, saisieEnCours: n & 2 != 0, feuilleOuverte: n & 4 != 0,
                auPremierPlan: n & 8 != 0, tutorielAMontrer: n & 16 != 0, captures: n & 32 != 0
            )
        }
    }

    // MARK: Jamais bloqué

    /// Dix mille événements au hasard (graine fixe) : à aucun moment un voile
    /// n'est à l'écran là où il n'a pas sa place, et à écran libre la file ne
    /// reste jamais muette avec quelqu'un dedans.
    func testAucuneSuiteDEvenementsNeBloqueLEcran() {
        var alea = Congruence(etat: 220)
        var ordre = OrdreDesSurcouches()
        let ecrans = tousLesEcrans
        var courant = journal

        for tour in 0..<10_000 {
            let surcouche = Surcouche.allCases[Int(alea.next() % UInt64(Surcouche.allCases.count))]
            switch alea.next() % 6 {
            case 0, 1: ordre.demander(surcouche, sur: courant)
            case 2: ordre.retirer(surcouche, sur: courant)
            case 3: ordre.refermer(surcouche)
            case 4: ordre.modaleApparue(surcouche)
            default:
                courant = ecrans[Int(alea.next() % UInt64(ecrans.count))]
                ordre.avancer(sur: courant)
            }

            if let active = ordre.active {
                XCTAssertFalse(ordre.attente.contains(active), "tour \(tour)")
                if active.nature != .modale {
                    XCTAssertTrue(courant.accepte(active), "tour \(tour) : \(active) sur \(courant)")
                }
            } else if courant.auPremierPlan {
                XCTAssertFalse(ordre.attente.contains { courant.accepte($0) }, "tour \(tour) : file muette")
            }
        }
    }

    /// Une photo commence pendant le tutoriel : le voile s'en va tout de suite,
    /// et le tutoriel revient une fois la photo finie.
    func testUnePhotoRetireLeVoileDuTutoriel() {
        var ordre = OrdreDesSurcouches()
        ordre.demander(.tutoriel, sur: journal)
        XCTAssertEqual(ordre.active, .tutoriel)

        ordre.avancer(sur: ecran { $0.saisieEnCours = true })
        XCTAssertNil(ordre.active)
        XCTAssertTrue(ordre.contient(.tutoriel))

        ordre.avancer(sur: journal)
        XCTAssertEqual(ordre.active, .tutoriel)
    }

    /// L'étape du tutoriel qui vit dans la feuille de dictée ne retient rien.
    func testUneEtapeSansEcranLaissePasserLesAutres() {
        var ordre = OrdreDesSurcouches()
        let sansEcran = ecran { $0.tutorielAMontrer = false }
        ordre.demander(.tutoriel, sur: sansEcran)
        XCTAssertNil(ordre.active)
        ordre.demander(.gratification, sur: sansEcran)
        XCTAssertEqual(ordre.active, .gratification)
    }

    /// Une étape à la racine a toujours un bouton de sortie ; les deux autres
    /// n'y posent aucun voile.
    func testChaqueEtapeDuTutorielEstSoitVisibleSoitSansVoile() {
        let aLaRacine: [TutorielEtape] = [.bienvenue, .bouton, .valeur, .suite]
        for etape in aLaRacine { XCTAssertTrue(etape.seMontreALaRacine) }
        XCTAssertFalse(TutorielEtape.verifier.seMontreALaRacine)
        XCTAssertFalse(TutorielEtape.dicter.seMontreALaRacine)
    }

    // MARK: Une à la fois, dans l'ordre

    func testUneSurcoucheNEnCouvreJamaisUneAutre() {
        var ordre = OrdreDesSurcouches()
        ordre.demander(.offreAnnuelle, sur: journal)
        ordre.demander(.gratification, sur: journal)
        ordre.demander(.recapBilan, sur: journal)
        XCTAssertEqual(ordre.active, .offreAnnuelle, "On n'arrache pas ce qui est lu")

        ordre.retirer(.offreAnnuelle, sur: journal)
        XCTAssertEqual(ordre.active, .recapBilan)
    }

    /// Après le questionnaire : l'écran d'attente sort, puis récap, puis
    /// invitation, puis tutoriel. Chacun attend que le précédent soit sorti.
    func testLEnchainementApresLeQuestionnaire() {
        var ordre = OrdreDesSurcouches()
        let attente = ecran { $0.feuilleOuverte = true }
        ordre.demander(.tutoriel, sur: attente)
        ordre.demander(.recapBilan, sur: attente)
        XCTAssertNil(ordre.active, "L'écran d'attente est encore là")

        ordre.avancer(sur: journal)
        XCTAssertEqual(ordre.active, .recapBilan)
        ordre.modaleApparue(.recapBilan)
        ordre.demander(.invitationNotifs, sur: journal)

        ordre.refermer(.recapBilan)
        ordre.avancer(sur: journal)
        XCTAssertEqual(ordre.active, .recapBilan, "Il est encore en train de sortir")
        XCTAssertTrue(ordre.enSortie)

        ordre.retirer(.recapBilan, sur: journal)
        XCTAssertEqual(ordre.active, .invitationNotifs)
        ordre.retirer(.invitationNotifs, sur: journal)
        XCTAssertEqual(ordre.active, .tutoriel)
    }

    func testLeBandeauCedeSaPlacePuisRevient() {
        var ordre = OrdreDesSurcouches()
        ordre.demander(.propositionBrief, sur: journal)
        XCTAssertEqual(ordre.active, .propositionBrief)
        ordre.demander(.tutoriel, sur: journal)
        XCTAssertEqual(ordre.active, .tutoriel)
        ordre.retirer(.tutoriel, sur: journal)
        XCTAssertEqual(ordre.active, .propositionBrief)
    }

    // MARK: Où, et quand

    /// Rien ne s'ouvre seul ailleurs que sur le Journal, ni en photo, ni sous
    /// une feuille, ni pendant les captures.
    func testLesConditionsDeChaqueSurcouche() {
        let ailleurs = ecran { $0.surLeJournal = false }
        let photo = ecran { $0.saisieEnCours = true }
        let feuille = ecran { $0.feuilleOuverte = true }
        for surcouche in Surcouche.allCases {
            if surcouche == .decouverteWidgets {
                XCTAssertFalse(journal.accepte(surcouche), "Le tutoriel reste prioritaire.")
                XCTAssertTrue(EcranCourant().accepte(surcouche))
                XCTAssertFalse(EcranCourant(surLeJournal: false).accepte(surcouche))
                XCTAssertFalse(EcranCourant(captures: true).accepte(surcouche))
            } else {
                XCTAssertTrue(journal.accepte(surcouche), "\(surcouche)")
            }
            XCTAssertFalse(photo.accepte(surcouche), "\(surcouche)")
            XCTAssertFalse(feuille.accepte(surcouche), "\(surcouche)")
            if surcouche.nature != .modale { XCTAssertFalse(ailleurs.accepte(surcouche), "\(surcouche)") }
        }
        let captures = ecran { $0.captures = true }
        XCTAssertEqual(Surcouche.allCases.filter { captures.accepte($0) }, [.recapBilan, .brief, .tutoriel])
    }

    func testLeGuideAttendLaFinDuRecuEtRendLaMain() {
        let libre = EcranCourant()
        var ordre = OrdreDesSurcouches()
        ordre.demander(.gratification, sur: libre)
        ordre.demander(.decouverteWidgets, sur: libre)
        XCTAssertEqual(ordre.active, .gratification)
        ordre.retirer(.gratification, sur: libre)
        XCTAssertEqual(ordre.active, .decouverteWidgets)
        ordre.modaleApparue(.decouverteWidgets)
        ordre.refermer(.decouverteWidgets)
        ordre.retirer(.decouverteWidgets, sur: libre)
        XCTAssertNil(ordre.active)
    }

    func testRienNeSOuvreHorsDuPremierPlan() {
        var ordre = OrdreDesSurcouches()
        let derriere = ecran { $0.auPremierPlan = false }
        ordre.demander(.gratification, sur: derriere)
        XCTAssertNil(ordre.active)
        ordre.avancer(sur: journal)
        XCTAssertEqual(ordre.active, .gratification)
        // Un centre de notifications déplié ne retire pas ce qu'on lisait.
        ordre.avancer(sur: derriere)
        XCTAssertEqual(ordre.active, .gratification)
    }

    // MARK: Une présentation avalée par iOS

    func testUneModaleJamaisAfficheeRendSaPlace() {
        var ordre = OrdreDesSurcouches()
        ordre.demander(.brief, sur: journal)
        XCTAssertTrue(ordre.rattraperUneModaleAvalee())
        XCTAssertNil(ordre.active)
        ordre.avancer(sur: journal)
        XCTAssertEqual(ordre.active, .brief, "Elle retente sa chance")

        ordre.modaleApparue(.brief)
        XCTAssertFalse(ordre.rattraperUneModaleAvalee(), "Affichée : on n'y touche pas")
    }

    @MainActor
    func testLaPresenceSuitLaFile() {
        let file = FileDesSurcouches()
        file.actualiser(journal)
        file.demander(.brief)
        XCTAssertTrue(file.presence(.brief).wrappedValue)
        // Demandée à l'instant : elle s'ouvre, on ne la relance pas.
        file.reveiller()
        XCTAssertTrue(file.presence(.brief).wrappedValue)

        file.presence(.brief).wrappedValue = false
        XCTAssertFalse(file.presence(.brief).wrappedValue)
        XCTAssertEqual(file.active, .brief, "Sa place n'est rendue qu'une fois sortie")
        file.retirer(.brief)
        XCTAssertNil(file.active)
        XCTAssertTrue(file.estLibre(pour: .offreAnnuelle))
    }

    // MARK: Lancement

    /// La lecture d'avance ne montre jamais une copie périmée ni effacée.
    func testLaLectureDAvanceSuitLesEcritures() {
        let compte = "22022022-2222-3333-4444-555555555555"
        CopieDeDemarrage.toutEffacer()
        var profil = UserProfile.empty
        profil.firstName = "Avant"
        CopieDeDemarrage.memoriser(profil: profil, userId: compte)
        CopieDeDemarrage.attendreLesEcritures()

        CopieDeDemarrage.precharger()
        XCTAssertEqual(CopieDeDemarrage.profil(userId: compte)?.profil.firstName, "Avant")

        profil.firstName = "Apres"
        CopieDeDemarrage.memoriser(profil: profil, userId: compte)
        CopieDeDemarrage.attendreLesEcritures()
        XCTAssertEqual(CopieDeDemarrage.profil(userId: compte)?.profil.firstName, "Apres")

        CopieDeDemarrage.precharger()
        CopieDeDemarrage.toutEffacer()
        CopieDeDemarrage.attendreLesEcritures()
        XCTAssertNil(CopieDeDemarrage.profil(userId: compte))
    }

    /// Recalculer sans rien de nouveau ne réveille aucun onglet.
    @MainActor
    func testUnCalculIdentiqueNePublieRien() {
        let vm = DashboardViewModel()
        vm.profile = profilComplet()
        vm.computeLocalScores()
        let (registre, statuts, score) = (vm.registre, vm.statuts, vm.healthScore)

        var publications = 0
        let abonnement = vm.objectWillChange.sink { publications += 1 }
        vm.computeLocalScores()
        abonnement.cancel()

        XCTAssertEqual(publications, 0)
        XCTAssertEqual(vm.registre.mapValues(\.score), registre.mapValues(\.score))
        XCTAssertEqual(vm.statuts, statuts)
        XCTAssertEqual(vm.healthScore, score)
    }

    /// Les calculs gardés suivent le profil : changer une réponse les refait.
    @MainActor
    func testLesCalculsGardesSuiventLeProfil() {
        let vm = DashboardViewModel()
        vm.profile = profilComplet()
        vm.computeLocalScores()
        let avant = vm.registre.mapValues(\.score)
        vm.profile.completed = false
        vm.computeLocalScores()
        XCTAssertTrue(vm.statuts.isEmpty)
        vm.profile.completed = true
        vm.computeLocalScores()
        XCTAssertEqual(vm.registre.mapValues(\.score), avant)
    }

    private func profilComplet() -> UserProfile {
        var profil = UserProfile.empty
        profil.completed = true
        return profil
    }

    // MARK: Historique du score

    private func historique() throws -> ScoreHistoryService {
        let nom = "socle220.historique"
        let defauts = try XCTUnwrap(UserDefaults(suiteName: nom))
        defauts.removePersistentDomain(forName: nom)
        return ScoreHistoryService(defauts: defauts)
    }

    private func jour(_ texte: String) throws -> Date {
        try XCTUnwrap(DateFormatters.yyyyMMdd.date(from: texte))
    }

    func testUnSeulPointParJourEtParCompte() throws {
        let service = try historique()
        let matin = try jour("2026-12-26")
        service.garderSurLAppareil(userId: "a", score: 62, maintenant: matin)
        service.garderSurLAppareil(userId: "a", score: 70, maintenant: matin.addingTimeInterval(3600))
        service.garderSurLAppareil(userId: "b", score: 40, maintenant: matin)
        XCTAssertEqual(service.pointsGardes(userId: "a"), [.init(jour: "2026-12-26", score: 62)])
        XCTAssertEqual(service.pointsGardes(userId: "b"), [.init(jour: "2026-12-26", score: 40)])
    }

    func testUnScoreNulNeSeNotePas() throws {
        let service = try historique()
        XCTAssertNil(service.garderSurLAppareil(userId: "a", score: 0, maintenant: Date()))
        XCTAssertNil(service.garderSurLAppareil(userId: "", score: 50, maintenant: Date()))
        XCTAssertTrue(service.pointsGardes(userId: "a").isEmpty)
    }

    func testLHistoriqueSArreteAQuatreVingtDixPoints() throws {
        let service = try historique()
        let debut = try jour("2026-12-26")
        for n in 0..<120 {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: n, to: debut))
            service.garderSurLAppareil(userId: "a", score: 50, maintenant: date)
        }
        XCTAssertEqual(service.pointsGardes(userId: "a").count, 90)
    }

    /// Le serveur passe avant l'appareil, et l'écart ne parle pas de semaine
    /// pour deux jours.
    func testLeJourEnDoubleEtLEcart() throws {
        let service = try historique()
        let lundi = ScoreSnapshot(date: try jour("2026-12-28"), score: 60, source: ScoreHistoryService.echelle)
        let double = ScoreSnapshot(date: try jour("2026-12-28"), score: 10, source: "appareil")
        let mercredi = ScoreSnapshot(date: try jour("2026-12-30"), score: 65, source: ScoreHistoryService.echelle)
        let releves = ScoreHistoryService.unParJour([lundi, double, mercredi])
        XCTAssertEqual(releves.map(\.score), [65, 60])
        XCTAssertEqual(service.getScoreDelta(history: releves).text, "+5 points en 2 jours")
    }

    /// Avant toute lecture au serveur, le score est provisoire.
    @MainActor
    func testUnScoreProvisoireNeSEnregistrePas() {
        let vm = DashboardViewModel()
        vm.profile = profilComplet()
        vm.computeLocalScores()
        XCTAssertNil(vm.scoreAEnregistrer)
    }

    // MARK: Le film de fin de questionnaire

    /// Quelqu'un ferme le questionnaire en plein film : la suite reprend.
    @MainActor
    func testFermerLeQuestionnaireRendLaMain() async throws {
        let vm = DashboardViewModel()
        vm.filmCommence()
        XCTAssertTrue(vm.gateContournee)
        vm.questionnaireSorti()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(vm.gateContournee)
    }
}

/// Générateur à graine fixe : un échec se rejoue à l'identique.
private struct Congruence: RandomNumberGenerator {
    var etat: UInt64
    mutating func next() -> UInt64 {
        etat = etat &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return etat >> 16
    }
}
