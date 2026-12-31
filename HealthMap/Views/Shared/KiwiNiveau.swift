import SwiftUI

// MARK: - Les briques de la 2.2.0
//
// Cinq briques communes à tous les onglets, pour qu'un même geste ait partout
// le même visage. Elles ne font que composer les jetons de `KiwiDS` et la
// matière de `KiwiVerre` : aucune couleur ni courbe nouvelle ici.
//
// Règles d'emploi :
//  - `DSBarreEncre` : l'action principale d'un ONGLET, une seule par écran.
//    Dans une feuille, l'action qui conclut reste `DSCapsuleButton` (orange).
//  - `DSEtatVide` : un écran sans donnée propose la suite, jamais un cul-de-sac.
//  - `DSRappelPremium` : un seul par écran, à la place d'une liste de cadenas.

// MARK: Barre d'encre

struct DSBarreEncre: View {
    let titre: String
    var icone: String? = nil
    var accessoire: String = "chevron.right"
    var valeur: String? = nil
    var chargement: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            HapticService.shared.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                if let icone {
                    Image(systemName: icone)
                        .font(.dsHeadline)
                        .accessibilityHidden(true)
                }
                Text(titre)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if chargement {
                    ProgressView().tint(.white)
                } else if let valeur {
                    Text(valeur)
                        .font(Font.dsSousTitreFort.monospacedDigit())
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Image(systemName: accessoire)
                        .font(.dsSousTitreFort)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: Verre.hauteurSaisie)
            .background(Color.dsEncre, in: RoundedRectangle(cornerRadius: Verre.rayonCarte, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Verre.rayonCarte, style: .continuous))
        }
        .buttonStyle(.dsPress)
        .disabled(chargement)
    }
}

// MARK: Tuile d'icône

/// Le carré arrondi teinté qui porte l'icône d'une ligne ou d'un titre de carte.
struct DSTuileIcone: View {
    let icone: String
    var teinte: Color = .dsAccentVif
    var encre: Color = .dsAccent
    var taille: CGFloat = DS.cibleTactile

    var body: some View {
        Image(systemName: icone)
            .font(.system(size: taille * 0.42, weight: .semibold))
            .foregroundStyle(encre)
            .frame(width: taille, height: taille)
            .background(teinte.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: Grand chiffre

/// Le chiffre héros d'un écran : arrondi, il roule quand il change.
struct DSGrandChiffre: View {
    let valeur: String
    var unite: String? = nil
    var taille: CGFloat = 48
    var couleur: Color = .dsTexte

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(valeur)
                .font(.system(size: taille, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(couleur)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .kiwiFluide, value: valeur)
            if let unite {
                Text(unite)
                    .font(.dsSousTitreMoyen)
                    .foregroundStyle(Color.dsSecondaire)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }
}

// MARK: État vide

struct DSEtatVide: View {
    let icone: String
    let titre: String
    let texte: String
    var bouton: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                DSTuileIcone(icone: icone)
                VStack(alignment: .leading, spacing: 4) {
                    Text(titre)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(texte)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let bouton, let action {
                DSCapsuleButton(titre: bouton, action: action)
            }
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }
}

// MARK: Rappel Premium

struct DSRappelPremium: View {
    let titre: String
    let texte: String
    let action: () -> Void

    var body: some View {
        Button {
            HapticService.shared.selection()
            action()
        } label: {
            HStack(spacing: 12) {
                DSTuileIcone(icone: "sparkles")
                VStack(alignment: .leading, spacing: 4) {
                    Text(titre)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(texte)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                DSChevron()
            }
            .padding(DS.paddingCarte)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .dsCard()
        .accessibilityHint("Ouvre Kiwio Premium")
    }
}
