import SwiftUI

// MARK: - La présentation : trois écrans, trois promesses
/// Refonte 2.2.0. La page de garde a disparu : elle disait la même chose que
/// `LandingView`, juste après. Restent trois écrans qui montrent chacun un
/// geste de l'app, avec une image, un titre et une phrase. « Passer » reste
/// visible jusqu'au bout.
struct OnboardingView: View {
    @Binding var hasSeenOnboarding: Bool
    @State private var pageCourante = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Page: Identifiable {
        let id: Int
        let genre: AccueilVignette.Genre
        let titre: String
        let texte: String
        let bouton: String
    }

    private static let pages = [
        Page(id: 0, genre: .bilan, titre: "Ton assiette,\nen clair",
             texte: "Dis-nous ce que tu manges d'habitude. Kiwio te montre ce que ça t'apporte.",
             bouton: "C'est parti"),
        Page(id: 1, genre: .repas, titre: "Raconte,\nc'est noté",
             texte: "Une phrase ou une photo suffit pour noter un repas.",
             bouton: "Continuer"),
        Page(id: 2, genre: .plan, titre: "Un plan\nqui te ressemble",
             texte: "Des gestes simples, avec des aliments que tu connais, à ton rythme.",
             bouton: "Commencer"),
    ]

    private var derniere: Bool { pageCourante == Self.pages.count - 1 }

    var body: some View {
        ZStack {
            DSPageBackground()

            VStack(spacing: 0) {
                barre

                TabView(selection: $pageCourante) {
                    ForEach(Self.pages) { page in
                        AccueilPage(titre: page.titre, texte: page.texte) {
                            AccueilVignette(genre: page.genre, visible: pageCourante == page.id)
                        }
                        .tag(page.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                reperes
                    .padding(.vertical, 16)

                DSCapsuleButton(titre: Self.pages[pageCourante].bouton, hauteur: Verre.hauteurAction) {
                    avancer()
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, 24)
            }
        }
    }

    private var barre: some View {
        HStack {
            KiwiLockupBarre()
            Spacer(minLength: 0)
            Button {
                HapticService.shared.tap()
                hasSeenOnboarding = true
            } label: {
                Text("Passer")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    .frame(minWidth: DS.cibleTactile, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityHint("Va directement à la connexion.")
        }
        .padding(.horizontal, DS.marge)
        .padding(.top, 8)
    }

    /// Où on en est : la pastille de la page courante s'allonge.
    private var reperes: some View {
        HStack(spacing: 8) {
            ForEach(Self.pages) { page in
                Capsule()
                    .fill(page.id == pageCourante ? Color.dsAccentVif : Color.dsTrait)
                    .frame(width: page.id == pageCourante ? 24 : 8, height: 8)
            }
        }
        .animation(reduceMotion ? nil : Animation.kiwiVif, value: pageCourante)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(pageCourante + 1) sur \(Self.pages.count)")
    }

    private func avancer() {
        guard !derniere else {
            HapticService.shared.primary()
            hasSeenOnboarding = true
            return
        }
        HapticService.shared.tap()
        withAnimation(reduceMotion ? nil : Animation.kiwiGlisse) { pageCourante += 1 }
    }
}

#Preview {
    OnboardingView(hasSeenOnboarding: .constant(false))
}
