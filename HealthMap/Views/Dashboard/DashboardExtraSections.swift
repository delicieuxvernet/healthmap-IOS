import SwiftUI

// MARK: - Tab Navigation (mécanisme partagé Bilan → autres onglets)
// Les navigation cards du Bilan ont été supprimées (DESIGN-PAGES §1) ; ce
// mécanisme NotificationCenter → MainTabView.selectedTab reste le canal
// officiel de changement d'onglet (utilisé par la carte « Ton plan est
// prêt » du bloc 8 et par ContentView).
enum NavCardDestination: String {
    case bilan, suivi, scanner, plan, complements, profil
}

extension Notification.Name {
    static let healthmapNavigateToTab = Notification.Name("healthmapNavigateToTab")
    /// Ouvre la feuille d'ajout du Journal (ex-onglet Scan) : émise par le
    /// routage quand une destination « scanner » est demandée.
    static let healthmapOuvrirAjout = Notification.Name("healthmapOuvrirAjout")
    static let healthmapOpenProfile = Notification.Name("healthmapOpenProfile")
    /// Rejouer le récap animé. La demande part du profil mais la séquence est
    /// présentée par `MainTabView` : une feuille plein écran ouverte DEPUIS une
    /// feuille, en 8e modificateur de présentation sur la même vue, ne s'ouvrait
    /// pas (bug du 21 août 2026).
    static let healthmapRejouerRecap = Notification.Name("healthmapRejouerRecap")
    /// Revoir le brief du matin (« Voir mon récap du jour », onglet Progrès).
    /// Présenté par `MainTabView`, pour la même raison que le récap animé.
    static let healthmapRevoirBrief = Notification.Name("healthmapRevoirBrief")
    /// Ouvre le Journal sur un jour donné (`object` = `Date`). Émise par le
    /// brief du jour (« Ajouter mes repas d'hier ») ; `MainTabView` bascule sur
    /// le Journal, qui se positionne sur ce jour.
    static let healthmapJournalAllerAuJour = Notification.Name("healthmapJournalAllerAuJour")
    /// Émise après un scan de repas réussi (repas persisté dans meal_scans par la
    /// fonction Edge). Les écrans en aval (Bilan → score hebdo, journal du jour
    /// « Ta journée ») rechargent leur journal à réception.
    static let healthmapMealScanned = Notification.Name("healthmapMealScanned")
    /// Ouvre la fiche d'un repas du Journal (`object` = `MealSlot.rawValue`).
    /// Émise par « Modifier » sur la carte de gratification.
    static let healthmapOuvrirRepas = Notification.Name("healthmapOuvrirRepas")
    /// Émise quand l'onglet affiché change (`object` = `NavCardDestination`
    /// brut). Les cinq onglets restant montés en permanence, `onAppear` ne
    /// suffit pas à un écran qui rejoue une entrée à chaque visite.
    static let healthmapTabDidChange = Notification.Name("healthmapTabDidChange")
}

// MARK: - Profile Toolbar (avatar Profil sur TOUS les onglets — A1)
// Le bouton Profil est désormais posé EN INLINE (`.toolbar { ToolbarItem(...) }`)
// directement dans chaque onglet (Bilan, Plan, Suivi, Compléments, Scanner),
// comme le Bilan. L'ancien `ProfileToolbarModifier` / `.healthMapProfileToolbar()`
// posait le toolbar via un ViewModifier : l'item ne s'enregistrait pas toujours
// auprès de la NavigationStack → bouton non cliquable. Retiré (22 juin).
