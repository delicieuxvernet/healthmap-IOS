import SwiftUI
import AuthenticationServices

// MARK: - Connexion et inscription
/// Présenté en feuille depuis `LandingView` (`initialMode`).
///
/// Refonte 2.2.0 : le chemin le plus court d'abord (Apple, Google), puis
/// l'e-mail. Une faute se dit avant l'envoi et rend la main au bon champ ; un
/// refus propose sa suite (« Me connecter avec cet email ») ; une connexion
/// lente se dit ; aucun chemin ne finit sur un bouton qui ne répond plus.
struct AuthView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var email = ""
    @State private var password = ""
    @State private var firstName = ""
    @State private var isSignUp: Bool
    @State private var showForgotPassword = false

    // Le nonce Apple est détenu par AuthViewModel (`pendingAppleNonce`) : il
    // survit aux reconstructions de la vue pendant l'aller-retour avec Apple.

    /// Par où la personne se connecte, tant que ça dure. `nil` : au repos.
    private enum Voie { case email, apple, google }
    @State private var voie: Voie?
    /// Le compte est reconnu, l'app attend son profil (réseau lent).
    @State private var attendLaSession = false
    @State private var lent = false

    @FocusState private var focusedField: Field?

    enum Field: Hashable {
        case firstName, email, password
    }

    /// Mode d'ouverture du formulaire. `Identifiable` pour piloter un
    /// `.sheet(item:)` depuis LandingView.
    enum Mode: String, Identifiable {
        case signIn
        case signUp

        var id: String { rawValue }
    }

    /// `initialMode` ne fixe que l'état de départ : on bascule en bas de page.
    init(initialMode: Mode = .signIn) {
        _isSignUp = State(initialValue: initialMode == .signUp)
    }

    private var occupe: Bool { voie != nil || authViewModel.isProcessing }

    var body: some View {
        ZStack {
            // Le fond est celui de la feuille. Cette surface rentre le clavier
            // quand on touche à côté du formulaire.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { focusedField = nil }

            ScrollView {
                VStack(spacing: 20) {
                    entete
                    comptesTiers
                    separateur
                    formulaire
                    message
                    actionPrincipale
                    bascule
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)

            attente
        }
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: isSignUp)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: authViewModel.errorMessage)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: attendLaSession)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: lent)
        // Un message d'un essai précédent n'accueille pas la personne.
        .onAppear { authViewModel.errorMessage = nil }
        .task(id: occupe) {
            lent = false
            guard occupe else { return }
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            lent = true
        }
        .task(id: attendLaSession) {
            guard attendLaSession else { return }
            // L'app change d'écran dès que le profil est là. Au-delà, on rend
            // la main avec une phrase, jamais un bouton muet.
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, !authViewModel.isAuthenticated else { return }
            attendLaSession = false
            voie = nil
            authViewModel.errorMessage = "La connexion est lente. Réessaie dans un instant."
        }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordSheet(adresse: AdresseEmail.nettoyee(email))
                .healthMapActionSheet()
                .verreFeuille()
        }
        .sheet(isPresented: Binding(
            get: { authViewModel.pendingEmailVerification },
            set: { newValue in
                if !newValue { authViewModel.pendingEmailVerification = false }
            }
        )) {
            EmailCodeVerificationSheet(email: email)
                .healthMapActionSheet()
                .verreFeuille()
        }
    }

    // MARK: - En-tête

    private var entete: some View {
        VStack(spacing: 12) {
            KiwiSigne(taille: 44)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(isSignUp ? "Crée ton compte" : "Te revoilà")
                    .font(.dsGrandTitre)
                    .tracking(DSTracking.grandTitre)
                    .foregroundStyle(Color.dsTexte)
                    .accessibilityAddTraits(.isHeader)
                Text(isSignUp ? "C'est gratuit, et ton bilan prend quelques minutes." : "Ton bilan et tes repas t'attendent.")
                    .font(.dsCorps)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // MARK: - Apple et Google

    private var comptesTiers: some View {
        VStack(spacing: 12) {
            // Apple est exigé dès qu'un autre compte tiers est proposé (App
            // Store, règle 4.8), au moins aussi visible que lui.
            SignInWithAppleButton(
                isSignUp ? .signUp : .signIn,
                onRequest: { request in
                    let pair = AppleSignInNonce.make()
                    authViewModel.pendingAppleNonce = pair
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = pair.hashed
                },
                onCompletion: { result in
                    handleAppleSignInResult(result)
                }
            )
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            // Le bouton d'Apple ne relit pas son libellé : on le recrée quand
            // on passe de la connexion à l'inscription.
            .id(isSignUp)
            .frame(height: DS.hauteurBouton)
            .clipShape(Capsule())
            .disabled(occupe)

            Button {
                lancer(.google) { await authViewModel.signInWithGoogle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "g.circle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .accessibilityHidden(true)
                    Text("Continuer avec Google")
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                }
                .foregroundStyle(Color.dsTexte)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DS.hauteurBouton)
                .verreClair()
                .contentShape(Capsule())
            }
            .buttonStyle(.dsPress)
            .disabled(occupe)

            // Les textes qu'on accepte en créant un compte (audit de conformité
            // du 9 octobre 2026) : sous les deux premiers chemins, au-dessus
            // du troisième, donc lus quel que soit le choix.
            if isSignUp {
                Text("En créant ton compte, tu acceptes les [conditions d'utilisation](https://delicieuxvernet.github.io/kiwio/cgu.html) et tu as lu la [politique de confidentialité](https://delicieuxvernet.github.io/kiwio/confidentialite.html).")
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .tint(Color.dsAccent)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    private var separateur: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Color.dsSeparateur).frame(height: 0.5)
            Text("ou avec ton email")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize()
            Rectangle().fill(Color.dsSeparateur).frame(height: 0.5)
        }
        .accessibilityHidden(true)
    }

    // MARK: - Formulaire

    private var formulaire: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isSignUp {
                AuthTextField(
                    icon: "person.fill",
                    placeholder: "Prénom",
                    text: $firstName,
                    contentType: .givenName,
                    keyboardType: .default,
                    majuscules: .words,
                    focused: $focusedField,
                    field: .firstName,
                    suivant: { focusedField = .email }
                )
                .transition(.opacity)
            }

            AuthTextField(
                icon: "envelope.fill",
                placeholder: "Email",
                text: $email,
                // `.username` à la connexion : c'est lui qui fait proposer les
                // identifiants enregistrés au-dessus du clavier.
                contentType: isSignUp ? .emailAddress : .username,
                keyboardType: .emailAddress,
                focused: $focusedField,
                field: .email,
                suivant: { focusedField = .password }
            )

            if focusedField != .email, let proposition = AdresseEmail.proposition(email) {
                lienDuFormulaire("Tu voulais dire \(proposition)\u{202F}?") {
                    HapticService.shared.selection()
                    email = proposition
                }
            }

            AuthSecureField(
                icon: "lock.fill",
                placeholder: "Mot de passe",
                text: $password,
                contentType: isSignUp ? .newPassword : .password,
                focused: $focusedField,
                field: .password,
                valider: { envoyer() }
            )

            if isSignUp {
                AuthReglesMotDePasse(motDePasse: password)
            } else {
                HStack {
                    Spacer(minLength: 0)
                    lienDuFormulaire("Mot de passe oublié\u{202F}?") { ouvrirMotDePasseOublie() }
                }
            }
        }
        .padding(DS.paddingCarte)
        .dsCard()
        .disabled(occupe)
    }

    private func lienDuFormulaire(_ titre: String, action: @escaping () -> Void) -> some View {
        // La cible de 44 pt est DANS le libellé : posée sur le bouton, elle
        // n'étendrait pas la zone qui répond.
        Button(action: action) {
            Text(titre)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .multilineTextAlignment(.leading)
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
    }

    // MARK: - Message

    @ViewBuilder
    private var message: some View {
        if let texte = authViewModel.errorMessage {
            let suite = SuiteDuRefus(apres: texte)
            AuthMessage(texte: texte, action: suite == .aucune ? nil : suite.libelle) {
                suivre(suite)
            }
            .transition(.opacity)
        } else if lent && voie != .google {
            AuthMessage(texte: "La connexion est lente, encore un instant.", icone: "wifi")
                .transition(.opacity)
        }
    }

    private func suivre(_ suite: SuiteDuRefus) {
        HapticService.shared.tap()
        switch suite {
        case .seConnecter:
            isSignUp = false
            authViewModel.errorMessage = nil
            focusedField = .password
        case .motDePasseOublie:
            ouvrirMotDePasseOublie()
        case .aucune:
            break
        }
    }

    private func ouvrirMotDePasseOublie() {
        focusedField = nil
        showForgotPassword = true
    }

    // MARK: - Actions

    private var actionPrincipale: some View {
        DSCapsuleButton(
            titre: isSignUp ? "Créer mon compte" : "Se connecter",
            chargement: voie == .email,
            hauteur: Verre.hauteurAction
        ) {
            envoyer()
        }
        .disabled(occupe)
    }

    private var bascule: some View {
        DSLigneOuColonne {
            Text(isSignUp ? "Déjà un compte\u{202F}?" : "Pas encore de compte\u{202F}?")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
            lienDuFormulaire(isSignUp ? "Se connecter" : "Créer un compte") {
                HapticService.shared.tap()
                isSignUp.toggle()
                authViewModel.errorMessage = nil
            }
            .disabled(occupe)
        }
    }

    /// L'aller-retour qui suit la feuille d'Apple, ou le retour de Google : le
    /// voile absorbe les touches, la carte dit ce qui se passe.
    @ViewBuilder
    private var attente: some View {
        if voie == .apple || (voie != nil && attendLaSession) {
            VerreVoile()
                .transition(.opacity)

            VStack(spacing: 16) {
                KiwiLoader(size: 56)
                    .accessibilityHidden(true)
                Text(lent ? "La connexion est lente, encore un instant." : "Je te connecte…")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .verreCarteFlottante()
            .padding(.horizontal, 40)
            .transition(.opacity)
        }
    }

    // MARK: - Connexion

    /// Vérifie ce qui se vérifie ici, puis envoie. Ce qui manque rend la main
    /// au champ concerné.
    private func envoyer() {
        let adresse = AdresseEmail.nettoyee(email)
        let prenom = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isSignUp, prenom.isEmpty {
            return refuser("Dis-nous ton prénom.", .firstName)
        }
        guard AdresseEmail.estValide(adresse) else {
            return refuser(adresse.isEmpty ? "Entre ton adresse email." : "Cette adresse email semble incomplète. Vérifie-la.", .email)
        }
        guard !password.isEmpty else {
            return refuser("Entre ton mot de passe.", .password)
        }
        if isSignUp, let souci = PasswordValidator.validate(password).first {
            return refuser(souci.message, .password)
        }
        email = adresse
        let motDePasse = password, creation = isSignUp
        lancer(.email) {
            if creation {
                await authViewModel.signUp(email: adresse, password: motDePasse, firstName: prenom)
            } else {
                await authViewModel.signIn(email: adresse, password: motDePasse)
            }
        }
    }

    private func refuser(_ raison: String, _ champ: Field) {
        HapticService.shared.warning()
        authViewModel.errorMessage = raison
        focusedField = champ
    }

    /// Une connexion à la fois. Hors ligne, rien ne part : l'échec du réseau
    /// comptait comme un mauvais mot de passe et bloquait trente secondes au
    /// troisième.
    private func lancer(_ nouvelle: Voie, _ connexion: @escaping () async -> Void) {
        guard !occupe else { return }
        focusedField = nil
        guard ConnectivityService.shared.isOnline else {
            HapticService.shared.warning()
            authViewModel.errorMessage = "Pas de connexion. Vérifie ton réseau, puis réessaie."
            return
        }
        authViewModel.errorMessage = nil
        voie = nouvelle
        Task {
            await connexion()
            if authViewModel.errorMessage == nil, !authViewModel.isAuthenticated, SessionConnexion.ouverte {
                attendLaSession = true
            } else {
                voie = nil
                if authViewModel.errorMessage != nil { HapticService.shared.error() }
            }
        }
    }

    private func handleAppleSignInResult(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            authViewModel.pendingAppleNonce = nil
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            AppLogger.auth.report(error, context: "SignInWithApple onCompletion")
            // Le cas courant : aucun compte Apple n'est ouvert sur l'iPhone.
            authViewModel.errorMessage = "Apple n'a pas répondu. Vérifie que ton iPhone est connecté à ton compte Apple, ou passe par ton email."

        case .success(let auth):
            guard
                let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken,
                let idTokenString = String(data: tokenData, encoding: .utf8),
                let nonce = authViewModel.pendingAppleNonce
            else {
                authViewModel.errorMessage = "Apple n'a pas renvoyé tes infos de connexion. Réessaie."
                authViewModel.pendingAppleNonce = nil
                return
            }

            let appleFirstName = credential.fullName?.givenName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let appleEmail = credential.email?.trimmingCharacters(in: .whitespacesAndNewlines)

            authViewModel.pendingAppleNonce = nil
            lancer(.apple) {
                await authViewModel.signInWithApple(
                    idToken: idTokenString,
                    rawNonce: nonce.raw,
                    firstName: (appleFirstName?.isEmpty == false) ? appleFirstName : nil,
                    email: (appleEmail?.isEmpty == false) ? appleEmail : nil
                )
            }
        }
    }
}

// MARK: - Make Field conform to Hashable through the extension
extension AuthView.Field: Sendable {}

#Preview("Connexion") {
    AuthView()
        .background { VerrePageFond() }
        .environmentObject(AuthViewModel())
}

#Preview("Inscription") {
    AuthView(initialMode: .signUp)
        .background { VerrePageFond() }
        .environmentObject(AuthViewModel())
}
