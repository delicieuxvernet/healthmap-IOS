import SwiftUI
import WidgetKit

@MainActor
enum DecouverteWidgets {
    static let ajout = Notification.Name("kiwio.repasEnregistre.widgets")
    static func cle(_ compte: String) -> String { "kiwio.widget.ajout.2.2.\(compte)" }

    static func repasEnregistre(pour compte: String) {
        guard !compte.isEmpty, compte == AuthService.shared.cachedCurrentUserIdString,
              !UserDefaults.standard.bool(forKey: cle(compte)) else { return }
        NotificationCenter.default.post(name: ajout, object: compte)
    }

    /// En cas de doute, l'invitation reste fermée. Aucun accès au démarrage.
    static func absent() async -> Bool {
        await withCheckedContinuation { suite in
            WidgetCenter.shared.getCurrentConfigurations { resultat in
                guard case .success(let actifs) = resultat else {
                    suite.resume(returning: false)
                    return
                }
                suite.resume(returning: !actifs.contains { $0.kind == "fr.healthmap.app.widgets.ajout" })
            }
        }
    }
}

struct InvitationWidgets: ViewModifier {
    @ObservedObject var file: FileDesSurcouches
    let ecran: EcranCourant
    let sortie: () -> Void
    @State private var compte: String?

    private var eligible: String? {
        guard let compte, ecran.auPremierPlan, ecran.accepte(.decouverteWidgets),
              file.active == nil || file.active?.nature == .bandeau else { return nil }
        return compte
    }

    func body(content: Content) -> some View {
        let candidat = eligible
        return content
            .onReceive(NotificationCenter.default.publisher(for: DecouverteWidgets.ajout)) { notification in
                guard !ecran.captures, let id = notification.object as? String else { return }
                compte = id
            }
            .task(id: candidat) {
                guard let candidat else { return }
                // Le reçu et les autres présentations passent avant cette invitation.
                // La tâche disparaît dès qu'une saisie ou une feuille reprend la main.
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard candidat == AuthService.shared.cachedCurrentUserIdString,
                      !UserDefaults.standard.bool(forKey: DecouverteWidgets.cle(candidat)) else {
                    compte = nil
                    return
                }
                let absent = await DecouverteWidgets.absent()
                guard !Task.isCancelled, compte == candidat,
                      candidat == AuthService.shared.cachedCurrentUserIdString,
                      file.estLibre(pour: .decouverteWidgets) else { return }
                guard absent else { compte = nil; return }
                file.demander(.decouverteWidgets)
            }
            .sheet(isPresented: file.presence(.decouverteWidgets), onDismiss: {
                compte = nil
                sortie()
            }) {
                PresentationAjoutRapide()
                    .onAppear {
                        file.modaleApparue(.decouverteWidgets)
                        guard let compte, compte == AuthService.shared.cachedCurrentUserIdString else {
                            file.refermer(.decouverteWidgets)
                            return
                        }
                        UserDefaults.standard.set(true, forKey: DecouverteWidgets.cle(compte))
                    }
            }
    }
}

struct PresentationAjoutRapide: View {
    @Environment(\.dismiss) private var fermer
    @State private var guide = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.paddingCarte) {
                    HStack {
                        Text("Nouveau dans Kiwio")
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                        Spacer()
                        DSCloseButton { fermer() }
                    }
                    Text("Un toucher pour dicter ton repas.")
                        .dsPolice(30, .bold)
                        .foregroundStyle(Color.dsTexte)
                        .accessibilityAddTraits(.isHeader)
                    Text("Le widget Ajout rapide ouvre le micro depuis ton écran d’accueil.")
                        .font(.dsCorps)
                        .foregroundStyle(Color.dsTexte)
                    VueAjoutMoyenne(etat: .exemple, maintenant: Date())
                        .padding(14)
                        .frame(maxWidth: .infinity)
                        .frame(height: 168)
                        .background(FondVerreW())
                        .background(LinearGradient(colors: [.dsAccentVif, .dsEncre], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .clipShape(RoundedRectangle(cornerRadius: DS.rayonCarte))
                        .containerShape(RoundedRectangle(cornerRadius: DS.rayonCarte))
                        .environment(\.colorScheme, .dark)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    Text("Tu retrouveras ce guide dans Réglages, puis Widgets.")
                        .font(.dsSousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .padding(DS.marge)
                .containerRelativeFrame(.horizontal)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 4) {
                    DSBarreEncre(titre: "Comment l’ajouter ?") { guide = true }
                    Button { fermer() } label: {
                        Text("Plus tard").font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                            .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                }
                .padding(.horizontal, DS.marge)
                .background(Color.dsFond)
            }
            .background(Color.dsFond)
            .navigationDestination(isPresented: $guide) {
                WidgetsReglagesView(ajoutPrioritaire: true)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Fermer") { fermer() }
                        }
                    }
            }
        }
        .presentationDetents([.height(580), .large])
        .presentationDragIndicator(.visible)
    }
}
