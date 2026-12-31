import SwiftUI
import RevenueCat
import UIKit

@main
struct HealthMapApp: App {
    // MARK: - Environment objects

    @StateObject private var authViewModel = AuthViewModel()
    @StateObject private var subscriptionService = SubscriptionService.shared
    @StateObject private var pushService = PushNotificationService.shared
    @StateObject private var connectivity = ConnectivityService.shared

    /// Device integrity warning shown as a persistent alert if jailbreak is detected.
    @State private var showIntegrityWarning = false
    @State private var integrityMessage = ""

    // MARK: - AppDelegate (needed for APNs callbacks)

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // MARK: - Init

    init() {
        // 1. Crash reporting FIRST, so it captures every subsequent failure.
        CrashReportingService.shared.start()

        // 2. Structured logging is now ready.
        AppLogger.app.info("HealthMap launching (env: \(AppConfig.shared.environment.rawValue, privacy: .public), version: \(AppConfig.shared.versionTag, privacy: .public))")

        // Le dernier profil, le dernier bilan et les repas récents se décodent
        // hors du fil principal pendant qu'iOS prépare la fenêtre.
        CopieDeDemarrage.precharger()

        // 3. Configure Supabase (auth + DB + Edge Functions + Storage).
        //    Supabase Auth gère persistence Keychain + refresh token nativement.
        //    Migration depuis Clerk : 2026-06-06.
        SupabaseService.shared.configure()

        // 4. Cache HTTP partagé (photos des produits dans la recherche) : celui
        //    par défaut (512 Ko en mémoire) les retéléchargeait à chaque frappe.
        //    Il reste ici : une session réseau garde le cache qui existait à sa
        //    création, le poser plus tard serait sans effet. Rien n'est lu sur
        //    le disque avant la première image.
        URLCache.shared = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 150 * 1024 * 1024)

        // 5. Configure RevenueCat (reads from AppConfig).
        Purchases.logLevel = AppConfig.shared.environment == .production ? .error : .info
        Purchases.configure(withAPIKey: AppConfig.shared.revenueCatAPIKey)

        // 6. Connectivity monitor. Needs to start before the first network
        //    call so the global offline banner can react to cold-start loss
        //    of signal (e.g. user in airplane mode on first launch).
        ConnectivityService.shared.start()

        // 7. Analytics (PostHog if configured, otherwise Supabase table, otherwise noop).
        AnalyticsService.shared.start()
        AnalyticsService.shared.track(.appLaunched, properties: [
            "version": AppConfig.shared.versionTag,
            "environment": AppConfig.shared.environment.rawValue
        ])

        // 8. Titres des pages poussées. Posé ici, une fois : une barre déjà
        //    créée ne relit pas l'apparence.
        ApparenceNavigation.poser()

        // 9. StoreKit 2 AppTransaction verification (anti-tampering, non-blocking).
        Task { @MainActor in
            await ReceiptValidationService.shared.verifyAppTransaction()
        }
    }

    // MARK: - Scene

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some Scene {
        WindowGroup {
            Group {
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-recetteKiwio220") {
                    RecetteInterface220()
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }
                .environmentObject(authViewModel)
                .environmentObject(subscriptionService)
                .environmentObject(pushService)
                .environmentObject(connectivity)
                .tint(Color.dsAccent)
                // Forced light theme (locked product decision, DESIGN-PAGES
                // law 2): the app does NOT follow the iPhone dark mode.
                .preferredColorScheme(.light)
                // Dynamic Type : plancher `.large`, comme avant le 9 oct. 2026
                // (l'app ne descend pas sous sa taille par défaut : rétabli le
                // 10 oct. à la demande d'Arthur), et aucun plafond : les
                // tailles d'accessibilité montent jusqu'à `.accessibility5`.
                .dynamicTypeSize(DynamicTypeSize.large...)
                .task {
                    await pushService.refreshAuthorizationStatus()

                    // Device integrity check (jailbreak detection — non-blocking).
                    let integrityResult = DeviceIntegrityService.shared.check()
                    if integrityResult.isCompromised, let message = integrityResult.alertMessage {
                        integrityMessage = message

                        AnalyticsService.shared.track(.errorOccurred, properties: [
                            "type": "device_integrity",
                            "warnings_count": "\(integrityResult.warnings.count)"
                        ])

                        // Jamais une alerte modale au lancement : l'app s'ouvre
                        // d'abord, le bandeau arrive ensuite, sans rien bloquer.
                        try? await Task.sleep(for: .seconds(3))
                        showIntegrityWarning = true
                    }
                }
                .overlay(alignment: .top) {
                    if showIntegrityWarning {
                        IntegriteBandeau(message: integrityMessage) {
                            showIntegrityWarning = false
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .kiwiFluide, value: showIntegrityWarning)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task { @MainActor in
                            // L'état premium d'abord (filet hors-ligne V10 #4) :
                            // un abonnement pris, renouvelé ou expiré pendant que
                            // l'app dormait se reflète dès le retour au premier plan.
                            await SubscriptionService.shared.checkPremiumStatus()
                            // Re-verify entitlements every 24h when foregrounded
                            guard let session = await AuthService.shared.currentSession else { return }
                            await ReceiptValidationService.shared.verifyIfNeeded(userId: session.user.id.uuidString)
                        }
                    }
                }
                // Retour du réseau : rafraîchit l'état premium initialisé depuis
                // le cache hors-ligne (V10 #4). `onReceive` SwiftUI : l'abonnement
                // suit la vie de la vue — aucun observer manuel à nettoyer.
                .onReceive(NotificationCenter.default.publisher(for: .healthmapDidReconnect)) { _ in
                    Task { @MainActor in
                        await SubscriptionService.shared.checkPremiumStatus()
                    }
                }
        }
    }
}

// MARK: - Titres de navigation

/// Grand titre 34 / 700 (tracking optique −0,95), titre inline 17 / 600, à
/// l'encre chaude de l'app et non au noir du système. Polices mises à l'échelle
/// par `UIFontMetrics` : Dynamic Type suit.
@MainActor
private enum ApparenceNavigation {
    static func poser() {
        let encre = UIColor(Color.dsTexte)
        let nav = UINavigationBar.appearance()
        nav.largeTitleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .largeTitle)
                .scaledFont(for: UIFont.systemFont(ofSize: 34, weight: .bold)),
            .kern: -0.95,
            .foregroundColor: encre,
        ]
        nav.titleTextAttributes = [
            .font: UIFontMetrics(forTextStyle: .headline)
                .scaledFont(for: UIFont.systemFont(ofSize: 17, weight: .semibold)),
            .foregroundColor: encre,
        ]
    }
}

// MARK: - Bandeau d'intégrité

/// Avertissement de sécurité (appareil modifié) : un bandeau de verre en haut
/// de l'écran, qu'on ferme d'un toucher, à la place d'une alerte qui bloquait
/// tout au lancement.
private struct IntegriteBandeau: View {
    let message: String
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.dsACombler)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Avertissement de sécurité")
                    .dsPolice(15, .semibold)
                    .foregroundStyle(Color.dsTexte)
                Text(message)
                    .dsPolice(13, .regular)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("J'ai compris")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .verreCarteFlottante(rayon: Verre.rayonCarte)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - AppDelegate

/// Minimal AppDelegate used only for APNs integration and background tasks.
/// Everything else lives in SwiftUI.
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        AppLogger.app.info("didFinishLaunchingWithOptions")
        return true
    }

    // MARK: - APNs callbacks

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            PushNotificationService.shared.handleAPNsRegistrationSuccess(deviceToken: deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Task { @MainActor in
            PushNotificationService.shared.handleAPNsRegistrationFailure(error: error)
        }
    }
}
