import Foundation

// MARK: - Ce qui appartient à un compte, sur l'appareil (29 nov. 2026)
//
// Les check-ins, l'eau, le rituel et le plan coché ne quittent pas le téléphone
// (choix de confidentialité) : il n'en existe aucune autre copie. La
// déconnexion balayait tout le préfixe `healthmap_`, donc les effaçait, et une
// reconnexion aussi. Les courbes de Progrès repartaient de zéro.
//
// Ces clés portent l'identifiant du compte : un autre compte ne les lit pas.
// Elles restent donc en place, et ne partent qu'avec la suppression du compte.

enum DonneesParCompte {
    /// Préfixes des données rangées par compte.
    static let prefixes = [
        "healthmap_suivi_checkin_",
        "healthmap_suivi_prompted_",
        "healthmap_suivi_started_",
        "healthmap_rituel_checked_",
        "healthmap_rituel_perso_",
        "healthmap_favoris_marques_",
        "healthmap_repas_favoris_",
        // Le brouillon chiffré du questionnaire : une session qui expire en
        // route ne doit pas faire tout recommencer.
        "healthmap_secure_questionnaire_draft_",
        // Les repas que le serveur n'a pas encore pris (`FileDesRepas`).
        "healthmap_secure_repas_en_attente_",
        "healthmap_eau_",
        "healthmap_plan_repas_",
        "healthmap_plan_checked_",
        "healthmap_plan_total_",
    ]

    /// Vrai si la clé est une donnée rangée sous l'identifiant d'un compte.
    /// Une clé « anonyme » (aucun compte connu au moment d'écrire) ne l'est
    /// pas : elle s'efface comme avant.
    static func estRangeeParCompte(_ cle: String) -> Bool {
        guard let prefixe = prefixes.first(where: { cle.hasPrefix($0) }) else { return false }
        let reste = cle.dropFirst(prefixe.count)
        guard reste.count >= 36 else { return false }
        return UUID(uuidString: String(reste.prefix(36))) != nil
    }
}
