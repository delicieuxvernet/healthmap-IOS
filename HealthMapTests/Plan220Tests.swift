import XCTest
@testable import HealthMap

/// Plan et Bilan 2.2.0 : le graphe lisible, les conseils jamais inventés, et
/// les réponses qui ont compté, facultatives.
@MainActor
final class Plan220Tests: XCTestCase {

    // MARK: Outils

    private func lire(_ json: String) throws -> AIAnalysisV2 {
        try JSONDecoder().decode(AIAnalysisV2.self, from: Data(json.utf8))
    }

    private func graphe(objectifs: [PlanGraph.Sujet] = [.init(id: "obj", nom: "Perte de poids")],
                        symptomes: [PlanGraph.Sujet]) -> PlanGraph {
        PlanGraph.construire(objectifs: objectifs,
                             symptomes: symptomes,
                             apports: [.init(id: "iron", nom: "Fer", score: 42)],
                             registre: [:])
    }

    // MARK: Le graphe

    /// Deux bulles au même identifiant se confondaient à l'écran.
    func testUnSujetCiteDeuxFoisNeFaitQuUneBulle() {
        let fatigue = PlanGraph.Sujet(id: "fatigue", nom: "Fatigue", apports: ["iron"])
        let g = graphe(objectifs: [.init(id: "obj", nom: "Énergie"), .init(id: "obj", nom: "Énergie")],
                       symptomes: [fatigue, fatigue, .init(id: "obj", nom: "Énergie")])
        let ids = g.noeuds.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertEqual(g.noeuds.filter { $0.id == "fatigue" }.count, 1)
        XCTAssertEqual(g.liens.count, Set(g.liens.map(\.id)).count)
    }

    /// Le nom d'une bulle se pose du côté où aucun lien ne passe.
    func testLeNomSePoseDuCoteSansLien() {
        let g = graphe(symptomes: [.init(id: "fatigue", nom: "Fatigue persistante")])
        let taille = PlanGraph.tailleDeReference
        guard let haut = g.noeud("fatigue"), let centre = g.noeud(PlanGraph.idCentre) else {
            return XCTFail("Le graphe a perdu une bulle")
        }
        XCTAssertLessThan(g.position(de: haut, dans: taille).y, g.position(de: centre, dans: taille).y)
        XCTAssertEqual(g.nomsAuDessus(), ["fatigue"])
    }

    // MARK: Les réponses qui ont compté (facultatives)

    func testSansPreuvesRienNeChange() throws {
        XCTAssertTrue(PlanGraphScreen.preuves(depuis: nil).isEmpty)
        let ancien = try lire("""
        {"bilan": {"apports": [{"id": "iron", "nom": "Fer", "statut": "a_combler"}]},
         "plan": {"sections": [{"id": "fatigue", "titre": "Fatigue"}]}}
        """)
        XCTAssertTrue(PlanGraphScreen.preuves(depuis: ancien).isEmpty)
        XCTAssertTrue(LectureEtude.causes(nil, preuves: ancien.bilan?.apports?.first?.preuves).isEmpty)
    }

    func testLesPreuvesSeRetrouventParApportEtParSujet() throws {
        let bilan = try lire("""
        {"bilan": {"apports": [{"id": "iron", "nom": "Fer", "preuves": [{"reponse": "Tu bois ton café à table"}]}]},
         "plan": {"sections": [{"id": "fatigue", "titre": "Fatigue", "preuves": [{"reponse": "Tu dors 5 h"}]}]}}
        """)
        let preuves = PlanGraphScreen.preuves(depuis: bilan)
        XCTAssertEqual(preuves["iron"]?.first?.reponse, "Tu bois ton café à table")
        XCTAssertEqual(preuves["fatigue"]?.first?.reponse, "Tu dors 5 h")
        XCTAssertEqual(preuves[PlanGraphScreen.cle("Fatigue")]?.first?.reponse, "Tu dors 5 h")
    }

    /// Une réponse sans étude reste une simple ligne ; avec sa seule source,
    /// elle se déplie quand même.
    func testUneReponseSeDeplieSeulementSIlYAQuelqueChoseALire() {
        XCTAssertFalse(LectureEtude.aLire(FacteurEtude(dit: "Tu dors 5 h", icone: nil, constat: nil, portee: nil, source: nil)))
        XCTAssertTrue(LectureEtude.aLire(FacteurEtude(dit: "Tu dors 5 h", icone: nil, constat: "Moins de sommeil.", portee: nil, source: nil)))
        let source = SourceEtude(auteurs: "Morck et coll.", annee: 1983)
        XCTAssertTrue(LectureEtude.aLire(FacteurEtude(dit: "Ton café", icone: nil, constat: nil, portee: nil, source: source)))
    }

    // MARK: Le pont du bilan v2

    /// Un aliment, un geste ou un complément sans nom ne devient pas un conseil.
    func testUnConseilSansNomNEstPasAffiche() throws {
        let bilan = try lire("""
        {"plan": {"sections": [{"id": "fatigue", "type": "symptome", "titre": "Fatigue", "solutions": {
            "nutrition": [{"niveau2": "2 fois par semaine"}, {"aliment": "Sardines", "niveau2": "2 fois par semaine"}],
            "habitudes": [{"tipRest": "sans titre"}],
            "complements": [{"complementId": "inconnu", "phrase": "au repas"}]}}]}}
        """)
        let sujet = try XCTUnwrap(planTopicsFromV2(bilan).first)
        XCTAssertEqual(sujet.nutrition.map(\.label), ["Sardines"])
        XCTAssertEqual(sujet.nutrition.first?.qty, "2 fois par semaine")
        XCTAssertTrue(sujet.habitudes.isEmpty)
        XCTAssertTrue(sujet.complements.isEmpty)
    }

    // MARK: Le Bilan

    func testLaPhraseDePrioriteSAccorde() {
        XCTAssertEqual(BilanV7Nutrient.prioritySentence(id: "vitD", nom: "Vitamine D"), "La vitamine D est ta priorité.")
        XCTAssertEqual(BilanV7Nutrient.prioritySentence(id: "omega3", nom: "Oméga-3"), "Les oméga-3 sont ta priorité.")
        XCTAssertEqual(BilanV7Nutrient.prioritySentence(id: "fiber", nom: "Fibres"), "Les fibres sont ta priorité.")
        XCTAssertEqual(BilanV7Nutrient.prioritySentence(id: "iodine", nom: "Iode"), "L'iode est ta priorité.")
    }

    /// Un chiffre d'effet ne s'affiche jamais sans sa source.
    func testUnChiffreDEffetPorteSaSource() throws {
        for texte in ["Metformine et B12", "Oméprazole et B12", "Le café freine le fer",
                      "Fer et calcium ensemble", "Vitamine C et cuisson longue", "Fibres et plats industriels"] {
            let interaction = InteractionV2(tipBold: texte, tipRest: nil, icone: nil)
            let fiche = try XCTUnwrap(AttentionMechanismCatalog.entry(for: interaction), texte)
            let effet = fiche.impact.line1 + fiche.impact.line2
            if effet.contains("%") { XCTAssertNotNil(fiche.source, texte) }
        }
    }
}
