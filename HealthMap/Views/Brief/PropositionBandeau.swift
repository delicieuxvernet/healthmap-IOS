import SwiftUI

// MARK: - Bandeau de proposition (2.2.0)
//
// Le brief du matin s'ouvrait seul, en plein écran, au lancement. Il se
// propose maintenant : un bandeau posé au-dessus de la barre d'onglets, sur le
// Journal. On le touche, il s'ouvre ; on le ferme, il ne revient pas
// aujourd'hui. Il ne couvre rien : la page réserve sa hauteur
// (`hauteurDuBandeau`, lue par `kiwiTabBarBottomInset`).

struct PropositionBandeau: View {
    let icone: String
    let titre: String
    let detail: String
    let onOuvrir: () -> Void
    let onFermer: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                HapticService.shared.tap()
                onOuvrir()
            } label: {
                HStack(spacing: 12) {
                    DSTuileIcone(icone: icone, taille: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(titre)
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsTexte)
                        Text(detail)
                            .font(.dsLegende)
                            .foregroundStyle(Color.dsSecondaire)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 10)
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("bandeau.ouvrir")

            Button(action: onFermer) {
                Image(systemName: "xmark")
                    .font(.dsLegendeMoyenne)
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityLabel("Plus tard")
            .accessibilityIdentifier("bandeau.fermer")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .verreCarteFlottante(rayon: Verre.rayonCarte)
    }
}

// MARK: - Place réservée sous la page

private struct HauteurDuBandeauKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Hauteur occupée par le bandeau au-dessus de la barre d'onglets, marge
    /// comprise. 0 quand il n'y en a pas.
    var hauteurDuBandeau: CGFloat {
        get { self[HauteurDuBandeauKey.self] }
        set { self[HauteurDuBandeauKey.self] = newValue }
    }
}
