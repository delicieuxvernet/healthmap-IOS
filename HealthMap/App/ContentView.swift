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
                // Connecté, le premier écran utile est le Journal : c'est lui
                // qui arrête le chronomètre (`MainTabView`).
                if !enCours, !hasSeenOnboarding || !authViewModel.isAuthenticated {
                    LancementMesure.terminer()
                }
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

            // La session a expiré : un avis dans l'arbre, pas une alerte du
            // système. Elle partait au moment même où les onglets se
            // démontaient, et iOS l'avalait : on se retrouvait déconnecté sans
            // un mot.
            if authViewModel.sessionExpiredNotice {
                AvisDeSession { authViewModel.sessionExpiredNotice = false }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .zIndex(3)
            }
        }
        .animation(reduceMotion ? .none : .kiwiSoft, value: connectivity.isOnline)
        .animation(reduceMotion ? .none : .kiwiSoft, value: authViewModel.sessionExpiredNotice)
        // Le bandeau « Hors ligne » disparaît avec le retour du réseau : c'est
        // au message court de dire que tout est reparti.
        .onChange(of: connectivity.isOnline) { _, enLigne in
            if enLigne, authViewModel.isAuthenticated {
                ToastService.shared.confirmer("De retour en ligne. Tes données se mettent à jour.")
            }
        }
        .onChange(of: authViewModel.isAuthenticated) { _, connecte in
            if connecte { authViewModel.sessionExpiredNotice = false }
        }
        .task {
            // Les offres en cache, même si l'écran Premium n'a pas encore été
            // ouvert (robustesse RevenueCat). L'état de l'abonnement, lui, se
            // relit à chaque passage au premier plan, lancement compris
            // (`HealthMapApp`) : le demander ici aussi le demandait deux fois.
            await SubscriptionService.shared.loadOfferings()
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
    /// Aux tailles d'accessibilité, le bandeau passe sur plusieurs lignes.
    @Environment(\.dynamicTypeSize) private var tailleTexte

    var body: some View {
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
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hors ligne. Certaines données ne sont pas à jour.")
    }
}

// MARK: - Session expirée
/// Dit pourquoi on se retrouve à la porte. Il reste tant qu'on ne l'a pas
/// fermé, et s'en va de lui-même une fois reconnecté.
private struct AvisDeSession: View {
    let onFermer: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DSTuileIcone(icone: "lock.fill", taille: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ta session a expiré")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsTexte)
                Text("Pour ta sécurité, tu as été déconnecté. Reconnecte-toi pour continuer.")
                    .font(.dsLegende)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            DSCloseButton(action: onFermer)
        }
        .padding(12)
        .verreCarteFlottante(rayon: Verre.rayonCarte)
        .padding(.horizontal, DS.marge)
        .padding(.top, 8)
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
    @StateObject private var dashboardVM = DashboardViewModel()
    /// Le questionnaire publie à chaque réponse : la racine le garde en vie
    /// sans l'observer, sinon les cinq onglets se redessinaient derrière lui.
    @StateObject private var questionnaire = BoiteMuette(QuestionnaireViewModel())
    /// Une seule surcouche à la fois (voir `FileDesSurcouches`).
    @StateObject private var file = FileDesSurcouches()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Currently selected tab. Driven by user taps in the normal flow and by
    /// `PushNotificationService.pendingRoute` when the app is launched or
    /// resumed from a notification tap (see `consumePendingRoute`).
    @State private var selectedTab: Tab = .journal
    @State private var demandeRituel = false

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
    /// Le récap vient de se fermer, on lit encore l'état des notifications : le
    /// tutoriel attend de savoir si l'invitation passe avant lui.
    @State private var suiteDuRecap = false

    /// Brief du jour, préparé quand on le propose, ouvert quand on le touche.
    @State private var slidesBrief: [BriefSlide] = []
    /// Le récap du jour (sphères de verre, maquette v5.1) : quand il est là,
    /// la couverture du brief le montre à la place des anciens écrans.
    @State private var recapDuJour: RecapDuJour?
    @State private var recapAvecInvitation = false
    @State private var cibleDuRecap: CibleNutritionnelle?
    /// Place que prend le bandeau au-dessus de la barre d'onglets.
    @State private var hauteurBandeau: CGFloat = 0

    /// Les feuilles que la racine a réellement à l'écran, animation de sortie
    /// comprise.
    @State private var feuillesRacine: Set<FeuilleRacine> = []
    @State private var questionnaireFermeLe = Date.distantPast
    /// Ce qu'il faut faire une fois la modale sortie (ouvrir une feuille du
    /// Journal, l'offre) : jamais pendant qu'elle s'en va.
    @State private var apresLaModale: (() -> Void)?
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
                interfaceEtFile
            } else {
                LaunchScreenView()
            }
        }
        .animation(reduceMotion ? .none : .kiwiSoft,
                   value: dashboardVM.didFinishInitialLoad)
        // La couverture du brief est posée ICI, au-dessus de l'interface : elle
        // ne croise aucune des feuilles que l'interface présente.
        .fullScreenCover(isPresented: file.presence(.brief), onDismiss: { modaleSortie(.brief) }) {
            couvertureDuBrief.onAppear { file.modaleApparue(.brief) }
        }
        #if DEBUG
        .task { montrerLeRecapDExemple() }
        #endif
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
        file.refermer(.brief)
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
            SupplementsView(demandeRituel: $demandeRituel).environmentObject(dashboardVM)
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
            // Le catalogue de recherche (≈ 4 Mo, une fois) : la recherche
            // d'aliment se fait ensuite dans le téléphone, sans réseau. Ouverte
            // plus tôt, elle le prépare elle-même.
            Task.detached(priority: .utility) { await CatalogueRecherche.shared.preparer() }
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
                        .environment(\.hauteurDuBandeau, tab == .journal ? hauteurBandeau : 0)
                        // Une seule transition, sans flouter les pages déjà montées.
                        .opacity(actif ? 1 : 0)
                        .offset(x: decalage(for: tab))
                        .animation(reduceMotion ? Animation.kiwiFondu : Animation.kiwiSnap, value: selectedTab)
                        .allowsHitTesting(actif)
                        .accessibilityHidden(!actif)
                }
                // Bords haut et bas : le contenu qui défile se fond sous
                // l'heure et sous la barre au lieu d'y passer net.
                VerreBordHaut()
                VerreBordBas()
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task { await monterLesAutresOnglets() }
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
            laPersonneReprendLaMain()
            if nouvel == .journal { proposerOffre() }
        }
        .ignoresSafeArea(.keyboard)
        .tint(Color.dsAccent)
        // « Ton brief du jour », « Ton bilan est prêt » : une proposition posée
        // au-dessus de la barre. La page du Journal réserve sa hauteur.
        .overlay(alignment: .bottom) { bandeau }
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
            LancementMesure.terminer()
            GamificationService.shared.recordCheckin()
            // Ces centres survivent au compte : ce qu'un autre n'a pas vu ne
            // doit pas s'ouvrir chez celui-ci.
            if gratifications.courante != nil { gratifications.courante = nil }
            if offres.courante != nil { offres.courante = nil }
            if lancement.courante != nil { lancement.courante = nil }
            ConfirmationCentre.partage.courante = nil
            // Le Journal est l'accueil : tableau de bord du jour et journal ne
            // font qu'un. Un lien profond ou une notification peut l'écraser.
            // Consume any pending route queued while MainTabView did not exist
            // (e.g. cold start from a notification tap — the delegate fires
            // before SwiftUI has built this view).
            rafraichirLaFile()
            consumePendingRoute()

            demanderLeTutoriel()
            relancerBriefEtRappels()
            dashboardVM.repriseBilan = questionnaire.contenu.repriseBilan
        }
        .sheet(isPresented: $showPaywallFromDeepLink, onDismiss: { feuilleRefermee(.offre) }) {
            PaywallView()
                .onAppear { feuillesRacine.insert(.offre) }
                .onDisappear { feuillesRacine.remove(.offre) }
        }
        // Entrée libre (V12a) : le questionnaire se lance/reprend depuis
        // n'importe quel onglet via `dashboardVM.demarrerBilan()`. Feuille
        // plein écran qui ne se ferme PAS en glissant (on la quittait par
        // accident) : la sortie passe par sa croix, qui confirme. Le draft est
        // sauvegardé en continu par QuestionnaireViewModel, la reprise se fait
        // à la question en cours. À la fermeture, l'onglet d'origine est intact.
        .sheet(isPresented: $dashboardVM.questionnaireOuvert, onDismiss: questionnaireReferme) {
            // Refonte du 1er octobre 2026 : le parcours en quatre étapes.
            BilanParcoursView()
                .environmentObject(questionnaire.contenu)
                .environmentObject(dashboardVM)
                .healthMapQuestionnaireSheet()
                .onAppear { feuillesRacine.insert(.questionnaire) }
                .onDisappear { feuillesRacine.remove(.questionnaire) }
        }
        // Le Journal dit où en est un bilan commencé : on le relit à chaque
        // fermeture de la feuille, et au lancement (brouillon restauré).
        .onChange(of: dashboardVM.questionnaireOuvert) { _, ouvert in
            if !ouvert { dashboardVM.repriseBilan = questionnaire.contenu.repriseBilan }
            rafraichirLaFile()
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
                                         aSonTour: file.active == .tutoriel)
                EcouteSurcouche(taille: proxy.size) {
                    ancres[.boutonDicter].map { proxy[$0] }
                }
            }
        }
        // Gratification et offres : une seule à la fois, celle que la file a
        // choisie, par-dessus la barre d'onglets.
        .overlay { surcoucheDeLaFile }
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
            demanderLeTutoriel()
        }
        // Le tour d'onglets attend que le bilan soit RÉELLEMENT à l'écran : tant
        // que `analysisV2` est nil, `AnalysisGateView` couvre tout en plein
        // écran. Armé sur un minuteur, le tour se révélait pile au moment où le
        // bilan apparaissait enfin — et le recouvrait.
        .onChange(of: dashboardVM.analysisV2 == nil) { _, _ in
            preparerRecap()
            demanderLeTutoriel()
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
            guard let brief = BriefDuJourBuilder.depuisLeCache(), preparer(brief) else {
                // Jamais muet : un bouton sans effet passe pour cassé.
                ToastService.shared.confirmer("Note un repas aujourd'hui, ton brief sera là demain.")
                return
            }
            ouvrirLeBrief()
        }
        // Relecture demandée depuis les Réglages (onglet, plus une feuille) :
        // la séquence est présentée ICI, par la racine, jamais depuis l'onglet.
        .onReceive(NotificationCenter.default.publisher(for: .healthmapRejouerRecap)) { _ in
            let slides = dashboardVM.construireRecap(estPremium: SubscriptionService.shared.isPremium)
            guard !slides.isEmpty else {
                // Ne jamais rester muet : si la séquence ne peut pas se construire,
                // on le dit au lieu de laisser croire à un bouton mort.
                ToastService.shared.showÉchecRecap()
                return
            }
            slidesRecap = slides
            demander(.recapBilan)
        }
        // Le récap se joue par-dessus tout, barre d'onglets comprise : c'est un
        // moment, pas un écran de plus. Il ne s'ouvre QUE s'il y a une séquence
        // — une analyse inexploitable laisse l'utilisateur sur son Bilan, sans
        // rien casser.
        .fullScreenCover(isPresented: file.presence(.recapBilan), onDismiss: recapSorti) {
            RecapView(slides: slidesRecap) { file.refermer(.recapBilan) }
                .onAppear { file.modaleApparue(.recapBilan) }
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
        .fullScreenCover(
            isPresented: Binding(get: { attenteDuBilan }, set: { _ in }),
            onDismiss: { feuilleRefermee(.analyse) }
        ) {
            AnalysisGateView()
                .environmentObject(dashboardVM)
                .onAppear { feuillesRacine.insert(.analyse) }
                .onDisappear { feuillesRacine.remove(.analyse) }
        }
    }

    private var attenteDuBilan: Bool {
        !dashboardVM.gateContournee
            && !dashboardVM.bilanDejaRecu
            && dashboardVM.analysisV2 == nil
            && (dashboardVM.isLoadingAnalysisV2 || dashboardVM.errorMessageV2 != nil)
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
            // Minuit passe, ou le fuseau change, l'app ouverte : « aujourd'hui »
            // n'est plus le même jour.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                dashboardVM.relireSiBesoin()
                relancerBriefEtRappels()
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
            .sheet(isPresented: file.presence(.invitationNotifs), onDismiss: { modaleSortie(.invitationNotifs) }) {
                InvitationNotificationsSheet(cible: ciblesDuBilan?.first)
                    .onAppear { file.modaleApparue(.invitationNotifs) }
            }
    }

    // MARK: - La file des surcouches

    /// L'interface, et tout ce qui fait avancer la file. Aucune attente : que
    /// des événements. Expression séparée, pour le vérificateur de types.
    private var interfaceEtFile: some View {
        mainInterfaceComplete
            .background { VeilleurDeSaisie(activite: activiteJournal, onChange: rafraichirLaFile) }
            .modifier(InvitationWidgets(file: file, ecran: ecranCourant,
                                        sortie: { modaleSortie(.decouverteWidgets) }))
            .onChange(of: file.active) { _, active in
                if active == .tutoriel { donnerLaMainAuTutoriel() }
            }
            .onChange(of: tutoriel.etape) { _, etape in
                if etape == nil { file.retirer(.tutoriel) } else { demander(.tutoriel) }
                rafraichirLaFile()
            }
            .onChange(of: gratifications.courante == nil) { _, vide in deposer(.gratification, si: !vide) }
            .onChange(of: offres.courante == nil) { _, vide in deposer(.offreAnnuelle, si: !vide) }
            .onChange(of: lancement.courante == nil) { _, vide in deposer(.offreLancement, si: !vide) }
            .onChange(of: feuillesRacine) { _, _ in rafraichirLaFile() }
            .onChange(of: showPaywallFromDeepLink) { _, _ in rafraichirLaFile() }
    }

    private func deposer(_ surcouche: Surcouche, si present: Bool) {
        if present { demander(surcouche) } else { file.retirer(surcouche) }
    }

    /// Ce que la personne a sous les yeux, à l'instant.
    private var ecranCourant: EcranCourant {
        EcranCourant(
            surLeJournal: selectedTab == .journal,
            saisieEnCours: activiteJournal.saisieEnCours,
            feuilleOuverte: !feuillesRacine.isEmpty || dashboardVM.questionnaireOuvert
                || showPaywallFromDeepLink || attenteDuBilan
                || !activiteJournal.feuillesDesOnglets.isEmpty,
            auPremierPlan: scenePhase == .active,
            tutorielAMontrer: tutoriel.etape?.seMontreALaRacine ?? tutorielArmable,
            captures: estModeCaptures
        )
    }

    private func rafraichirLaFile() { file.actualiser(ecranCourant) }

    private func demander(_ surcouche: Surcouche) {
        rafraichirLaFile()
        file.demander(surcouche)
    }

    /// Autre onglet, ou retour dans l'app : rien ne couvre l'écran. C'est le
    /// moment de rattraper une modale qu'iOS aurait avalée et un tutoriel
    /// resté dans une feuille déjà fermée.
    private func laPersonneReprendLaMain() {
        if !activiteJournal.saisieEnCours, EcouteCentre.partage.phase == .repos {
            tutoriel.reprendreLaMain()
        }
        rafraichirLaFile()
        file.reveiller()
        // La modale avalée emportait avec elle ce qu'il restait à faire.
        if let suite = apresLaModale, file.active?.nature != .modale {
            apresLaModale = nil
            suite()
        }
    }

    /// La modale est sortie de l'écran : sa place est libre, et ce qu'elle a
    /// demandé peut s'ouvrir.
    private func modaleSortie(_ surcouche: Surcouche) {
        file.retirer(surcouche)
        rafraichirLaFile()
        let suite = apresLaModale
        apresLaModale = nil
        suite?()
        servirLienWidget()
    }

    private func feuilleRefermee(_ feuille: FeuilleRacine) {
        feuillesRacine.remove(feuille)
        rafraichirLaFile()
        servirLienWidget()
    }

    /// Le questionnaire est sorti : le film rend la main à la suite.
    private func questionnaireReferme() {
        questionnaireFermeLe = Date()
        dashboardVM.questionnaireSorti()
        feuilleRefermee(.questionnaire)
    }

    /// Fait `action` une fois la modale en cours refermée, tout de suite s'il
    /// n'y en a pas.
    private func apresAvoirReferme(_ action: @escaping () -> Void) {
        guard let active = file.active, active.nature == .modale else {
            action()
            return
        }
        apresLaModale = action
        file.refermer(active)
    }

    /// Gratification ou offre : celle dont c'est le tour.
    @ViewBuilder
    private var surcoucheDeLaFile: some View {
        if file.active == .gratification, let gratification = gratifications.courante {
            GratificationOverlay(gratification: gratification, onFermer: {
                gratifications.courante = nil
                file.retirer(.gratification)
                // Le repas vient de compter : le bon moment pour l'offre.
                proposerOffre()
            }, onModifier: {
                gratifications.courante = nil
                selectedTab = .journal
                NotificationCenter.default.post(name: .healthmapOuvrirRepas,
                                                object: gratification.creneau.rawValue)
            })
            .id(gratification.id)
        } else if file.active == .offreAnnuelle, let offre = offres.courante {
            OffreAnnuelleOverlay(offre: offre, onFermer: {
                offres.courante = nil
            }, onVoir: {
                offres.courante = nil
                showPaywallFromDeepLink = true
            }, onRefuser: {
                offres.nePlusProposer()
            })
        } else if file.active == .offreLancement, let offre = lancement.courante {
            OffreLancementOverlay(offre: offre, onFermer: {
                lancement.courante = nil
            }, onVoir: {
                lancement.courante = nil
                showPaywallFromDeepLink = true
            })
        }
    }

    /// Le bandeau dont c'est le tour, au-dessus de la barre d'onglets.
    @ViewBuilder
    private var bandeau: some View {
        if let proposition = file.active, proposition.nature == .bandeau {
            Group {
                if proposition == .propositionBilan {
                    PropositionBandeau(
                        icone: "sparkles",
                        titre: "Ton bilan est prêt",
                        detail: "Touche pour le découvrir",
                        onOuvrir: {
                            file.retirer(.propositionBilan)
                            demander(.recapBilan)
                        },
                        onFermer: { file.retirer(.propositionBilan) }
                    )
                } else {
                    PropositionBandeau(
                        icone: "sun.max.fill",
                        titre: "Ton brief du jour",
                        detail: "Ta journée d'hier, et une idée pour aujourd'hui",
                        onOuvrir: ouvrirLeBrief,
                        onFermer: {
                            BriefDuJourStore.marquerVu()
                            file.retirer(.propositionBrief)
                        }
                    )
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hauteur in
                hauteurBandeau = hauteur + 8
            }
            .padding(.horizontal, KiwiFloatingTabBar.margeLaterale)
            .padding(.bottom, KiwiFloatingTabBar.insetBas + 8)
            .onDisappear { hauteurBandeau = 0 }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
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
        // L'offre de lancement recale ses rappels ; elle ne s'annonce plus à
        // l'ouverture de l'app (`proposerOffre`).
        if !estModeCaptures {
            Task { await lancement.actualiser(presenter: false) }
        }
        // Les aliments que le brief peut proposer : leur composition est gardée
        // sur le téléphone (une seule demande, puis plus rien), pour que le
        // brief suivant chiffre « +30 % de ton besoin » sans réseau.
        Task { _ = await CompositionsStore.shared.completer(identifiants: AlimentsDeReference.identifiants) }
        // Les widgets et l'activité en direct : on applique ce qui a été
        // touché pendant que l'app dormait, puis on réécrit la journée.
        Task { await SynchroWidgets.synchroniser(dashboardVM) }
    }

    /// Un widget a ouvert l'app sur un écran précis : on est venu dicter, pas
    /// lire, le brief ouvert s'efface. Derrière le questionnaire, l'attente du
    /// bilan ou le récap, le lien ATTEND leur fermeture (il se périme seul
    /// après 90 s) : il était pris, puis jeté.
    private func servirLienWidget() {
        guard RouteurWidgets.partage.enAttente != nil else { return }
        rafraichirLaFile()
        guard !file.ecran.feuilleOuverte, !file.contient(.recapBilan),
              let lien = RouteurWidgets.partage.prendre() else { return }
        apresAvoirReferme {
            let versComplements = (lien == LienKiwio.complements)
            if versComplements { demandeRituel = true }
            selectedTab = versComplements ? Tab.complements : Tab.journal
            guard !versComplements, lien != LienKiwio.journal else { return }
            // Au tour suivant : l'onglet a changé.
            DispatchQueue.main.async { RouteurWidgets.partage.confierAuJournal(lien) }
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
            laPersonneReprendLaMain()
            relancerBriefEtRappels()
        default:
            rafraichirLaFile()
        }
    }

    /// « Ajouter mes repas d'hier » : une fois le brief sorti, le Journal
    /// s'ouvre sur la veille.
    private func ajouterRepasDHier() {
        let cal = Calendar.current
        let hier = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date())) ?? Date()
        apresLaModale = {
            NotificationCenter.default.post(name: .healthmapJournalAllerAuJour, object: hier)
        }
        file.refermer(.brief)
    }

    /// Le récap du bilan est sorti. Ordre : invitation aux notifications (si
    /// iOS ne l'a jamais demandé), puis tutoriel. La file les enchaîne, chacun
    /// attend que le précédent soit refermé.
    private func recapSorti() {
        suiteDuRecap = true
        // Le récap tient lieu de brief pour aujourd'hui.
        BriefDuJourStore.marquerVu()
        modaleSortie(.recapBilan)
        Task {
            let statut = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            suiteDuRecap = false
            if statut == .notDetermined, !estModeCaptures, BriefDuJourStore.invitationAProposer() {
                demander(.invitationNotifs)
            }
            demanderLeTutoriel()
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
    ///
    /// L'offre de lancement, quand il y en a une, passe avant.
    private func proposerOffre() {
        rafraichirLaFile()
        guard offrePossible else { return }
        Task {
            await lancement.actualiser(presenter: true)
            // Relu après l'attente : une photo a pu commencer entre-temps.
            guard lancement.courante == nil, offrePossible else { return }
            await offres.proposer()
        }
    }

    private var offrePossible: Bool {
        dashboardVM.premiumVisible && !dashboardVM.recapArme && !suiteDuRecap
            && tutoriel.etape == nil && !file.contient(.tutoriel)
            && file.estLibre(pour: .offreAnnuelle)
    }

    /// Captures d'écran (workflow screenshots.yml) : ni brief ni invitation,
    /// qui couvriraient les écrans à photographier.
    private var estModeCaptures: Bool {
        ProcessInfo.processInfo.arguments.contains("-kiwioCaptures")
    }

    #if DEBUG
    /// Captures : `-captureRecapDuJour note|vide|ok` montre un récap d'exemple.
    private func montrerLeRecapDExemple() {
        guard !RecapDuJourExemple.dejaMontre, let exemple = RecapDuJourExemple.depuisLesArguments() else { return }
        RecapDuJourExemple.dejaMontre = true
        recapDuJour = exemple
        recapAvecInvitation = false
        cibleDuRecap = nil
        demander(.brief)
    }
    #endif

    /// Propose le brief du jour s'il est temps : un bandeau sur le Journal, une
    /// fois par jour, jamais un écran qui s'ouvre seul. Appelé à l'apparition,
    /// à l'arrivée du bilan et à chaque retour au premier plan ; les appels en
    /// trop sont sans effet.
    private func proposerBrief() {
        guard briefAttendu else { return }

        // 1) Le chemin normal : tout est déjà sur le téléphone. Aucune
        //    attente, aucun réseau.
        if let brief = BriefDuJourBuilder.depuisLeCache() {
            if preparer(brief) { demander(.propositionBrief) }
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
            guard briefAttendu, preparer(BriefDuJourBuilder.construire(
                prenom: prenom, apports: apports, repas: repas, maintenant: maintenant
            )) else { return }
            demander(.propositionBrief)
        }
    }

    /// Faut-il encore proposer le brief ? Le récap du bilan en tient lieu, et
    /// le tutoriel passe avant.
    private var briefAttendu: Bool {
        !estModeCaptures
            && !dashboardVM.recapArme
            && !file.contient(.recapBilan)
            && !file.contient(.brief)
            && tutoriel.etape == nil
            && !BriefDuJourStore.dejaVuAujourdhui()
    }

    /// Ouvre le brief déjà préparé (bandeau touché, notification de 8 h 30,
    /// ligne des Réglages).
    private func ouvrirLeBrief() {
        BriefDuJourStore.marquerVu()
        file.retirer(.propositionBrief)
        demander(.brief)
    }

    /// Prépare les écrans du brief ; `false` s'il n'a rien à dire. L'invitation
    /// aux notifications ne s'ajoute que sur un état d'autorisation DÉJÀ
    /// observé : le brief ne peut pas attendre la réponse d'iOS sans redevenir
    /// lent.
    private func preparer(_ brief: BriefDuJour) -> Bool {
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
            recapDuJour = recap
            recapAvecInvitation = invitation
            cibleDuRecap = brief.cible
            return true
        }

        let slides = BriefDuJourBuilder.slides(
            brief: brief,
            proposerInvitation: invitation,
            compositions: compositions
        )
        guard !slides.isEmpty else { return false }
        recapDuJour = nil
        slidesBrief = slides
        return true
    }

    /// Joue le récap animé si le questionnaire vient d'être terminé et que le
    /// bilan est arrivé. `recapArme` n'est posé que par la fin du questionnaire :
    /// un compte déjà installé ne se prend jamais la séquence à l'ouverture.
    ///
    /// Plein écran seulement dans la foulée du questionnaire ou de l'écran
    /// d'attente. Arrivé plus tard, pendant qu'on explore l'app, il se propose
    /// d'un bandeau : rien ne s'ouvre sous le doigt de quelqu'un.
    private func preparerRecap() {
        guard dashboardVM.recapArme, dashboardVM.analysisV2 != nil,
              !file.contient(.recapBilan) else { return }
        let slides = dashboardVM.construireRecap(estPremium: SubscriptionService.shared.isPremium)
        // Séquence vide = analyse inexploitable : on désarme et on laisse le
        // Bilan classique faire son travail. Le récap ne bloque JAMAIS le parcours.
        dashboardVM.recapArme = false
        guard !slides.isEmpty else { return }
        // Le récap tient lieu de brief aujourd'hui.
        BriefDuJourStore.marquerVu()
        file.retirer(.propositionBrief)
        slidesRecap = slides
        let dansLaFoulee = !feuillesRacine.isDisjoint(with: [.analyse, .questionnaire])
            || Date().timeIntervalSince(questionnaireFermeLe) < 3
        demander(dansLaFoulee ? .recapBilan : .propositionBilan)
    }

    // MARK: - Tutoriel du premier lancement

    /// Il y a quelque chose à commenter : questionnaire fait ET bilan arrivé,
    /// récap passé. La file attend, elle, que le Journal soit à l'écran et
    /// libre (ni photo, ni dictée, ni feuille).
    private var tutorielArmable: Bool {
        dashboardVM.hasCompletedQuestionnaire
            && dashboardVM.analysisV2 != nil
            && !dashboardVM.recapArme
            && !suiteDuRecap
            && tutoriel.resteADire
    }

    private func demanderLeTutoriel() {
        guard tutorielArmable else { return }
        demander(.tutoriel)
    }

    /// C'est son tour. S'il n'a finalement rien à dire (un compte qui a vu
    /// l'ancien tour), il rend sa place.
    private func donnerLaMainAuTutoriel() {
        tutoriel.armer(ancienTourVu: hasSeenTabTour || scanTourVu)
        if tutoriel.etape == nil { file.retirer(.tutoriel) }
    }

    /// Routes a queued `DeepLinkRoute` to the matching tab or modal, then
    /// clears `pendingRoute` so it's not processed twice. Called from both
    /// `.onAppear` (cold start) and `.onChange` (warm start) — the nil-check
    /// inside makes both paths safe no-ops when there's nothing queued.
    private func consumePendingRoute() {
        guard let route = pushService.pendingRoute else { return }
        switch route {
        case .dashboard:
            selectedTab = .journal
            // La notification de 8 h 30, « Ton brief du jour est prêt » : la
            // personne vient de le demander, il s'ouvre. Si l'écran est pris,
            // il se propose.
            if briefAttendu, let brief = BriefDuJourBuilder.depuisLeCache(), preparer(brief) {
                rafraichirLaFile()
                if file.ecran.estLibre { ouvrirLeBrief() } else { demander(.propositionBrief) }
            }
        case .checkin:
            // Le rappel du soir pose une question : elle s'ouvre, sauf si autre
            // chose tient déjà l'écran.
            rafraichirLaFile()
            if file.ecran.estLibre { DemandeDePoint.poser() }
            selectedTab = .progres
            NotificationCenter.default.post(name: .kiwioOuvrirPointDuJour, object: nil)
        case .mealScan:
            selectedTab = .journal
            NotificationCenter.default.post(name: .healthmapOuvrirAjout, object: nil)
        case .recommendations:
            selectedTab = .plan
        case .complements:
            selectedTab = .complements
            demandeRituel = true
        case .profile:
            selectedTab = .reglages
        case .paywall:
            // Don't force a tab switch on top of the modal — keep the user
            // on whatever tab they were already looking at when the paywall
            // appears so the dismissal feels continuous.
            apresAvoirReferme { showPaywallFromDeepLink = true }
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

// MARK: - Boîte muette

/// Garde un modèle en vie sans abonner la vue qui le tient : ce qu'il publie
/// ne redessine que ceux qui l'observent vraiment.
@MainActor
final class BoiteMuette<Contenu: AnyObject>: ObservableObject {
    let contenu: Contenu

    init(_ contenu: Contenu) { self.contenu = contenu }
}
