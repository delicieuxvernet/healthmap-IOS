import SwiftUI
import StoreKit
import UserNotifications

struct ContentView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var connectivity: ConnectivityService
    @EnvironmentObject var pushService: PushNotificationService
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// La restauration de la session commande l’ouverture, sans délai artificiel.
    private var showLaunch: Bool { authViewModel.isLoading }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if showLaunch {
                    LaunchScreenView()
                } else if !hasSeenOnboarding {
                    OnboardingView(hasSeenOnboarding: $hasSeenOnboarding)
                } else if !authViewModel.isAuthenticated {
                    // Page de garde animée (mascotte + wordmark + CTA).
                    // L'authentification s'ouvre en sheet depuis LandingView —
                    // un utilisateur non connecté n'atterrit JAMAIS directement
                    // sur un formulaire de connexion plein écran.
                    LandingView()
                } else {
                    MainTabView()
                        // Force SwiftUI to destroy and recreate MainTabView (and
                        // its @StateObject DashboardViewModel/QuestionnaireViewModel)
                        // whenever the authenticated user changes. Without this,
                        // SwiftUI may REUSE the same @StateObject across different
                        // users since the structural identity ("else" branch) is
                        // the same, causing User B to see User A's cached data.
                        .id(authViewModel.session?.user.id ?? UUID())
                }
            }
            .animation(reduceMotion ? .none : .kiwiSoft, value: authViewModel.isAuthenticated)
            .animation(reduceMotion ? .none : .kiwiSoft, value: hasSeenOnboarding)
            .animation(reduceMotion ? .none : .kiwiSoft, value: showLaunch)
            .onChange(of: showLaunch) { _, enCours in
                if !enCours { LancementMesure.terminer() }
            }

            // Global offline banner — shows above every screen when the phone
            // loses connectivity. Sits at the top because the tab bar already
            // occupies the bottom and anything pinned there would fight with
            // iOS home indicator gestures.
            if !connectivity.isOnline {
                OfflineBanner()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }

            // Global toast overlay — surfaces ToastService messages (short
            // confirmations) across all tabs. Zero-config for callers : just
            // call `ToastService.shared.confirmer(_:)`.
            ToastOverlayView()
                .zIndex(2)
        }
        .animation(reduceMotion ? .none : .kiwiSoft, value: connectivity.isOnline)
        .task {
            // Premium au démarrage (cold start), non bloquant pour le splash :
            // l'app connaît l'état d'abonnement et a les offerings en cache même
            // si le paywall n'a pas encore été ouvert (robustesse RevenueCat).
            Task {
                await SubscriptionService.shared.checkPremiumStatus()
                await SubscriptionService.shared.loadOfferings()
            }
            // Le catalogue de recherche (≈ 4 Mo, une fois) : la recherche
            // d'aliment se fait ensuite dans le téléphone, sans réseau.
            Task.detached(priority: .utility) {
                await CatalogueRecherche.shared.preparer()
            }
        }
        // Universal Links: when the user taps a `https://healthmap.fr/...`
        // link in Mail, Messages, Safari, or any other app, iOS routes the
        // activity here because the app's entitlements declare
        // `applinks:healthmap.fr` and the apex domain serves a valid
        // `apple-app-site-association` file.
        //
        // We translate the URL into the SAME `DeepLinkRoute` primitive that
        // push notifications use, then queue it on
        // `PushNotificationService.pendingRoute`. From there,
        // `MainTabView.consumePendingRoute()` handles cold start (`.onAppear`)
        // and warm start (`.onChange`) — keeping push, universal link, and
        // marketing-link cold-launch flows on a single converged path.
        //
        // Sitting on the root `ContentView` (not `MainTabView`) is
        // intentional: a Universal Link tapped while the user is signed
        // out still queues `pendingRoute`, so the moment they finish auth
        // and `MainTabView` mounts, `.onAppear` consumes it. The link
        // never gets dropped just because the app was at the auth wall.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            handleUniversalLink(activity)
        }
        // Un widget ou l'activité en direct a ouvert l'app sur un écran précis
        // (`healthmap://widget/…`). Posé sur la racine pour la même raison que
        // les liens universels : le lien attend que les onglets existent. Les
        // autres liens du schéma (retour de connexion Google) ne sont pas lus ici.
        .onOpenURL { url in
            guard let lien = LienKiwio(url: url) else { return }
            RouteurWidgets.partage.recevoir(lien)
        }
        // Session-expiry notice. `AuthViewModel.startRefreshTimer` flips this
        // flag right before signing out when the refresh token has been
        // revoked or expired (10-minute background tick). Surfacing the
        // alert here on the root means it works regardless of whether the
        // user is currently in MainTabView (got bounced) or already at
        // LandingView (cold start with a stale token). The single-shot pattern
        // (`isPresented:` bool flipped back to false on dismissal) ensures
        // the alert never re-fires after the user acknowledges it.
        .alert(
            "Ta session a expiré",
            isPresented: $authViewModel.sessionExpiredNotice
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Pour ta sécurité, tu as été déconnecté. Reconnecte-toi pour continuer.")
        }
    }

    /// Parses an incoming Universal Link and queues a `DeepLinkRoute` for
    /// `MainTabView` to consume. Defensive at every step:
    ///   - Wrong activity type → ignore (shouldn't happen because the
    ///     modifier filters by `NSUserActivityTypeBrowsingWeb`, but a
    ///     belt-and-braces guard costs nothing).
    ///   - Missing `webpageURL` → ignore.
    ///   - Wrong host → ignore. Apple's AASA validation already enforces
    ///     this on its side, but we double-check in case Apple ever
    ///     loosens the contract or a malicious sibling app re-broadcasts
    ///     a NSUserActivity. Subdomains are NOT accepted — only `healthmap.fr`.
    ///   - Unknown path → falls back to `.dashboard` via
    ///     `DeepLinkRoute.fromURLPath` so the user always lands somewhere
    ///     usable instead of being silently swallowed.
    private func handleUniversalLink(_ activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = activity.webpageURL else {
            AppLogger.push.notice("Ignoring continueUserActivity without browsing-web URL")
            return
        }

        guard let host = url.host?.lowercased(), host == "healthmap.fr" else {
            AppLogger.push.notice("Rejecting universal link with unexpected host: \(url.host ?? "nil", privacy: .public)")
            return
        }

        let route = PushNotificationService.DeepLinkRoute.fromURLPath(url.path)

        AppLogger.push.info("Universal link received: \(url.absoluteString, privacy: .public) -> \(route.rawValue, privacy: .public)")
        CrashReportingService.shared.breadcrumb(
            "universal link \(route.rawValue)",
            category: "navigation",
            level: .info
        )
        AnalyticsService.shared.track(.screenViewed, properties: [
            "from_universal_link": "true",
            "route": route.rawValue,
        ])

        pushService.pendingRoute = route
    }
}

// MARK: - Offline Banner
/// Bandeau de verre flottant shown at the top of the screen while
/// `ConnectivityService` reports no reachability. Non-blocking — the user can
/// still tap underneath, which is the correct behavior because cached data
/// (questionnaire progress, dashboard snapshot, score history) remains usable
/// offline.
///
/// Verre liquide : plus d'aplat rouge. La capsule est en verre flottant (flou
/// vivant, elle passe au-dessus de contenus qui défilent) ; l'alerte tient
/// dans la pastille rouge de l'icône, le texte reste à l'encre.
private struct OfflineBanner: View {
    @State private var showReconnected = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Aux tailles d'accessibilité, le bandeau passe sur plusieurs lignes.
    @Environment(\.dynamicTypeSize) private var tailleTexte

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                VerrePastilleIcone(
                    symbole: "wifi.slash",
                    teinte: Color.teinteSymptomes,
                    taille: 26,
                    tailleIcone: 12
                )
                Text("Hors ligne. Certaines données ne sont pas à jour")
                    .dsPolice(13, .medium)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(tailleTexte.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(tailleTexte.isAccessibilitySize ? 1 : 0.85)
                    .fixedSize(horizontal: false, vertical: tailleTexte.isAccessibilitySize)
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .verre(.carteFlottante, forme: Capsule(style: .continuous))

            if showReconnected {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Reconnecté. Synchronisation...")
                        .dsPolice(12, .medium)
                }
                .foregroundStyle(Color.teinteKiwiTexte)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .verre(.carteFlottante, forme: Capsule(style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hors ligne. Certaines données ne sont pas à jour.")
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("healthmapDidReconnect"))) { _ in
            // Sous « Réduire les animations », la ligne se pose et s'en va
            // sans glisser.
            let fondu: Animation? = reduceMotion ? nil : Animation.kiwiSoft
            withAnimation(fondu) {
                showReconnected = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                withAnimation(fondu) {
                    showReconnected = false
                }
            }
        }
    }
}

// MARK: - Launch Screen
/// L'écran de chargement de la maquette « Identité » : le signe 72 pt, ses
/// pépins qui chargent, et le nom dessous.
///
/// Le signe est au centre EXACT de l'écran, là où l'écran de lancement statique
/// (Info.plist, image `LaunchSigne`) l'a déjà posé : le passage de l'un à
/// l'autre ne bouge pas d'un point, les pépins se mettent simplement à charger.
/// Le nom se pose 12 pt dessous sans décaler le signe.
///
/// Même fond que l'écran système. Une lueur se pose derrière le signe,
/// sans bloquer la première page et sans changer le placement du logo.
struct LaunchScreenView: View {
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var pret = false

    var body: some View {
        ZStack {
            Color.dsFond
            RadialGradient(colors: [.dicteeFondClair.opacity(0.34), .dsVoile.opacity(0.44), .clear],
                           center: .center, startRadius: 16, endRadius: 184)
                .opacity(reduire || pret ? 1 : 0)
                .scaleEffect(reduire || pret ? 1 : 0.8)
                .onAppear { withAnimation(reduire ? nil : .kiwiSoft) { pret = true } }
            KiwiLoader(size: 72)
                .overlay(alignment: .bottom) {
                    KiwiWordmark(taille: 22)
                        .fixedSize()
                        .alignmentGuide(.bottom) { dimensions in dimensions[.top] - 12 }
                }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Main Tab View
struct MainTabView: View {
    @EnvironmentObject var pushService: PushNotificationService
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var subscriptionService: SubscriptionService
    @StateObject private var dashboardVM = DashboardViewModel()
    @StateObject private var questionnaireVM = QuestionnaireViewModel()
    @ObservedObject private var gamification = GamificationService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Currently selected tab. Driven by user taps in the normal flow and by
    /// `PushNotificationService.pendingRoute` when the app is launched or
    /// resumed from a notification tap (see `consumePendingRoute`).
    @State private var selectedTab: Tab = .journal

    /// Onglets déjà montés. Au lancement, seul le Journal (l'accueil) l'est : les
    /// quatre autres se montaient aussi, et chacun lançait ses chargements
    /// (rappels, relecture du journal, analyse du Plan) pendant que le Journal
    /// n'était même pas dessiné. Ils se montent un à un au repos, ou au
    /// premier toucher sur leur onglet, et restent ensuite montés pour garder
    /// position de défilement et données (voir `monterLesAutresOnglets`).
    @State private var ongletsMontes: Set<Tab> = [.journal]
    @State private var activiteJournal = ActiviteJournal()

    /// Shown when a notification or deep link asks us to surface the paywall
    /// (e.g. renewal reminder, upsell). Kept separate from the `Profil` tab
    /// so the route doesn't force a tab switch on top of the sheet.
    @State private var showPaywallFromDeepLink = false

    /// Tab tour — shown once after the user completes the questionnaire.
    @AppStorage("hasSeenTabTour") private var hasSeenTabTour = false
    /// Tutoriel du premier lancement (maquette du 23 août) : remplace l'ancien
    /// tour d'onglets et les 3 bulles du Journal. `hasSeenTabTour` reste lu :
    /// un compte qui a déjà vu l'ancien tour ne reçoit pas le tutoriel
    /// d'office (relançable depuis Réglages), et les captures d'écran le
    /// neutralisent par le même argument de lancement qu'avant.
    @ObservedObject private var tutoriel = TutorielService.partage
    @ObservedObject private var gratifications = GratificationCentre.partage
    /// L'offre annuelle, rappelée de temps en temps aux comptes gratuits.
    @ObservedObject private var offres = OffreCentre.partage
    /// L'offre de lancement (13 → 31 octobre 2026) : pop-up à l'arrivée.
    @ObservedObject private var lancement = OffreLancementCentre.partage

    /// Récap animé : la séquence qui délivre le bilan juste après le
    /// questionnaire. Les slides sont construits UNE fois, au moment de
    /// présenter — pendant la lecture, plus rien n'est calculé ni chargé.
    @State private var slidesRecap: [RecapSlide] = []
    @State private var afficheRecap = false

    /// Brief du jour : première ouverture de chaque journée (11 sept. 2026).
    @State private var slidesBrief: [BriefSlide] = []
    @State private var afficheBrief = false
    /// Le récap du jour (sphères de verre, maquette v5.1) : quand il est là,
    /// la couverture du brief le montre à la place des anciens écrans.
    @State private var recapDuJour: RecapDuJour?
    @State private var recapAvecInvitation = false
    @State private var cibleDuRecap: CibleNutritionnelle?
    /// Ouverture par une notification ou un lien : on respecte l'intention
    /// (scanner, check-in…) et on garde le brief pour la prochaine ouverture.
    @State private var briefReporte = false
    /// Invitation aux notifications, à la fin du récap de questionnaire.
    @State private var afficheInvitationNotifs = false
    @Environment(\.scenePhase) private var scenePhase

    /// Tutoriel de première visite du Journal (3 bulles). Il vit ICI, au
    /// niveau de MainTabView, et PAS dans JournalView : la barre d'onglets est
    /// posée en `.overlay` sur `mainInterface`, donc elle se dessine par-dessus
    /// tout ce que l'onglet contient. Monté dans l'onglet, son voile sombre
    /// laissait la barre et le bouton d'ajout en pleine lumière, et tappables.
    /// Même placement que la surcouche du tutoriel, pour la même raison.
    @AppStorage("hasSeenScanTour") private var scanTourVu = false

    /// Identifiant d'onglet. Refonte du 23 août 2026 : cinq onglets qui
    /// nomment des OBJETS, pas des concepts. Le Bilan a fusionné dans le
    /// Journal (le tableau de bord du jour EST le journal), le Scan a quitté
    /// la barre (bouton d'ajout flottant du Journal), les Réglages y entrent.
    enum Tab: Hashable, CaseIterable, Identifiable {
        case journal, progres, plan, complements, reglages

        var id: Self { self }

        /// Position dans la barre d'onglets : c'est elle qui donne le SENS de
        /// la transition (aller vers un onglet à gauche = l'écran glisse vers
        /// la droite). Ne pas dériver de `allCases` ailleurs : l'ordre visuel
        /// de la barre est la seule référence.
        var position: Int {
            switch self {
            case .journal: return 0
            case .progres: return 1
            case .plan: return 2
            case .complements: return 3
            case .reglages: return 4
            }
        }

        /// Teinte du fond de verre : elle suit l'onglet (maquette « Verre
        /// liquide ») — kiwi, aube, ciel, orchidée, neutre.
        var teinteVerre: VerreTeinte {
            switch self {
            case .journal: return .kiwi
            case .progres: return .aube
            case .plan: return .ciel
            case .complements: return .orchidee
            case .reglages: return .neutre
            }
        }

        /// Identifiant partagé avec les deep links (`NavCardDestination`), pour
        /// que les écrans puissent réagir à leur propre apparition. Les
        /// identifiants historiques sont conservés (contrats analytics et
        /// listeners existants) : `scanner` désigne le Journal, `suivi` les
        /// Progrès, `profil` les Réglages.
        var route: String {
            switch self {
            case .journal: return NavCardDestination.scanner.rawValue
            case .progres: return NavCardDestination.suivi.rawValue
            case .plan: return NavCardDestination.plan.rawValue
            case .complements: return NavCardDestination.complements.rawValue
            case .reglages: return NavCardDestination.profil.rawValue
            }
        }

        /// Onglet visé par une destination de navigation interne.
        static func pour(_ destination: NavCardDestination) -> Tab {
            switch destination {
            case .bilan, .scanner: return .journal
            case .suivi: return .progres
            case .plan: return .plan
            case .complements: return .complements
            case .profil: return .reglages
            }
        }
    }

    // La réservation d'espace pour la barre flottante vit désormais DANS
    // chaque écran d'onglet (`.kiwiTabBarBottomInset()` appliqué au contenu
    // racine, à l'intérieur de son NavigationStack) : posée ici — sur le
    // TabView ou sur les Groups d'onglets — elle ne se propage pas à la safe
    // area du scroll (hébergement UIKit), le contenu défilait sous la barre
    // (bug persistant builds 179→202).

    var body: some View {
        // Tant que le PREMIER chargement du profil n'est pas terminé, on tient
        // le MÊME écran de chargement que le splash racine : la transition
        // splash → ici est invisible (pixels identiques), et surtout on ne rend
        // JAMAIS le questionnaire / les onglets verrouillés avec un état encore
        // inconnu (fin du clignotement d'« écrans faux » au démarrage à froid).
        Group {
            if dashboardVM.didFinishInitialLoad {
                mainInterfaceComplete
            } else {
                LaunchScreenView()
            }
        }
        .animation(reduceMotion ? .none : .kiwiSoft,
                   value: dashboardVM.didFinishInitialLoad)
        // Le brief se tente ICI, et non dans l'interface : il n'a plus besoin
        // du réseau, donc plus aucune raison d'attendre la fin du chargement
        // du profil. C'est bien « la première chose qui apparaît ».
        //
        // La couverture est posée au même niveau, sinon elle ne s'ouvrirait
        // qu'une fois l'écran de lancement passé — le retard qu'on corrige.
        .task { proposerBrief() }
        .fullScreenCover(isPresented: $afficheBrief) { couvertureDuBrief }
    }

    /// La couverture du matin : le récap du jour (sphères de verre) quand il
    /// a quelque chose à dire, sinon l'ancien écran du brief. Hors de la chaîne
    /// de `body` : le vérificateur de types y a déjà abandonné (CI #244).
    @ViewBuilder
    private var couvertureDuBrief: some View {
        if let recap = recapDuJour {
            RecapDuJourView(
                recap: recap,
                proposerInvitation: recapAvecInvitation,
                cibleInvitation: cibleDuRecap,
                onAjouterHier: ajouterRepasDHier,
                onTerminer: finDuBrief
            )
        } else {
            BriefDuJourView(slides: slidesBrief, onAjouterHier: ajouterRepasDHier, onTerminer: finDuBrief)
        }
    }

    private func finDuBrief() {
        afficheBrief = false
        // Le brief refermé, l'écran est libre pour l'offre de lancement.
        proposerLancement()
    }

    /// Conteneur d'onglets maison (remplace `TabView` depuis le 28 juillet).
    ///
    /// Raison : un `TabView` bascule sans transition — on ne comprenait pas le
    /// LIEN entre les écrans. Ici, changer d'onglet fait GLISSER le contenu dans
    /// le sens de la barre : aller vers un onglet situé à gauche (ex. Compléments
    /// → Bilan via « combler par l'assiette ») fait glisser vers la droite.
    ///
    /// Les cinq onglets restent MONTÉS en permanence (comme le faisait TabView) :
    /// leur état — position de scroll, données déjà chargées, `@StateObject` —
    /// survit au changement d'onglet. Seuls l'offset, l'opacité et la capture
    /// tactile changent.
    /// Décalage horizontal d'un onglet. L'onglet courant est à 0 ; les autres
    /// attendent du côté correspondant à leur position dans la barre.
    private func decalage(for tab: Tab) -> CGFloat {
        guard tab != selectedTab, !reduceMotion else { return 0 }
        return tab.position < selectedTab.position ? -12 : 12
    }

    /// Contenu d'un onglet. Entrée libre (V12a) : plus AUCUN verrou — les cinq
    /// onglets s'ouvrent sans questionnaire. Chaque écran porte son propre état
    /// vide sûr (le Bilan invite à faire le bilan, le Suivi montre ses courbes
    /// d'exemple, le Plan et les Compléments leur état vide existant) et aucun
    /// ViewModel ne déclenche `generate-analysis` sans `profile.completed`.
    /// Le questionnaire, lui, se présente en feuille via `demarrerBilan()`.
    @ViewBuilder
    private func tabContent(_ tab: Tab) -> some View {
        switch tab {
        case .journal:
            JournalView().environmentObject(dashboardVM)
        case .progres:
            SuiviView().environmentObject(dashboardVM)
        case .plan:
            RecommendationsView().environmentObject(dashboardVM)
        case .complements:
            SupplementsView().environmentObject(dashboardVM)
        case .reglages:
            ReglagesView()
                .environmentObject(dashboardVM)
                .environmentObject(authViewModel)
        }
    }

    /// Les quatre autres onglets se montent une fois l'accueil affiché : l'attente
    /// laisse le Journal finir son premier dessin et son premier chargement, sans
    /// que l'utilisateur voie la différence (un onglet touché avant se monte à ce
    /// moment-là). Construire un onglet occupe le fil principal un instant : un
    /// par un, et seulement quand rien ne bouge depuis une seconde.
    private func monterLesAutresOnglets() async {
        do {
            try await Task.sleep(for: .milliseconds(1200))
            for onglet in Tab.allCases where !ongletsMontes.contains(onglet) {
                try await attendreLeCalme()
                if !ongletsMontes.contains(onglet) { ongletsMontes.insert(onglet) }
            }
        } catch { return }
    }

    /// Une seconde sans défilement ni dictée. Lu à intervalles, sans abonner le
    /// conteneur des cinq pages à la position de défilement.
    private func attendreLeCalme() async throws {
        var releves = 0
        while releves < 5 {
            try await Task.sleep(for: .milliseconds(200))
            let occupe = activiteJournal.defilementEnCours || EcouteCentre.partage.phase != .repos
            releves = occupe ? 0 : releves + 1
        }
    }

    private var mainInterface: some View {
        GeometryReader { geo in
            ZStack {
                // Le fond de verre, une fois pour les cinq onglets : il reste
                // en place pendant que les pages glissent, et sa teinte fond
                // vers celle de l'onglet courant. Chaque page peint le même
                // (mêmes halos au même instant) : aucune couture. Celui-ci ne
                // se voit que pendant une transition : il reste immobile.
                VerreFond(immobile: true)
                ForEach(Tab.allCases) { tab in
                    let actif = tab == selectedTab
                    Group {
                        if actif || ongletsMontes.contains(tab) {
                            tabContent(tab)
                        } else {
                            Color.clear
                        }
                    }
                        .environment(\.estOngletActif, actif)
                        // Une seule transition, sans flouter les pages déjà montées.
                        .opacity(actif ? 1 : 0)
                        .offset(x: decalage(for: tab))
                        .animation(reduceMotion ? Animation.kiwiFondu : Animation.kiwiSnap, value: selectedTab)
                        .allowsHitTesting(actif)
                        .accessibilityHidden(!actif)
                }
                // Bord haut flouté : le contenu qui défile se fond sous
                // l'heure au lieu d'y passer net.
                VerreBordHaut()
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task { await monterLesAutresOnglets() }
            // Le tutoriel passe d'un onglet à l'autre : tout doit être en place.
            .onChange(of: tutoriel.etape != nil) { _, enCours in
                if enCours { ongletsMontes = Set(Tab.allCases) }
            }
            // Pas de `.clipped()` ici : il rognait les fonds `ignoresSafeArea`
            // des onglets à la ligne de la barre d'état (bande blanche « hors
            // de l'app » en haut de chaque onglet). Rien à rogner par ailleurs :
            // les onglets non sélectionnés sont invisibles (opacity 0).
        }
        // La teinte du fond suit l'onglet, pour toute la hiérarchie (pages
        // poussées et feuilles comprises).
        .environment(activiteJournal)
        .environment(\.verreTeinte, selectedTab.teinteVerre)
        // Les cinq onglets restent montés : `onAppear` ne se déclenche qu'une
        // fois, au lancement. Un écran qui rejoue une entrée à chaque visite
        // (le graphe du Plan, qui met aussi son horloge en pause) a besoin de ce signal-là.
        .onChange(of: selectedTab) { _, nouvel in
            activiteJournal.defilementEnCours = false
            NotificationCenter.default.post(
                name: .healthmapTabDidChange,
                object: nouvel.route
            )
            ongletsMontes.insert(nouvel)
            tutoriel.ongletChange()
            if nouvel == .journal { proposerOffre() }
        }
        .ignoresSafeArea(.keyboard)
        .tint(Color.dsAccent)
        // Tab bar flottante (langage v4). ⚠️ SURIMPRESSION, pas `safeAreaInset` :
        // depuis le passage au conteneur maison (plus de TabView UIKit), un
        // inset posé ici se propagerait aux écrans — qui réservent DÉJÀ la
        // hauteur via `.kiwiTabBarBottomInset()`. On aurait donc un double
        // espacement. La réservation reste dans chaque écran, la barre se
        // contente de se dessiner par-dessus.
        .overlay(alignment: .bottom) {
            // Entrée libre (V12a) : la barre flottante est TOUJOURS visible —
            // les onglets s'ouvrent sans questionnaire. Le questionnaire ne
            // vit plus dans l'onglet Bilan mais dans une feuille plein écran
            // (voir la .sheet `questionnaireOuvert` plus bas), donc plus de
            // chevauchement possible avec son bouton « Continuer ».
            // v7 : la barre dessine elle-même son fond translucide pleine
            // largeur + sa hairline ; aucun encart ici, sinon le bouton
            // Scan surélevé se retrouverait rogné.
            KiwiFloatingTabBar(
                selected: $selectedTab,
                estompes: dashboardVM.bilanComplete ? [] : [.progres, .plan, .complements]
            )
            .cibleTutoriel(.barreOnglets)
        }
        // Overlay de célébrations gamification (« Badge débloqué / Niveau
        // supérieur ») retiré le 28 juin 2026 : feedback jugé « cheap ».
        // Les badges/XP/séries restent suivis en silence côté GamificationService.
        .onAppear {
            // Barre de navigation (refonte 23 août 2026) : grand titre 34 / 700
            // avec tracking optique −0,95, titre inline 17 / 600. Polices
            // mises à l'échelle par `UIFontMetrics` : Dynamic Type suit.
            let nav = UINavigationBar.appearance()
            nav.largeTitleTextAttributes = [
                .font: UIFontMetrics(forTextStyle: .largeTitle)
                    .scaledFont(for: UIFont.systemFont(ofSize: 34, weight: .bold)),
                .kern: -0.95,
                .foregroundColor: UIColor.label,
            ]
            nav.titleTextAttributes = [
                .font: UIFontMetrics(forTextStyle: .headline)
                    .scaledFont(for: UIFont.systemFont(ofSize: 17, weight: .semibold)),
                .foregroundColor: UIColor.label,
            ]

            // Tab bar appearance
            let appearance = UITabBarAppearance()
            appearance.configureWithOpaqueBackground()
            appearance.backgroundColor = UIColor.systemBackground
            appearance.stackedLayoutAppearance.normal.iconColor = UIColor.secondaryLabel
            appearance.stackedLayoutAppearance.normal.titleTextAttributes = [
                .foregroundColor: UIColor.secondaryLabel,
                .font: UIFont.systemFont(ofSize: 11, weight: .semibold)
            ]
            appearance.stackedLayoutAppearance.selected.iconColor = UIColor(Color.dsAccent)
            appearance.stackedLayoutAppearance.selected.titleTextAttributes = [
                .foregroundColor: UIColor(Color.dsAccent),
                .font: UIFont.systemFont(ofSize: 11, weight: .bold)
            ]
            appearance.shadowColor = UIColor.black.withAlphaComponent(0.08)
            UITabBar.appearance().standardAppearance = appearance
            UITabBar.appearance().scrollEdgeAppearance = appearance

            gamification.recordCheckin()
            // Le Journal est l'accueil : tableau de bord du jour et journal ne
            // font qu'un. Un lien profond ou une notification peut l'écraser.
            // Consume any pending route queued while MainTabView did not exist
            // (e.g. cold start from a notification tap — the delegate fires
            // before SwiftUI has built this view).
            consumePendingRoute()

            armerTutoriel()
            relancerBriefEtRappels()
            dashboardVM.repriseBilan = questionnaireVM.repriseBilan
        }
        .sheet(isPresented: $showPaywallFromDeepLink) {
            PaywallView()
        }
        // Entrée libre (V12a) : le questionnaire se lance/reprend depuis
        // n'importe quel onglet via `dashboardVM.demarrerBilan()`. Feuille
        // plein écran qui ne se ferme PAS en glissant (on la quittait par
        // accident) : la sortie passe par sa croix, qui confirme. Le draft est
        // sauvegardé en continu par QuestionnaireViewModel, la reprise se fait
        // à la question en cours. À la fermeture, l'onglet d'origine est intact.
        .sheet(isPresented: $dashboardVM.questionnaireOuvert) {
            // Refonte du 1er octobre 2026 : le parcours en quatre étapes.
            BilanParcoursView()
                .environmentObject(questionnaireVM)
                .environmentObject(dashboardVM)
                .healthMapQuestionnaireSheet()
        }
        // Le Journal dit où en est un bilan commencé : on le relit à chaque
        // fermeture de la feuille, et au lancement (brouillon restauré).
        .onChange(of: dashboardVM.questionnaireOuvert) { _, ouvert in
            if !ouvert { dashboardVM.repriseBilan = questionnaireVM.repriseBilan }
        }
        // Le tutoriel est posé ICI, APRÈS `mainInterface` : son voile couvre
        // donc AUSSI la barre d'onglets flottante (elle-même en overlay de
        // `mainInterface`). Ne jamais le remonter dans un onglet. Les cibles
        // (bouton +, carte apports, barre d'onglets) remontent par préférence.
        //
        // La scène d'écoute de la dictée partage ce repère : la bulle part du
        // cadre exact du bouton « Dicter », puis grandit au centre de l'écran.
        .overlayPreferenceValue(TutorielCibleKey.self) { ancres in
            GeometryReader { proxy in
                TutorielOverlayPrincipal(service: tutoriel, ancres: ancres, proxy: proxy,
                                         journalVisible: selectedTab == .journal)
                EcouteSurcouche(taille: proxy.size) {
                    ancres[.boutonDicter].map { proxy[$0] }
                }
            }
        }
        // La gratification après un ajout : surcouche de la racine (le Journal
        // porte déjà trop de feuilles pour en ouvrir une de plus), donc
        // par-dessus la barre d'onglets. Jamais pendant les captures.
        .overlay {
            if let gratification = gratifications.courante, !estModeCaptures {
                GratificationOverlay(gratification: gratification, onFermer: {
                    gratifications.courante = nil
                    // Le repas vient de compter : le bon moment pour l'offre.
                    proposerOffre()
                }, onModifier: {
                    gratifications.courante = nil
                    selectedTab = .journal
                    NotificationCenter.default.post(name: .healthmapOuvrirRepas,
                                                    object: gratification.creneau.rawValue)
                })
                .id(gratification.id)
                .zIndex(70)
            }
        }
        // L'offre annuelle : même placement que la gratification, donc
        // par-dessus la barre d'onglets. « Voir l'offre » ouvre le paywall.
        .overlay {
            if let offre = offres.courante, !estModeCaptures {
                OffreAnnuelleOverlay(offre: offre, onFermer: {
                    offres.courante = nil
                }, onVoir: {
                    offres.courante = nil
                    showPaywallFromDeepLink = true
                }, onRefuser: {
                    offres.nePlusProposer()
                })
                .zIndex(60)
            }
        }
        // L'offre de lancement : même placement, annoncée à l'arrivée dans
        // l'app. « Profiter de l'offre » ouvre le paywall.
        .overlay {
            if let offre = lancement.courante, !estModeCaptures {
                OffreLancementOverlay(offre: offre, onFermer: {
                    lancement.courante = nil
                }, onVoir: {
                    lancement.courante = nil
                    showPaywallFromDeepLink = true
                })
                .zIndex(61)
            }
        }
        // Un repas dicté vient d'être rangé : la pastille le confirme en haut
        // de l'écran, par-dessus tout. La toucher ouvre ce repas. Repartie
        // seule, elle laisse la place à l'offre : un repas dicté compte autant
        // qu'un autre (les autres ajouts la proposent après leur gratification).
        .overlay(alignment: .top) {
            PastilleConfirmation(onPartie: { proposerOffre() }) { creneau in
                selectedTab = .journal
                NotificationCenter.default.post(name: .healthmapOuvrirRepas, object: creneau.rawValue)
            }
        }
        // Fix: onAppear doesn't re-fire when the questionnaire is completed
        // inside MainTabView (Bilan tab). This onChange catches the transition.
        .onChange(of: dashboardVM.hasCompletedQuestionnaire) { _, _ in
            armerTutoriel()
        }
        // Le tour d'onglets attend que le bilan soit RÉELLEMENT à l'écran : tant
        // que `analysisV2` est nil, `AnalysisGateView` couvre tout en plein
        // écran. Armé sur un minuteur, le tour se révélait pile au moment où le
        // bilan apparaissait enfin — et le recouvrait.
        .onChange(of: dashboardVM.analysisV2 == nil) { _, _ in
            preparerRecap()
            armerTutoriel()
            relancerBriefEtRappels()
        }
        .onChange(of: pushService.pendingRoute) { _, newValue in
            // Consume routes arriving while the view is already alive
            // (warm start — user taps notification while app is backgrounded).
            guard newValue != nil else { return }
            consumePendingRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapNavigateToTab)) { notification in
            guard let raw = notification.object as? String,
                  let dest = NavCardDestination(rawValue: raw) else { return }
            withAnimation(reduceMotion ? .none : .kiwiSoft) {
                selectedTab = Tab.pour(dest)
            }
            // « Scanner » = le Journal avec sa feuille d'ajout ouverte : c'est
            // là que vit toute la saisie désormais.
            if dest == .scanner {
                NotificationCenter.default.post(name: .healthmapOuvrirAjout, object: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapOpenProfile)) { _ in
            withAnimation(reduceMotion ? .none : .kiwiSoft) {
                selectedTab = .reglages
            }
        }
        // Le brief du matin, à la demande (ligne des Réglages). Il se rejoue depuis
        // ce que le téléphone a gardé : « déjà vu aujourd'hui » ne s'applique
        // pas à quelqu'un qui le redemande.
        .onReceive(NotificationCenter.default.publisher(for: .healthmapRevoirBrief)) { _ in
            guard !afficheBrief, !afficheRecap,
                  let brief = BriefDuJourBuilder.depuisLeCache() else { return }
            presenter(brief)
        }
        // Relecture demandée depuis les Réglages (onglet, plus une feuille) :
        // la séquence est présentée ICI, par la racine, jamais depuis l'onglet.
        .onReceive(NotificationCenter.default.publisher(for: .healthmapRejouerRecap)) { _ in
            let slides = dashboardVM.construireRecap(estPremium: subscriptionService.isPremium)
            guard !slides.isEmpty else {
                // Ne jamais rester muet : si la séquence ne peut pas se construire,
                // on le dit au lieu de laisser croire à un bouton mort.
                ToastService.shared.showÉchecRecap()
                return
            }
            slidesRecap = slides
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                afficheRecap = true
            }
        }
        // Le récap se joue par-dessus tout, barre d'onglets comprise : c'est un
        // moment, pas un écran de plus. Il ne s'ouvre QUE s'il y a une séquence
        // — une analyse inexploitable laisse l'utilisateur sur son Bilan, sans
        // rien casser.
        .fullScreenCover(isPresented: $afficheRecap) {
            RecapView(slides: slidesRecap) {
                finDuRecap()
            }
        }
        // BLOCAGE pendant la 1re analyse IA (retour test 20 juin) : tant que le
        // bilan n'est pas prêt, on couvre TOUTE l'app (barre d'onglets comprise)
        // -> impossible de naviguer ailleurs. Se ferme automatiquement dès que le
        // résultat arrive (analysisV2 != nil). En cas d'échec : écran Réessayer,
        // jamais de scores bruts. Un utilisateur revenant avec un bilan en cache
        // ne voit pas cet écran (analysisV2 est non-nil quasi immédiatement).
        //
        // ⚠️ Gardé sur analysisV2 (bilan v2, réellement affiché par DashboardView
        // v6), PAS sur aiAnalysis (v7, legacy) — incident du 4 juillet : la gate
        // bloquait sur un raté du flux v7 pendant que le VRAI bilan (v2) avait
        // déjà réussi en arrière-plan, forçant des "Réessayer" inutiles qui
        // épuisaient le quota gratuit partagé (v7+v2 comptent sur le même
        // endpoint côté serveur) sur le tout premier bilan d'un compte neuf.
        // `gateContournee` : la seule porte de sortie. Sans elle, un échec du
        // bilan enfermait l'utilisateur dans l'app — écran plein, aucun bouton
        // de fermeture, aucun onglet accessible.
        // `bilanDejaRecu` (8 oct. 2026) : UNE seule fois par compte, au tout
        // premier bilan. Ensuite l'app ne se bloque plus jamais : le bilan se
        // refait derrière, la carte du Journal dit qu'il arrive.
        .fullScreenCover(isPresented: Binding(
            get: {
                !dashboardVM.gateContournee
                    && !dashboardVM.bilanDejaRecu
                    && dashboardVM.analysisV2 == nil
                    && (dashboardVM.isLoadingAnalysisV2 || dashboardVM.errorMessageV2 != nil)
            },
            set: { _ in }
        )) {
            AnalysisGateView()
                .environmentObject(dashboardVM)
        }
    }

    // MARK: - Brief du jour, invitation, rappels (11 sept. 2026)

    /// `mainInterface` + ce qui a trait au brief et aux rappels. Posé dans une
    /// expression SÉPARÉE : ajoutés à la chaîne de `mainInterface`, déjà très
    /// longue, ces modificateurs faisaient abandonner le vérificateur de types
    /// (« unable to type-check this expression in reasonable time », CI #244).
    private var mainInterfaceComplete: some View {
        mainInterface
            // Retour au premier plan : nouveau jour peut-être (brief), et les
            // rappels se recalent sur ce qui a été noté depuis.
            .onChange(of: scenePhase) { _, phase in
                changementDePhase(phase)
            }
            // Un repas noté ce midi annule le rappel de midi du jour.
            .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in
                replanifierRappels()
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthmapJournalAllerAuJour)) { _ in
                selectedTab = .journal
            }
            // Un widget a demandé un écran. `@Published` émet AVANT d'écrire sa
            // valeur : on la lit au tour suivant, une fois posée.
            .onReceive(RouteurWidgets.partage.$enAttente) { lien in
                guard lien != nil else { return }
                DispatchQueue.main.async { servirLienWidget() }
            }
            .sheet(isPresented: $afficheInvitationNotifs, onDismiss: armerTutoriel) {
                InvitationNotificationsSheet(cible: ciblesDuBilan?.first)
            }
    }

    /// Ouverture, arrivée du bilan : on tente le brief et on recale les rappels.
    private func relancerBriefEtRappels() {
        // Le prénom sert au tout premier écran du brief, qui s'affiche avant
        // même que le profil soit rechargé : on le garde sous la main.
        BriefDuJourStore.memoriserPrenom(dashboardVM.firstName)
        // Régime et allergies : le récap du matin les respecte avant même que
        // le profil soit rechargé (aucun aliment exclu ne doit y apparaître).
        if dashboardVM.hasCompletedQuestionnaire {
            let profil = dashboardVM.profile
            BriefDuJourStore.memoriserProfilAlimentaire(ProfilAlimentaire(
                regime: profil.dietType,
                allergies: profil.allergies,
                enceinte: profil.pregnancyStatus == "pregnant"
            ))
        }
        proposerBrief()
        replanifierRappels()
        proposerLancement()
        // Les aliments que le brief peut proposer : leur composition est gardée
        // sur le téléphone (une seule demande, puis plus rien), pour que le
        // brief suivant chiffre « +30 % de ton besoin » sans réseau.
        Task { _ = await CompositionsStore.shared.completer(identifiants: AlimentsDeReference.identifiants) }
        // Les widgets et l'activité en direct : on applique ce qui a été
        // touché pendant que l'app dormait, puis on réécrit la journée.
        Task { await SynchroWidgets.synchroniser(dashboardVM) }
    }

    /// Un widget a ouvert l'app sur un écran précis. Comme pour une
    /// notification, le brief s'efface devant l'intention : on est venu dicter,
    /// pas lire. Jamais par-dessus le questionnaire, le récap ou le tutoriel.
    private func servirLienWidget() {
        guard let lien = RouteurWidgets.partage.prendre() else { return }
        guard !dashboardVM.questionnaireOuvert, !dashboardVM.recapArme, !afficheRecap,
              tutoriel.etape == nil else { return }
        briefReporte = true
        let briefOuvert = afficheBrief
        afficheBrief = false
        let versComplements = (lien == LienKiwio.complements)
        selectedTab = versComplements ? Tab.complements : Tab.journal
        guard !versComplements, lien != LienKiwio.journal else { return }
        // Le brief finit de sortir avant qu'une feuille ne monte.
        DispatchQueue.main.asyncAfter(deadline: .now() + (briefOuvert ? 0.5 : 0.05)) {
            RouteurWidgets.partage.confierAuJournal(lien)
        }
    }

    private func replanifierRappels() {
        // Le registre dit ce qui freine chaque apport d'après le questionnaire :
        // c'est la matière du rappel « déclic » (1er oct. 2026).
        let cibles = ciblesDuBilan.map { BriefDuJourBuilder.enrichir($0, registre: dashboardVM.registre) }
        Task { await RappelsPersonnalises.replanifier(cibles: cibles) }
    }

    private func changementDePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            dashboardVM.relireSiBesoin()
            relancerBriefEtRappels()
        case .background:
            briefReporte = false
        default:
            break
        }
    }

    /// « Ajouter mes repas d'hier » : on referme le brief, puis le Journal
    /// s'ouvre sur la veille (le temps que la couverture finisse de sortir).
    private func ajouterRepasDHier() {
        afficheBrief = false
        let cal = Calendar.current
        let hier = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date())) ?? Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            NotificationCenter.default.post(name: .healthmapJournalAllerAuJour, object: hier)
        }
    }

    /// Fin du récap de questionnaire. Ordre : récap → invitation aux
    /// notifications → tutoriel. Deux présentations qui se croisent dans le
    /// même cycle et SwiftUI en avale une : on laisse le récap finir de sortir.
    private func finDuRecap() {
        afficheRecap = false
        // Le récap tient lieu de brief pour aujourd'hui.
        BriefDuJourStore.marquerVu()
        let captures = estModeCaptures
        Task {
            let statut = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if statut == .notDetermined, !captures, BriefDuJourStore.invitationAProposer() {
                try? await Task.sleep(for: .milliseconds(500))
                afficheInvitationNotifs = true
            } else {
                // Le tour d'onglets attendait la fin du récap : il peut passer.
                armerTutoriel()
            }
        }
    }

    /// Apports à renforcer du bilan chargé, `nil` tant qu'il n'est pas là (les
    /// rappels reprennent alors les derniers mémorisés).
    private var ciblesDuBilan: [CibleNutritionnelle]? {
        guard let apports = dashboardVM.analysisV2?.bilan?.apports else { return nil }
        return BriefDuJourBuilder.cibles(depuis: apports)
    }

    /// Rappelle l'offre annuelle à un compte gratuit, sur le Journal, quand
    /// rien d'autre n'occupe l'écran. Le rythme (jamais le premier jour, pas
    /// plus d'une fois tous les trois jours, six cartes au plus, plus jamais
    /// après « Ne plus me proposer ») est tenu par `OffreCentre`.
    private func proposerOffre() {
        guard dashboardVM.premiumVisible, !estModeCaptures, tutoriel.etape == nil,
              !afficheBrief, !afficheRecap, !afficheInvitationNotifs,
              !dashboardVM.questionnaireOuvert else { return }
        Task {
            // Le temps que la gratification redescende ou que l'onglet glisse.
            try? await Task.sleep(for: .milliseconds(900))
            guard selectedTab == .journal, gratifications.courante == nil,
                  !activiteJournal.saisieEnCours, tutoriel.etape == nil,
                  dashboardVM.premiumVisible else { return }
            await offres.proposer()
        }
    }

    /// L'offre de lancement : recale ses deux rappels à chaque ouverture, et
    /// l'annonce à l'écran quand rien d'autre ne l'occupe (brief, récap,
    /// tutoriel, questionnaire, gratification). Une fois pour l'annonce, une
    /// fois pour les derniers jours : tenu par `OffreLancementCentre`.
    private func proposerLancement() {
        guard !estModeCaptures else { return }
        Task {
            // Le temps que le brief finisse de sortir ou que l'app s'installe.
            try? await Task.sleep(for: .milliseconds(1200))
            let ecranLibre = dashboardVM.didFinishInitialLoad
                && !afficheBrief && !afficheRecap && !afficheInvitationNotifs
                && !dashboardVM.recapArme && !dashboardVM.questionnaireOuvert
                && tutoriel.etape == nil && gratifications.courante == nil
                && offres.courante == nil && !activiteJournal.saisieEnCours
            await lancement.actualiser(presenter: ecranLibre)
        }
    }

    /// Captures d'écran (workflow screenshots.yml) : ni brief ni invitation,
    /// qui couvriraient les écrans à photographier.
    private var estModeCaptures: Bool {
        ProcessInfo.processInfo.arguments.contains("-kiwioCaptures")
    }

    /// Présente le brief du jour s'il est temps : une fois par jour, jamais
    /// par-dessus le récap, le tutoriel, le questionnaire ou la porte
    /// d'analyse, et pas quand l'app s'ouvre sur une intention précise
    /// (notification, lien). Appelé à l'apparition, à l'arrivée du bilan et à
    /// chaque retour au premier plan ; les appels en trop sont sans effet.
    private func proposerBrief() {
        #if DEBUG
        // Captures : `-captureRecapDuJour note|vide|ok` montre un récap
        // d'exemple, même en mode captures (qui bloque le vrai brief).
        if !afficheBrief, !RecapDuJourExemple.dejaMontre, let exemple = RecapDuJourExemple.depuisLesArguments() {
            RecapDuJourExemple.dejaMontre = true
            recapDuJour = exemple
            recapAvecInvitation = false
            cibleDuRecap = nil
            afficheBrief = true
            return
        }
        #endif
        guard momentOpportun else { return }

        // 1) Le chemin normal : tout est déjà sur le téléphone, le brief
        //    s'affiche à l'instant même. Aucune attente, aucun réseau.
        if let brief = BriefDuJourBuilder.depuisLeCache() {
            presenter(brief)
            return
        }

        // 2) Premier lancement après la mise à jour (rien n'a encore été
        //    gardé) : on va chercher la matière, une seule fois.
        guard let apports = dashboardVM.analysisV2?.bilan?.apports,
              let userId = AuthService.shared.cachedCurrentUserIdString else { return }
        let prenom = dashboardVM.firstName
        Task {
            let cal = Calendar.current
            let maintenant = Date()
            // Semaine en cours + précédente : de quoi dire « hier » et mesurer
            // l'effort d'une semaine sur l'autre.
            let debutSemaine = WeekScoreEngine.currentWeekInterval(containing: maintenant).start
            let depuis = min(
                cal.date(byAdding: .day, value: -7, to: debutSemaine) ?? debutSemaine,
                cal.date(byAdding: .day, value: -13, to: cal.startOfDay(for: maintenant)) ?? debutSemaine
            )
            let demain = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: maintenant)) ?? maintenant
            guard let bruts = try? await MealJournalService.shared.loadRange(userId: userId, from: depuis, to: demain) else {
                // Hors-ligne : pas de brief bancal, on retentera au prochain retour.
                return
            }
            // Les mêmes chiffres que le Journal : composition exacte, besoins
            // de la personne.
            let repas = EchelleApports.repas(
                bruts,
                compositions: CompositionsStore.shared.connuesSansReseau(),
                facteurs: EchelleApports.facteurs()
            )
            // Gardé pour les jours suivants : dès demain, ce chemin ne sert plus.
            BriefDuJourStore.memoriserRepas(repas)
            BriefDuJourStore.memoriserPrenom(prenom)
            guard momentOpportun else { return }
            presenter(BriefDuJourBuilder.construire(
                prenom: prenom, apports: apports, repas: repas, maintenant: maintenant
            ))
        }
    }

    /// Les conditions pour présenter le brief. Relues juste avant l'affichage :
    /// un récap ou un tutoriel a pu démarrer entre-temps.
    private var momentOpportun: Bool {
        !estModeCaptures
            && !briefReporte
            && !afficheBrief
            && !afficheRecap
            && !afficheInvitationNotifs
            && !activiteJournal.saisieEnCours
            && !dashboardVM.recapArme
            && !dashboardVM.questionnaireOuvert
            && tutoriel.etape == nil
            && RouteurWidgets.partage.enAttente == nil
            && !BriefDuJourStore.dejaVuAujourdhui()
    }

    /// Monte les écrans et ouvre le brief. L'invitation aux notifications ne
    /// s'ajoute que sur un état d'autorisation DÉJÀ observé : le brief ne peut
    /// pas attendre la réponse d'iOS sans redevenir lent.
    private func presenter(_ brief: BriefDuJour) {
        let jamaisDemande = BriefDuJourStore.statutNotificationsMemorise()
            == UNAuthorizationStatus.notDetermined.rawValue
        let invitation = jamaisDemande && BriefDuJourStore.invitationAProposer()
        // La composition des aliments proposés, déjà sur le téléphone : la
        // priorité du jour se chiffre sans attendre la base.
        let compositions = CompositionsStore.shared.connuesSansReseau()

        // Le récap du jour (maquette v5.1) d'abord ; l'ancien écran ne sert
        // plus que quand le récap n'a rien d'honnête à montrer.
        if let recap = RecapDuJourBuilder.construire(
            brief: brief,
            compositions: compositions,
            profil: BriefDuJourStore.profilAlimentaireMemorise()
        ) {
            BriefDuJourStore.marquerVu()
            recapDuJour = recap
            recapAvecInvitation = invitation
            cibleDuRecap = brief.cible
            afficheBrief = true
            return
        }

        let slides = BriefDuJourBuilder.slides(
            brief: brief,
            proposerInvitation: invitation,
            compositions: compositions
        )
        guard !slides.isEmpty else { return }
        BriefDuJourStore.marquerVu()
        recapDuJour = nil
        slidesBrief = slides
        afficheBrief = true
    }

    /// Joue le récap animé si le questionnaire vient d'être terminé et que le
    /// bilan est arrivé. `recapArme` n'est posé que par la fin du questionnaire :
    /// un compte déjà installé ne se prend jamais la séquence à l'ouverture.
    private func preparerRecap() {
        guard dashboardVM.recapArme, dashboardVM.analysisV2 != nil, !afficheRecap else { return }
        let slides = dashboardVM.construireRecap(estPremium: subscriptionService.isPremium)
        // Séquence vide = analyse inexploitable : on désarme et on laisse le
        // Bilan classique faire son travail. Le récap ne bloque JAMAIS le parcours.
        dashboardVM.recapArme = false
        guard !slides.isEmpty else { return }
        // Le récap tient lieu de brief aujourd'hui — posé DÈS la préparation :
        // pendant la demi-seconde d'attente ci-dessous, un retour au premier
        // plan aurait sinon pu présenter le brief à sa place.
        BriefDuJourStore.marquerVu()
        slidesRecap = slides
        // Le récap s'ouvre à l'instant PRÉCIS où la gate d'analyse se referme
        // (les deux sont pilotées par l'arrivée de `analysisV2`). Deux
        // présentations plein écran qui se croisent dans le même cycle et
        // SwiftUI en avale une : on laisse la première finir de sortir.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !slidesRecap.isEmpty else { return }
            afficheRecap = true
        }
    }

    /// Arme le tour d'onglets — une seule fois par compte, et seulement quand
    /// il y a quelque chose à commenter : questionnaire fait ET bilan affiché
    /// (la gate d'analyse refermée). Appelé depuis les trois endroits qui
    /// peuvent réunir ces conditions ; les appels en trop sont sans effet.
    /// Arme le tutoriel du premier lancement quand le Journal est réellement
    /// à l'écran : bilan chargé, récap passé, onglet Journal sélectionné.
    private func armerTutoriel() {
        guard dashboardVM.hasCompletedQuestionnaire,
              dashboardVM.analysisV2 != nil,
              // Le récap passe AVANT le tutoriel : deux surcouches en même
              // temps, et on ne lit ni l'une ni l'autre.
              !dashboardVM.recapArme,
              !afficheRecap,
              selectedTab == .journal else { return }
        #if DEBUG
        // Captures d'écran : `-captureTutoriel` rejoue le tutoriel même sur le
        // compte d'audit (qui a « déjà vu » l'ancien tour).
        if ProcessInfo.processInfo.arguments.contains("-captureTutoriel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                tutoriel.relancerPourCaptures()
            }
            return
        }
        #endif
        let dejaVu = hasSeenTabTour || scanTourVu
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            // Une photo, une dictée ou une feuille est en cours : le voile la
            // couvrirait. Le tutoriel attend qu'elle soit finie.
            while activiteJournal.saisieEnCours {
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Parti sur un autre onglet entre-temps : la découpe viserait un
            // bouton invisible. Le tutoriel reprendra à la prochaine ouverture.
            guard !afficheRecap, selectedTab == .journal else { return }
            tutoriel.armer(ancienTourVu: dejaVu)
        }
    }

    /// Routes a queued `DeepLinkRoute` to the matching tab or modal, then
    /// clears `pendingRoute` so it's not processed twice. Called from both
    /// `.onAppear` (cold start) and `.onChange` (warm start) — the nil-check
    /// inside makes both paths safe no-ops when there's nothing queued.
    private func consumePendingRoute() {
        guard let route = pushService.pendingRoute else { return }
        // Ouverture sur une intention (scanner, check-in, offre…) : le brief
        // attendra plutôt que de couvrir ce qu'on est venu faire.
        //
        // SAUF `dashboard` : c'est la route du rappel de 8h30, « Ton brief du
        // jour est prêt ». Toucher cette notification et ne rien voir était le
        // reproche d'Arthur du 19 sept. — ma propre règle supprimait le brief
        // que la notification venait d'annoncer.
        briefReporte = (route != .dashboard)

        switch route {
        case .dashboard:
            selectedTab = .journal
        case .checkin:
            selectedTab = .progres
        case .mealScan:
            selectedTab = .journal
            NotificationCenter.default.post(name: .healthmapOuvrirAjout, object: nil)
        case .recommendations:
            selectedTab = .plan
        case .complements:
            selectedTab = .complements
            NotificationCenter.default.post(name: .kiwioAfficherRituel, object: nil)
        case .profile:
            selectedTab = .reglages
        case .paywall:
            // Don't force a tab switch on top of the modal — keep the user
            // on whatever tab they were already looking at when the paywall
            // appears so the dismissal feels continuous.
            showPaywallFromDeepLink = true
        }

        AppLogger.push.info("Consumed deep-link route \(route.rawValue, privacy: .public)")
        pushService.pendingRoute = nil
    }
}

// MARK: - Analysis Gate (bloque la navigation pendant la 1re analyse IA)
// Présenté en fullScreenCover par MainTabView : couvre toute l'app (barre
// d'onglets incluse) tant que le bilan n'est pas prêt. Affiche l'écran de
// chargement, ou un écran « Réessayer » en cas d'échec — jamais de scores
// bruts, et l'utilisateur ne peut pas naviguer ailleurs (retour test 20 juin).
private struct AnalysisGateView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel

    var body: some View {
        ZStack {
            WarmBackground().ignoresSafeArea()
            if !dashboardVM.isLoadingAnalysisV2, let errorMessage = dashboardVM.errorMessageV2 {
                AnalysisErrorRetryView(
                    message: errorMessage,
                    isRetrying: dashboardVM.isLoadingAnalysisV2,
                    onRetry: { Task { await dashboardVM.retryBilanV2() } },
                    onExplorer: {
                        dashboardVM.gateContournee = true
                        Task { await dashboardVM.retryBilanV2() }
                    }
                )
            } else {
                FullAnalysisLoadingView()
            }
        }
    }
}
