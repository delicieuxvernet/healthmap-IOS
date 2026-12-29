import Foundation

// MARK: - Enregistrer un changement du profil depuis les Réglages (2.2.0)
//
// Un seul chemin pour le prénom, les objectifs, les réponses du questionnaire et
// Apple Santé. Le changement se voit tout de suite, il est écrit aussitôt, et il
// revient en arrière si l'écriture échoue : l'écran ne ment jamais.
//
// Avant, l'éditeur gardait ses modifications dans le profil de l'app jusqu'à un
// bouton « Sauvegarder » : quitter la page sans l'appuyer les laissait en place,
// non enregistrées, et le prochain enregistrement venu d'ailleurs les écrivait.

@MainActor
enum EnregistrementProfil {
    enum Issue: Equatable {
        case enregistre
        /// La valeur était déjà celle-là : rien n'est écrit.
        case inchange
        /// Le profil avait changé sur un autre appareil : il est à jour, le
        /// geste est à refaire.
        case profilChange
        case echec

        /// Ce qu'il faut dire quand ça n'a pas marché.
        var probleme: String? {
            switch self {
            case .enregistre, .inchange: return nil
            case .profilChange:
                return "Ton profil avait changé sur un autre appareil. Il est à jour : refais ta modification."
            case .echec:
                return "Rien n'a été enregistré. Vérifie ta connexion, puis réessaie."
            }
        }
    }

    /// Deux modifications rapprochées s'écrivent l'une après l'autre : sinon la
    /// plus lente effacerait l'autre.
    private static var derniere: Task<Issue, Never>?

    static func modifier(_ dashboard: DashboardViewModel,
                         _ changement: @escaping (inout UserProfile) -> Void) async -> Issue {
        let precedente = derniere
        let tache = Task { @MainActor () -> Issue in
            _ = await precedente?.value
            return await ecrire(dashboard, changement)
        }
        derniere = tache
        return await tache.value
    }

    private static func ecrire(_ dashboard: DashboardViewModel,
                               _ changement: (inout UserProfile) -> Void) async -> Issue {
        // Un profil qui n'a pas été lu au serveur ne s'enregistre pas : il
        // remplacerait les réponses de la personne.
        guard await dashboard.profilPretAEcrire() else {
            return dashboard.profilLu ? .profilChange : .echec
        }
        let avant = dashboard.profile
        var apres = avant
        changement(&apres)
        guard apres != avant else { return .inchange }
        dashboard.profile = apres

        do {
            guard SupabaseService.shared.safeClient != nil,
                  let session = await AuthService.shared.currentSession else {
                throw HealthMapError.auth(.sessionExpired)
            }
            // `saveProfile` réessaie déjà tout seul en cas de coupure brève.
            try await DatabaseService.shared.saveProfile(
                userId: session.user.id.uuidString,
                email: session.user.email ?? "",
                firstName: apres.firstName,
                questionnaireData: apres
            )
            dashboard.memoriserProfil()
            // Le profil pèse sur les besoins, donc sur les apports.
            dashboard.computeLocalScores()
            return .enregistre
        } catch {
            // Rien n'a bougé depuis : on remet la valeur d'avant.
            if dashboard.profile == apres { dashboard.profile = avant }
            AppLogger.database.report(error, context: "Reglages save profile")
            return .echec
        }
    }
}
