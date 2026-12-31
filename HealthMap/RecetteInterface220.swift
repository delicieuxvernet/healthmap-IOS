#if targetEnvironment(simulator)
import SwiftUI

struct RecetteInterface220: View {
    @State private var vocal = false
    @State private var guide = false
    @StateObject private var speech = SpeechCaptureService()
    @StateObject private var bilan = DashboardViewModel()

    var body: some View {
        VStack(spacing: 18) {
            DSLargeTitle(titre: "Compléments")
            DSSectionHeader(titre: "Selon ton bilan")
            SupplementsView().exempleB12.environmentObject(bilan)
            Text("Profil de démonstration").font(.dsLegende)
            Spacer()
            DSBarreEncre(titre: "Relecture") { vocal = true }
                .accessibilityIdentifier("essai.vocal")
            DSBarreEncre(titre: "Ajout rapide") { guide = true }
                .accessibilityIdentifier("essai.widget")
        }
        .padding(DS.marge)
        .background { DSPageBackground() }
        .sheet(isPresented: $vocal) {
            VoiceMealSheet(userId: "recette-locale-220",
                           depart: .transcription("250 g de pâtes à la tomate et 80 g de petits pois."),
                           speech: speech, onAdded: { _ in })
        }
        .sheet(isPresented: $guide) {
            PresentationAjoutRapide()
        }
    }
}
#endif
