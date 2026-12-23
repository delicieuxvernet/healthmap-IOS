import Combine
import Foundation
import UserNotifications

extension Notification.Name {
    static let kiwioAfficherRituel = Notification.Name("kiwio.afficherRituel")
}

/// Le centre iOS conserve l'heure. Pas de seconde copie à synchroniser avec
/// les Réglages, ni de date, de fuseau ou d'identifiant de compte dans la requête.
struct HeureRituel: Equatable {
    // Hors du préfixe kiwio.rappel. que le planificateur réécrit à chaque repas.
    static let identifiant = "kiwio.rituel.quotidien"
    let heure: Int
    let minute: Int

    init?(_ composantes: DateComponents) {
        guard let h = composantes.hour, let m = composantes.minute,
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        heure = h
        minute = m
    }

    init?(requete: UNNotificationRequest) {
        guard requete.identifier == Self.identifiant,
              let declencheur = requete.trigger as? UNCalendarNotificationTrigger,
              declencheur.repeats else { return nil }
        self.init(declencheur.dateComponents)
    }

    var libelle: String { String(format: "%d h %02d", heure, minute) }

    var requete: UNNotificationRequest {
        let contenu = UNMutableNotificationContent()
        contenu.title = "Kiwio"
        contenu.body = "Un moment pour ton rituel du jour."
        contenu.sound = .default
        contenu.userInfo = ["screen": PushNotificationService.DeepLinkRoute.complements.rawValue]
        let declencheur = UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: heure, minute: minute), repeats: true
        )
        return UNNotificationRequest(identifier: Self.identifiant, content: contenu, trigger: declencheur)
    }
}

@MainActor
final class RappelRituel: ObservableObject {
    static let shared = RappelRituel()

    enum Acces: Equatable {
        case lecture, coupeDansKiwio, refuseParIOS, aDemander, autorise

        static func etat(statut: UNAuthorizationStatus, actifs: Bool, zen: Bool) -> Self {
            guard actifs, !zen else { return .coupeDansKiwio }
            switch statut {
            case .authorized, .ephemeral, .provisional: return .autorise
            case .notDetermined: return .aDemander
            default: return .refuseParIOS
            }
        }
    }

    @Published private(set) var horaire: String?
    @Published private(set) var acces: Acces = .lecture
    @Published private(set) var enregistrement = false
    private(set) var programme: HeureRituel?
    private let centre = UNUserNotificationCenter.current()
    private var revision = 0

    private init() {}

    private func etat(_ statut: UNAuthorizationStatus) -> Acces {
        Acces.etat(statut: statut, actifs: RappelsPersonnalises.actifs, zen: GamificationService.shared.isZenMode)
    }

    /// Consultation uniquement, y compris au retour des réglages de l'iPhone.
    func actualiser() async {
        guard !enregistrement else { return }
        let debut = revision
        let statut = await centre.notificationSettings().authorizationStatus
        let demandes = await centre.pendingNotificationRequests()
        guard debut == revision, !Task.isCancelled else { return }
        let accesActuel = etat(statut)
        programme = demandes.lazy.compactMap { HeureRituel(requete: $0) }.first
        let libelle = accesActuel == .autorise ? programme?.libelle : nil
        if acces != accesActuel { acces = accesActuel }
        if horaire != libelle { horaire = libelle }
    }

    /// N'est appelé que par le bouton de la feuille. Réutiliser le même
    /// identifiant remplace l'ancien horaire sans créer de doublon.
    func enregistrer(_ date: Date) async -> Bool {
        guard !enregistrement, let compte = AuthService.shared.cachedCurrentUserIdString,
              let heure = HeureRituel(Calendar.current.dateComponents([.hour, .minute], from: date))
        else { return false }

        enregistrement = true
        defer { enregistrement = false }
        revision += 1
        let debut = revision
        @MainActor func toujoursValide() -> Bool {
            debut == revision && compte == AuthService.shared.cachedCurrentUserIdString
        }

        if acces == .aDemander {
            _ = await PushNotificationService.shared.requestAuthorizationIfNeeded()
        }
        let statut = await centre.notificationSettings().authorizationStatus
        guard toujoursValide(), !Task.isCancelled else { return false }
        acces = etat(statut)
        guard acces == .autorise else {
            horaire = nil
            return false
        }

        do {
            try await centre.add(heure.requete)
        } catch {
            return false
        }
        // Une déconnexion ou la coupure globale peut avoir eu lieu pendant add.
        guard toujoursValide(), etat(statut) == .autorise else {
            desactiver()
            return false
        }
        programme = heure
        horaire = heure.libelle
        return true
    }

    func desactiver() {
        revision += 1
        centre.removePendingNotificationRequests(withIdentifiers: [HeureRituel.identifiant])
        centre.removeDeliveredNotifications(withIdentifiers: [HeureRituel.identifiant])
        programme = nil
        horaire = nil
    }
}
