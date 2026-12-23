import SwiftUI

struct RappelRituelSheet: View {
    @ObservedObject private var rappel = RappelRituel.shared
    @Environment(\.dismiss) private var fermer
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var taille
    @Environment(\.colorScheme) private var mode
    @Environment(\.openURL) private var ouvrir
    @State private var choix = Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: Date()) ?? Date()
    @State private var initialise = false
    @State private var erreur = false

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
                    apercu
                        .padding(.top, DS.interCarte)
                        .kiwiEntrance()
                    horaire
                        .kiwiEntrance(1)
                    if erreur {
                        Text("Le rappel n’a pas pu être enregistré. Réessaie dans un instant.")
                            .foregroundStyle(Color.dsTexte)
                            .font(.dsSousTitre)
                            .accessibilityLabel("Échec de l’enregistrement du rappel. Réessaie dans un instant.")
                    }
                    actions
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
        .task(id: phase) {
            guard phase == .active else { return }
            await rappel.actualiser()
            guard !Task.isCancelled, !initialise else { return }
            if let heure = rappel.programme {
                choix = Calendar.current.date(bySettingHour: heure.heure, minute: heure.minute,
                                              second: 0, of: Date()) ?? choix
            }
            initialise = true
        }
    }

    private var apercu: some View {
        DSLigneOuColonne(espacement: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Mon rituel", systemImage: "clock")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(mode == .dark ? Color.teinteKiwiClair : Color.dsAccent)
                Text("Chaque jour")
                    .font(.dsSection)
                    .tracking(DSTracking.section)
                Text("Un rappel discret, sans nom de produit à l’écran.")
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
        .background {
            RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)
                .fill(LinearGradient(colors: [.clear, Color.teinteIode.opacity(0.20)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .dsCard()
    }

    private var horaire: some View {
        VStack(alignment: .leading, spacing: 8) {
            DSLigneOuColonne(espacement: 8) {
                Text("Heure du rappel")
                    .font(.dsHeadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DatePicker("Heure du rappel", selection: $choix, displayedComponents: .hourAndMinute)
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
            return "Tu recevras un rappel par jour pour ton rituel. L’autorisation concerne aussi les rappels du journal. " + RappelsPersonnalises.frequenceAnnoncee
        case .coupeDansKiwio:
            return "Les rappels sont coupés dans Kiwio. Active Notifications dans l’onglet Réglages avant de créer ton rappel."
        case .refuseParIOS:
            return "Autorise les notifications dans les réglages de l’iPhone, puis reviens ici."
        case .autorise:
            return "Une notification par jour sur cet iPhone, à l’heure locale. Tu peux la couper à tout moment."
        }
    }

    @ViewBuilder private var actions: some View {
        switch rappel.acces {
        case .refuseParIOS:
            bouton("Ouvrir les réglages", symbole: "gearshape") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { ouvrir(url) }
            }
        case .coupeDansKiwio:
            bouton("Réglages de Kiwio", symbole: "gearshape") {
                fermer()
                NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.profil.rawValue)
            }
        default:
            bouton(titreAction, symbole: "bell") { enregistrer() }
                .disabled(!initialise || rappel.acces == .lecture)
        }
        if rappel.programme != nil {
            Button {
                rappel.desactiver()
                HapticService.shared.selection()
                fermer()
            } label: {
                Text("Désactiver le rappel")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(mode == .dark ? Color.teinteKiwiClair : Color.dsAccent)
                    .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .disabled(rappel.enregistrement)
        }
    }

    private var titreAction: String {
        if rappel.enregistrement { return "Enregistrement…" }
        if rappel.acces == .aDemander { return "Autoriser les notifications" }
        return rappel.programme == nil ? "Activer le rappel" : "Enregistrer le rappel"
    }

    private func bouton(_ titre: String, symbole: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BoutonRituel(titre: titre, symbole: symbole)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.dsPress)
        .disabled(rappel.enregistrement)
    }

    private func enregistrer() {
        erreur = false
        Task {
            if await rappel.enregistrer(choix) {
                HapticService.shared.success()
                fermer()
            } else if rappel.acces == .autorise || rappel.acces == .aDemander {
                erreur = true
                HapticService.shared.error()
            }
        }
    }
}
