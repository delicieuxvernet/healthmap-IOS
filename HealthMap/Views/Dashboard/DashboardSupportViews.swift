import SwiftUI

// MARK: - Analysis Error Retry View
/// Shown on the Dashboard when the very first AI analysis call fails and we
/// have nothing cached to display. Replaces the blank-dashboard failure mode
/// with an actionable retry card so the user always has a clear next step.
///
/// Brand rules:
///   - Icon `wifi.exclamationmark` sits in a neutral glass pastille -- the
///     error state is recoverable, not dangerous, so we deliberately do NOT
///     use `Color.urgencyImmediate` (red is reserved for safety/medical
///     warnings per the audit checklist).
///   - The retry button is the standard primary action of a sheet
///     (`DSCapsuleButton`), matching the rest of the app.
struct AnalysisErrorRetryView: View {
    let message: String
    let isRetrying: Bool
    let onRetry: () -> Void
    /// Sortie de secours, quand cet écran est présenté en plein écran par la
    /// gate de première analyse : sans elle, un échec enferme l'utilisateur
    /// dans l'app. Absente sur la version affichée DANS l'onglet Bilan, où la
    /// barre d'onglets fait déjà office de sortie.
    var onExplorer: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.spacingLG) {
            Spacer()

            VerrePastilleIcone(symbole: "wifi.exclamationmark", taille: 84, tailleIcone: 36)

            VStack(spacing: Theme.spacingSM) {
                Text("Analyse indisponible")
                    .font(.dsSection)
                    .tracking(DSTracking.section)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.center)

                Text(message)
                    .font(.dsCorps)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.spacingXL)
            }

            DSCapsuleButton(titre: "Réessayer", chargement: isRetrying, action: onRetry)
                .disabled(isRetrying)
                .accessibilityHint("Relance le chargement de ton analyse nutritionnelle.")

            if let onExplorer {
                Button(action: onExplorer) {
                    Text("Explorer l'app en attendant")
                        .font(.dsSousTitreMoyen)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsAccent)
                        .frame(minHeight: 44)
                        .padding(.horizontal, Theme.spacingLG)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
                .accessibilityHint("Ferme cet écran. Ton bilan continue de se préparer en arrière-plan.")
            }

            Spacer()
        }
        .padding(.horizontal, Theme.spacingLG)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}


// MARK: - En-tête de feuille : titre centré + un seul rond « Fermer »

/// En-tête d'une feuille de verre : le titre centré, à la manière d'un titre
/// de barre en ligne (17 / 600), et `DSCloseButton` à droite.
///
/// Pourquoi hors de la barre d'outils : sous iOS 26, un `ToolbarItem` reçoit
/// le fond partagé de la barre, une capsule claire qui enveloppe le rond de
/// verre — deux anneaux à l'écran, quand la maquette n'en montre qu'un (fiche
/// d'un apport). Le retirer demanderait `sharedBackgroundVisibility(.hidden)`
/// derrière une vérification de disponibilité dans le constructeur de barre
/// d'outils ; on préfère poser le bouton dans le contenu, comme `FicheApportSheet`.
/// Partagé par les feuilles du Bilan (tous les nutriments, fiche nutriment)
/// et la prise de sang. Le libellé « Fermer » reste celui de `DSCloseButton`.
struct FeuilleEnTeteFermer: View {
    /// Titre centré ; `nil` pour une feuille sans titre (fiche nutriment).
    var titre: String? = nil
    let fermer: () -> Void

    var body: some View {
        ZStack {
            if let titre {
                Text(titre)
                    .font(.dsTitreInline)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Le titre ne passe jamais sous le rond de droite.
                    .padding(.horizontal, DS.cibleTactile + 8)
                    .accessibilityAddTraits(.isHeader)
            }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                DSCloseButton(action: fermer)
            }
        }
        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
        // Le rond visible (36) tombe sur la marge de 20 : sa cible de 44
        // déborde de 4 de chaque côté.
        .padding(.horizontal, DS.marge - 4)
        // La poignée système se dessine PAR-DESSUS le contenu (haut 5, 5 de
        // haut), elle ne pousse rien. La maquette (fiche d'un apport) pose le
        // rond 6 sous sa poignée, soit son haut à 21 : 17 + les 4 de débord.
        .padding(.top, 17)
    }
}
