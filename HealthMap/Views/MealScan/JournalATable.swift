import SwiftUI

/// La photo est un exemple de préparation. Elle n'est jamais présentée
/// comme une capture du repas de la personne.
struct JournalATable: View {
    let idee: IdeeJournal
    let creneau: MealJournalService.MealSlot
    let chercher: () -> Void
    let passer: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduire
    @Environment(\.dynamicTypeSize) private var taille
    @State private var ouvert = false
    @State private var servi = false

    private var moment: String {
        switch creneau {
        case .breakfast: return "Ce matin"
        case .lunch: return "Pour ce midi"
        case .snack: return "Pour la pause"
        case .dinner: return "Pour ce soir"
        }
    }

    private var invitation: String {
        if ouvert { return "Réduire" }
        return idee.plat == .pates ? "≈ 4 g de fibres en plus" : "Voir l’idée"
    }

    private var texte: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(moment, systemImage: "sparkles")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsAccent)
            Text(idee.plat.titre)
                .font(.dsSection)
                .tracking(DSTracking.section)
            Text(idee.plat.geste)
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsSecondaire)
            HStack(spacing: 4) {
                Text(invitation)
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(ouvert ? 90 : 0))
            }
            .font(.dsSousTitreFort)
            .foregroundStyle(Color.dsAccent)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func plat(diametre: CGFloat) -> some View {
        Image(idee.plat.rawValue)
            .resizable()
            .scaledToFill()
            .frame(width: diametre, height: diametre)
            .scaleEffect(1.105)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.dsTexte.opacity(0.13), radius: 2, y: 3)
            .shadow(color: Color.dsTexte.opacity(0.19), radius: 10, x: -3, y: 12)
            .rotationEffect(.degrees(reduire ? 0 : (servi ? (ouvert ? 6 : -4) : -13)))
            .scaleEffect(servi || reduire ? 1 : 0.94)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var disposition: some View {
        Group {
            if taille.isAccessibilitySize {
                VStack(spacing: 12) {
                    plat(diametre: 144)
                    texte
                }
                .padding(DS.paddingCarte)
            } else {
                HStack(spacing: 0) {
                    texte
                        .padding(.leading, DS.paddingCarte)
                        .padding(.vertical, DS.paddingCarte)
                    Color.clear.containerRelativeFrame(.horizontal) { largeur, _ in
                        min(196, max(120, (largeur - 2 * DS.marge) * 0.50))
                    }
                    .frame(height: 1)
                }
                .frame(minHeight: 176)
                .overlay {
                    GeometryReader { cadre in
                        let d = min(cadre.size.width * 0.515, 192)
                        plat(diametre: d)
                            .position(x: cadre.size.width - d / 2 + 11, y: d / 2 - 18)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .foregroundStyle(Color.dsTexte)
        .background {
            RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)
                .fill(LinearGradient(colors: [.dsFeuilleOpaque, .dsVoile, .dsAccentPale],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)
                    .strokeBorder(.white.opacity(0.76), lineWidth: 1))
        }
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(spacing: DS.interCarte) {
            Button {
                HapticService.shared.selection()
                withAnimation(reduire ? nil : .kiwiVif) { ouvert.toggle() }
            } label: { disposition }
            .buttonStyle(.dsPress)
            .accessibilityLabel("\(moment). \(idee.plat.titre). \(idee.plat.geste) \(invitation)")
            .accessibilityHint(ouvert ? "Masquer les détails" : "Comprendre cette idée de repas")
            .accessibilityIdentifier("journal.idee")
            if ouvert {
                VStack(alignment: .leading, spacing: 10) {
                    Text(idee.plat.repere).font(.dsHeadline)
                    Text(idee.plat.detail).font(.dsSousTitre)
                    Text(idee.plat.composition).font(.dsLegendeMoyenne)
                    Text(idee.raison).font(.dsLegende).foregroundStyle(Color.dsSecondaire)
                    if idee.plat == .pates,
                       let source = URL(string: "https://www.aprifel.com/fr/fiche-nutritionnelle/petit-pois/") {
                        Link("Source · Aprifel, petits pois bouillis", destination: source)
                            .font(.dsLegendeMoyenne)
                            .foregroundStyle(Color.dsAccent)
                            .frame(minHeight: DS.cibleTactile)
                    }
                    Divider()
                    Button(action: chercher) {
                        Label("Chercher · \(idee.plat.recherche)", systemImage: "magnifyingglass")
                            .font(.dsSousTitreFort)
                            .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                            .background(Color.dsAccentPale, in: Capsule())
                    }
                    .buttonStyle(.dsPress)
                    Button("Passer pour ce repas", action: passer)
                        .font(.dsLegendeMoyenne)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                }
                .foregroundStyle(Color.dsTexte)
                .padding(DS.paddingCarte)
                .dsCard()
                .transition(.opacity)
            }
        }
        .padding(.top, taille.isAccessibilitySize ? DS.interCarte : 28)
        .onAppear { withAnimation(reduire ? nil : .kiwiFluide) { servi = true } }
    }
}
