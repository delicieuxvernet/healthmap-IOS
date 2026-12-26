import SwiftUI

// MARK: - L'envoi des réponses

/// Les réponses partent, puis la suite se prépare. Sur une connexion lente,
/// l'écran le dit et laisse sortir : l'envoi continue, les réponses restent
/// sur le téléphone, et le bilan s'affiche quand il arrive.
struct BilanEnvoiView: View {
    /// Les réponses sont arrivées ; on prépare ce qui suit.
    let enregistre: Bool
    let plusTard: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lent = false

    private var titre: String { enregistre ? "Ton résultat arrive" : "Je garde tes réponses" }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            KiwiLoader(size: 72)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(titre)
                    .font(.dsGrandTitre)
                    .tracking(DSTracking.grandTitre)
                    .foregroundStyle(Color.dsTexte)
                    .contentTransition(.opacity)
                if lent && !enregistre {
                    Text("La connexion est lente. Rien n'est perdu : tes réponses sont aussi gardées sur ton téléphone.")
                        .font(.dsCorps)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if lent && !enregistre {
                Button(action: plusTard) {
                    Text("Continuer plus tard")
                        .font(.dsHeadline)
                        .foregroundStyle(Color.dsAccent)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
                .accessibilityHint("Ferme le questionnaire. L'envoi continue.")
                .transition(.opacity)
            }
        }
        .padding(DS.marge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: lent)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: enregistre)
        .task {
            // Une attente normale tient en deux secondes : à huit, on le dit.
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            lent = true
        }
    }
}

// MARK: - L'écran est posé

private struct BilanEcranPoseKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Faux pendant que l'écran du questionnaire glisse vers sa place.
    var bilanEcranPose: Bool {
        get { self[BilanEcranPoseKey.self] }
        set { self[BilanEcranPoseKey.self] = newValue }
    }
}

#Preview {
    ZStack {
        VerreFond()
        BilanEnvoiView(enregistre: false, plusTard: {})
    }
}
