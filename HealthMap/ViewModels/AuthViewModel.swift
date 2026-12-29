import AuthenticationServices
import Foundation

@MainActor
final class AuthViewModel: ObservableObject {

    // MARK: - Published State

    @Published var user: HMUser?
    @Published var session: HMSession?
    @Published var isAuthenticated = false
    /// Starts `true` so the launch screen shows while the Supabase auth state
    /// listener restores the persisted Keychain session. Without this, a
    /// returning user briefly sees AuthView before being routed to MainTabView.
    ///
    /// IMPORTANT: this flag is owned exclusively by the session-restoration
    /// path (init + first auth event). Per-operation in-flight state
    /// (signIn, signUp, resetPassword…) lives in `isProcessing` instead —
    /// flipping `isLoading` from inside those methods would force
    /// ContentView to swap AuthView for LaunchScreenView mid-flow, which
    /// destroys any presented sheet (e.g. the password-reset sheet
    /// dismisses to login the moment the user taps "Envoyer le code").
    @Published var isLoading = true

    /// True while a user-triggered auth call (signIn, signUp, resetPassword,
    /// completeResetPassword, signInWithApple/Google, deleteAccount,
    /// updatePassword, resend codes…) is in flight. Buttons disable +
    /// show ProgressView based on this; ContentView ignores it.
    @Published var isProcessing = false

    @Published var errorMessage: String?

    /// La session s'est fermée sans que la personne le demande (jeton révoqué,
    /// compte supprimé ailleurs). `ContentView` pose alors `AvisDeSession`
    /// au-dessus de la connexion ; fermé d'un geste, ou à la reconnexion.
    @Published var sessionExpiredNotice = false

    // MARK: - Computed

    var userEmail: String? {
        user?.email ?? session?.user.email
    }

    /// True dès qu'un code email est en attente de saisie après signUp().
    /// L'UI de signup doit afficher un champ "code à 6 chiffres" quand ce
    /// flag est actif, et appeler `verifySignUpCode(_:)` à la soumission.
    @Published var pendingEmailVerification = false

    /// Email de l'utilisateur en cours de reset password — set par
    /// `resetPassword(email:)` et utilisé par `completeResetPassword` pour
    /// auto-renvoyer un nouveau code si la session Clerk a été perdue entre
    /// les 2 étapes (app fermée, kill, time elapsed > token TTL). Sans ce
    /// flag, l'user voit "Session expirée" sans contexte ni recovery path.
    @Published var resetPasswordEmail: String?

    /// A4 : nonce Apple Sign In gardé au niveau ViewModel pour ne pas être
    /// perdu si AuthView rebuild en plein flow (rotation, multitasking).
    /// L'AuthView lit/écrit ce flag dans onRequest/onCompletion. Reset à nil
    /// dès que le flow est terminé (succès, erreur, ou cancel).
    @Published var pendingAppleNonce: AppleSignInNonce.Pair?

    /// Compteur local des renvois de code (signup OU reset password) pour
    /// éviter le spam. Reset après chaque succès de verify ou changement
    /// d'email. Plafond géré dans `resendSignUpCode()` / resend reset.
    @Published private(set) var resendAttempts: Int = 0
    private static let maxResendAttempts: Int = 3

    // MARK: - Private

    private var authListenerTask: Task<Void, Never>?
    private var refreshTimer: Task<Void, Never>?
    /// La personne se déconnecte elle-même (ou supprime son compte) : rien à
    /// lui expliquer. Sinon, l'app lui dit pourquoi elle revoit la connexion.
    private var deconnexionVoulue = false

    /// Session refresh interval (matches web: 10 minutes)
    private static let sessionRefreshInterval: TimeInterval = 10 * 60

    // MARK: - Init

    init() {
        listenToAuthChanges()

        #if DEBUG
        // Captures d'écran (workflow screenshots.yml) : connexion automatique
        // avec le compte passé dans l'environnement de lancement, sans passer
        // par le clavier du simulateur (qui perdait la saisie du mot de passe
        // dans un champ sécurisé, run du 23 août). Le bloc n'existe pas dans
        // le binaire App Store.
        let captures = ProcessInfo.processInfo.environment
        if let email = captures["SCREENSHOT_EMAIL"], !email.isEmpty,
           let password = captures["SCREENSHOT_PASSWORD"], !password.isEmpty {
            Task { @MainActor [weak self] in
                // Laisse la restauration de session se terminer d'abord.
                for _ in 0..<80 {
                    guard let self, self.isLoading else { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                guard let self, !self.isAuthenticated else { return }
                AppLogger.auth.notice("Captures : connexion automatique avec le compte d'audit")
                await self.signIn(email: email, password: password)
            }
        }
        #endif

        // Safety net: if the Supabase SDK never emits an auth event (e.g.
        // broken config, SDK internal error), the user would be stuck on
        // LaunchScreenView forever. After 10 seconds, force the loading
        // screen to dismiss so the user can at least reach AuthView.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.isLoading else { return }
            AppLogger.auth.notice("Auth state restoration timed out — dismissing launch screen")
            self.isLoading = false
        }
    }

    deinit {
        authListenerTask?.cancel()
        refreshTimer?.cancel()
    }

    // MARK: - Auth State Listener

    private func listenToAuthChanges() {
        authListenerTask = Task { [weak self] in
            for await (event, session) in AuthService.shared.authStateChanges() {
                guard let self, !Task.isCancelled else { return }

                // Le SDK vient de confirmer la session, mais notre identifiant
                // de profil n'a pas pu être relu (réseau) : ce n'est pas une
                // déconnexion, on garde la session de l'appareil.
                var session = session
                if session == nil, event == .tokenRefreshed || event == .userUpdated {
                    session = AuthService.shared.sessionLocale
                }
                let etaitConnecte = self.isAuthenticated

                self.session = session
                self.user = session?.user
                self.isAuthenticated = session != nil

                // First event (initialSession or signedIn) means session
                // restoration is complete — dismiss the launch screen.
                if self.isLoading {
                    self.isLoading = false
                }

                switch event {
                case .signedIn, .tokenRefreshed, .initialSession, .userUpdated:
                    startRefreshTimer()

                    // Identify the analytics sink so `analytics_events` inserts
                    // pass RLS: policy `events_self_insert` requires
                    // `user_id = current_user_id()` (= profiles.id). Here
                    // `session.user.id` is ALREADY the resolved profiles.id
                    // (see AuthService.currentSession), not auth.users.id.
                    // Without this, AnalyticsService.currentUserId stays nil and
                    // every Supabase analytics insert is silently skipped. Covers
                    // fresh sign-in and app-restart restore (initialSession).
                    if (event == .signedIn || event == .initialSession),
                       let analyticsUserId = session?.user.id.uuidString {
                        AnalyticsService.shared.identify(userId: analyticsUserId)
                    }

                    if event == .signedIn {
                        self.deconnexionVoulue = false
                        // Clear any stale data from a previous user who may not
                        // have signed out explicitly (e.g. session expired, app
                        // force-closed). This is defense-in-depth on top of the
                        // sign-out cleanup — it guarantees the new user never
                        // inherits another user's cached streak, badges, or
                        // offline queue payloads.
                        self.clearLocalCaches()
                        GamificationService.shared.reset()
                        AnalyticsService.shared.track(.signInCompleted)
                    }

                    // Rattachement RevenueCat — APRÈS `clearLocalCaches()`, qui
                    // efface toutes les clés `healthmap_*` (dont le filet
                    // hors-ligne que `identify` vient d'écrire).
                    //
                    // Au REDÉMARRAGE de l'app (`initialSession`), rien ne
                    // re-rattachait le compte à RevenueCat. Le SDK garde bien
                    // son identifiant d'un lancement à l'autre — SAUF après un
                    // `logOut()` (session expirée, jeton révoqué, suppression
                    // de compte) : il repartait alors ANONYME, et l'abonnement
                    // de l'utilisateur devenait invisible pour toujours, sans
                    // qu'aucun geste dans l'app ne puisse le récupérer.
                    // `logIn` est idempotent quand l'identifiant est déjà bon.
                    if (event == .signedIn || event == .initialSession),
                       let userId = session?.user.id.uuidString {
                        await SubscriptionService.shared.identify(userId: userId)
                    }

                case .signedOut:
                    // Session fermée par le serveur (jeton révoqué, compte
                    // supprimé ailleurs) : on le dit, au lieu de renvoyer à la
                    // connexion sans un mot.
                    if etaitConnecte, !self.deconnexionVoulue { self.sessionExpiredNotice = true }
                    let motif: [String: any Sendable]? = self.sessionExpiredNotice ? ["reason": "session_expired"] : nil
                    // Avant `reset()` : ensuite, l'événement n'aurait plus de compte.
                    AnalyticsService.shared.track(.signOutCompleted, properties: motif)
                    self.deconnexionVoulue = false
                    stopRefreshTimer()
                    clearLocalCaches()
                    ClerkProfileResolver.shared.invalidate()
                    GamificationService.shared.reset()
                    AnalyticsService.shared.reset()
                    await SubscriptionService.shared.reset()
                    // Mirror the cleanup in `signOut()` — when Supabase emits
                    // a sign-out we didn't initiate (token revoked,
                    // server-side delete), the per-flow flags must be
                    // cleared too so the next user can't see stale state.
                    self.pendingEmailVerification = false
                    self.resetPasswordEmail = nil
                    self.resendAttempts = 0
                    self.pendingAppleNonce = nil
                    LoginThrottleService.shared.reset()
                }
            }
        }
    }

    // MARK: - Auto Session Refresh (every 10 min, like web)

    private func startRefreshTimer() {
        refreshTimer?.cancel()
        refreshTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.sessionRefreshInterval))
                guard !Task.isCancelled else { return }
                do {
                    try await AuthService.shared.refreshSession()
                    // Re-check cancellation after the await: the user may have
                    // signed out *during* the refresh round-trip; in that case
                    // we must not flip any user-facing flag, and we must not
                    // double-call signOut.
                    if Task.isCancelled { return }
                } catch {
                    if Task.isCancelled { return }
                    if AuthService.estUnRefusDeSession(error) {
                        // Le serveur refuse la session : on prévient AVANT de
                        // déconnecter, l'avis est prêt quand l'écran de
                        // connexion arrive (`AvisDeSession`).
                        self?.sessionExpiredNotice = true
                        AppLogger.auth.notice("Refresh token invalid — signing out and surfacing notice")
                        // Dans une tâche à part : la déconnexion annule
                        // celle-ci, et s'annulait donc elle-même en route.
                        Task { @MainActor [weak self] in await self?.signOut() }
                        return
                    } else {
                        // Transient errors (network, timeout) — log and let
                        // the next 10-minute tick try again. We don't want
                        // a flaky cell signal to silently kick the user out.
                        AppLogger.auth.notice("Session refresh failed (transient): \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        }
    }

    private func stopRefreshTimer() {
        refreshTimer?.cancel()
        refreshTimer = nil
    }

    // MARK: - Clear Local Caches (like web clears healthmap_* localStorage)

    /// Ce qui est rangé PAR COMPTE (check-ins, eau, rituel, plan coché) reste
    /// sur l'appareil : le compte suivant ne le lit pas, et son propriétaire le
    /// retrouve en se reconnectant. Avant le 29 nov. 2026, se déconnecter
    /// effaçait tout l'historique, courbes de Progrès comprises, sans copie
    /// nulle part. La suppression du compte, elle, efface tout.
    private func clearLocalCaches(compteSupprime: Bool = false) {
        let defaults = UserDefaults.standard
        let keysToRemove = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("healthmap_") && (compteSupprime || !DonneesParCompte.estRangeeParCompte($0))
        }
        for key in keysToRemove {
            defaults.removeObject(forKey: key)
        }
        // Apple Santé : le poids et l'activité sont ceux du propriétaire du
        // téléphone. Le compte suivant doit le relier lui-même, d'un toucher.
        defaults.removeObject(forKey: HealthKitService.cleLiaison)
        // Copie de démarrage (profil, bilan, repas) : relue du serveur à la
        // prochaine connexion, elle n'a pas à rester après une déconnexion.
        CopieDeDemarrage.toutEffacer()
        // Vignettes locales des repas scannés : données du compte, l'utilisateur
        // suivant sur cet appareil ne doit pas voir les photos du précédent.
        MealThumbnailStore.clearAll()
        // Rappels personnalisés : ils nomment les apports du compte (« ton
        // fer ») sur l'écran verrouillé. Ils partent avec lui ; le suivant
        // aura les siens à sa première ouverture.
        RappelsPersonnalises.toutAnnuler()
        // Widgets et activité en direct : ils montrent la journée du compte
        // sur l'écran d'accueil et l'écran verrouillé. Ils se vident avec lui.
        SynchroWidgets.deconnexion()
    }

    // MARK: - Sign In

    func signIn(email: String, password: String) async {
        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Remplis tous les champs."
            return
        }

        // Rate limiting check
        let throttle = LoginThrottleService.shared.canAttempt()
        if !throttle.allowed {
            errorMessage = LoginThrottleService.shared.throttleMessage()
            return
        }

        isProcessing = true
        errorMessage = nil

        do {
            try await AuthService.shared.signIn(email: email, password: password)

            let currentSession = await AuthService.shared.currentSession
            self.session = currentSession
            self.user = currentSession?.user
            self.isAuthenticated = currentSession != nil

            // Successful login — reset throttle
            LoginThrottleService.shared.reset()

            if let userId = currentSession?.user.id.uuidString {
                await SubscriptionService.shared.identify(userId: userId)
            }

            AnalyticsService.shared.track(.signInCompleted, properties: ["method": "email"])
        } catch {
            // session_exists recovery: Clerk already has an active session
            // (typical post-reset-password, post-OAuth, or stale local state).
            // Re-fetching `currentSession` flips `isAuthenticated` and routes
            // the user to MainTabView instead of throwing the generic error.
            // Don't increment the throttle on this branch — the user did not
            // type a wrong password, the system was just out of sync.
            let raw = error.localizedDescription.lowercased()
            if raw.contains("session_exists")
                || raw.contains("already signed in")
                || raw.contains("you're already signed in") {
                let fresh = await AuthService.shared.currentSession
                self.session = fresh
                self.user = fresh?.user
                self.isAuthenticated = fresh != nil
                LoginThrottleService.shared.reset()
                if let userId = fresh?.user.id.uuidString {
                    await SubscriptionService.shared.identify(userId: userId)
                }
                AnalyticsService.shared.track(.signInCompleted, properties: ["method": "session_recover"])
            } else {
                LoginThrottleService.shared.recordFailure()
                errorMessage = Self.mapAuthError(error)
            }
        }

        isProcessing = false
    }

    // MARK: - Sign Up

    func signUp(email: String, password: String, firstName: String) async {
        guard !email.isEmpty, !password.isEmpty, !firstName.isEmpty else {
            errorMessage = "Remplis tous les champs."
            return
        }

        // Enhanced password validation
        let validationIssues = PasswordValidator.validate(password)
        if !validationIssues.isEmpty {
            errorMessage = validationIssues.map(\.message).joined(separator: "\n")
            return
        }

        // Note: deliberately *not* gated by LoginThrottleService — that
        // throttle exists to slow down credential-stuffing attacks against
        // an existing account, not to penalise legitimate users whose
        // signup attempt got rejected (network flake, "email already
        // taken", "password pwned" etc.). Counting signup failures
        // against the login throttle means a flaky signup locks the user
        // out of *real* sign-in attempts — the opposite of what the
        // throttle is for.

        isProcessing = true
        errorMessage = nil

        AnalyticsService.shared.track(.signUpStarted)

        do {
            // Supabase Auth flow : 1 étape — signUp pose la session direct
            // (sauf si "Confirm email" est activé dans Supabase Dashboard, dans
            // ce cas la session est inactive jusqu'au click magic link). On
            // n'affiche PLUS d'écran de saisie de code email — l'authStateChanges
            // est l'unique source de vérité du moment où l'user devient connecté.
            let sessionPosee = try await AuthService.shared.signUp(email: email, password: password, firstName: firstName)
            AnalyticsService.shared.track(.signUpCompleted, properties: ["method": "email"])
            if !sessionPosee {
                // « Confirm email » est actif côté Supabase : le compte existe,
                // mais la session ne l'est pas. Sans ce message, le testeur
                // voyait le spinner tourner, s'arrêter, et… rien.
                errorMessage = "On t'a envoyé un mail de confirmation. Ouvre-le, clique sur le lien, puis reviens te connecter."
            }
        } catch {
            errorMessage = Self.mapAuthError(error)
        }

        isProcessing = false
    }

    /// Étape 2 du signup : valide le code email reçu par Clerk.
    /// À appeler depuis l'UI après que l'user a entré son code.
    func verifySignUpCode(_ code: String) async {
        guard !code.isEmpty else {
            errorMessage = "Saisis le code reçu par email."
            return
        }
        isProcessing = true
        errorMessage = nil
        do {
            try await AuthService.shared.verifySignUpCode(code)
            pendingEmailVerification = false
            resendAttempts = 0

            let currentSession = await AuthService.shared.currentSession
            self.session = currentSession
            self.user = currentSession?.user
            self.isAuthenticated = currentSession != nil

            if let userId = currentSession?.user.id.uuidString {
                await SubscriptionService.shared.identify(userId: userId)
            }
            AnalyticsService.shared.track(.signUpCompleted, properties: ["method": "email"])
        } catch HealthMapError.auth(.invalidEmailCode) {
            // A1 : message clair (pas un crash report Sentry — c'est une faute
            // de frappe utilisateur, signal/bruit). On ne reset PAS le throttle
            // resend ici : la 1re erreur est une simple typo, l'user peut juste
            // re-saisir le code reçu sans en demander un nouveau.
            errorMessage = HealthMapError.auth(.invalidEmailCode).errorDescription
        } catch HealthMapError.auth(.emailCodeExpired) {
            // A1 : code expiré → message + l'UI doit afficher le bouton
            // "Renvoyer le code". Pas de tracking erreur : c'est une situation
            // attendue (user qui revient le lendemain).
            errorMessage = HealthMapError.auth(.emailCodeExpired).errorDescription
        } catch HealthMapError.auth(.sessionExpired) {
            // B7 : le signUp Clerk a été recyclé (app fermée trop longtemps).
            // On clear `pendingEmailVerification` pour re-router l'user vers
            // le formulaire signup classique au lieu de le laisser bloqué sur
            // un sheet où aucun code ne marchera plus jamais.
            pendingEmailVerification = false
            resendAttempts = 0
            errorMessage = "Ta session d'inscription a expiré. Recommence l'inscription."
        } catch {
            errorMessage = Self.mapAuthError(error)
        }
        isProcessing = false
    }

    // MARK: - Sign Out

    func signOut() async {
        isProcessing = true
        errorMessage = nil
        deconnexionVoulue = true

        do {
            try await AuthService.shared.signOut()
        } catch {
            // Log the error but DON'T bail out — local state MUST be cleaned
            // regardless of whether the server-side sign-out succeeded.
            // A failed server sign-out still means the user wants to leave:
            // keeping stale state leads to cross-user data leaks.
            // Rien à dire à l'écran : sur cet appareil, la déconnexion est faite.
            AppLogger.auth.notice("Server sign-out failed: \(error.localizedDescription, privacy: .public)")
        }

        // Always clear local state, even if server sign-out threw
        self.session = nil
        self.user = nil
        self.isAuthenticated = false

        // Cross-user state hygiene: clear every per-flow flag that the
        // previous user's auth journey may have left behind. Without this,
        // user B opening the app right after user A signed out would see
        // stale state (e.g. EmailCodeVerificationSheet auto-presenting,
        // resendResetPasswordCode silently sending to user A's email).
        self.pendingEmailVerification = false
        self.resetPasswordEmail = nil
        self.resendAttempts = 0
        self.pendingAppleNonce = nil
        self.errorMessage = nil

        clearLocalCaches()
        GamificationService.shared.reset()
        AnalyticsService.shared.reset()
        await SubscriptionService.shared.reset()
        // The local LoginThrottle is per-device, not per-user — but a
        // successful sign-in already resets it (line 230) and a sign-out
        // is by definition not an attack surface, so clearing the
        // counter on sign-out unblocks user B from inheriting user A's
        // throttle state.
        LoginThrottleService.shared.reset()
        // Note: .signOutCompleted is tracked by the auth listener's .signedOut
        // handler, not here — avoids double-counting in analytics.

        isProcessing = false
    }

    // MARK: - Delete Account (Apple 5.1.1(v) + RGPD Art. 17)

    /// Permanently deletes the user account and all associated data.
    /// Returns `true` on success so the caller can dismiss the confirmation UI.
    ///
    /// Important timing contract:
    ///   - On success we return **without** flipping `isAuthenticated`. The
    ///     caller (ProfileView) needs a brief window to dismiss the confirmation
    ///     sheet before the root view switches from `MainTabView` to `AuthView`;
    ///     flipping too early caused a visible cross-fade flash over the open
    ///     sheet. `finaliseSignOut()` is the explicit follow-up call the caller
    ///     makes once its UI is settled.
    ///   - On failure we do NOT touch `isAuthenticated` either — the user must
    ///     stay in the flow so they can retry or contact support.
    func deleteAccount() async -> Bool {
        isProcessing = true
        errorMessage = nil
        deconnexionVoulue = true

        do {
            try await AuthService.shared.deleteAccount()
            isProcessing = false
            return true
        } catch {
            deconnexionVoulue = false
            AppLogger.auth.report(error, context: "AuthViewModel deleteAccount")
            errorMessage = "La suppression du compte n'a pas abouti. Réessaie ou écris au support."
            isProcessing = false
            return false
        }
    }

    /// Second half of the delete-account flow: call this once the confirmation
    /// UI has been dismissed so `ContentView` routes back to `AuthView` without
    /// flashing across a still-open sheet.
    func finaliseSignOutAfterDeletion() {
        self.session = nil
        self.user = nil
        self.isAuthenticated = false

        // Belt-and-braces: if deleteAccount()'s internal signOut() failed or
        // the auth listener's .signedOut event raced, these caches might still
        // contain the deleted user's data. Wipe them now to guarantee the next
        // sign-in starts clean.
        clearLocalCaches(compteSupprime: true)
        GamificationService.shared.reset()
        AnalyticsService.shared.reset()
        Task { await SubscriptionService.shared.reset() }
    }

    // MARK: - Reset Password

    func resetPassword(email: String) async -> Bool {
        guard !email.isEmpty else {
            errorMessage = "Saisis ton adresse email."
            return false
        }

        isProcessing = true
        errorMessage = nil

        do {
            try await AuthService.shared.resetPassword(email: email)
            // A3 : on garde l'email pour pouvoir auto-redéclencher si la
            // session Clerk meurt avant que l'user n'entre le code.
            resetPasswordEmail = email
            resendAttempts = 0
            AnalyticsService.shared.track(.passwordResetRequested, properties: ["method": "email"])
            isProcessing = false
            return true
        } catch {
            errorMessage = Self.mapAuthError(error)
            isProcessing = false
            return false
        }
    }

    /// Étape 2 du reset : valide le code à 6 chiffres reçu par email + pose le nouveau mot de passe.
    /// Clerk n'expose pas de magic-link reset — c'est obligatoirement code + new password.
    func completeResetPassword(code: String, newPassword: String) async -> Bool {
        guard !code.isEmpty else {
            errorMessage = "Saisis le code reçu par email."
            return false
        }
        let validationIssues = PasswordValidator.validate(newPassword)
        if !validationIssues.isEmpty {
            errorMessage = validationIssues.map(\.message).joined(separator: "\n")
            return false
        }

        isProcessing = true
        errorMessage = nil

        do {
            try await AuthService.shared.completeResetPassword(code: code, newPassword: newPassword)
            // Succès : on nettoie l'état intermédiaire.
            resetPasswordEmail = nil
            resendAttempts = 0

            // Clerk auto-signs the user in once `signIn.resetPassword` succeeds
            // (Status becomes `.complete`, `Clerk.shared.session` is posted).
            // The auth-state listener should pick this up and flip
            // `isAuthenticated = true`, but on slow networks (or if the listener
            // hasn't drained yet) the user lands back on AuthView with empty
            // fields and is then rejected by Clerk's `session_exists` 400 when
            // they try to manually sign in. Force a session pull here so the
            // VM publishes the new state synchronously before the success
            // sheet auto-dismisses.
            let fresh = await AuthService.shared.currentSession
            self.session = fresh
            self.user = fresh?.user
            self.isAuthenticated = fresh != nil

            isProcessing = false
            return true
        } catch {
            // ⚠️ Il y avait ici un rattrapage qui, sur `.sessionExpired`,
            // renvoyait AUTOMATIQUEMENT un nouveau mail et affichait « Le code
            // précédent a expiré, un nouveau a été envoyé ». Or l'étape 2
            // levait `.sessionExpired` À CHAQUE FOIS (elle ne vérifiait pas le
            // code) : chaque tentative déclenchait donc un mail de plus, sans
            // jamais aboutir. Le rattrapage masquait le bug au lieu de le
            // signaler. Un code faux dit maintenant qu'il est faux ; le renvoi
            // reste possible, mais à la demande (bouton « Renvoyer le code »).
            errorMessage = Self.mapAuthError(error)
            isProcessing = false
            return false
        }
    }

    /// Renvoie un nouveau code de reset password à l'email mémorisé.
    /// À appeler depuis le bouton "Renvoyer le code" dans ForgotPasswordSheet.
    /// Plafond `maxResendAttempts` (3) pour éviter le spam — au-delà, message
    /// d'erreur clair invitant à patienter.
    func resendResetPasswordCode() async -> Bool {
        guard let email = resetPasswordEmail else {
            errorMessage = "Aucune réinitialisation en cours. Recommence depuis l'écran où tu saisis ton e-mail."
            return false
        }
        guard resendAttempts < Self.maxResendAttempts else {
            errorMessage = HealthMapError.auth(.tooManyResendAttempts).errorDescription
            return false
        }
        isProcessing = true
        errorMessage = nil
        do {
            try await AuthService.shared.resetPassword(email: email)
            resendAttempts += 1
            isProcessing = false
            return true
        } catch {
            errorMessage = Self.mapAuthError(error)
            isProcessing = false
            return false
        }
    }

    /// Renvoie un nouveau code email pour un signup en cours (pendingEmailVerification == true).
    /// À appeler depuis le bouton "Renvoyer le code" dans EmailCodeVerificationSheet.
    func resendSignUpCode() async -> Bool {
        guard pendingEmailVerification else {
            errorMessage = "Aucune inscription en cours."
            return false
        }
        guard resendAttempts < Self.maxResendAttempts else {
            errorMessage = HealthMapError.auth(.tooManyResendAttempts).errorDescription
            return false
        }
        isProcessing = true
        errorMessage = nil
        do {
            try await AuthService.shared.resendSignUpEmailCode()
            resendAttempts += 1
            isProcessing = false
            return true
        } catch {
            errorMessage = Self.mapAuthError(error)
            isProcessing = false
            return false
        }
    }

    // MARK: - Sign In with Google (Clerk gère l'ASWebAuthenticationSession en interne)

    func signInWithGoogle() async {
        isProcessing = true
        errorMessage = nil

        do {
            try await AuthService.shared.signInWithGoogleClerk()
            // Auth state listener (Clerk events) pousse .signedIn, qui met
            // à jour self.session via currentSession lookup.
            AnalyticsService.shared.track(.signInCompleted, properties: ["method": "google"])
        } catch let annulation as ASWebAuthenticationSessionError where annulation.code == .canceledLogin {
            // Fenêtre Google refermée exprès : ce n'est pas une erreur.
        } catch {
            AppLogger.auth.report(error, context: "AuthViewModel signInWithGoogle")
            errorMessage = "La connexion avec Google n'a pas abouti. Réessaie."
        }

        isProcessing = false
    }

    // MARK: - Sign In with Apple (Apple App Store guideline 4.8)

    /// Exchanges an Apple identity token for a Supabase session.
    /// The caller (typically `AuthView`) is responsible for running the
    /// `ASAuthorizationController` request and forwarding the raw nonce
    /// (the same one whose SHA256 was sent in the request).
    ///
    /// - Parameters:
    ///   - firstName / email: optional, **present only on the very first**
    ///     Sign in with Apple. Apple drops them on subsequent sign-ins, so
    ///     we persist them into `profiles` immediately — without these the
    ///     dashboard would show an empty "Bonjour, " greeting forever.
    func signInWithApple(idToken: String, rawNonce: String, firstName: String?, email: String?) async {
        isProcessing = true
        errorMessage = nil

        do {
            // On a déjà un idToken du SignInWithAppleButton SwiftUI (AuthView).
            // On le forwarde à Clerk via `signInWithIdToken` — ça évite de
            // relancer une 2e ASAuthorizationController côté Clerk. Le `rawNonce`
            // est inchangé pour compat de signature (Clerk gère la validation
            // nonce côté serveur via le provider Apple configuré dans le Dashboard).
            // `firstName`/`email` ne sont dispo qu'au 1er signin — on les
            // repique ensuite via `bootstrapAppleProfile`.
            try await AuthService.shared.signInWithApple(idToken: idToken, rawNonce: rawNonce)

            let currentSession = await AuthService.shared.currentSession
            self.session = currentSession
            self.user = currentSession?.user
            self.isAuthenticated = currentSession != nil

            if let userId = currentSession?.user.id.uuidString {
                await SubscriptionService.shared.identify(userId: userId)

                // Bootstrap `profiles.first_name` / `email` si Apple les a
                // fournis (dispo uniquement au 1er signin — Apple les drop
                // ensuite). `ignoreDuplicates: true` évite d'overwrite un
                // profil déjà renseigné.
                do {
                    try await DatabaseService.shared.bootstrapAppleProfile(
                        userId: userId,
                        email: email ?? currentSession?.user.email,
                        firstName: firstName
                    )
                } catch {
                    AppLogger.auth.notice("bootstrapAppleProfile failed: \(error.localizedDescription, privacy: .public)")
                }
            }

            AnalyticsService.shared.track(.signInCompleted, properties: ["method": "apple"])
        } catch {
            AppLogger.auth.report(error, context: "AuthViewModel signInWithApple")
            errorMessage = "La connexion avec Apple n'a pas abouti. Réessaie."
        }

        isProcessing = false
    }

    // MARK: - Password Strength (for UI binding)

    /// Returns the strength of a password for real-time UI feedback.
    func passwordStrength(_ password: String) -> PasswordStrength {
        PasswordValidator.strength(of: password)
    }

    // MARK: - Error Mapping

    /// B2 — mapping exhaustif des erreurs auth en messages français lisibles.
    ///
    /// Stratégie en 3 couches :
    ///   1. Si l'erreur est déjà un `HealthMapError`, on prend son
    ///      `errorDescription` localisé (déjà en français).
    ///   2. Si c'est une `ClerkAPIError` ou similaire, on matche sur le `.code`
    ///      string (stable across SDK versions) plutôt que sur le message
    ///      anglais qui peut changer.
    ///   3. Fallback : message générique français + log Sentry du code original
    ///      pour pouvoir étendre le mapping si on observe un code récurrent.
    ///
    /// Codes Clerk de référence (cf. https://clerk.com/docs/errors) :
    ///   form_identifier_exists, form_identifier_not_found,
    ///   form_password_incorrect, form_password_pwned, form_password_validation_failed,
    ///   form_param_format_invalid, form_param_nil, form_code_incorrect,
    ///   form_code_expired, verification_expired, verification_failed,
    ///   session_token_expired, client_state_invalid, too_many_requests,
    ///   captcha_invalid, oauth_access_denied, oauth_callback_invalid.
    private static func mapAuthError(_ error: Error) -> String {
        // Couche 1 : HealthMapError déjà français
        if let hm = error as? HealthMapError, let desc = hm.errorDescription {
            return desc
        }

        // Le réseau se reconnaît à son type : son texte suit la langue du téléphone.
        if (error as NSError).domain == NSURLErrorDomain {
            return "Erreur réseau. Vérifie ta connexion et réessaie."
        }

        // Couche 2 : pattern-match sur les codes Clerk via le bas du message.
        // On cherche le code dans deux formes possibles :
        //   - `(code: "form_identifier_exists")` (description par défaut)
        //   - `code: form_identifier_exists` (variante)
        let raw = error.localizedDescription
        let lower = raw.lowercased()

        let codeMatchers: [(needles: [String], message: String)] = [
            // Les messages de Supabase. « Même mot de passe » avant « trop
            // faible » : les deux commencent par « password should be ».
            (["otp_expired", "token has expired or is invalid"],
             "Ce code a expiré ou n'est pas le bon. Demande un nouveau code."),
            (["same_password", "different from the old password"],
             "Choisis un mot de passe différent de l'ancien."),
            (["weak_password", "password should"],
             "Le mot de passe ne respecte pas les règles : 8 caractères minimum, dont une majuscule, un chiffre et un caractère spécial."),
            (["validation_failed_email", "unable to validate email", "email_address_invalid"],
             "Cette adresse email n'a pas l'air valide. Vérifie-la."),
            (["over_email_send_rate_limit", "for security purposes"],
             "Un mail vient déjà de partir. Attends une minute avant d'en redemander un."),
            (["form_identifier_exists", "already registered", "already_exists",
              "that email address is taken"],
             "Un compte existe déjà avec cet email."),
            (["form_identifier_not_found", "user not found", "couldn't find your account"],
             "Aucun compte trouvé avec cet email."),
            (["form_password_incorrect", "invalid login", "invalid_credentials",
              "incorrect password"],
             "Email ou mot de passe incorrect."),
            (["form_password_pwned",
              "online data breach",
              "data breach",
              "use a different password"],
             "Ce mot de passe figure dans une fuite de données connue. Choisis-en un autre."),
            (["form_password_validation_failed", "password_too_short", "weak password"],
             "Le mot de passe ne respecte pas les règles : 8 caractères minimum, dont une majuscule, un chiffre et un caractère spécial."),
            (["form_code_incorrect", "verification_failed"],
             "Code incorrect. Vérifie tes mails et réessaie."),
            (["form_code_expired", "verification_expired"],
             "Ce code a expiré. Demande un nouveau code."),
            (["session_token_expired", "session_expired"],
             "Ta session a expiré. Reconnecte-toi."),
            (["session_exists", "you're already signed in", "already signed in"],
             "Tu es déjà connecté. Patiente un instant…"),
            (["client_state_invalid"],
             "Un problème est survenu. Recommence depuis l'écran de connexion."),
            (["too_many_requests", "rate limit"],
             "Trop de tentatives. Réessaie dans quelques minutes."),
            (["captcha_invalid", "captcha_failed"],
             "La vérification anti-robot n'a pas abouti. Réessaie."),
            (["oauth_access_denied", "oauth_callback"],
             "Connexion annulée ou refusée."),
            (["email not confirmed"],
             "Vérifie ton email pour activer ton compte."),
            (["network", "timeout", "timed out", "could not connect"],
             "Erreur réseau. Vérifie ta connexion et réessaie."),
        ]

        for matcher in codeMatchers {
            if matcher.needles.contains(where: { lower.contains($0) }) {
                return matcher.message
            }
        }

        // Couche 3 : fallback. On log le message brut côté télémétrie pour
        // pouvoir enrichir le mapping si un nouveau code apparaît, mais on
        // n'expose JAMAIS la description anglaise à l'utilisateur — confusion.
        AppLogger.auth.notice("Unmapped auth error: \(raw, privacy: .public)")
        return "La connexion n'a pas abouti. Réessaie."
    }
}

