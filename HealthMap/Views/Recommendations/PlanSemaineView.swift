import SwiftUI
import Combine

// MARK: - « Ton plan » : ce que tu fais cette semaine (2.2.0)
//
// Une seule page, une seule question : qu'est-ce que je fais ? Le héros est le
// geste le plus utile du bilan et ce qu'il change ; à défaut d'étude (compte
// gratuit, ancien bilan), c'est l'idée de repas, avec sa photo. Viennent
// ensuite les autres gestes, l'idée de repas, ce que le plan change, et le
// graphe de liens derrière « Comprendre mon plan ».
struct PlanSemaineView: View {
    /// L'étude à montrer ; nil : gratuit, ou bilan sans étude.
    let etude: EtudeProfil?
    /// Les gestes chiffrés que le bilan a préparés et qu'un compte gratuit ne
    /// voit pas. 0 : rien à dire.
    let gestesReserves: Int
    /// Le bilan demande d'abord l'avis d'un soignant : ni geste, ni recette.
    let avis: String?
    /// nil : aucune idée de repas n'est sûre pour ce profil.
    let compte: String?
    let comprendre: () -> Void

    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.estOngletActif) private var actif
    @Environment(\.accessibilityReduceMotion) private var reduire
    @AppStorage private var choix: String
    @State private var apercu: String?
    @State private var recette: IdeeJournal?
    /// Le classement des idées, refait quand le profil ou les repas changent.
    @State private var classees: [IdeeJournal]?
    @State private var historique: [MealJournalService.MealRecord] = []
    @State private var revision = 0
    @State private var revisionLue: Int?
    /// Les gestes retirés de l'estimation : tous comptent au départ.
    @State private var decoches: Set<String> = []
    @State private var montrePremium = false
    @Namespace private var espacePremium

    init(etude: EtudeProfil?, gestesReserves: Int, avis: String?, compte: String?,
         comprendre: @escaping () -> Void) {
        self.etude = etude
        self.gestesReserves = gestesReserves
        self.avis = avis
        self.compte = compte
        self.comprendre = comprendre
        _choix = AppStorage(wrappedValue: "", PlanRepas.cle(compte: compte ?? ""))
    }

    var body: some View {
        let idees = self.idees
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DSLargeTitle(titre: "Ton plan")
                    .padding(.bottom, DS.paddingCarte)
                    .kiwiEntrance()
                if let etude {
                    parLesGestes(etude, idees: idees)
                } else {
                    parLeRepas(idees)
                }
                laSuite
            }
            .padding(.horizontal, DS.marge)
            .padding(.top, DS.hautTitreOnglet)
            .padding(.bottom, 24)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .signaleSesFeuilles("plan", ouverte: recette != nil || montrePremium)
        .sheet(item: $recette) { PlanFicheRecette(idee: $0) }
        // Tenue par la page, pas par le rappel : il disparaît dès l'achat fait.
        .sheet(isPresented: $montrePremium) {
            PaywallView(source: "plan_gestes")
                .premiumDepuis("plan_gestes", dans: espacePremium)
        }
        // Un régime, une allergie ou des courses qui changent refont la liste.
        .onChange(of: PlanRepas.profil(dashboardVM.profile)) { _, _ in classer() }
        .onChange(of: dashboardVM.profile.groceries) { _, _ in classer() }
        // Retirer un repas prévu garde ce plat à l'écran.
        .onChange(of: choix) { ancien, nouveau in apercu = nouveau.isEmpty ? ancien : nouveau }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in revision += 1 }
        .task(id: actif ? revision : nil) {
            guard actif, revisionLue != revision else { return }
            await charger(revision)
        }
    }

    // MARK: Les idées de repas

    private var idees: [IdeeJournal] {
        guard compte != nil else { return [] }
        return classees ?? PlanRepas.idees(profil: dashboardVM.profile, repas: historique, maintenant: Date())
    }

    private func classer() {
        classees = PlanRepas.idees(profil: dashboardVM.profile, repas: historique, maintenant: Date())
    }

    /// Ne sollicite rien pendant le prémontage des autres onglets. La plage
    /// s'arrête à minuit, sans inclure les repas d'aujourd'hui ni ceux prévus.
    private func charger(_ demande: Int) async {
        let cal = Calendar.current
        let fin = cal.startOfDay(for: Date())
        guard let compte, let debut = cal.date(byAdding: .day, value: -14, to: fin),
              compte == AuthService.shared.cachedCurrentUserIdString else { return }
        if revisionLue == nil {
            historique = CopieDeDemarrage.repas(userId: compte)
            classer()
        }
        guard let repas = try? await MealJournalService.shared.loadRange(userId: compte, from: debut, to: fin),
              !Task.isCancelled, demande == revision,
              compte == AuthService.shared.cachedCurrentUserIdString else { return }
        historique = repas
        revisionLue = demande
        classer()
    }

    // MARK: Premium : les gestes d'abord

    @ViewBuilder
    private func parLesGestes(_ etude: EtudeProfil, idees: [IdeeJournal]) -> some View {
        let scores = dashboardVM.nutrientScores
        let gestes = LectureEtude.gestesDuPlan(etude)
        let coches = Set(gestes.map(\.id)).subtracting(decoches)

        if let premier = gestes.first {
            PlanHerosGeste(geste: premier,
                           apport: LectureEtude.principal(premier, etude: etude, scores: scores),
                           coche: coches.contains(premier.id)) { basculer(premier) }
                .kiwiEntrance(1)
        }
        if gestes.count > 1 {
            DSSectionHeader(titre: "Aussi cette semaine")
            PlanGestesSuivants(
                rangees: gestes.dropFirst().map { geste in
                    PlanGestesSuivants.Rangee(
                        geste: geste,
                        apport: LectureEtude.principal(geste, etude: etude, scores: scores),
                        coche: coches.contains(geste.id)
                    )
                },
                basculer: basculer
            )
            .kiwiEntrance(2)
        }
        if let idee = PlanRepas.priorite(idees, choix: choix, apercu: apercu) {
            ideeDeRepas(idee, idees: idees)
        }
        effets(etude, scores: scores, coches: coches)
    }

    private func basculer(_ geste: GesteEtude) {
        withAnimation(reduire ? nil : Animation.kiwiSoft) {
            if decoches.contains(geste.id) { decoches.remove(geste.id) } else { decoches.insert(geste.id) }
        }
    }

    @ViewBuilder
    private func effets(_ etude: EtudeProfil, scores: [String: Int], coches: Set<String>) -> some View {
        let lignes = LectureEtude.lignes(etude, scores: scores, coches: coches)
        if lignes.isEmpty {
            note("Coche plus d'aliments dans tes courses pour voir ce que ces gestes changent.")
        } else {
            DSSectionHeader(titre: "Ce que ton plan change")
            PlanEffetsCarte(lignes: lignes)
            note(LectureEtude.pied(etude, scores: scores, statuts: dashboardVM.statuts, coches: coches))
        }
    }

    private func ideeDeRepas(_ idee: IdeeJournal, idees: [IdeeJournal]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            DSSectionHeader(titre: "Une idée de repas", lien: lienChanger(idee, idees)) { changer(idee, idees) }
            PlanCarteRepas(idee: idee, prevu: choix == idee.id, hauteur: 152) { recette = idee }
                .id(idee.id)
                .transition(.opacity)
        }
        .animation(reduire ? nil : Animation.kiwiVif, value: idee.id)
    }

    // MARK: Sans étude : l'idée de repas d'abord

    @ViewBuilder
    private func parLeRepas(_ idees: [IdeeJournal]) -> some View {
        if let avis {
            avisCarte(avis).kiwiEntrance(1)
        } else if let idee = PlanRepas.priorite(idees, choix: choix, apercu: apercu), let compte {
            VStack(spacing: DS.interCarte) {
                PlanCarteRepas(idee: idee, prevu: choix == idee.id, hauteur: 208) { recette = idee }
                    .id(idee.id)
                    .transition(.opacity)
                PlanBoutonRepas(idee: idee, compte: compte, choix: $choix, dansFiche: false)
            }
            .animation(reduire ? nil : Animation.kiwiVif, value: idee.id)
            .kiwiEntrance(1)
            autresIdees(idee, idees: idees).kiwiEntrance(2)
        } else {
            DSEtatVide(icone: "fork.knife",
                       titre: "Pas d'idée de repas pour l'instant",
                       texte: "Aucune de nos recettes ne convient à coup sûr à ton profil. Ton plan, lui, reste là : regarde ce qui relie tes apports.",
                       bouton: "Comprendre mon plan",
                       action: comprendre)
                .kiwiEntrance(1)
        }
        if gestesReserves > 0 {
            DSRappelPremium(titre: titreDuRappel,
                            texte: "Vois lesquels comblent le plus de besoins, et de combien.") {
                montrePremium = true
            }
            .premiumOrigine("plan_gestes", dans: espacePremium)
            .padding(.top, 24)
            .kiwiEntrance(3)
        }
    }

    private var titreDuRappel: String {
        gestesReserves == 1 ? "Ton geste chiffré est prêt" : "Tes \(gestesReserves) gestes chiffrés sont prêts"
    }

    private func avisCarte(_ avis: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DSTuileIcone(icone: "stethoscope")
            VStack(alignment: .leading, spacing: 4) {
                Text("D'abord avec ton soignant")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .accessibilityAddTraits(.isHeader)
                Text(avis)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }

    @ViewBuilder
    private func autresIdees(_ idee: IdeeJournal, idees: [IdeeJournal]) -> some View {
        let autres = Array(idees.filter { $0.id != idee.id }.prefix(2))
        if !autres.isEmpty {
            VStack(spacing: 0) {
                DSSectionHeader(titre: "Autres idées", lien: lienChanger(idee, idees)) { changer(idee, idees) }
                DSGroupedList {
                    ForEach(autres) { autre in
                        if autre.id != autres.first?.id { DSSeparator(retrait: 76) }
                        Button {
                            HapticService.shared.selection()
                            recette = autre
                        } label: {
                            PlanLigne(titre: autre.titrePlan, detail: autre.occasionPlan) {
                                Image(autre.imagePlan)
                                    .resizable().scaledToFill()
                                    .frame(width: 48, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
                            }
                        }
                        .buttonStyle(.dsPress)
                    }
                }
            }
        }
    }

    /// Un repas déjà prévu ne se remplace pas d'un geste distrait : on le retire
    /// ou on le remplace depuis sa fiche.
    private func lienChanger(_ idee: IdeeJournal, _ idees: [IdeeJournal]) -> String? {
        choix != idee.id && idees.count > 1 ? "Changer" : nil
    }

    private func changer(_ idee: IdeeJournal, _ idees: [IdeeJournal]) {
        guard let suivante = PlanRepas.suivante(apres: idee, dans: idees) else { return }
        HapticService.shared.selection()
        withAnimation(reduire ? nil : Animation.kiwiVif) { apercu = suivante.id }
    }

    // MARK: La suite

    private var laSuite: some View {
        VStack(spacing: 0) {
            DSSectionHeader(titre: "Aller plus loin")
            DSGroupedList {
                Button {
                    HapticService.shared.selection()
                    comprendre()
                } label: {
                    PlanLigne(titre: "Comprendre mon plan", detail: "Ce qui relie tes apports, tes habitudes et ton objectif") {
                        DSTuileIcone(icone: "point.3.connected.trianglepath.dotted", taille: 48)
                    }
                }
                .buttonStyle(.dsPress)
                .accessibilityIdentifier("plan.comprendre")
                DSSeparator(retrait: 76)
                Button {
                    HapticService.shared.selection()
                    NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.suivi.rawValue)
                } label: {
                    PlanLigne(titre: "Suivre tes apports", detail: "Tes sept derniers jours, dans Progrès") {
                        DSTuileIcone(icone: "chart.xyaxis.line", taille: 48)
                    }
                }
                .buttonStyle(.dsPress)
                .accessibilityIdentifier("plan.progres")
            }
        }
        .kiwiEntrance(4)
    }

    private func note(_ texte: String) -> some View {
        Text(texte)
            .font(.dsLegende)
            .tracking(DSTracking.legende)
            .foregroundStyle(Color.dsSecondaire)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 12)
    }
}

// MARK: - Une ligne de la page

struct PlanLigne<Icone: View>: View {
    let titre: String
    let detail: String
    @ViewBuilder let icone: () -> Icone

    var body: some View {
        HStack(spacing: 12) {
            icone().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(titre)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text(detail)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            DSChevron()
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}
