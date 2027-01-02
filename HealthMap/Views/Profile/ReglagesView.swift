import SwiftUI
import UserNotifications
import StoreKit
import RevenueCat

// MARK: - Réglages (2.2.0)
//
// Une page courte, dans l'ordre où on la lit : qui je suis, Premium, ce qui me
// concerne (objectifs, questionnaire, Apple Santé, abonnement), mes rappels,
// l'application, mes données, les textes légaux, la sortie. Un sujet, une ligne,
// un seul endroit. Tout s'atteint en deux touchers au plus.
//
// Avant, la page empilait trois listes et des blocs d'une seule ligne : la
// confidentialité s'ouvrait de quatre endroits, et trois liens ne faisaient que
// changer d'onglet, ce que la barre du bas fait déjà.
//
// La couleur d'une pastille porte un SENS, jamais une décoration : neutre par
// défaut, accent = connecté ou actif, rouge = destructif. Un seul rappel de
// Premium. Les liens qui sortent de l'app sont loin des lignes qui naviguent :
// « Conditions Apple », posé juste au-dessus de « Mes objectifs », ouvrait
// Safari quand le doigt tombait un peu haut.
struct ReglagesView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var rappel = RappelRituel.shared
    @ObservedObject private var choix = ChoixRituel.partage
    /// Liaison Apple Santé : HealthKit ne révèle pas le statut d'autorisation de
    /// lecture, l'intention est portée par l'app (même clé que `EditProfileView`).
    @AppStorage("healthkit_linked") private var healthLinked = false
    @State private var showPaywall = false
    @State private var montreRappel = false
    @State private var montreMarques = false
    @State private var confirmeSortie = false
    @State private var sortieEnCours = false
    @State private var isExportingData = false
    /// Ce qui a empêché l'export ; `nil` = rien à dire.
    @State private var messageExport: String?

    /// Les blocs arrivent en cascade à la première visite. Les cinq
    /// onglets restent montés : c'est `estOngletActif` qui dit qu'on arrive.
    @State private var blocsVisibles = false
    @Environment(\.estOngletActif) private var estOngletActif
    @Environment(\.scenePhase) private var phase

    /// La feuille Premium grandit depuis la carte touchée (iOS 18 et plus ;
    /// une feuille simple avant). La feuille reste présentée par la page, pas
    /// par la carte : après l'achat la carte disparaît, la feuille doit rester.
    @Namespace private var espacePremium

    /// La porte premium n'apparaît qu'une fois le bilan fait (V12a).
    private var montreOffre: Bool {
        !subscriptionService.isPremium && dashboardVM.bilanComplete
    }

    var body: some View {
        NavigationStack {
            ZStack {
                DSPageBackground()
                ScrollView {
                    contenu
                        .padding(.horizontal, DS.marge)
                        .containerRelativeFrame(.horizontal)
                }
                .scrollIndicators(.hidden)
            }
            .onChange(of: estOngletActif, initial: true) { _, actif in
                if actif { blocsVisibles = true }
            }
            // L'heure du rappel vit chez iOS et les produits gardés sur
            // l'appareil : on relit en arrivant, et au retour dans l'app.
            .task(id: estOngletActif && phase == .active) {
                guard estOngletActif, phase == .active else { return }
                choix.actualiser()
                await rappel.actualiser()
            }
            .kiwiTabBarBottomInset()
            // La barre native est masquée ; le titre reste déclaré : c'est le
            // nom de l'écran dans la pile, et le libellé du retour des
            // sous-pages, qui gardent leur propre barre.
            .navigationTitle("Réglages")
            .toolbar(.hidden, for: .navigationBar)
            .signaleSesFeuilles("reglages", ouverte: montreRappel || montreMarques || showPaywall)
            .sheet(isPresented: $montreRappel) { RappelRituelSheet() }
            .sheet(isPresented: $montreMarques) { MethodeMarques() }
            .sheet(isPresented: $showPaywall) {
                PaywallView(source: "reglages")
                    .premiumDepuis("premium", dans: espacePremium)
            }
            .alert(
                "Export de tes données",
                isPresented: Binding(get: { messageExport != nil }, set: { if !$0 { messageExport = nil } })
            ) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(messageExport ?? "")
            }
            .confirmationDialog("Te déconnecter ?", isPresented: $confirmeSortie, titleVisibility: .visible) {
                Button("Me déconnecter", role: .destructive) { Task { await seDeconnecter() } }
                Button("Annuler", role: .cancel) { }
            } message: {
                Text("Ton compte et ton journal restent en sécurité. Tu les retrouves en te reconnectant.")
            }
        }
    }

    private var contenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSLargeTitle(titre: "Réglages")
                .padding(.top, DS.hautTitreOnglet)

            identite
                .padding(.top, 16)
                .verreCascade(blocsVisibles, delai: delai(0), decalage: 10)

            blocPremium
                .verreCascade(blocsVisibles, delai: delai(1), decalage: 10)

            groupe("Toi", rang: 2, groupeToi)
            groupe("Rappels", rang: 3, groupeRappels)
            groupe("L'application", rang: 4, groupeApplication)
            groupe("Tes données", rang: 5, groupeDonnees)
            groupe("Textes légaux", rang: 6, groupeLegal)

            sortie
                .padding(.top, DS.avantSection)

            version
                .padding(.top, DS.marge)
                .padding(.bottom, DS.marge)
        }
    }

    /// Un bloc de la page : son titre, puis sa carte.
    private func groupe<Lignes: View>(_ titre: String, rang: Int, _ lignes: Lignes) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionHeader(titre: titre)
            DSGroupedList { lignes }
        }
        .verreCascade(blocsVisibles, delai: delai(rang), decalage: 10)
    }

    /// Retard du bloc `rang` : 0,08 s, puis 0,05 s par bloc. Plafonné : le bas
    /// de la page ne doit pas se faire attendre si on défile tout de suite.
    private func delai(_ rang: Int) -> Double {
        0.08 + Double(min(max(rang, 0), 5)) * 0.05
    }

    // MARK: - Identité

    private var prenom: String {
        let nom = dashboardVM.firstName.trimmingCharacters(in: .whitespaces)
        if !nom.isEmpty { return nom }
        if let email = authViewModel.userEmail, let local = email.split(separator: "@").first {
            return String(local)
        }
        return "Toi"
    }

    private var identite: some View {
        DSGroupedList {
            NavigationLink {
                CompteReglagesView()
                    .environmentObject(authViewModel)
                    .environmentObject(dashboardVM)
            } label: {
                CarteIdentite(prenom: prenom, email: authViewModel.userEmail,
                              avatarKey: dashboardVM.profile.avatarKey)
            }
            .buttonStyle(.dsPress)
            .accessibilityIdentifier("reglages.compte")
        }
    }

    // MARK: - Premium (l'offre, ou l'état de l'abonné)

    /// Échéance lue depuis l'entitlement RevenueCat, jamais inventée.
    private var echeance: String? {
        guard let ent = subscriptionService.customerInfo?.entitlements[SubscriptionService.entitlementId],
              let exp = ent.expirationDate else { return nil }
        let date = exp.formatted(date: .long, time: .omitted)
        return ent.willRenew ? "Se renouvelle le \(date)" : "Actif jusqu'au \(date)"
    }

    @ViewBuilder
    private var blocPremium: some View {
        if subscriptionService.isPremium {
            // Abonné : l'état, et la porte vers tout ce qui se gère. Aucun
            // argumentaire, aucun prix.
            NavigationLink {
                AbonnementReglagesView()
                    .environmentObject(dashboardVM)
            } label: {
                CartePremiumEntete(titre: "Premium actif", sousLigne: echeance ?? "Tout est débloqué")
                    .dsCard()
                    .contentShape(RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous))
                    .accessibilityElement(children: .combine)
            }
            .buttonStyle(.dsPress)
            .accessibilityHint("Gérer, résilier ou restaurer ton abonnement.")
            .accessibilityIdentifier("reglages.abonnement")
            .padding(.top, DS.interCarte)
        } else if montreOffre {
            offre.padding(.top, DS.interCarte)
        }
    }

    private var offre: some View {
        BlocPremiumReglages(
            essai: PremiumOffre.essaiPropose(offerings: subscriptionService.offerings,
                                             produits: subscriptionService.directProducts),
            titreBouton: PremiumOffre.titreEssai(offerings: subscriptionService.offerings,
                                                 produits: subscriptionService.directProducts),
            prix: PremiumOffre.lignePrix(offerings: subscriptionService.offerings,
                                         produits: subscriptionService.directProducts),
            nombreApports: dashboardVM.analysisV2?.bilan?.apports?.count,
            origine: espacePremium
        ) {
            HapticService.shared.tap()
            showPaywall = true
        }
        .task {
            // Les formules arrivent en cache au lancement ; si elles
            // manquent encore (réseau lent), on les demande.
            if subscriptionService.offerings == nil && subscriptionService.directProducts.isEmpty {
                await subscriptionService.loadOfferings()
            }
        }
    }

    // MARK: - Toi

    private var objectifPrincipal: String? {
        // Seulement ceux que la page montre : un ancien objectif, retiré du
        // questionnaire, faisait dire « 2 choisis » pour une seule case cochée.
        let choisis = Self.objectifs.filter { dashboardVM.profile.goals.contains($0.0) }
        return choisis.count > 1 ? "\(choisis.count) choisis" : choisis.first?.1
    }

    /// Les libellés du questionnaire, lus une fois.
    private static let objectifs = QuestionnaireSection.optionPairs(id: "goals")

    @ViewBuilder
    private var groupeToi: some View {
        NavigationLink {
            ObjectifsReglagesView()
                .environmentObject(dashboardVM)
        } label: {
            ReglageLigne(symbole: "target", titre: "Mes objectifs", valeur: objectifPrincipal, filet: true)
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.objectifs")

        NavigationLink {
            EditProfileView()
                .environmentObject(dashboardVM)
        } label: {
            // Le libellé reste celui que cite la fiche d'une cause
            // (`CauseApportSheet`) : il ne change qu'avec elle.
            ReglageLigne(symbole: "list.clipboard",
                         titre: "Mon questionnaire", filet: true)
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.questionnaire")

        // La liaison se fait en haut des informations (poids, pas, sommeil) :
        // la ligne y mène et dit l'état courant.
        NavigationLink {
            EditProfileView()
                .environmentObject(dashboardVM)
        } label: {
            ReglageLigne(symbole: "heart", sens: healthLinked ? .actif : .neutre,
                         titre: "Apple Santé", valeur: healthLinked ? "Connecté" : "Non connecté",
                         filet: !subscriptionService.isPremium)
        }
        .buttonStyle(.dsPress)

        // Pour un abonné, c'est la carte « Premium actif » qui y mène.
        if !subscriptionService.isPremium {
            NavigationLink {
                AbonnementReglagesView()
                    .environmentObject(dashboardVM)
            } label: {
                ReglageLigne(symbole: "creditcard", titre: "Abonnement", valeur: "Gratuit")
            }
            .buttonStyle(.dsPress)
            .accessibilityHint("Code promo, restauration d'un achat et conditions.")
            .accessibilityIdentifier("reglages.abonnement")
        }
    }

    // MARK: - Rappels

    @ViewBuilder
    private var groupeRappels: some View {
        LigneNotifications()

        Button {
            HapticService.shared.tap()
            montreRappel = true
        } label: {
            ReglageLigne(symbole: "alarm", titre: "Rappel de prise",
                         valeur: rappel.horaire ?? "Aucun")
        }
        .buttonStyle(.dsPress)
        .accessibilityHint("Choisir l'heure du rappel de tes compléments.")
        .accessibilityIdentifier("reglages.rituel")
    }

    // MARK: - L'application

    @ViewBuilder
    private var groupeApplication: some View {
        NavigationLink {
            WidgetsReglagesView()
        } label: {
            ReglageLigne(symbole: "square.grid.2x2", titre: "Widgets et écran verrouillé", filet: true)
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.widgets")

        NavigationLink {
            FavorisMarquesView()
        } label: {
            ReglageLigne(symbole: "bookmark", titre: "Mes produits gardés",
                         valeur: choix.gardes.isEmpty ? "Aucun" : "\(choix.gardes.count)", filet: true)
        }
        .buttonStyle(.dsPress)

        menuRevoir

        NavigationLink {
            MethodeView()
        } label: {
            ReglageLigne(symbole: "book.closed", titre: "Méthode et sources")
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.methode")
    }

    /// Tutoriel, récap du jour, bilan animé : trois choses qu'on rejoue, une
    /// seule ligne. La racine les présente.
    private var menuRevoir: some View {
        Menu {
            Button {
                HapticService.shared.tap()
                TutorielService.partage.relancer()
                // Le tutoriel commence sur le Journal : on y va.
                NotificationCenter.default.post(name: .healthmapNavigateToTab,
                                                object: MainTabView.Tab.journal.route)
            } label: { Label("Le tutoriel", systemImage: "graduationcap") }

            if BriefDuJourBuilder.depuisLeCache() != nil {
                Button {
                    HapticService.shared.tap()
                    NotificationCenter.default.post(name: .healthmapRevoirBrief, object: nil)
                } label: { Label("Le récap du jour", systemImage: "sunrise") }
            }

            if dashboardVM.analysisV2 != nil {
                Button {
                    HapticService.shared.tap()
                    NotificationCenter.default.post(name: .healthmapRejouerRecap, object: nil)
                } label: { Label("Mon bilan animé", systemImage: "play.circle") }
            }
        } label: {
            ReglageLigne(symbole: "play.circle", titre: "Revoir",
                         sousTitre: "Tutoriel, récap du jour, bilan animé", filet: true)
        }
        .menuOrder(.fixed)
        .menuStyle(.button)
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.revoir")
    }

    // MARK: - Tes données

    @ViewBuilder
    private var groupeDonnees: some View {
        Button {
            Task { await exporter() }
        } label: {
            ReglageLigne(symbole: "square.and.arrow.down", titre: "Exporter mes données",
                         sousTitre: isExportingData ? "Je rassemble tout, jusqu'à 30 secondes" : nil,
                         filet: true) {
                if isExportingData { ProgressView() } else { DSChevron() }
            }
        }
        .buttonStyle(.dsPress)
        .disabled(isExportingData)
        .accessibilityHint("Prépare un fichier avec toutes tes données Kiwio, à garder ou à partager.")

        NavigationLink {
            TexteLegalView(document: .confidentialite)
        } label: {
            ReglageLigne(symbole: "hand.raised", titre: "Politique de confidentialité", filet: true)
        }
        .buttonStyle(.dsPress)

        Button {
            HapticService.shared.tap()
            montreMarques = true
        } label: {
            ReglageLigne(symbole: "link", titre: "Liens vers les marques",
                         sousTitre: "Sans commission, sans tes données", filet: true)
        }
        .buttonStyle(.dsPress)

        NavigationLink {
            SuppressionCompteView()
                .environmentObject(authViewModel)
        } label: {
            ReglageLigne(symbole: "trash", sens: .destructif, titre: "Supprimer mon compte")
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.suppression")
    }

    /// L'export (tout ce que Kiwio garde), puis la feuille de partage d'iOS.
    /// Un échec se dit : le bouton ne se rallume jamais sans explication.
    private func exporter() async {
        guard !isExportingData else { return }
        guard ConnectivityService.shared.isOnline else {
            messageExport = "Il faut internet pour rassembler toutes tes données. Reconnecte-toi, puis réessaie."
            return
        }

        isExportingData = true
        defer { isExportingData = false }

        guard let session = await AuthService.shared.currentSession else {
            messageExport = "Ta connexion a expiré. Déconnecte-toi, reconnecte-toi, puis réessaie."
            return
        }

        do {
            let estime = dashboardVM.estimation != nil
            let (data, filename) = try await DataExportService.shared.generateExport(
                userId: session.user.id.uuidString,
                authEmail: authViewModel.userEmail,
                scores: estime ? dashboardVM.registre.mapValues(\.score) : nil,
                statuts: estime ? dashboardVM.statuts : nil
            )
            if !DataExportService.shared.presentShareSheet(data: data, filename: filename) {
                messageExport = "Le fichier n'a pas pu s'ouvrir. Réessaie dans un instant."
            }
        } catch {
            AppLogger.app.report(error, context: "ReglagesView data export")
            HapticService.shared.error()
            messageExport = "L'export n'a pas abouti. Vérifie ta connexion, puis réessaie."
        }
    }

    // MARK: - Textes légaux (lisibles sans réseau)

    @ViewBuilder
    private var groupeLegal: some View {
        NavigationLink {
            TexteLegalView(document: .cgu)
        } label: {
            ReglageLigne(symbole: "doc.text", titre: "Conditions d'utilisation", filet: true)
        }
        .buttonStyle(.dsPress)

        NavigationLink {
            TexteLegalView(document: .mentions)
        } label: {
            ReglageLigne(symbole: "building.columns", titre: "Mentions légales", filet: true)
        }
        .buttonStyle(.dsPress)

        NavigationLink {
            LicencesView()
        } label: {
            ReglageLigne(symbole: "text.book.closed", titre: "Licences")
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("reglages.licences")
    }

    // MARK: - Sortie

    private var sortie: some View {
        DSGroupedList {
            Button {
                confirmeSortie = true
            } label: {
                ReglageLigne(symbole: "rectangle.portrait.and.arrow.right", titre: "Se déconnecter") {
                    if sortieEnCours { ProgressView() }
                }
            }
            .buttonStyle(.dsPress)
            .disabled(sortieEnCours)
        }
    }

    private func seDeconnecter() async {
        guard !sortieEnCours else { return }
        sortieEnCours = true
        // Efface aussi les rappels, les caches et l'abonnement de ce compte.
        await authViewModel.signOut()
        sortieEnCours = false
    }

    /// Le pied de page (signe, nom, version), puis la mention médicale. Version
    /// et build : on voit d'un coup d'œil lequel tourne sur l'appareil.
    private var version: some View {
        VStack(spacing: 6) {
            KiwiPiedDePage(detail: Self.detailBuild)
            Text("Ne remplace pas un avis médical")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity)
    }

    private static let detailBuild: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }()
}

// MARK: - Les adresses légales

/// Les pages légales de Kiwio et les pages d'Apple. Un seul endroit pour les
/// adresses. Hébergées gratuitement par GitHub (dépôt delicieuxvernet/kiwio)
/// depuis le 26 décembre 2026 : healthmap.fr ne répond plus.
enum ReglagesLiens {
    /// L'adresse de contact de Kiwio. La SEULE écrite dans l'app : les textes
    /// légaux et l'export la reprennent d'ici.
    static let contact = "kiwio.info@gmail.com"
    static var ecrire: URL { URL(string: "mailto:\(contact)") ?? mentionsLegales }

    static let cgu = URL(string: "https://delicieuxvernet.github.io/kiwio/cgu.html")!
    static let mentionsLegales = URL(string: "https://delicieuxvernet.github.io/kiwio/mentions-legales.html")!
    static let confidentialite = URL(string: "https://delicieuxvernet.github.io/kiwio/confidentialite.html")!
    static let eulaApple = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// Les abonnements App Store se remboursent chez Apple.
    static let remboursement = URL(string: "https://reportaproblem.apple.com")!
    /// Page de l'App Store où se saisit un code d'offre de Kiwio : le repli
    /// quand la feuille Apple de l'app n'a ouvert aucun accès.
    static let codePromoAppStore = URL(string: "https://apps.apple.com/redeem?ctx=offercodes&id=6775217627")!
}

// MARK: - Grammaire d'une ligne (pastille carrée, libellé, filet)

/// Les cotes d'une ligne de réglage, lues sur la maquette.
enum ReglageMetrique {
    /// Pastille d'icône : 30 × 30, rayon 8.
    static let pastille: CGFloat = 30
    static let rayonPastille: CGFloat = 8
    /// Hauteur minimale d'une ligne.
    static let hauteurLigne: CGFloat = 50
    /// Début du libellé d'une ligne à mascotte : 16 + 44 + 12.
    static let retraitMascotte: CGFloat = 72
}

/// La pastille d'icône d'une ligne : un carré arrondi translucide, l'icône de
/// 17 pt. Neutre par défaut ; une teinte n'y entre que pour porter un sens.
struct ReglagePastille: View {
    let symbole: String
    var fond: Color = Verre.remplissage
    var encre: Color = Verre.iconeNeutre

    var body: some View {
        Image(systemName: symbole)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(encre)
            .frame(width: ReglageMetrique.pastille, height: ReglageMetrique.pastille)
            .background(
                RoundedRectangle(cornerRadius: ReglageMetrique.rayonPastille, style: .continuous)
                    .fill(fond)
            )
            .accessibilityHidden(true)
    }
}

/// Le filet de 0,5 pt d'une ligne. Il se pose sous le LIBELLÉ : il part du
/// texte et s'arrête avant l'accessoire, jamais sous la pastille.
struct ReglageFilet: View {
    var body: some View {
        Rectangle()
            .fill(Color.dsSeparateur)
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Habille un champ de saisie des Réglages en verre clair : la même plaque
    /// que les champs de connexion (rayon d'une tuile). La hauteur est un
    /// plancher : en grande taille de texte, le champ grandit.
    func reglageChampVerre() -> some View {
        padding(.horizontal, DS.paddingCarte)
            .frame(minHeight: ReglageMetrique.hauteurLigne)
            .verreClair(RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
    }
}

// MARK: - Ligne de réglage (pastille à trois sens + libellé)

/// La ligne de la page : une pastille carrée de 30 pt, le libellé, un
/// sous-titre ou une valeur, un accessoire. La couleur de la pastille porte un
/// SENS, jamais une décoration. `grande` met le libellé en avant (17 / 600).
struct ReglageLigne<Accessoire: View>: View {
    enum Sens { case neutre, actif, destructif }

    /// `nil` : pas de pastille, mais son emplacement reste réservé pour que le
    /// libellé s'aligne sur ceux du dessus.
    let symbole: String?
    var sens: Sens = .neutre
    let titre: String
    var sousTitre: String? = nil
    var valeur: String? = nil
    var grande = false
    /// Filet sous le libellé : vrai pour toute ligne suivie d'une autre dans
    /// la même carte.
    var filet = false
    @ViewBuilder var accessoire: () -> Accessoire

    /// Aux tailles d'accessibilité, la valeur passe sous le libellé : à côté,
    /// prioritaire, elle réduisait « Mes objectifs » à une lettre par ligne
    /// (captures AX3 du 9 oct. 2026).
    @Environment(\.dynamicTypeSize) private var tailleTexte

    private var fond: Color {
        switch sens {
        case .neutre: return Verre.remplissage
        case .actif: return Color.teinteKiwi.opacity(0.14)
        case .destructif: return Color.dsACombler.opacity(0.12)
        }
    }

    private var encre: Color {
        switch sens {
        case .neutre: return Verre.iconeNeutre
        case .actif: return Color.teinteKiwiTexte
        case .destructif: return Color.dsACombler
        }
    }

    private var libelles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre)
                .font(grande ? Font.dsHeadline : Font.dsCorps)
                .tracking(DSTracking.corps)
                .foregroundStyle(sens == .destructif ? Color.dsAComblerTexte : Color.dsTexte)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let sousTitre {
                Text(sousTitre)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                if let symbole {
                    ReglagePastille(symbole: symbole, fond: fond, encre: encre)
                }
            }
            .frame(width: ReglageMetrique.pastille, height: ReglageMetrique.pastille)
            .accessibilityHidden(true)

            Group {
                if tailleTexte.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        libelles
                        if let valeur {
                            Text(valeur)
                                .font(.dsValeurLigne)
                                .tracking(DSTracking.sousTitre)
                                .foregroundStyle(Color.dsSecondaire)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        libelles
                        Spacer(minLength: 8)
                        if let valeur {
                            Text(valeur)
                                .font(.dsValeurLigne)
                                .tracking(DSTracking.sousTitre)
                                .foregroundStyle(Color.dsSecondaire)
                                .layoutPriority(1)
                        }
                    }
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: ReglageMetrique.hauteurLigne, alignment: .leading)
            .overlay(alignment: .bottom) {
                if filet { ReglageFilet() }
            }

            accessoire()
        }
        .padding(.horizontal, DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension ReglageLigne where Accessoire == DSChevron {
    /// Ligne navigante : chevron tertiaire à droite.
    init(symbole: String?,
         sens: Sens = .neutre,
         titre: String,
         sousTitre: String? = nil,
         valeur: String? = nil,
         grande: Bool = false,
         filet: Bool = false) {
        self.init(symbole: symbole, sens: sens, titre: titre, sousTitre: sousTitre,
                  valeur: valeur, grande: grande, filet: filet) {
            DSChevron()
        }
    }
}

/// L'identité en tête des Réglages : avatar de 64 pt sur fond d'accent pâle,
/// prénom en titre, e-mail. Toute la carte se
/// touche ; le chevron dit qu'elle mène à la page du compte.
struct CarteIdentite: View {
    let prenom: String
    let email: String?
    let avatarKey: String?
    private let tailleAvatar: CGFloat = 64

    private var initiales: String {
        let lettres = prenom.split(separator: " ").prefix(2)
            .compactMap { $0.first }.map { String($0).uppercased() }
        return lettres.isEmpty ? "?" : lettres.joined()
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(Color.dsAccentPale)
                if let avatarKey, let variant = AvatarVariant(key: avatarKey) {
                    Image(variant.imageName)
                        .resizable()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    Text(initiales)
                        .font(.system(size: tailleAvatar * 0.36, weight: .semibold))
                        .foregroundStyle(Color.dsAccent)
                }
            }
            .frame(width: tailleAvatar, height: tailleAvatar)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(prenom)
                    .font(.dsSection)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(2)
                if let email, !email.isEmpty {
                    Text(email)
                        .font(.dsLegende)
                        .tracking(DSTracking.legende)
                        .foregroundStyle(Color.dsSecondaire)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            DSChevron()
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(email.map { "Mon compte, \(prenom), \($0)" } ?? "Mon compte, \(prenom)")
    }
}

/// La première ligne du compte : l'avatar (ou les initiales), le prénom, l'e-mail.
struct LigneIdentite: View {
    let prenom: String
    let email: String?
    let avatarKey: String?
    var taille: CGFloat = 40
    var chevron = true
    /// Filet sous le prénom et l'e-mail (même règle que `ReglageLigne`).
    var filet = false

    private var initiales: String {
        let mots = prenom.split(separator: " ").prefix(2)
        let lettres = mots.compactMap { $0.first }.map { String($0).uppercased() }
        return lettres.isEmpty ? "?" : lettres.joined()
    }

    /// L'avatar garde 11 pt d'air au-dessus et au-dessous, quelle que soit sa taille.
    private var hauteurMinimale: CGFloat {
        max(ReglageMetrique.hauteurLigne, taille + 22)
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Verre.remplissage)
                if let avatarKey, let variant = AvatarVariant(key: avatarKey) {
                    Image(variant.imageName)
                        .resizable()
                        .scaledToFill()
                        .clipShape(Circle())
                } else {
                    Text(initiales)
                        .font(.system(size: taille * 0.38, weight: .semibold))
                        .foregroundStyle(Verre.iconeNeutre)
                }
            }
            .frame(width: taille, height: taille)
            .accessibilityHidden(true)

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(prenom)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)
                    if let email, !email.isEmpty {
                        Text(email)
                            .font(.dsLegende)
                            .tracking(DSTracking.legende)
                            .foregroundStyle(Color.dsSecondaire)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: hauteurMinimale, alignment: .leading)
            .overlay(alignment: .bottom) {
                if filet { ReglageFilet() }
            }

            if chevron { DSChevron() }
        }
        .padding(.horizontal, DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(email.map { "Mon compte, \(prenom), \($0)" } ?? "Mon compte, \(prenom)")
    }
}

// MARK: - Bloc Premium (une ligne de verre, la mascotte, le prix dessous)

/// L'en-tête de la carte Premium : la mascotte de 44 pt, immobile, le titre
/// (17 / 600), une sous-ligne de 13 dans la teinte kiwi foncée, et le chevron
/// vert quand la carte se touche.
struct CartePremiumEntete: View {
    let titre: String
    let sousLigne: String
    var chevron = true

    var body: some View {
        HStack(spacing: 12) {
            KiwiMascotte()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(titre)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sousLigne)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.teinteKiwiTexte)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if chevron { DSChevron(couleur: .teinteKiwi) }
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// La porte vers Premium, pour qui ne paie pas : une seule ligne de verre, qui
/// ouvre la feuille Premium. L'argumentaire vit désormais dans cette feuille ;
/// ici, il reste ce qui engage : l'essai lu chez Apple, et le prix dessous.
struct BlocPremiumReglages: View {
    /// « 7 jours », lu chez Apple ; `nil` = pays ou formule sans essai.
    let essai: String?
    let titreBouton: String
    let prix: PremiumOffre.LignePrix
    /// Nombre d'apports prioritaires du bilan, pour parler des SIENS.
    let nombreApports: Int?
    /// L'espace partagé avec la feuille Premium : elle grandit depuis la carte
    /// (`premiumOrigine` ici, `premiumDepuis` sur le contenu de la feuille).
    let origine: Namespace.ID
    let action: () -> Void

    private var lignePlan: String {
        guard let nombreApports, nombreApports > 1 else { return "Le plan complet pour tes apports" }
        return "Le plan complet pour tes \(nombreApports) apports prioritaires"
    }

    /// L'essai quand Apple en propose un ; sinon la promesse, jamais un essai
    /// inventé.
    private var sousLigne: String {
        if let essai { return "\(essai) \(essai.hasPrefix("1 ") ? "offert" : "offerts")" }
        return lignePlan
    }

    var body: some View {
        VStack(spacing: 8) {
            Button(action: action) {
                CartePremiumEntete(titre: "Kiwio Premium", sousLigne: sousLigne)
                    .dsCard()
                    .contentShape(RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous))
            }
            .buttonStyle(.dsPress)
            // Le libellé d'action reste celui de l'ancien bouton (« Essayer
            // 7 jours gratuits ») : c'est lui que VoiceOver annonce.
            .accessibilityLabel(titreBouton)
            .accessibilityHint("Ouvre l'offre Kiwio Premium.")
            .premiumOrigine("premium", dans: origine)

            LignePrixPremium(prix: prix)
        }
    }
}

/// La ligne de prix, sous le bouton. Jamais un montant écrit en dur : tout
/// vient de l'App Store au moment de l'affichage. Tant que rien n'est chargé,
/// un trait gris tient la place du prix — le bouton, lui, reste actif : la
/// feuille Apple affichera le vrai prix de toute façon.
struct LignePrixPremium: View {
    let prix: PremiumOffre.LignePrix

    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch prix {
            case .enAttente:
                HStack(spacing: 6) {
                    Text("puis")
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Verre.remplissage)
                        .frame(width: 96, height: 12)
                        .opacity(pulse ? 0.45 : 1)
                        .accessibilityHidden(true)
                    Text("· annulable à tout moment")
                }
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Prix en cours de chargement. Annulable à tout moment.")
            case .chargee(let avecEssai, let montants):
                Text((avecEssai ? "puis " : "") + montants.joined(separator: " · ou ") + " · annulable à tout moment")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.dsLegende.monospacedDigit())
        .foregroundStyle(Color.dsSecondaire)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 18)
    }
}

// MARK: - Formules : essai, titre du bouton, ligne de prix (depuis StoreKit, jamais codés en dur)

/// Lit l'offre réelle (RevenueCat ou repli StoreKit) pour écrire le bouton et
/// la mention de la carte Premium. On ne promet jamais un essai ou un prix qui
/// n'existe pas côté App Store : sans formule chargée, on reste générique.
enum PremiumOffre {
    private static func options(offerings: Offerings?, produits: [StoreProduct]) -> [PlanOption] {
        var options = (offerings?.current?.availablePackages ?? [])
            .map { PlanOption(product: $0.storeProduct, package: $0) }
        let known = Set(options.map(\.id))
        options += produits
            .filter { !known.contains($0.productIdentifier) }
            .map { PlanOption(product: $0, package: nil) }
        return options
    }

    /// La formule mise en avant : l'annuelle (celle qui porte l'essai), sinon
    /// la première disponible.
    private static func formule(offerings: Offerings?, produits: [StoreProduct]) -> PlanOption? {
        let all = options(offerings: offerings, produits: produits)
        return all.first { $0.periodUnit == .year } ?? all.first
    }

    /// « 7 jours » / « 1 mois », lu depuis l'offre d'introduction StoreKit,
    /// et SEULEMENT si Apple dit que la personne y a encore droit (App Store
    /// 3.1.2) : quelqu'un qui a déjà eu son essai voit le prix, pas l'essai.
    static func essai(_ plan: PlanOption?) -> String? {
        OffrePremium.essaiGratuit(SubscriptionService.essaiGratuit(de: plan?.product))
    }

    /// L'essai de la formule mise en avant (« 7 jours »), ou `nil` : pays ou
    /// formule sans essai — le badge « offerts » disparaît alors.
    static func essaiPropose(offerings: Offerings?, produits: [StoreProduct]) -> String? {
        essai(formule(offerings: offerings, produits: produits))
    }

    /// Ce que dit la ligne sous le bouton d'achat.
    enum LignePrix: Equatable {
        /// L'App Store n'a pas encore répondu : un trait gris tient la place.
        case enAttente
        /// Les montants tels qu'Apple les formate (pays, devise, promotion).
        case chargee(avecEssai: Bool, montants: [String])
    }

    /// « 30,00 €/an · ou 0,99 €/sem. » — l'annuel et l'hebdomadaire quand ils
    /// existent, sinon le mensuel, sinon la première formule. Jamais un
    /// montant écrit en dur (règle posée après un refus d'App Review).
    static func lignePrix(offerings: Offerings?, produits: [StoreProduct]) -> LignePrix {
        let toutes = options(offerings: offerings, produits: produits)
        guard !toutes.isEmpty else { return .enAttente }

        // La formule se choisit par un prédicat : nommer le type de la période
        // est ambigu dans ce fichier (StoreKit et RevenueCat en ont un chacun).
        func montant(_ estLaBonne: (PlanOption) -> Bool, _ suffixe: String) -> String? {
            toutes.first(where: estLaBonne).map { "\($0.localizedPriceString)/\(suffixe)" }
        }
        var montants = [montant({ $0.periodUnit == .year }, "an"),
                        montant({ $0.periodUnit == .week }, "sem.")].compactMap { $0 }
        if montants.isEmpty, let mensuel = montant({ $0.periodUnit == .month }, "mois") { montants = [mensuel] }
        if montants.isEmpty, let premiere = toutes.first { montants = [premiere.localizedPriceString] }

        let avecEssai = essai(formule(offerings: offerings, produits: produits)) != nil
        return .chargee(avecEssai: avecEssai, montants: montants)
    }

    /// « Essayer 7 jours gratuits », ou « Découvrir Kiwio Premium » sans essai.
    static func titreEssai(offerings: Offerings?, produits: [StoreProduct]) -> String {
        if let essai = essai(formule(offerings: offerings, produits: produits)) {
            return "Essayer \(TexteAchat.gratuit(essai))"
        }
        return "Découvrir Kiwio Premium"
    }
}

// MARK: - Ligne « Notifications »

/// Le seul endroit d'où l'on coupe les rappels depuis l'app — rôle que portait
/// l'interrupteur du mode Zen avant de quitter cet écran. L'interrupteur dit
/// l'état RÉEL : allumé seulement si iOS autorise ET si la personne les veut.
///
/// • jamais demandé → l'allumer pose la question à iOS ;
/// • refusé dans iOS → l'app ne peut plus reposer la question : on ouvre les
///   réglages de l'iPhone, l'interrupteur reste éteint ;
/// • ancien mode Zen encore actif → l'allumer le lève (il coupait les rappels).
private struct LigneNotifications: View {
    @ObservedObject private var gamification = GamificationService.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var statut: UNAuthorizationStatus = .notDetermined
    @State private var voulus = RappelsPersonnalises.actifs

    private var autorise: Bool {
        statut == .authorized || statut == .provisional || statut == .ephemeral
    }

    private var allume: Bool { autorise && voulus && !gamification.isZenMode }

    private var sousTitre: String {
        if statut == .denied { return "Désactivées dans les réglages de l'iPhone" }
        return allume ? "Dans la journée, avec tes chiffres du jour" : "Coupées, rappel de prise compris"
    }

    var body: some View {
        Toggle(isOn: Binding(
            get: { allume },
            set: { nouveau in Task { await basculer(nouveau) } }
        )) {
            HStack(spacing: 12) {
                ReglagePastille(symbole: "bell")

                VStack(alignment: .leading, spacing: 2) {
                    Text("Notifications")
                        .font(.dsCorps)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(sousTitre)
                        .font(.dsLegende)
                        .tracking(DSTracking.legende)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: ReglageMetrique.hauteurLigne, alignment: .leading)
                // Le filet court sous le libellé et s'arrête avant
                // l'interrupteur, comme sous une ligne à chevron.
                .overlay(alignment: .bottom) { ReglageFilet() }
            }
        }
        .toggleStyle(InterrupteurVerreStyle())
        .padding(.horizontal, DS.paddingCarte)
        .task { await relire() }
        // Retour des réglages de l'iPhone : l'état a pu changer.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await relire() } }
        }
    }

    private func relire() async {
        statut = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        voulus = RappelsPersonnalises.actifs
    }

    private func basculer(_ allumer: Bool) async {
        HapticService.shared.selection()
        guard allumer else {
            // Couper efface aussi l'heure du rappel de prise : on la garde de
            // côté pour la rendre au rallumage.
            await RappelRituel.shared.actualiser()
            HeureRituelGardee.garder(RappelRituel.shared.programme)
            RappelsPersonnalises.actifs = false
            voulus = false
            await RappelsPersonnalises.replanifier()
            return
        }

        if statut == .notDetermined {
            _ = await PushNotificationService.shared.requestAuthorizationIfNeeded()
            await relire()
        }
        guard autorise else {
            // Refusé dans iOS : seul l'utilisateur peut rouvrir la porte.
            if statut == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                _ = await UIApplication.shared.open(url)
            }
            return
        }

        if gamification.isZenMode { gamification.toggleZenMode() }
        RappelsPersonnalises.actifs = true
        voulus = true
        await RappelsPersonnalises.replanifier()
        if let heure = HeureRituelGardee.reprendre() {
            _ = await RappelRituel.shared.enregistrer(heure)
        }
    }
}

/// L'heure du rappel de prise, le temps que les notifications sont coupées.
/// Préfixe `healthmap_` : elle part avec le compte à la déconnexion.
enum HeureRituelGardee {
    static let cle = "healthmap_rituel_heure_coupee"

    static func garder(_ heure: HeureRituel?, dans defaults: UserDefaults = .standard) {
        guard let heure else { return }
        defaults.set([heure.heure, heure.minute], forKey: cle)
    }

    /// Rend l'heure gardée, une seule fois.
    static func reprendre(dans defaults: UserDefaults = .standard) -> Date? {
        guard let valeurs = defaults.array(forKey: cle) as? [Int], valeurs.count == 2 else { return nil }
        defaults.removeObject(forKey: cle)
        return Calendar.current.date(bySettingHour: valeurs[0], minute: valeurs[1], second: 0, of: Date())
    }
}

// MARK: - Interrupteur de la maquette (51 × 31)

/// L'interrupteur dessiné par la maquette, le même sur toutes les versions
/// d'iOS (celui d'iOS 26 est plus large et n'a plus ce dessin) : piste de
/// 51 × 31, verte allumée, grise éteinte ; pastille blanche de 27 à 2 pt du
/// bord. Toute la ligne se touche, comme sur la maquette. VoiceOver lit
/// un interrupteur, avec son état.
private struct InterrupteurVerreStyle: ToggleStyle {
    // `ToggleStyleConfiguration` en toutes lettres : ce fichier importe
    // RevenueCat, qui a aussi un type `Configuration`.
    func makeBody(configuration: ToggleStyleConfiguration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            InterrupteurVerre(allume: configuration.isOn)
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        // VoiceOver lit un interrupteur, avec son état, et le bascule.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "Activé" : "Désactivé")
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

/// Le dessin seul : la pastille file sur un ressort qui dépasse un peu
/// (`kiwiRebond`), la piste change de couleur en 0,25 s. Sous « Réduire les
/// animations », tout change d'un coup.
private struct InterrupteurVerre: View {
    let allume: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Capsule(style: .continuous)
                .fill(allume
                      ? Color.dsAccent
                      : Color.dsTrait)
                .animation(reduceMotion ? nil : Animation.kiwiSoft, value: allume)
            Circle()
                .fill(Color.dsCarte)
                .frame(width: 27, height: 27)
                .shadow(color: Verre.encreOmbre.opacity(0.28), radius: 4, x: 0, y: 3)
                .offset(x: allume ? 10 : -10)
                .animation(reduceMotion ? nil : Animation.kiwiRebond, value: allume)
        }
        .frame(width: 51, height: 31)
        .accessibilityHidden(true)
    }
}
