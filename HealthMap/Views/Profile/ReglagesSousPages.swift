import SwiftUI
import StoreKit
import RevenueCat

// MARK: - Réglages : les sous-pages
//
// Ce qui s'ouvre depuis l'onglet Réglages (`ReglagesView.swift`) : mon compte,
// mes objectifs, mon abonnement, supprimer mon compte — et la restauration
// des achats, partagée entre la page principale et la page abonnement.
//
// Verre liquide (2 octobre 2026) : chaque page poussée repose sur
// `VerrePageFond()`, ses cartes sont en verre, ses champs en verre clair, ses
// feuilles en `.verreFeuille()`. Les lignes à icône reprennent la grammaire de
// l'onglet (`ReglageLigne` : pastille carrée, filet sous le libellé).
//
// La barre d'onglets reste au-dessus d'une page poussée : chaque page réserve
// sa place (`kiwiTabBarBottomInset`), sinon le bas du contenu (le bouton
// « Enregistrer » des objectifs) défile dessous sans pouvoir en sortir.

// MARK: - Restauration des achats (App Store Guideline 3.1.1)

/// Un seul chemin pour « Restaurer » : le lien de pied de page des Réglages et
/// la ligne de la page abonnement font exactement la même chose, et disent la
/// même chose ensuite.
@MainActor
final class RestaurationAchats: ObservableObject {
    @Published private(set) var enCours = false
    /// Le résultat à annoncer ; `nil` = rien à dire.
    @Published var message: String?

    func lancer(contexte: String) async {
        guard !enCours else { return }
        enCours = true
        defer { enCours = false }

        let service = SubscriptionService.shared
        do {
            try await service.restorePurchases()
            if service.isPremium {
                message = "Achats restaurés. Bienvenue dans Premium !"
                AnalyticsService.shared.track(.subscriptionRestored, properties: ["outcome": "success"])
            } else {
                message = "Aucun achat à restaurer pour cet identifiant Apple. Si tu penses qu'il y a une erreur, écris au support."
                AnalyticsService.shared.track(.subscriptionRestored, properties: ["outcome": "no_purchase"])
            }
        } catch {
            message = "La restauration n'a pas abouti. Vérifie ta connexion puis réessaie, ou écris au support."
            AnalyticsService.shared.track(.subscriptionRestored, properties: ["outcome": "error"])
            AppLogger.subscription.report(error, context: "Restore purchases (\(contexte))")
        }
    }
}

extension View {
    /// L'alerte qui annonce le résultat d'une restauration.
    func alerteRestauration(_ restauration: RestaurationAchats) -> some View {
        alert(
            "Restaurer mes achats",
            isPresented: Binding(
                get: { restauration.message != nil },
                set: { if !$0 { restauration.message = nil } }
            )
        ) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(restauration.message ?? "")
        }
    }
}

// MARK: - Mon abonnement

/// État de l'abonnement et les trois gestes obligatoires : gérer (Apple),
/// saisir un code, restaurer (App Store Review 3.1.1). La porte Premium
/// n'apparaît qu'une fois le bilan fait (V12a) ; le code promo, lui, reste
/// visible avant : ce n'est pas une porte, aucune formule, aucun prix.
struct AbonnementReglagesView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @State private var showPaywall = false
    @State private var showManageSubscriptions = false

    @StateObject private var restauration = RestaurationAchats()

    @State private var isRedeemingPromo = false
    @State private var promoResultMessage: String?
    @State private var showPromoResult = false
    /// Feuille Apple de saisie d'un code (`offerCodeRedemption`) ouverte.
    @State private var feuilleCodePromo = false
    /// Le dernier code n'a ouvert aucun accès : l'alerte propose l'App Store.
    @State private var codeSansEffet = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            VerrePageFond()
            ScrollView {
                VStack(spacing: 0) {
                    etat
                        .padding(.top, DS.marge)

                    DSSectionHeader(titre: "Gérer")
                    DSGroupedList {
                        if subscriptionService.isPremium {
                            Button {
                                showManageSubscriptions = true
                            } label: {
                                ReglageLigne(symbole: "gearshape", titre: "Gérer mon abonnement",
                                             sousTitre: "Modifier ou annuler dans les réglages Apple",
                                             filet: true)
                            }
                            .buttonStyle(.dsPress)
                            .accessibilityHint("Ouvre la gestion de ton abonnement (modifier ou annuler) dans les réglages Apple.")
                        } else if dashboardVM.bilanComplete {
                            Button {
                                HapticService.shared.tap()
                                showPaywall = true
                            } label: {
                                ReglageLigne(symbole: "sparkles", titre: "Découvrir Kiwio Premium", filet: true)
                            }
                            .buttonStyle(.dsPress)
                        }

                        if !subscriptionService.isPremium {
                            Button {
                                isRedeemingPromo = true
                                feuilleCodePromo = true
                            } label: {
                                ReglageLigne(symbole: "ticket",
                                             titre: isRedeemingPromo ? "Vérification de ton code…" : "J'ai un code",
                                             filet: true) {
                                    if isRedeemingPromo { ProgressView() } else { DSChevron() }
                                }
                            }
                            .buttonStyle(.dsPress)
                            .disabled(isRedeemingPromo)
                            .accessibilityHint("Ouvre la fenêtre Apple pour saisir un code promotionnel.")
                        }

                        // Remboursement : toujours chez Apple, quel que soit
                        // l'état (audit de conformité du 9 octobre 2026).
                        Link(destination: ReglagesLiens.remboursement) {
                            ReglageLigne(symbole: "arrow.uturn.backward",
                                         titre: "Demander un remboursement",
                                         sousTitre: "Via Apple, sur reportaproblem.apple.com",
                                         filet: true) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.dsTertiaire)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.dsPress)
                        .accessibilityHint("Ouvre la page de remboursement d'Apple dans Safari.")

                        // Restaurer : visible quel que soit l'état, un abonné qui
                        // réinstalle doit toujours pouvoir récupérer son accès.
                        Button {
                            Task { await restauration.lancer(contexte: "reglages_abonnement") }
                        } label: {
                            ReglageLigne(symbole: "arrow.clockwise", titre: "Restaurer mes achats") {
                                if restauration.enCours { ProgressView() } else { DSChevron() }
                            }
                        }
                        .buttonStyle(.dsPress)
                        .disabled(restauration.enCours)
                        .accessibilityHint("Restaure un abonnement Premium acheté avant avec ce même identifiant Apple.")
                    }

                    // Le contrat de l'abonnement est celui d'Apple : il se lit
                    // ici, là où l'abonnement se gère.
                    Link(destination: ReglagesLiens.eulaApple) {
                        Text("Conditions d'utilisation d'Apple")
                            .font(.dsLegendeMoyenne)
                            .foregroundStyle(Color.dsAccent)
                            .frame(minHeight: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                    .padding(.top, 8)
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, DS.marge)
            }
        }
        .kiwiTabBarBottomInset()
        .navigationTitle("Mon abonnement")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        .signaleSesFeuilles("reglages.abonnement", ouverte: showPaywall)
        .sheet(isPresented: $showPaywall) {
            PaywallView(source: "reglages_abonnement")
        }
        .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
        .alerteRestauration(restauration)
        // Feuille Apple native de saisie d'un code d'offre (codes créés dans
        // App Store Connect) : elle prévient l'app à sa fermeture.
        .offerCodeRedemption(isPresented: $feuilleCodePromo) { _ in
            Task { await apresFeuilleCodePromo() }
        }
        .alert("Code promo", isPresented: $showPromoResult) {
            if codeSansEffet {
                Button("Saisir sur l'App Store") { openURL(ReglagesLiens.codePromoAppStore) }
            }
            Button("OK", role: .cancel) { }
        } message: {
            if let promoResultMessage { Text(promoResultMessage) }
        }
    }

    private var etat: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(subscriptionService.isPremium ? "Kiwio Premium" : "Formule gratuite")
                .font(.dsSection)
                .tracking(DSTracking.section)
                .foregroundStyle(Color.dsTexte)
            Text(sousTitreEtat)
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var sousTitreEtat: String {
        if subscriptionService.isPremium {
            if let ent = subscriptionService.customerInfo?.entitlements[SubscriptionService.entitlementId],
               let exp = ent.expirationDate {
                let date = exp.formatted(date: .abbreviated, time: .omitted)
                return ent.willRenew ? "Renouvellement le \(date)." : "Actif jusqu'au \(date)."
            }
            return "Tout est débloqué."
        }
        return "Le journal, le bilan et le plan, avec quelques photos et dictées offertes chaque jour."
    }

    // MARK: - Code promo

    /// La feuille Apple vient de se fermer : on attend vraiment que l'accès
    /// s'ouvre avant de répondre. La feuille système ne dit jamais si un code
    /// a été saisi : le message d'échec ne parle donc pas de « code
    /// invalide », il constate seulement qu'aucun accès n'est apparu.
    private func apresFeuilleCodePromo() async {
        defer { isRedeemingPromo = false }

        switch await subscriptionService.attendreActivation() {
        case .active:
            codeSansEffet = false
            var message = "Ton accès Premium est ouvert. Tout est débloqué dès maintenant."
            if let entitlement = subscriptionService.customerInfo?
                .entitlements[SubscriptionService.entitlementId],
               let expiration = entitlement.expirationDate {
                let date = expiration.formatted(date: .abbreviated, time: .omitted)
                message += entitlement.willRenew
                    ? " Renouvellement le \(date)."
                    : " Actif jusqu'au \(date)."
            }
            promoResultMessage = message
            AnalyticsService.shared.track(.subscriptionStarted, properties: [
                "package": "code_promo",
            ])
        case .aucuneActivation:
            codeSansEffet = true
            promoResultMessage = "Aucun code n'a été appliqué. Si tu viens d'en saisir un, laisse-lui quelques secondes puis touche « Restaurer mes achats ». Tu peux aussi saisir ton code directement sur l'App Store."
        }
        showPromoResult = true
    }
}

// MARK: - Mon compte

/// Le profil au sens strict : prénom, adresse e-mail, mot de passe. Rien
/// d'autre — les objectifs et le questionnaire ont leur propre entrée.
///
/// Le mot de passe ne se change que sur un compte créé par e-mail : un compte
/// Apple ou Google n'en a pas chez nous, on le dit plutôt que de proposer un
/// champ qui ne servirait à rien.
struct CompteReglagesView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var dashboardVM: DashboardViewModel

    /// « email », « apple », « google »… ; `nil` tant qu'on ne sait pas.
    @State private var fournisseur: String?
    @State private var montreMotDePasse = false
    @State private var champ: EditableField?
    @State private var erreur: String?

    private var prenom: String {
        let nom = dashboardVM.firstName.trimmingCharacters(in: .whitespaces)
        return nom.isEmpty ? "Toi" : nom
    }

    private var noteConnexion: String? {
        switch fournisseur {
        case "apple": return "Tu te connectes avec Apple : ton mot de passe se gère dans ton identifiant Apple."
        case "google": return "Tu te connectes avec Google : ton mot de passe se gère dans ton compte Google."
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            VerrePageFond()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DSGroupedList {
                        LigneIdentite(prenom: prenom, email: authViewModel.userEmail,
                                      avatarKey: dashboardVM.profile.avatarKey, taille: 56, chevron: false)
                    }
                    .padding(.top, DS.marge)

                    DSSectionHeader(titre: "Identifiants")
                    DSGroupedList {
                        Button {
                            HapticService.shared.tap()
                            champ = EditableField(id: "firstName", label: "Prénom", emoji: "",
                                                  kind: .text(placeholder: "Ton prénom"))
                        } label: {
                            DSRow(titre: "Prénom", valeur: prenom)
                        }
                        .buttonStyle(.dsPress)
                        .accessibilityHint("Touche deux fois pour modifier.")
                        DSSeparator()
                        DSRow(titre: "Adresse e-mail", valeur: authViewModel.userEmail ?? "Non renseignée") { EmptyView() }
                        if fournisseur == "email" {
                            DSSeparator()
                            Button {
                                HapticService.shared.tap()
                                montreMotDePasse = true
                            } label: {
                                DSRow(titre: "Changer mon mot de passe")
                            }
                            .buttonStyle(.dsPress)
                        }
                    }

                    if let noteConnexion {
                        Text(noteConnexion)
                            .font(.dsLegende)
                            .tracking(DSTracking.legende)
                            .foregroundStyle(Color.dsSecondaire)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, DS.paddingCarte)
                            .padding(.top, 8)
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
        }
        .kiwiTabBarBottomInset()
        .navigationTitle("Mon compte")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        .task { fournisseur = await AuthService.shared.fournisseurDuCompte() }
        .signaleSesFeuilles("reglages.compte", ouverte: montreMotDePasse || champ != nil)
        .sheet(isPresented: $montreMotDePasse) {
            MotDePasseSheet()
        }
        .sheet(item: $champ) { champ in
            EditFieldSheet(field: champ, currentValue: [dashboardVM.profile.firstName]) { valeur in
                Task { await renommer(valeur.first ?? "") }
            }
        }
        .alert(
            "Pas enregistré",
            isPresented: Binding(get: { erreur != nil }, set: { if !$0 { erreur = nil } })
        ) {
            Button("OK", role: .cancel) { erreur = nil }
        } message: {
            Text(erreur ?? "")
        }
    }

    private func renommer(_ nouveau: String) async {
        guard !nouveau.isEmpty else { return }
        let issue = await EnregistrementProfil.modifier(dashboardVM) { $0.firstName = nouveau }
        if let probleme = issue.probleme {
            HapticService.shared.error()
            erreur = probleme
        } else if issue == .enregistre {
            HapticService.shared.success()
            ToastService.shared.confirmer("Prénom enregistré.")
        }
    }
}

/// Nouveau mot de passe, saisi deux fois, vérifié par `PasswordValidator`
/// (les mêmes règles qu'à l'inscription) avant tout envoi.
private struct MotDePasseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var nouveau = ""
    @State private var confirmation = ""
    @State private var enCours = false
    @State private var erreur: String?

    private var problemes: [PasswordValidationIssue] { PasswordValidator.validate(nouveau) }
    private var identiques: Bool { !confirmation.isEmpty && nouveau == confirmation }
    private var valide: Bool { problemes.isEmpty && identiques }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Deux champs en verre clair, l'un sous l'autre.
                    VStack(spacing: 10) {
                        SecureField("Nouveau mot de passe", text: $nouveau)
                            .textContentType(.newPassword)
                            .font(.dsCorps)
                            .reglageChampVerre()
                            .accessibilityLabel("Nouveau mot de passe")
                        SecureField("Confirme-le", text: $confirmation)
                            .textContentType(.newPassword)
                            .font(.dsCorps)
                            .reglageChampVerre()
                            .accessibilityLabel("Confirmation du nouveau mot de passe")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if !nouveau.isEmpty {
                            ForEach(Array(problemes.enumerated()), id: \.offset) { _, probleme in
                                Text(probleme.message)
                            }
                        }
                        if !confirmation.isEmpty, !identiques {
                            Text("Les deux mots de passe ne sont pas identiques.")
                        }
                        if let erreur {
                            Text(erreur).foregroundStyle(Color.dsAComblerTexte)
                        }
                    }
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DS.paddingCarte)
                    .padding(.top, 10)

                    DSCapsuleButton(titre: "Enregistrer", chargement: enCours) {
                        Task { await enregistrer() }
                    }
                    .disabled(!valide || enCours)
                    .opacity(valide ? 1 : 0.5)
                    .padding(.top, 22)
                }
                .padding(.horizontal, DS.marge)
                .padding(.top, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Mot de passe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                        .disabled(enCours)
                }
            }
            .interactiveDismissDisabled(enCours)
        }
        .presentationDetents([.medium, .large])
        // Le contenu ne peint plus d'aplat : c'est la feuille qui est en verre.
        .verreFeuille()
    }

    private func enregistrer() async {
        guard valide, !enCours else { return }
        enCours = true
        erreur = nil
        do {
            try await AuthService.shared.updatePassword(newPassword: nouveau)
            HapticService.shared.success()
            ToastService.shared.confirmer("Mot de passe mis à jour")
            dismiss()
        } catch {
            HapticService.shared.error()
            erreur = "Le changement n'a pas abouti. Vérifie ta connexion puis réessaie."
            AppLogger.app.report(error, context: "Reglages update password")
        }
        enCours = false
    }
}

// MARK: - Mes objectifs

/// Les objectifs du questionnaire, modifiables d'ici. Les options viennent du
/// questionnaire lui-même (`QuestionnaireSection`), jamais d'une liste recopiée :
/// c'est ce qui garantit que le Plan reconnaît la valeur enregistrée.
struct ObjectifsReglagesView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selection: Set<String> = []
    /// Ce qui était choisi à l'ouverture. On compare à lui, pas à la liste
    /// brute : elle peut être dans un autre ordre, et « Enregistrer »
    /// s'affichait alors sans que rien n'ait changé.
    @State private var depart: Set<String> = []
    /// Vrai dès le premier choix : un profil lu en retard ne l'écrase plus.
    @State private var touche = false
    @State private var enCours = false
    @State private var erreur: String?

    private let options = QuestionnaireSection.optionPairs(id: "goals")

    /// La sélection dans l'ordre du questionnaire (un `Set` n'en a pas).
    private var ordonnee: [String] { options.map(\.0).filter(selection.contains) }

    private var modifie: Bool { touche && selection != depart }

    var body: some View {
        ZStack {
            VerrePageFond()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ce que tu veux changer. Ton plan s'organise autour.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, DS.marge)
                        .padding(.horizontal, 4)

                    DSGroupedList {
                        ForEach(Array(options.enumerated()), id: \.element.0) { index, option in
                            if index > 0 { DSSeparator() }
                            ligne(id: option.0, libelle: option.1)
                        }
                    }
                    .padding(.top, DS.interCarte)

                    if modifie {
                        DSCapsuleButton(titre: "Enregistrer", chargement: enCours) {
                            Task { await enregistrer() }
                        }
                        .disabled(enCours)
                        .padding(.top, 22)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
        }
        .kiwiTabBarBottomInset()
        .navigationTitle("Mes objectifs")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        // Le profil peut arriver après l'ouverture de la page : sans cela, les
        // cases restaient vides et « Enregistrer » effaçait les objectifs.
        .onChange(of: dashboardVM.profile.goals, initial: true) { _, actuels in
            guard !touche else { return }
            depart = Set(actuels)
            selection = depart
        }
        .animation(reduceMotion ? nil : .kiwiVif, value: modifie)
        .alert(
            "Pas enregistré",
            isPresented: Binding(get: { erreur != nil }, set: { if !$0 { erreur = nil } })
        ) {
            Button("OK", role: .cancel) { erreur = nil }
        } message: {
            Text(erreur ?? "")
        }
    }

    private func ligne(id: String, libelle: String) -> some View {
        LigneDeChoix(libelle: libelle, choisi: selection.contains(id)) {
            HapticService.shared.selection()
            touche = true
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        }
    }

    private func enregistrer() async {
        guard !enCours else { return }
        enCours = true
        defer { enCours = false }

        let choisis = ordonnee
        let connus = Set(options.map(\.0))
        let issue = await EnregistrementProfil.modifier(dashboardVM) { profil in
            // Un objectif d'une version plus ancienne, absent de la liste, reste.
            profil.goals = choisis + profil.goals.filter { !connus.contains($0) }
        }
        if let probleme = issue.probleme {
            HapticService.shared.error()
            erreur = probleme
            return
        }
        touche = false
        depart = Set(dashboardVM.profile.goals)
        selection = depart
        HapticService.shared.success()
        ToastService.shared.confirmer("Objectifs enregistrés.")
    }
}

// MARK: - Supprimer mon compte

/// Suppression du compte, depuis l'app et sans nous écrire (App Store
/// 5.1.1(v)). La page dit ce qui part et ce qui reste ; la feuille demande le
/// mot « SUPPRIMER ». Pas d'alerte entre les deux : elle répétait la page.
struct SuppressionCompteView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @ObservedObject private var gamification = GamificationService.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared

    @State private var montreConfirmation = false
    @State private var motSaisi = ""
    @State private var enCours = false
    @State private var erreur: String?
    @State private var montreAbonnement = false
    /// Le compte n'existe plus : on sort dès que la feuille est refermée.
    @State private var supprime = false

    /// Majuscules ou minuscules, espaces de l'autocomplétion retirés.
    private var confirme: Bool {
        motSaisi.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "SUPPRIMER"
    }

    var body: some View {
        ZStack {
            VerrePageFond()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ton compte sera effacé tout de suite, et pour toujours.")
                        .font(.dsSection)
                        .tracking(DSTracking.section)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, DS.marge)
                        .accessibilityAddTraits(.isHeader)

                    DSSectionHeader(titre: "Ce qui part")
                    DSGroupedList {
                        DSRow(icone: "person", titre: "Ton profil et tes réponses") { EmptyView() }
                        DSSeparator()
                        DSRow(icone: "chart.line.uptrend.xyaxis", titre: "Ton bilan, ton plan et tes courbes") { EmptyView() }
                        DSSeparator()
                        DSRow(icone: "fork.knife", titre: "Tes repas, ton eau et tes rappels") { EmptyView() }
                    }
                    Text("Pour en garder une copie, touche d'abord « Exporter mes données » dans les Réglages.")
                        .font(.dsLegende)
                        .tracking(DSTracking.legende)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.paddingCarte)
                        .padding(.top, 8)

                    if subscriptionService.isPremium { abonnement }

                    boutonSupprimer
                        .padding(.top, DS.avantSection)
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
        }
        .kiwiTabBarBottomInset()
        .navigationTitle("Supprimer mon compte")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        .manageSubscriptionsSheet(isPresented: $montreAbonnement)
        // On sort quand la feuille est vraiment refermée : basculer plus tôt
        // fondait l'écran de connexion par-dessus elle.
        .signaleSesFeuilles("reglages.suppression", ouverte: montreConfirmation)
        .sheet(isPresented: $montreConfirmation, onDismiss: sortirSiSupprime) {
            feuilleConfirmation
                .healthMapFullSheet()
                .verreFeuille()
        }
        .onDisappear(perform: sortirSiSupprime)
    }

    /// Apple continue de prélever un abonnement même sans compte Kiwio : on le
    /// dit avant, avec la porte pour le résilier.
    private var abonnement: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionHeader(titre: "Ce qui reste")
            DSGroupedList {
                Button {
                    HapticService.shared.tap()
                    montreAbonnement = true
                } label: {
                    ReglageLigne(symbole: "creditcard", titre: "Ton abonnement Premium",
                                 sousTitre: "Il continue chez Apple tant que tu ne le résilies pas")
                }
                .buttonStyle(.dsPress)
                .accessibilityHint("Ouvre la gestion de ton abonnement chez Apple.")
            }
        }
    }

    private var boutonSupprimer: some View {
        Button {
            HapticService.shared.warning()
            motSaisi = ""
            erreur = nil
            montreConfirmation = true
        } label: {
            Text("Supprimer mon compte")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsAComblerTexte)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DS.hauteurBouton)
                .contentShape(Rectangle())
                .dsCard()
        }
        .buttonStyle(.dsPress)
    }

    // MARK: - La confirmation

    /// Contenu qui défile, boutons épinglés au-dessus du clavier.
    private var feuilleConfirmation: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Dernière étape")
                        .font(.dsSection)
                        .tracking(DSTracking.section)
                        .foregroundStyle(Color.dsTexte)
                        .accessibilityAddTraits(.isHeader)
                    Text("Tape SUPPRIMER pour effacer ton compte. Rien ne pourra être récupéré.")
                        .font(.dsCorps)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField("SUPPRIMER", text: $motSaisi)
                        .font(.dsCorps)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .reglageChampVerre()
                        .accessibilityLabel("Tape le mot SUPPRIMER pour confirmer.")

                    if let erreur {
                        Text(erreur)
                            .font(.dsSousTitre)
                            .foregroundStyle(Color.dsAComblerTexte)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, DS.marge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { boutonDefinitif }
            .navigationTitle("Supprimer mon compte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { montreConfirmation = false }
                        .disabled(enCours)
                }
            }
            // La feuille ne se ferme plus pendant que la suppression est en route.
            .interactiveDismissDisabled(enCours)
        }
    }

    private var boutonDefinitif: some View {
        Button {
            HapticService.shared.warning()
            Task { await supprimer() }
        } label: {
            HStack(spacing: 8) {
                if enCours { ProgressView().tint(.white) }
                Text(enCours ? "Suppression en cours" : "Supprimer définitivement")
            }
            .font(.dsHeadline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: DS.hauteurBouton)
            .background(Capsule().fill(confirme ? Color.dsAComblerTexte : Color.dsTertiaire))
            .contentShape(Capsule())
        }
        .buttonStyle(.dsPress)
        .disabled(!confirme || enCours)
        .accessibilityHint(confirme ? "Efface ton compte tout de suite et pour toujours."
                                    : "Tape d'abord le mot SUPPRIMER.")
        .padding(.horizontal, DS.marge)
        .padding(.vertical, 12)
        .background { VerreFeuilleFond() }
    }

    private func supprimer() async {
        guard !enCours else { return }
        enCours = true
        erreur = nil
        AnalyticsService.shared.track(.accountDeletionRequested)

        let reussi = await authViewModel.deleteAccount()
        enCours = false

        guard reussi else {
            AnalyticsService.shared.track(.accountDeletionFailed)
            HapticService.shared.error()
            erreur = authViewModel.errorMessage ?? "La suppression n'a pas abouti. Réessaie dans un instant."
            return
        }
        AnalyticsService.shared.track(.accountDeletionCompleted)
        HapticService.shared.success()
        gamification.reset()
        supprime = true
        montreConfirmation = false
    }

    /// Une seule fois : la fermeture de la feuille et le départ de la page
    /// peuvent arriver tous les deux.
    private func sortirSiSupprime() {
        guard supprime else { return }
        supprime = false
        authViewModel.finaliseSignOutAfterDeletion()
    }
}
