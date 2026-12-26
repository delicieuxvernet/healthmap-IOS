import SwiftUI

/// Le code reçu par mail (réinitialisation, confirmation). Supabase le règle
/// entre 6 et 10 chiffres (« Email OTP Length ») : l'app accepte toute cette
/// plage. Elle n'en acceptait que 6, et un code de 8 chiffres laissait le
/// bouton grisé, sans explication (10 oct. 2026).
enum CodeEmail {
    static let longueurs = 6...10

    /// Garde les chiffres seulement (espaces, tirets d'un copier-coller), au plus 10.
    static func nettoyer(_ texte: String) -> String {
        String(texte.filter { $0.isASCII && $0.isNumber }.prefix(longueurs.upperBound))
    }

    static func estComplet(_ code: String) -> Bool {
        code.allSatisfy { $0.isASCII && $0.isNumber } && longueurs.contains(code.count)
    }
}

// MARK: - Champ de saisie en verre
//
// Verre liquide (2 octobre 2026) : un champ n'est plus un aplat gris, c'est
// une plaque de verre clair (blanc 74 → 40 %, reflet haut et bas, liseré),
// du même rayon que les tuiles posées dans une carte. La hauteur est un
// PLANCHER : en grande taille de texte, le champ grandit au lieu de rogner.

fileprivate extension View {
    /// Habille un champ de saisie (ou la rangée qui le contient) en verre clair.
    func authChampVerre(hauteur: CGFloat = 50) -> some View {
        padding(.horizontal, Theme.spacingMD)
            .frame(minHeight: hauteur)
            .verreClair(RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
    }

    /// Action principale d'une feuille de connexion : verre teinté vert, en
    /// capsule, à la hauteur d'action de la maquette (54 pt au minimum).
    func authActionVerre() -> some View {
        foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Verre.hauteurAction)
            .verrePrincipal()
            .contentShape(Capsule())
    }
}

// MARK: - Auth Text Field
struct AuthTextField: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    let contentType: UITextContentType
    let keyboardType: UIKeyboardType
    var majuscules: TextInputAutocapitalization = .never
    var focused: FocusState<AuthView.Field?>.Binding
    let field: AuthView.Field
    /// La touche « suivant » du clavier.
    let suivant: () -> Void

    var body: some View {
        HStack(spacing: Theme.spacingSM) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.dsSecondaire)
                .frame(width: 24)
                .accessibilityHidden(true)

            TextField(placeholder, text: $text)
                .textContentType(contentType)
                .keyboardType(keyboardType)
                .autocorrectionDisabled()
                .textInputAutocapitalization(majuscules)
                .submitLabel(.next)
                .onSubmit(suivant)
                .focused(focused, equals: field)
                .accessibilityLabel(placeholder)
                .accessibilityIdentifier(field == .email ? "auth.email" : "auth.firstName")
        }
        .authChampVerre()
    }
}

// MARK: - Auth Secure Field
struct AuthSecureField: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    let contentType: UITextContentType
    var focused: FocusState<AuthView.Field?>.Binding
    let field: AuthView.Field
    /// La touche « aller » du clavier.
    let valider: () -> Void
    @State private var showPassword = false

    var body: some View {
        HStack(spacing: Theme.spacingSM) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.dsSecondaire)
                .frame(width: 24)
                .accessibilityHidden(true)

            Group {
                if showPassword {
                    TextField(placeholder, text: $text)
                } else {
                    SecureField(placeholder, text: $text)
                }
            }
            .textContentType(contentType)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .onSubmit(valider)
            .focused(focused, equals: field)
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier("auth.password")
            // Afficher le mot de passe change de champ sous le doigt : sans ce
            // rappel, le clavier se fermait au milieu de la frappe.
            .onChange(of: showPassword) { _, _ in focused.wrappedValue = field }

            Button {
                showPassword.toggle()
            } label: {
                // Cible de 44 pt DANS le label : le pictogramme seul en fait 14.
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityLabel(showPassword ? "Masquer le mot de passe" : "Afficher le mot de passe")
            .accessibilityIdentifier("auth.togglePassword")
        }
        .padding(.leading, Theme.spacingMD)
        .padding(.trailing, Theme.spacingXS)
        .frame(minHeight: 50)
        .verreClair(RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
    }
}

// MARK: - Ce que le formulaire a à dire

/// Un message sous le formulaire : une phrase, et sa suite quand elle est
/// évidente.
struct AuthMessage: View {
    let texte: String
    var icone: String?
    var action: String?
    var suivre: () -> Void = {}

    /// Un mail à ouvrir n'est pas une erreur.
    private var pictogramme: String {
        icone ?? (texte.contains("mail de confirmation") ? "envelope.fill" : "exclamationmark.circle.fill")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: pictogramme)
                .foregroundStyle(Color.dsAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(texte)
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(action: suivre) {
                        Text(action)
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                            .frame(minHeight: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .verreCarte()
    }
}

/// Ce qu'il manque au mot de passe, coché au fil de la frappe : on le sait
/// avant d'envoyer, pas après.
struct AuthReglesMotDePasse: View {
    let motDePasse: String

    private struct Regle: Identifiable {
        let id: String
        let souci: PasswordValidationIssue
    }

    private static let regles = [
        Regle(id: "8 caractères", souci: .tooShort),
        Regle(id: "1 majuscule", souci: .noUppercase),
        Regle(id: "1 chiffre", souci: .noDigit),
        Regle(id: "1 caractère spécial", souci: .noSpecialCharacter),
    ]

    var body: some View {
        let soucis = PasswordValidator.validate(motDePasse)
        VStack(alignment: .leading, spacing: 8) {
            DSFlow(espacement: 12) {
                ForEach(Self.regles) { regle in
                    let tenue = !motDePasse.isEmpty && !soucis.contains(regle.souci)
                    HStack(spacing: 4) {
                        Image(systemName: tenue ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(tenue ? Color.dsCouvertTexte : Color.dsTertiaire)
                            .accessibilityHidden(true)
                        Text(regle.id)
                            .foregroundStyle(tenue ? Color.dsTexte : Color.dsSecondaire)
                    }
                    .font(.dsLegende)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(regle.id)
                    .accessibilityValue(tenue ? "Fait" : "À faire")
                }
            }
            if soucis.contains(.commonPassword) {
                Text(PasswordValidationIssue.commonPassword.message)
                    .font(.dsLegende)
                    .foregroundStyle(Color.dsAComblerTexte)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Forgot Password Sheet
//
// Deux étapes :
//   1. l'adresse, où part un code (6 à 10 chiffres, cf. CodeEmail) ;
//   2. le code et le nouveau mot de passe, qui rouvrent la session.
// L'adresse tapée à la connexion est reprise ; on peut en changer sans tout
// refermer ; le renvoi du code se confirme.
struct ForgotPasswordSheet: View {
    enum Step { case email, codeAndPassword, success }
    private enum Field: Hashable { case email, code, newPassword, confirmPassword }

    @FocusState private var focusedField: Field?

    @EnvironmentObject var authVM: AuthViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var email: String
    @State private var code = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var step: Step = .email
    @State private var codeRenvoye = false

    init(adresse: String = "") {
        _email = State(initialValue: adresse)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch step {
                    case .email:
                        emailStep
                    case .codeAndPassword:
                        codeStep
                    case .success:
                        successStep
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("Mot de passe oublié")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.dsAccent)
                }
            }
            // Le refus de la connexion ne s'affiche pas ici, et inversement.
            .onAppear { authVM.errorMessage = nil }
            .onDisappear { authVM.errorMessage = nil }
        }
    }

    private func consigne(_ texte: String) -> some View {
        Text(texte)
            .font(.dsCorps)
            .tracking(DSTracking.corps)
            .foregroundStyle(Color.dsSecondaire)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private var erreur: some View {
        if let err = authVM.errorMessage {
            AuthMessage(texte: err)
        }
    }

    @ViewBuilder
    private var emailStep: some View {
        consigne("Donne ton adresse email : on t'y envoie un code.")

        TextField("Email", text: $email)
            .textContentType(.username)
            .keyboardType(.emailAddress)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.send)
            .onSubmit { envoyerLeCode() }
            .focused($focusedField, equals: .email)
            .authChampVerre()
            .onAppear { if email.isEmpty { focusedField = .email } }

        erreur

        DSCapsuleButton(titre: "Envoyer le code", chargement: authVM.isProcessing, hauteur: Verre.hauteurAction) {
            envoyerLeCode()
        }
        .disabled(!AdresseEmail.estValide(email))
        .opacity(AdresseEmail.estValide(email) ? 1 : 0.5)
    }

    private func envoyerLeCode() {
        guard AdresseEmail.estValide(email), !authVM.isProcessing, enLigne() else { return }
        HapticService.shared.primary()
        email = AdresseEmail.nettoyee(email)
        Task {
            if await authVM.resetPassword(email: email) {
                withAnimation(reduceMotion ? nil : Animation.kiwiSoft) { step = .codeAndPassword }
            } else {
                HapticService.shared.warning()
            }
        }
    }

    /// Hors ligne, on le dit tout de suite au lieu d'attendre un échec.
    private func enLigne() -> Bool {
        guard !ConnectivityService.shared.isOnline else { return true }
        HapticService.shared.warning()
        authVM.errorMessage = "Pas de connexion. Vérifie ton réseau, puis réessaie."
        return false
    }

    @ViewBuilder
    private var codeStep: some View {
        consigne("Un code vient de partir vers \(email). Regarde aussi dans tes indésirables.")

        TextField("Code reçu par mail", text: $code)
            .textContentType(.oneTimeCode)
            .keyboardType(.numberPad)
            .focused($focusedField, equals: .code)
            .authChampVerre()
            // Le clavier monte avec l'étape elle-même.
            .onAppear { focusedField = .code }
            .onChange(of: code) { _, nouveau in
                let propre = CodeEmail.nettoyer(nouveau)
                if propre != nouveau { code = propre }
            }

        SecureField("Nouveau mot de passe", text: $newPassword)
            .textContentType(.newPassword)
            .submitLabel(.next)
            .onSubmit { focusedField = .confirmPassword }
            .focused($focusedField, equals: .newPassword)
            .authChampVerre()

        SecureField("Confirme le mot de passe", text: $confirmPassword)
            .textContentType(.newPassword)
            .submitLabel(.go)
            .onSubmit { changerLeMotDePasse() }
            .focused($focusedField, equals: .confirmPassword)
            .authChampVerre()

        VStack(alignment: .leading, spacing: 8) {
            AuthReglesMotDePasse(motDePasse: newPassword)
            if !confirmPassword.isEmpty && confirmPassword != newPassword {
                Text("Les deux mots de passe sont différents.")
                    .font(.dsLegende)
                    .foregroundStyle(Color.dsAComblerTexte)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        erreur

        DSCapsuleButton(titre: "Changer mon mot de passe", chargement: authVM.isProcessing, hauteur: Verre.hauteurAction) {
            changerLeMotDePasse()
        }
        .disabled(!canSubmitReset)
        .opacity(canSubmitReset ? 1 : 0.5)

        DSLigneOuColonne(espacement: 24) {
            lien(codeRenvoye ? "Code renvoyé" : "Renvoyer le code") { renvoyerLeCode() }
            lien("Changer d'adresse") {
                authVM.errorMessage = nil
                codeRenvoye = false
                code = ""
                withAnimation(reduceMotion ? nil : Animation.kiwiSoft) { step = .email }
            }
        }
        .disabled(authVM.isProcessing)
    }

    private func lien(_ titre: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(titre)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
    }

    private func changerLeMotDePasse() {
        guard canSubmitReset, !authVM.isProcessing, enLigne() else { return }
        HapticService.shared.primary()
        focusedField = nil
        Task {
            if await authVM.completeResetPassword(code: code, newPassword: newPassword) {
                withAnimation(reduceMotion ? nil : Animation.kiwiSoft) { step = .success }
            } else {
                HapticService.shared.warning()
            }
        }
    }

    private func renvoyerLeCode() {
        guard enLigne() else { return }
        HapticService.shared.selection()
        Task {
            codeRenvoye = await authVM.resendResetPasswordCode()
            if codeRenvoye {
                code = ""
                focusedField = .code
            }
        }
    }

    /// Vrai quand le code a la longueur réglée chez Supabase (6 à 10 chiffres),
    /// que le mot de passe respecte PasswordValidator et que la confirmation
    /// correspond.
    private var canSubmitReset: Bool {
        CodeEmail.estComplet(code)
            && PasswordValidator.validate(newPassword).isEmpty
            && newPassword == confirmPassword
    }

    /// La session est rouverte : l'app est déjà derrière la feuille.
    private var successStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .dsPolice(48, .semibold)
                .foregroundStyle(Color.dsCouvertTexte)
                .kiwiRecompense(true)
                .accessibilityHidden(true)
            Text("C'est changé")
                .font(.dsGrandTitre)
                .tracking(DSTracking.grandTitre)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            consigne(authVM.isAuthenticated
                     ? "Ton nouveau mot de passe est en place."
                     : "Connecte-toi avec ton nouveau mot de passe.")
            DSCapsuleButton(titre: "Continuer", hauteur: Verre.hauteurAction) { dismiss() }
        }
        .padding(.top, 24)
        .onAppear { HapticService.shared.success() }
    }
}

// MARK: - Email Code Verification Sheet (Clerk signup step 2)
//
// Présenté automatiquement après `AuthViewModel.signUp()` quand Clerk a envoyé
// un code par email (6 à 10 chiffres, cf. CodeEmail). L'user entre son code, on appelle
// `verifySignUpCode()` qui bascule Clerk en `.complete` et pose la session.
// Ne PAS exposer de dismiss manuel tant que le code n'est pas validé : sinon
// l'user pourrait fermer le sheet et se retrouver dans un état "compte créé
// mais pas de session active" — confus et irrécupérable côté UI.
struct EmailCodeVerificationSheet: View {
    @EnvironmentObject var authVM: AuthViewModel
    let email: String
    @State private var code = ""
    @FocusState private var isCodeFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.spacingLG) {
                Image(systemName: "envelope.badge")
                    .font(.system(size: 48))
                    .foregroundStyle(Color.dsAccent)
                    .padding(.top, Theme.spacingXL)

                Text("Vérifie ton email")
                    .font(Theme.headlineFont)

                Text("On t'a envoyé un code sur \(email). Saisis-le ci-dessous pour finaliser ton compte.")
                    .font(Theme.bodyFont)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.spacingMD)

                TextField("Code reçu par mail", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .dsPolice(24, .semibold, chiffres: true)
                    .multilineTextAlignment(.center)
                    .authChampVerre(hauteur: 60)
                    .focused($isCodeFocused)
                    .onChange(of: code) { _, newValue in
                        // Chiffres seulement, jusqu'à la longueur maximale du code.
                        let propre = CodeEmail.nettoyer(newValue)
                        if propre != newValue { code = propre }
                    }

                if let err = authVM.errorMessage {
                    Text(err)
                        .font(Theme.captionFont)
                        .foregroundStyle(Color.dsAComblerTexte)
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task {
                        HapticService.shared.primary()
                        await authVM.verifySignUpCode(code)
                        if authVM.errorMessage != nil {
                            HapticService.shared.warning()
                        }
                    }
                } label: {
                    HStack {
                        if authVM.isProcessing {
                            ProgressView().tint(.white)
                        } else {
                            Text("Valider")
                                .dsPolice(17, .semibold)
                        }
                    }
                    .authActionVerre()
                }
                .buttonStyle(.dsPress)
                .disabled(!CodeEmail.estComplet(code) || authVM.isProcessing)

                // B1 : bouton "Renvoyer le code" — utile si l'user a raté l'email,
                // s'il a expiré, ou s'il est tombé en spam. Plafonné à 3 envois
                // côté ViewModel pour éviter le spam (resendAttempts).
                Button {
                    Task {
                        HapticService.shared.selection()
                        let ok = await authVM.resendSignUpCode()
                        if ok {
                            // Reset le champ + refocus pour que l'user puisse
                            // saisir le nouveau code immédiatement.
                            code = ""
                            isCodeFocused = true
                        }
                    }
                } label: {
                    Text("Renvoyer le code")
                        .font(Theme.captionFont)
                        .foregroundStyle(Color.dsAccent)
                        .frame(minHeight: 44)
                }
                .disabled(authVM.isProcessing)

                Spacer()
            }
            .padding(.horizontal, Theme.spacingLG)
            .navigationTitle("Vérification email")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(true)
            .onAppear {
                isCodeFocused = true
            }
        }
    }
}
