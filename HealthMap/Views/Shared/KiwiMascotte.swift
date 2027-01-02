import SwiftUI

/// Le cadre est défini par chaque écran. L'oiseau reste identique à l'icône.
struct KiwiMascotte: View {
    var animee: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.estOngletActif) private var estOngletActif
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let oiseau = KiwiSigne(taille: nil)
        if animee && !reduceMotion && estOngletActif && phase == .active {
            oiseau.phaseAnimator([false, true]) { vue, impulsion in
                vue.scaleEffect(impulsion ? KiwiEchelle.impulsion : 1)
            } animation: { _ in
                .kiwiGauge
            }
        } else {
            oiseau
        }
    }
}

/// Conserve la lumière de la feuille Premium derrière l'icône.
struct KiwiMascotteHalo: View {
    var body: some View {
        Circle()
            .fill(Color.dicteeFondClair.opacity(0.55))
            .padding(-14)
            .blur(radius: 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
