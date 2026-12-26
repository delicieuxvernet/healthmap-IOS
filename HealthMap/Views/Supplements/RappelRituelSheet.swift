import SwiftUI

// MARK: - L'heure du rappel
//
// Trois morceaux : la feuille (« Me le rappeler », et Réglages), l'aperçu, et le
// réglage lui-même. La création du rituel réutilise les deux derniers à sa
// deuxième étape : une seule façon de poser une heure dans toute l'app.

struct RappelRituelSheet: View {
    @ObservedObject private var rappel = RappelRituel.shared
    @Environment(\.dismiss) private var fermer
    @Environment(\.dynamicTypeSize) private var taille

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Mon rappel")
                    .font(.dsSection)
                    .tracking(DSTracking.section)
                    .foregroundStyle(Color.dsTexte)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                DSCloseButton { fermer() }
                    .disabled(rappel.enregistrement)
            }
            .padding(.horizontal, DS.marge)
            .padding(.vertical, DS.interCarte)

            ScrollView {
                VStack(alignment: .leading, spacing: DS.interCarte) {
                    ApercuRappelRituel()
                        .padding(.top, DS.interCarte)
                        .kiwiEntrance()
                    ReglageRappelRituel { fermer() }
                        .kiwiEntrance(1)
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents(taille.isAccessibilitySize ? [.large] : [.height(540), .large])
        .presentationDragIndicator(.visible)
        .verreFeuille()
        .interactiveDismissDisabled(rappel.enregistrement)
    }
}

/// Ce que la notification dira, et ce qu'elle ne dira pas.
struct ApercuRappelRituel: View {
    @Environment(\.dynamicTypeSize) private var taille

    var body: some View {
        DSLigneOuColonne(espacement: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Mon rituel", systemImage: "clock")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                Text("Chaque jour")
                    .font(.dsSection)
                    .tracking(DSTracking.section)
                Text("Un rappel discret, sans nom de produit à l'écran.")
                    .font(.dsSousTitre)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.dsTexte)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !taille.isAccessibilitySize {
                RituelIllustration(nom: "RituelCapsules", cote: 112)
                    .offset(x: 8, y: -16)
            }
        }
        .padding(DS.paddingCarte)
        .verreCarte(teinte: Color.teinteIode.opacity(0.20))
    }
}

/// L'heure, l'état des notifications, et l'enregistrement.
struct ReglageRappelRituel: View {
    /// Appelé quand le réglage est fini (heure posée, rappel retiré, ou départ
    /// vers Réglages) : la feuille se ferme.
    let surFin: () -> Void

    @ObservedObject private var rappel = RappelRituel.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var ouvrir
    @State private var heure = Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: Date()) ?? Date()
    @State private var initialise = false
    @State private var erreur = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.interCarte) {
            horaire
            if erreur {
                Text("Le rappel n'a pas pu être enregistré. Réessaie dans un instant.")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await rappel.actualiser()
            guard !Task.isCancelled, !initialise else { return }
            if let programme = rappel.programme {
                heure = Calendar.current.date(bySettingHour: programme.heure, minute: programme.minute,
                                              second: 0, of: Date()) ?? heure
            }
            initialise = true
        }
    }

    private var horaire: some View {
        VStack(alignment: .leading, spacing: 8) {
            DSLigneOuColonne(espacement: 8) {
                Text("Heure du rappel")
                    .font(.dsHeadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DatePicker("Heure du rappel", selection: $heure, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .accessibilityLabel("Heure du rappel")
                    .frame(minHeight: DS.cibleTactile)
                    .disabled(!initialise || rappel.enregistrement)
            }
            .foregroundStyle(Color.dsTexte)
            Text(precision)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }

    private var precision: String {
        switch rappel.acces {
        case .lecture: return "Vérification des notifications…"
        case .aDemander:
            return "Tu recevras un rappel par jour pour ton rituel. L'autorisation concerne aussi les rappels du journal. " + RappelsPersonnalises.frequenceAnnoncee
        case .coupeDansKiwio:
            return "Les rappels sont coupés dans Kiwio. Active Notifications dans l'onglet Réglages avant de créer ton rappel."
        case .refuseParIOS:
            return "Autorise les notifications dans les réglages de l'iPhone, puis reviens ici."
        case .autorise:
            return "Une notification par jour sur cet iPhone, à l'heure locale. Tu peux la couper à tout moment."
        }
    }

    @ViewBuilder private var actions: some View {
        switch rappel.acces {
        case .refuseParIOS:
            action("Ouvrir les réglages") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { ouvrir(url) }
            }
        case .coupeDansKiwio:
            action("Réglages de Kiwio") {
                surFin()
                NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.profil.rawValue)
            }
        default:
            action(titreAction) { enregistrer() }
                .disabled(!initialise || rappel.acces == .lecture)
        }
        if rappel.programme != nil {
            Button {
                rappel.desactiver()
                HapticService.shared.selection()
                surFin()
            } label: {
                Text("Désactiver le rappel")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .disabled(rappel.enregistrement)
        }
    }

    private var titreAction: String {
        if rappel.acces == .aDemander { return "Autoriser les notifications" }
        return rappel.programme == nil ? "Activer le rappel" : "Enregistrer le rappel"
    }

    private func action(_ titre: String, faire: @escaping () -> Void) -> some View {
        DSCapsuleButton(titre: titre, chargement: rappel.enregistrement, hauteur: Verre.hauteurAction, action: faire)
    }

    private func enregistrer() {
        erreur = false
        Task {
            if await rappel.enregistrer(heure) {
                HapticService.shared.success()
                surFin()
            } else if rappel.acces == .autorise || rappel.acces == .aDemander {
                erreur = true
                HapticService.shared.error()
            }
        }
    }
}
