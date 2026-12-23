import SwiftUI

struct MonRituelView: View {
    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.estOngletActif) private var actif
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduire
    @Environment(\.dynamicTypeSize) private var taille
    @ObservedObject private var rappel = RappelRituel.shared
    @ObservedObject private var choix = ChoixRituel.partage
    @Binding var marques: Bool
    @State private var editer = false
    @State private var reglerHeure = false
    @State private var recette: IdeeJournal?
    @State private var cochees: Set<String> = []
    @State private var cible: NutrientID?

    private var selection: NutrientID? {
        if let cible, choix.personnels.contains(cible) { return cible }
        return choix.personnels.first(where: { !cochees.contains($0.rawValue) }) ?? choix.personnels.first
    }

    private var idee: IdeeJournal? {
        guard dashboardVM.hasCompletedQuestionnaire else { return nil }
        return PlanRepas.idees(profil: dashboardVM.profile, repas: [], maintenant: Date()).first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.interCarte) {
            carte.padding(.top, 9)
            if let id = selection {
                let fait = cochees.contains(id.rawValue)
                Button {
                    HapticService.shared.selection()
                    withAnimation(reduire ? nil : .kiwiVif) {
                        cible = id
                        RituelStore.toggle(id: id.rawValue)
                        cochees = RituelStore.todayChecked()
                    }
                    NotificationCenter.default.post(name: .healthmapRituelModifie, object: nil)
                    SynchroWidgets.rafraichir()
                } label: {
                    BoutonRituel(titre: fait ? "Prise notée · Annuler" : "Noter ma prise",
                                 symbole: fait ? "checkmark.circle.fill" : "checkmark",
                                 fin: fait ? "arrow.uturn.backward" : "arrow.right", valide: fait)
                }
                .buttonStyle(.dsPress)
                .accessibilityIdentifier("rituel.prise")
                .accessibilityHint(SupplementEngine.nutrientLabel(for: id))
                if choix.personnels.count > 1 {
                    DSGroupedList {
                        ForEach(choix.personnels.filter { $0 != id }) { autre in
                            Button {
                                withAnimation(reduire ? nil : .kiwiVif) { cible = autre }
                            } label: {
                                LigneRituel(titre: SupplementEngine.nutrientLabel(for: autre),
                                    precision: cochees.contains(autre.rawValue) ? "Prise notée" : "Voir dans mon rituel",
                                    image: GuideMarques.image(autre))
                            }.buttonStyle(.dsPress)
                        }
                    }
                }
            } else {
                Button { editer = true } label: {
                    BoutonRituel(titre: "Créer mon rituel", symbole: "plus")
                }.buttonStyle(.dsPress)
            }

            VStack(spacing: 4) {
                TitreRituel(titre: "Côté assiette", lien: "Mon plan", action: allerAuPlan)
                if let idee {
                    Button { recette = idee } label: {
                        LigneRituel(titre: idee.titrePlan,
                            precision: idee.plat == .lentilles ? "Pourquoi les associer ?" : idee.plat.repere,
                            image: idee.imagePlan)
                            .dsCard()
                    }.buttonStyle(.dsPress)
                } else {
                    Button(action: allerAuPlan) {
                        LigneRituel(titre: "Mes pistes alimentaires", precision: "Ouvrir mon plan", symbole: "leaf")
                            .dsCard()
                    }.buttonStyle(.dsPress)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                TitreRituel(titre: "Guide des marques", lien: "Tout voir") {
                    withAnimation(reduire ? nil : .kiwiVif) { marques = true }
                }
                rayonnage
                Text("Visuels illustratifs · Liens directs sans commission")
                    .dsPolice(12).foregroundStyle(Color.dsSecondaire)
            }
        }
        .sheet(isPresented: $editer) { EditionRituel() }
        .sheet(isPresented: $reglerHeure) { RappelRituelSheet() }
        .sheet(item: $recette) { PlanFicheRecette(idee: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapRituelModifie)) { _ in
            cochees = RituelStore.todayChecked()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            cible = nil
            cochees = RituelStore.todayChecked()
        }
        .task(id: actif && phase == .active) {
            guard actif, phase == .active else { return }
            choix.actualiser()
            cochees = RituelStore.todayChecked()
            await rappel.actualiser()
        }
    }

    private func allerAuPlan() {
        NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.plan.rawValue)
    }

    private var carte: some View {
        DSLigneOuColonne(espacement: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Label(rappel.horaire.map { "Rappel · \($0)" } ?? "Mon rituel", systemImage: "clock")
                    .dsPolice(13, .semibold).foregroundStyle(Color.dsAccent)
                if let id = selection {
                    Button { editer = true } label: {
                        HStack(spacing: 6) {
                            Text(SupplementEngine.nutrientLabel(for: id)).dsPolice(24, .bold)
                            Image(systemName: "chevron.down").font(.caption.weight(.bold))
                        }
                        .frame(minHeight: DS.cibleTactile)
                    }
                    .buttonStyle(.dsPress).accessibilityHint("Modifier mon rituel")
                    Text(cochees.contains(id.rawValue) ? "Noté pour aujourd’hui." : "Dans ton rituel du jour.")
                        .dsPolice(14)
                } else {
                    Text("À ton rythme").dsPolice(24, .bold)
                    Text("Ajoute les compléments que tu prends déjà.").dsPolice(14)
                }
                Button { reglerHeure = true } label: {
                    Text(rappel.horaire == nil ? "Créer un rappel" : "Modifier le rappel")
                        .dsPolice(14, .semibold).foregroundStyle(Color.dsAccent)
                        .frame(minHeight: DS.cibleTactile)
                }
                .buttonStyle(.dsPress)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            RituelIllustration(nom: selection.map { GuideMarques.image($0) } ?? "RituelCapsules",
                               cote: taille.isAccessibilitySize ? 100 : 138)
                .offset(x: 8, y: -16)
        }
        .foregroundStyle(Color.dsTexte)
        .padding(.horizontal, DS.paddingCarte).padding(.vertical, 12)
        .verreCarte(teinte: Color.teinteIode.opacity(0.20))
    }

    private var rayonnage: some View {
        let disposition = taille >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return disposition {
            ForEach(GuideMarques.reperes) { p in
                NavigationLink { FicheMarque(produit: p) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Image(GuideMarques.image(p.nutrientID)).resizable().scaledToFit()
                            .frame(maxWidth: .infinity).frame(height: 92)
                            .shadow(color: Color.dsEncre.opacity(0.14), radius: 5, y: 7)
                            .padding(.top, -15).accessibilityHidden(true)
                        Text(GuideMarques.titre(p)).dsPolice(14, .semibold)
                            .foregroundStyle(Color.dsTexte)
                        Text(p.brand).dsPolice(12).foregroundStyle(Color.dsSecondaire)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(9).padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .verreCarte(teinte: Color.nutrientColor(for: p.nutrientID.rawValue).opacity(0.18), rayon: 20)
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.dsPress)
            }
        }
    }
}

private struct EditionRituel: View {
    @ObservedObject private var choix = ChoixRituel.partage
    @Environment(\.dismiss) private var fermer

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.interCarte) {
                    Text("Coche uniquement ce que tu prends déjà. Ces choix restent sur ton appareil et ne constituent pas une recommandation.")
                        .dsPolice(15).foregroundStyle(Color.dsSecondaire)
                    DSGroupedList {
                        ForEach(NutrientID.allCases) { id in
                            let actif = choix.personnels.contains(id)
                            Button {
                                choix.basculer(id)
                                HapticService.shared.selection()
                            } label: {
                                HStack {
                                    Text(SupplementEngine.nutrientLabel(for: id))
                                        .font(.dsCorps).foregroundStyle(Color.dsTexte)
                                    Spacer()
                                    Image(systemName: actif ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(actif ? Color.dsAccent : Color.dsSecondaire)
                                }
                                .padding(.horizontal, DS.paddingCarte)
                                .frame(minHeight: DS.hauteurBouton).contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(actif ? .isSelected : [])
                            .buttonStyle(.dsPress)
                        }
                    }
                }
                .padding(DS.marge).containerRelativeFrame(.horizontal)
            }
            .navigationTitle("Mon rituel").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { fermer() } } }
        }
        .verreFeuille()
    }
}
