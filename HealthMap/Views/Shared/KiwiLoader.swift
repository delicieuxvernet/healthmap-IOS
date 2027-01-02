import SwiftUI

/// Même dessin qu'au lancement système. L'animation ne retarde pas la navigation.
struct KiwiLoader: View {
    var size: CGFloat = 44

    var body: some View {
        KiwiMascotte(animee: true)
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Chargement en cours")
    }
}

#Preview {
    HStack {
        KiwiLoader(size: 72)
        KiwiLoader(size: 56)
        KiwiLoader()
    }
    .padding()
    .background(Color.dsFond)
}
