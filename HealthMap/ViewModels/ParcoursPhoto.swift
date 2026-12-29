import UIKit

// MARK: - La photo d'un repas, sans jamais bloquer l'écran (2.2.0)
//
// Une photo ajoutée à un repas pouvait laisser le Journal « occupé » pour
// toujours : le résultat arrivait pendant qu'une autre feuille était ouverte,
// iOS avalait sa présentation, et plus rien ne pouvait se poser ni repartir.
// Ici vivent les règles, sans vue : quand le résultat se présente, comment on
// rattrape une feuille avalée, et ce que l'attente dit à la personne.

/// La feuille du résultat, vue de la page. Une valeur pure.
struct PresentationDuResultat: Equatable {
    /// Le temps qu'iOS met à présenter un écran, très largement : le même que
    /// la file des surcouches.
    static let delaiDApparition: TimeInterval = 2

    /// La page a demandé la feuille à iOS.
    private(set) var demandee = false
    /// La personne l'a refermée : elle redescend, il ne faut pas la remontrer.
    private(set) var fermee = false
    private var demandeeLe = Date.distantPast

    mutating func demander(a maintenant: Date = Date()) {
        demandee = true
        fermee = false
        demandeeLe = maintenant
    }

    mutating func refermer() {
        guard demandee else { return }
        demandee = false
        fermee = true
    }

    /// Demandée depuis un moment, et rien ne couvre l'écran : iOS l'a avalée.
    /// Elle rend sa place. `true` : on peut la redemander.
    mutating func rattraper(rienNeCouvre: Bool, a maintenant: Date = Date()) -> Bool {
        guard demandee, rienNeCouvre,
              maintenant.timeIntervalSince(demandeeLe) > Self.delaiDApparition else { return false }
        demandee = false
        return true
    }
}

/// Ce que la carte d'attente dit pendant l'analyse, selon le temps passé.
enum AttenteAnalyse {
    static func message(apres secondes: TimeInterval) -> String {
        if secondes < 6 { return "Kiwio reconnaît tes aliments." }
        if secondes < 20 { return "Kiwio calcule ce qu'ils t'apportent." }
        if secondes < 60 {
            return "Ça peut prendre jusqu'à deux minutes. Tu peux changer d'onglet : le résultat t'attendra ici."
        }
        return "Toujours en cours. Tu peux annuler : ta photo reste là."
    }
}

/// Ce qu'iOS a posé par-dessus la page : une feuille, la caméra, une alerte.
@MainActor
enum EcranPresente {
    static var rienNeCouvre: Bool {
        let fenetres = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let fenetre = fenetres.first { $0.isKeyWindow } ?? fenetres.first
        return fenetre?.rootViewController?.presentedViewController == nil
    }
}

/// Ce que l'analyse d'une photo touche hors de l'écran. Les tests le
/// remplacent : aucun appel réseau, aucune analyse payante, aucune écriture.
struct ServicesScan {
    var compte: @MainActor () -> String? = { AuthService.shared.cachedCurrentUserIdString }
    var envoyer: @MainActor (MealScanViewModel.MealAnalyzeRequest) async throws -> MealScanViewModel.EdgeMealResponse = {
        try await MealScanViewModel.envoyerEnAbonne($0)
    }
    /// Retire du journal le repas d'une analyse que la personne a annulée.
    var effacer: @MainActor (String) async throws -> Void = { try await MealJournalService.shared.softDelete(id: $0) }
    /// Série, badge et mesure d'usage. `true` : ce scan a tourné sans bilan.
    var noter: @MainActor (Bool) -> Void = { sansBilan in
        GamificationService.shared.recordCheckin()
        AnalyticsService.shared.track(.mealScanned)
        DecouverteFunnel.premierScan(sansBilan: sansBilan)
        GamificationService.shared.unlockMealScanned()
    }
    /// Le serveur vient d'écrire (ou de perdre) un repas : le journal se relit.
    var prevenirLeJournal: @MainActor () -> Void = {
        MealJournalViewModel.signalerEcriture()
        NotificationCenter.default.post(name: .healthmapMealScanned, object: nil)
    }
    var rienNeCouvre: @MainActor () -> Bool = { EcranPresente.rienNeCouvre }
}
