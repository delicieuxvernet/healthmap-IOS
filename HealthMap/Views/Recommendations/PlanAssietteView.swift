import SwiftUI
import Combine

struct PlanAssietteView: View {
    let compte: String
    let comprendre: () -> Void

    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.estOngletActif) private var actif
    @Environment(\.accessibilityReduceMotion) private var reduire
    @AppStorage private var choix: String
    @State private var apercu: String?
    @State private var recette: IdeeJournal?
    @State private var historique: [MealJournalService.MealRecord] = []
    @State private var revision = 0
    @State private var revisionLue: Int?

    init(compte: String, comprendre: @escaping () -> Void) {
        self.compte = compte
        self.comprendre = comprendre
        _choix = AppStorage(wrappedValue: "", PlanRepas.cle(compte: compte))
    }

    var body: some View {
        let idees = PlanRepas.idees(profil: dashboardVM.profile, repas: historique, maintenant: Date())
        ScrollView {
            VStack(alignment: .leading, spacing: DS.interCarte) {
                entete.kiwiEntrance()
                if let idee = PlanRepas.priorite(idees, choix: choix, apercu: apercu) {
                    suggestion(idee).kiwiEntrance(1)
                    alternatives(idee, idees: idees).kiwiEntrance(2)
                }
                objectif.kiwiEntrance(3)
            }
            .padding(.horizontal, DS.marge)
            .padding(.top, DS.hautTitreOnglet)
            .padding(.bottom, DS.paddingCarte)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [.sectionTintBlue.opacity(0.82), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: DS.hauteurVoile * 1.8)
                .ignoresSafeArea()
        }
        .scrollIndicators(.hidden)
        .sheet(item: $recette) { PlanFicheRecette(idee: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in revision += 1 }
        .task(id: actif ? revision : nil) {
            guard actif, revisionLue != revision else { return }
            await charger(revision)
        }
    }

    /// Ne sollicite rien pendant le prémontage des autres onglets. La plage
    /// s'arrête à minuit, sans inclure les repas d'aujourd'hui ni ceux prévus.
    private func charger(_ demande: Int) async {
        let cal = Calendar.current
        let fin = cal.startOfDay(for: Date())
        guard let debut = cal.date(byAdding: .day, value: -14, to: fin),
              compte == AuthService.shared.cachedCurrentUserIdString else { return }
        if revisionLue == nil {
            historique = CopieDeDemarrage.repas(userId: compte)
        }
        guard let repas = try? await MealJournalService.shared.loadRange(userId: compte, from: debut, to: fin),
              !Task.isCancelled, demande == revision,
              compte == AuthService.shared.cachedCurrentUserIdString else { return }
        historique = repas
        revisionLue = demande
    }

    private var entete: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DSLargeTitle(titre: "Plan")
                Spacer()
                Button(action: ouvrirProgres) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.dsHeadline)
                        .foregroundStyle(Color.dsTexte)
                        .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                        .verreClair(Circle())
                }
                .buttonStyle(.dsPress)
                .accessibilityLabel("Mes progrès")
            }
            Label("Un geste à essayer cette semaine", systemImage: "sun.max")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.teinteOmega3Texte)
        }
    }

    private func suggestion(_ idee: IdeeJournal) -> some View {
        VStack(spacing: DS.interCarte) {
            PlanCarteRecette(idee: idee, rubrique: "Dans ton assiette",
                              texte: choix == idee.id ? "Prévu pour ton prochain repas." : idee.explicationPlan) {
                recette = idee
            }
            .id(idee.id)
            .transition(.opacity)
            PlanBoutonRepas(idee: idee, compte: compte, choix: $choix, dansFiche: false)
        }
        .padding(.top, DS.interCarte)
        .onChange(of: choix) { _, valeur in
            if !valeur.isEmpty { apercu = valeur }
            else { apercu = idee.id }
        }
        .animation(reduire ? nil : .kiwiVif, value: idee.id)
    }

    @ViewBuilder
    private func alternatives(_ idee: IdeeJournal, idees: [IdeeJournal]) -> some View {
        let autres = Array(idees.filter { $0.id != idee.id }.prefix(2))
        if let suivante = PlanRepas.suivante(apres: idee, dans: idees) {
            VStack(spacing: 4) {
                section("Autres idées", lien: "Changer") {
                    if choix == idee.id {
                        recette = suivante
                    } else {
                        withAnimation(reduire ? nil : .kiwiVif) { apercu = suivante.id }
                    }
                }
                DSGroupedList {
                    ForEach(autres) { autre in
                        if autre.id != autres.first?.id { DSSeparator() }
                        Button {
                            HapticService.shared.selection()
                            recette = autre
                        } label: {
                            ligne(autre.titrePlan, detail: autre.occasionPlan) {
                                Image(autre.imagePlan)
                                    .resizable().scaledToFill()
                                    .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
                            }
                        }
                        .buttonStyle(.dsPress)
                    }
                }
            }
        }
    }

    private var objectif: some View {
        VStack(spacing: 4) {
            section("Ton objectif", lien: "Comprendre", action: comprendre)
                .accessibilityIdentifier("plan.comprendre")
            DSGroupedList {
                Button(action: ouvrirProgres) {
                    ligne("Suivre tes apports", detail: "Voir les sept derniers jours") {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.dsHeadline)
                            .foregroundStyle(Color.teinteFibresTexte)
                            .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                            .background(Color.teinteFibres.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
                    }
                }
                .buttonStyle(.dsPress)
                .accessibilityIdentifier("plan.progres")
            }
        }
    }

    private func ouvrirProgres() {
        HapticService.shared.selection()
        NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.suivi.rawValue)
    }

    private func section(_ titre: String, lien: String, action: @escaping () -> Void) -> some View {
        DSLigneOuColonne(espacement: 4) {
            Text(titre).dsPolice(18, .bold)
                .foregroundStyle(Color.dsTexte)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button {
                HapticService.shared.selection()
                action()
            } label: {
                HStack(spacing: 5) {
                    Text(lien)
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.teinteOmega3Texte)
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
        }
    }

    private func ligne<Icone: View>(_ titre: String, detail: String,
                                     @ViewBuilder icone: () -> Icone) -> some View {
        HStack(spacing: DS.interCarte) {
            icone().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(titre).font(.dsSousTitreFort).foregroundStyle(Color.dsTexte)
                Text(detail).font(.dsLegende).foregroundStyle(Color.dsSecondaire)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            DSChevron()
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, DS.interCarte)
        .contentShape(Rectangle())
    }
}
