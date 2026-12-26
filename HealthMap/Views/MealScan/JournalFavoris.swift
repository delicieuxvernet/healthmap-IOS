import SwiftUI

// MARK: - Favoris du Journal (26 décembre 2026)
//
// Maquette `docs/agent/maquettes/favoris.html` : une rangée de repas épinglés,
// un toucher les ajoute au repas en cours. L'annulation s'affiche juste
// dessous, là où est le doigt.

struct JournalFavorisRangee: View {
    let favoris: [RepasFavori]
    let creneau: MealJournalService.MealSlot
    let onAjouter: (RepasFavori) -> Void
    let onRetirer: (RepasFavori) -> Void

    @ScaledMetric(relativeTo: .subheadline) private var largeur: CGFloat = 132

    private var consigne: String {
        switch creneau {
        case .breakfast: return "Un toucher l'ajoute à ton petit-déjeuner."
        case .lunch: return "Un toucher l'ajoute à ton déjeuner."
        case .dinner: return "Un toucher l'ajoute à ton dîner."
        case .snack: return "Un toucher l'ajoute à ta collation."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionHeader(titre: "Favoris")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(favoris) { favori in carte(favori) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollClipDisabled()
            Text(consigne)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.favoris")
    }

    private func carte(_ favori: RepasFavori) -> some View {
        Button {
            HapticService.shared.selection()
            onAjouter(favori)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(favori.nom)
                    .font(.dsSousTitreFort)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.dsLegendeMoyenne)
                        .foregroundStyle(Color.dsAccent)
                        .accessibilityHidden(true)
                    Text("\(DS.entier(favori.kcal)) kcal")
                        .font(.dsLegende.monospacedDigit())
                        .foregroundStyle(Color.dsSecondaire)
                        .lineLimit(1)
                }
            }
            .padding(12)
            .frame(width: largeur, alignment: .leading)
            .frame(minHeight: 76, maxHeight: .infinity, alignment: .leading)
            .verreCarte(rayon: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .contextMenu {
            Button(role: .destructive) { onRetirer(favori) } label: {
                Label("Retirer des favoris", systemImage: "star.slash")
            }
        }
        .accessibilityLabel("\(favori.nom), \(favori.kcal) kilocalories")
        .accessibilityHint(consigne)
        .accessibilityAction(named: "Retirer des favoris") { onRetirer(favori) }
    }
}

/// Un repas remis d'un toucher : ce qui vient d'être ajouté, et le geste
/// inverse, tant que la personne regarde.
struct JournalAjoutAnnulable: View {
    let repas: MealJournalService.MealRecord
    let onAnnuler: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsCouvertTexte)
                .accessibilityHidden(true)
            Text("\(repas.slot.libelleAjout) : \(FicheRepas.resume(repas.foods))")
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsTexte)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Annuler") {
                HapticService.shared.tap()
                onAnnuler()
            }
            .font(.dsSousTitreFort)
            .foregroundStyle(Color.dsAccent)
            .frame(minWidth: DS.cibleTactile, minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
            .accessibilityHint("Retire ce repas de ta journée")
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 4)
        .dsCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journal.ajoutAnnulable")
    }
}

/// L'étoile d'un repas noté : pleine quand il est dans les favoris.
struct JournalEtoile: View {
    let epingle: Bool
    let nom: String
    let action: () -> Void

    var body: some View {
        Button {
            HapticService.shared.selection()
            action()
        } label: {
            Image(systemName: epingle ? "star.fill" : "star")
                .font(.dsHeadline)
                .foregroundStyle(epingle ? Color.dsAccent : Color.dsSecondaire)
                .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel(epingle ? "Retirer \(nom) des favoris" : "Mettre \(nom) en favori")
    }
}
