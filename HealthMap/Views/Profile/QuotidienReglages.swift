import SwiftUI

struct QuotidienReglages: View {
    @Binding var methode: Bool
    @State private var heure = false
    @ObservedObject private var rappel = RappelRituel.shared
    @ObservedObject private var choix = ChoixRituel.partage
    @Environment(\.estOngletActif) private var actif
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TitreRituel(titre: "Mon quotidien", lien: "Mon plan") { aller(.plan) }
            DSGroupedList {
                Button { heure = true } label: {
                    LigneRituel(titre: "Rappel de prise",
                        precision: rappel.horaire.map { "Chaque jour à \($0)" } ?? "Désactivé",
                        symbole: "bell")
                }.buttonStyle(.dsPress).accessibilityIdentifier("reglages.rituel")
                DSSeparator(retrait: 72)
                NavigationLink { FavorisMarquesView() } label: {
                    LigneRituel(titre: "Mes produits gardés",
                        precision: choix.gardes.count == 1 ? "1 référence" : "\(choix.gardes.count) références",
                        symbole: "heart")
                }.buttonStyle(.dsPress)
            }
            TitreRituel(titre: "Confidentialité", lien: "Les règles") { methode = true }
            Button { methode = true } label: {
                LigneRituel(titre: "Liens directs uniquement", precision: "Aucune commission · Données et marques",
                            symbole: "lock")
                    .dsCard()
            }.buttonStyle(.dsPress)

            TitreRituel(titre: "Journal alimentaire", lien: "Ouvrir") { aller(.journal) }
            Button { aller(.progres) } label: {
                LigneRituel(titre: "Mes tendances", precision: "Retrouver ma semaine",
                            symbole: "chart.xyaxis.line")
                    .dsCard()
            }.buttonStyle(.dsPress)
        }
        .sheet(isPresented: $heure) { RappelRituelSheet() }
        .task(id: actif && phase == .active) {
            guard actif, phase == .active else { return }
            choix.actualiser()
            await rappel.actualiser()
        }
    }

    private func aller(_ onglet: MainTabView.Tab) {
        HapticService.shared.tap()
        NotificationCenter.default.post(name: .healthmapNavigateToTab, object: onglet.route)
    }
}
