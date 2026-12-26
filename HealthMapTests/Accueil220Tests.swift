import SwiftUI
import XCTest
@testable import HealthMap

/// Le film de fin de questionnaire se joue en entier avec les clips présents.
///
/// Des clips manquent encore (leur calcul prend des heures). Ces tests prennent
/// les dix-sept films de référence, qui couvrent tous les parcours, et les
/// jouent image par image avec ce que l'app embarque vraiment.
final class Accueil220FilmTests: XCTestCase {

    private struct Reference: Decodable {
        struct Film: Decodable { let film: FilmBilan }
        let films: [Film]
    }

    private func films() throws -> [FilmBilan] {
        let bundle = Bundle(for: Accueil220FilmTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "film-moteur", withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: "film-moteur", withExtension: "json"))
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url)).films.map(\.film)
    }

    /// Ce que l'image a de plus lumineux : un clip, un anneau, l'horizon ou le soleil.
    private func lumiere(_ e: FilmEtat) -> Double {
        let clips = e.clips.map(\.op).max() ?? 0
        let anneaux = e.anneaux.map { $0.eclat + $0.piste }.max() ?? 0
        return max(clips, anneaux, e.horizon.w, e.soleil.w)
    }

    /// Chaque parcours, du premier mot au bouton, avec les seuls clips de l'app :
    /// aucun clip réclamé qui n'existe pas, aucune image noire, aucun à-coup.
    func testChaqueParcoursSeJoueEnEntierAvecLesClipsPresents() throws {
        let presents = FilmRessources.clips
        XCTAssertFalse(presents.isEmpty, "Aucun clip dans l'app")
        for (n, film) in try films().enumerated() {
            let moteur = FilmMoteur(film, reperes: FilmRessources.reperes, clips: presents)
            XCTAssertEqual(moteur.scenes.count, film.scenes.count, "film \(n) : une scène manque")
            XCTAssertEqual(moteur.duree, film.scenes.reduce(0) { $0 + $1.d }, accuracy: 1e-6, "film \(n) : la durée change")
            XCTAssertEqual(FilmTextes(moteur).blocs.count,
                           FilmTextes(FilmMoteur(film, reperes: FilmRessources.reperes)).blocs.count, "film \(n) : un texte manque")
            var avant: FilmEtat?
            for t in stride(from: 0.0, through: moteur.duree + 1, by: 1.0 / 60) {
                let e = moteur.etat(a: t), ou = "film \(n) à \(t) s"
                for clip in e.clips where !presents.contains(clip.nom) { return XCTFail("\(ou) : \(clip.nom) n'est pas dans l'app") }
                // Le fondu d'ouverture part du noir, exprès.
                if t > 0.25, lumiere(e) < 0.3 { return XCTFail("\(ou) : image noire") }
                if let avant {
                    if abs(e.soleil.w - avant.soleil.w) > 0.45 { return XCTFail("\(ou) : le soleil saute") }
                    if abs(e.horizon.w - avant.horizon.w) > 0.3 { return XCTFail("\(ou) : l'horizon saute") }
                    if abs((e.centre?.op ?? 0) - (avant.centre?.op ?? 0)) > 0.3 { return XCTFail("\(ou) : le chiffre saute") }
                }
                avant = e
            }
        }
    }

    /// Un geste sans son clip montre quand même son résultat, « de 45 % à 70 % ».
    func testUnGesteSansClipMontreSonResultat() throws {
        var gestes = 0
        for film in try films() {
            let moteur = FilmMoteur(film, reperes: FilmRessources.reperes, clips: [])
            for plan in moteur.plans where plan.v == "geste" {
                gestes += 1
                let scene = plan.s[0].scene
                let a = try XCTUnwrap(scene.a)
                let lu = try XCTUnwrap(moteur.etat(a: plan.t1 - 0.6).centre)
                XCTAssertEqual(lu.pct, Int(a.rounded()), "\(scene.phrase)")
                XCTAssertGreaterThan(lu.op, 0.8)
                XCTAssertEqual(lu.vert > 0.5, a >= 95, "Le vert dit « besoin atteint », rien d'autre")
            }
        }
        XCTAssertGreaterThan(gestes, 10)
    }

    /// Un clip ajouté plus tard reprend sa place sans changer le code.
    func testUnClipAjouteReprendSaPlace() throws {
        let tous = Set(FilmMoteur.filmes.keys)
        for clip in tous {
            for film in try films() {
                for scene in film.scenes where scene.visuel == clip {
                    XCTAssertNotEqual(FilmMoteur.remplacant(scene, tous.subtracting([clip])), clip)
                    XCTAssertEqual(FilmMoteur.remplacant(scene, [clip]), clip)
                }
            }
        }
        for film in try films() {
            let complet = FilmMoteur(film, reperes: FilmRessources.reperes)
            XCTAssertFalse(complet.plans.contains(where: \.secours), "Avec tous les clips, rien n'est remplacé")
        }
    }

    /// VoiceOver dit la jauge que l'image montre.
    func testLaJaugeDUnGesteSeLit() throws {
        let json = """
        {"version": 1, "scenes": [
          {"visuel": "aube", "phrase": ["Bonjour"], "d": 3},
          {"visuel": "anneaux", "phrase": ["Trois besoins"], "d": 4, "anneaux": [{"id": "fiber", "nom": "Fibres", "pct": 45}]},
          {"visuel": "leafygreen", "apport": "fiber", "phrase": ["Ajoute des lentilles"], "d": 5, "de": 45, "a": 70}
        ]}
        """
        let film = try JSONDecoder().decode(FilmBilan.self, from: Data(json.utf8))
        XCTAssertTrue(film.estJouable)
        XCTAssertTrue(film.scenes[2].enClair.contains("De 45 % à 70 % de tes besoins."), film.scenes[2].enClair)
    }

    /// Une réponse que le moteur ne sait pas dessiner est refusée, elle ne ferme pas l'app.
    func testUnFilmHorsCadreNeSeJouePas() throws {
        func film(_ anneaux: String, premiere: String = "aube") throws -> FilmBilan {
            let json = """
            {"version": 1, "scenes": [
              {"visuel": "\(premiere)", "phrase": ["Bonjour"], "d": 3},
              {"visuel": "anneaux", "phrase": ["Tes besoins"], "d": 4, "anneaux": [\(anneaux)]},
              {"visuel": "aube", "phrase": ["À toi"], "d": 4}
            ]}
            """
            return try JSONDecoder().decode(FilmBilan.self, from: Data(json.utf8))
        }
        let un = #"{"id": "a", "nom": "Fer", "pct": 40}"#
        XCTAssertTrue(try film(un).estJouable)
        XCTAssertFalse(try film([un, un, un, un].joined(separator: ",")).estJouable, "Quatre anneaux")
        XCTAssertFalse(try film(#"{"id": "a", "nom": "Fer", "pct": 140}"#).estJouable, "Plus de 100 %")
        XCTAssertFalse(try film(un, premiere: "anneaux").estJouable, "Deux constats")
    }
}

/// Le questionnaire ne perd rien et dit la vérité quand l'envoi échoue.
@MainActor
final class Accueil220QuestionnaireTests: XCTestCase {

    func testUnEchecDEnvoiDitQuoiFaire() {
        XCTAssertEqual(QuestionnaireViewModel.message(pour: URLError(.notConnectedToInternet)), QuestionnaireViewModel.horsLigne)
        XCTAssertTrue(QuestionnaireViewModel.message(pour: URLError(.timedOut)).contains("trop de temps"))
        let jeton = NSError(domain: "postgrest", code: 1, userInfo: [NSLocalizedDescriptionKey: "JWT expired"])
        XCTAssertEqual(QuestionnaireViewModel.message(pour: jeton), QuestionnaireViewModel.sessionExpiree)
        XCTAssertTrue(QuestionnaireViewModel.estUnJetonExpire(jeton))
        XCTAssertFalse(QuestionnaireViewModel.estUnJetonExpire(URLError(.timedOut)))
    }

    /// Un premier bilan réussi ne fait plus passer un second envoi raté pour réussi.
    func testUnSecondEnvoiRateNePassePasPourReussi() async {
        let vm = QuestionnaireViewModel()
        vm.profile.completed = true
        vm.profile.age = "14"
        let envoye = await vm.submitQuestionnaire()
        XCTAssertFalse(envoye)
        XCTAssertFalse(vm.suiteEnPreparation)
        XCTAssertFalse(vm.isSubmitting)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testLeBrouillonEstRangeParCompte() {
        let a = UUID().uuidString, b = UUID().uuidString
        XCTAssertNotEqual(QuestionnaireViewModel.cleDuBrouillon(compte: a), QuestionnaireViewModel.cleDuBrouillon(compte: b))
        XCTAssertTrue(QuestionnaireViewModel.cleDuBrouillon(compte: a).hasSuffix(a))
    }
}

/// La connexion : une adresse mal écrite se voit avant l'envoi, un refus dit la suite.
final class Accueil220ConnexionTests: XCTestCase {

    func testUneAdresseIncompleteEstVueAvantLEnvoi() {
        for bonne in ["a@b.fr", " Marie.Dupont@Gmail.com ", "prenom+kiwio@mail.example.co.uk"] {
            XCTAssertTrue(AdresseEmail.estValide(bonne), bonne)
        }
        for fausse in ["", "marie", "marie@", "@gmail.com", "marie@gmail", "marie@@gmail.com", "marie@gmail.", "marie@.com"] {
            XCTAssertFalse(AdresseEmail.estValide(fausse), fausse)
        }
        XCTAssertEqual(AdresseEmail.nettoyee(" Marie.Dupont@Gmail.com\n"), "marie.dupont@gmail.com")
    }

    func testUneFauteDeFrappeConnueSeCorrigeDUnToucher() {
        XCTAssertEqual(AdresseEmail.proposition("Marie@gmial.com"), "marie@gmail.com")
        XCTAssertEqual(AdresseEmail.proposition("marie@orage.fr"), "marie@orange.fr")
        XCTAssertNil(AdresseEmail.proposition("marie@gmail.com"))
        XCTAssertNil(AdresseEmail.proposition("marie"))
    }

    func testUnRefusProposeSaSuite() {
        XCTAssertEqual(SuiteDuRefus(apres: "Un compte existe déjà avec cet email."), .seConnecter)
        XCTAssertEqual(SuiteDuRefus(apres: "Email ou mot de passe incorrect."), .motDePasseOublie)
        XCTAssertEqual(SuiteDuRefus(apres: "On t'a envoyé un mail de confirmation."), .seConnecter)
        XCTAssertEqual(SuiteDuRefus(apres: "Erreur réseau. Vérifie ta connexion et réessaie."), .aucune)
    }
}

/// Le récap : la sortie ne se perd jamais, la pause tient, l'abonnement ouvre tout.
@MainActor
final class Accueil220RecapTests: XCTestCase {

    /// Deux signaux de sécurité, trois apports, deux interactions : la séquence
    /// la plus longue possible (quinze slides avant la coupe).
    private func sequenceLaPlusLongue(estPremium: Bool = false) -> [RecapSlide] {
        func apport(_ id: String, _ nom: String, _ pct: Int) -> ApportV2 {
            var a = ApportV2()
            a.id = id
            a.nom = nom
            a.statut = .aCombler
            a.pctBesoin = pct
            var premier = AlimentV2()
            premier.nom = "Lentilles"
            var second = AlimentV2()
            second.nom = "Sardines"
            a.aliments = [premier, second]
            return a
        }
        func interaction(_ titre: String) -> InteractionV2 {
            var i = InteractionV2()
            i.tipBold = titre
            i.tipRest = "Le détail."
            return i
        }
        var symptome = SymptomeV2()
        symptome.id = "fatigue"
        symptome.nom = "Fatigue"
        symptome.causes = ["Sommeil court"]

        var bilan = BilanV2()
        bilan.apports = [apport("iron", "Fer", 38), apport("vitD", "Vitamine D", 45), apport("zinc", "Zinc", 50)]
        bilan.interactions = [interaction("Le thé avec le repas"), interaction("Le café aussi")]
        bilan.symptomes = [symptome]
        var analyse = AIAnalysisV2()
        analyse.contract = "v2"
        analyse.score = 62
        analyse.besoinsNourris = 4
        analyse.bilan = bilan
        return RecapBuilder.construire(
            analyse: analyse, prenom: "Marie", réponses: 40,
            alertesSecurite: ["Un avis médical est utile.", "Parles-en à ton médecin."],
            estPremium: estPremium
        )
    }

    func testLaSequenceLaPlusLongueGardeSaDernierePage() {
        let slides = sequenceLaPlusLongue()
        XCTAssertLessThanOrEqual(slides.count, RecapBuilder.maxSlides)
        XCTAssertEqual(slides.last?.estLaFin, true, "La dernière page porte la sortie : elle ne se coupe pas")
        XCTAssertEqual(slides.filter { $0.typeName == "securite" }.count, 2, "Un signal de sécurité ne se coupe pas")
        XCTAssertEqual(slides.dropLast().contains { $0.estLaFin }, false)
        XCTAssertEqual(Set(slides.map(\.id)).count, slides.count, "Deux signaux de sécurité partageaient le même identifiant")
    }

    func testUnAbonnementEnCoursDeRouteOuvreTout() {
        let ouverts = sequenceLaPlusLongue().map(\.deverrouille)
        XCTAssertFalse(ouverts.contains { $0.estVerrouille })
        XCTAssertFalse(ouverts.contains { $0.typeName == "offre" })
        XCTAssertEqual(ouverts.last?.typeName, "suite")
    }

    func testChangerDeSlideEnPauseNeRelancePasLaLecture() async throws {
        let progression = RecapProgress()
        progression.demarrer(slides: sequenceLaPlusLongue(), animationsReduites: false)
        progression.definirPause(true)
        progression.suivant()
        XCTAssertEqual(progression.index, 1)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(progression.avancee, 0, "Derrière une feuille ouverte, le récap ne doit pas avancer")
        progression.definirPause(false)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(progression.avancee, 0)
        progression.arreter()
    }
}
