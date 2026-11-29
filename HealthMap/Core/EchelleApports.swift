import Foundation

// MARK: - Une seule échelle de besoins (29 nov. 2026)
//
// Un repas garde ses pourcentages sur la référence GÉNÉRIQUE de l'analyse
// (tables américaines : 18 mg de fer, 2,4 µg de B12, 1000 UI de vitamine D). Le
// Journal et les fiches comparent aux besoins de la personne (ANSES 2021) ; le
// récap du matin, les rappels, le score de la semaine, les courbes de Progrès
// et la carte d'un repas noté lisaient, eux, le pourcentage générique. Un même
// repas donnait deux chiffres.
//
// Ici, les repas passent à l'échelle de la personne, une fois, juste avant
// d'être lus par ces écrans. Rien n'est réécrit en base. `JournalApports` et
// `MesuresRepas` convertissent déjà eux-mêmes : ils gardent les repas bruts.

enum EchelleApports {

    /// Sous le préfixe effacé à la déconnexion : un autre compte repart de 1.
    static let cle = "healthmap_echelle_apports"

    /// Garde les facteurs de la personne, pour ce qui se calcule sans son
    /// profil en main (récap du matin, rappels). Sans questionnaire : rien.
    static func memoriser(_ profil: UserProfile, defaults: UserDefaults = .standard) {
        guard profil.completed else {
            defaults.removeObject(forKey: cle)
            return
        }
        defaults.set(facteurs(de: profil), forKey: cle)
    }

    static func facteurs(de profil: UserProfile) -> [String: Double] {
        var sortie: [String: Double] = [:]
        for apport in NutrientID.allCases {
            sortie[apport.rawValue] = BesoinsDeReference.facteur(apport, profil: profil)
        }
        return sortie
    }

    /// Les facteurs gardés. Vide tant que le profil n'est pas connu : les
    /// pourcentages restent alors génériques.
    static func facteurs(_ defaults: UserDefaults = .standard) -> [String: Double] {
        defaults.dictionary(forKey: cle) as? [String: Double] ?? [:]
    }

    /// Un pourcentage générique, ramené à la personne. Un pourcentage arrêté à
    /// 100 pile ne dit pas de combien il dépassait : on ne le rabaisse pas.
    static func pourcentage(_ pct: Int, id: String, facteurs: [String: Double]) -> Int {
        guard let facteur = facteurs[id], facteur > 0 else { return pct }
        if pct == 100, facteur < 1 { return pct }
        return max(0, min(400, Int((Double(pct) * facteur).rounded())))
    }

    /// Les mêmes repas, leurs dix apports mesurés sur la composition exacte
    /// quand elle est connue (comme le Journal), en part du besoin de la
    /// personne. À ne JAMAIS appliquer deux fois.
    static func repas(
        _ repas: [MealJournalService.MealRecord],
        compositions: Compositions,
        facteurs: [String: Double]
    ) -> [MealJournalService.MealRecord] {
        let precis = MesuresRepas.repasPrecises(repas, compositions: compositions)
        guard !facteurs.isEmpty else { return precis }
        return precis.map { unRepas in
            var sortie = unRepas
            sortie.micros = unRepas.micros.map { micro in
                // La quantité reste la vraie : elle se calcule avant le facteur.
                let quantite = micro.amount
                    ?? MealJournalService.canonRDA[micro.id].map { Double(micro.pctRDA) / 100 * $0 }
                return MealJournalService.MicroPct(
                    id: micro.id,
                    pctRDA: pourcentage(micro.pctRDA, id: micro.id, facteurs: facteurs),
                    amount: quantite,
                    unit: micro.unit
                )
            }
            return sortie
        }
    }
}
