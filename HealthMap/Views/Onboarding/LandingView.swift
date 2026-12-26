import SwiftUI

// MARK: - La porte d'entrée (personne n'est connecté)
/// Refonte 2.2.0 : le kiwi au milieu de ce qu'on mange, une question, deux
/// portes. La connexion s'ouvre en feuille, « C'est parti » pour créer un
/// compte, « J'ai déjà un compte » pour retrouver le sien.
///
/// Rien ne tourne en boucle sauf le kiwi (immobile sous « Réduire les
/// animations »), et la page défile au lieu de couper quand le texte est très
/// grand ou l'écran petit.
struct LandingView: View {
    @State private var visible = false

    /// Mode d'auth demandé, pilote la feuille (`nil` : pas de feuille).
    @State private var authMode: AuthView.Mode?

    var body: some View {
        ZStack {
            DSPageBackground()

            VStack(spacing: 0) {
                KiwiLockupBarre()
                    .frame(minHeight: DS.cibleTactile)
                    .padding(.top, 8)

                AccueilPage(
                    titre: "Et si ça venait\nde ton assiette\u{202F}?",
                    texte: "Fatigue, sommeil, digestion\u{202F}: vois ce que tes repas t'apportent, et quoi changer.",
                    hauteurImage: 0.46
                ) {
                    AccueilCouronne(visible: visible)
                }

                portes
            }
        }
        .onAppear { visible = true }
        .sheet(item: $authMode) { mode in
            AuthView(initialMode: mode)
                .healthMapFullSheet()
                .verreFeuille()
        }
    }

    private var portes: some View {
        VStack(spacing: 12) {
            DSCapsuleButton(titre: "C'est parti", hauteur: Verre.hauteurAction) {
                HapticService.shared.primary()
                authMode = .signUp
            }
            .accessibilityHint("Ouvre la création de compte.")

            // L'action secondaire : verre clair, libellé à l'encre.
            Button {
                HapticService.shared.tap()
                authMode = .signIn
            } label: {
                Text("J'ai déjà un compte")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Verre.hauteurAction)
                    .verreClair()
                    .contentShape(Capsule())
            }
            .buttonStyle(.dsPress)
            .accessibilityHint("Ouvre la connexion avec un compte existant.")

            Text("Gratuit. Tes données restent privées.")
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, DS.marge)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

#Preview {
    LandingView()
        .environmentObject(AuthViewModel())
}
