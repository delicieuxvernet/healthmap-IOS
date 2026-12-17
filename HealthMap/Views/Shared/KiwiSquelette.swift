import SwiftUI

// MARK: - Squelette de chargement partagé
/// Un contenu en attente : les formes restent à leur place (`.redacted`) et
/// respirent doucement. Reduce Motion : forme figée, sans pulsation.
/// À utiliser à la place d'un spinner : l'écran n'est jamais vide et rien ne
/// bouge au remplissage.
private struct DSSquelette: ViewModifier {
    let actif: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var respire = false

    func body(content: Content) -> some View {
        content
            .redacted(reason: actif ? .placeholder : [])
            .opacity(actif && respire ? 0.55 : 1)
            .animation(
                actif && !reduceMotion
                    ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                    : .kiwiFondu,
                value: respire
            )
            .allowsHitTesting(!actif)
            .onChange(of: actif, initial: true) { _, maintenant in
                respire = maintenant && !reduceMotion
            }
    }
}

extension View {
    /// Remplace le contenu par son squelette tant que `actif` est vrai.
    func dsSquelette(_ actif: Bool) -> some View {
        modifier(DSSquelette(actif: actif))
    }
}
