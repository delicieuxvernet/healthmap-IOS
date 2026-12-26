import SwiftUI
import Combine

// MARK: - Le héros de l'onglet : mon rituel du jour
//
// Une seule carte : ce que je prends, ce qui est déjà pris, la série, et de quoi
// changer la liste ou l'heure. Sans rituel, la même carte guide sa création, et
// c'est la seule porte (avant, « Créer un rappel » et « Créer mon rituel » se
// suivaient et menaient au même endroit).

struct MonRituelView: View {
    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.estOngletActif) private var actif
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduire
    @Environment(\.dynamicTypeSize) private var taille
    @ObservedObject private var rappel = RappelRituel.shared
    @ObservedObject private var choix = ChoixRituel.partage

    /// Les prises proposées par le bilan, relues avec les coches.
    @State private var duBilan: [SuiviEngineV4.RituelItem] = []
    @State private var cochees: Set<String> = []
    @State private var serie = 0
    @State private var feuille: Feuille?

    private enum Feuille: String, Identifiable {
        case creation, modification, rappel
        var id: String { rawValue }
    }

    /// Change quand le bilan apporte d'autres compléments, ou un autre moment.
    private var signatureDuBilan: String {
        (dashboardVM.analysisV2?.complements?.complements ?? [])
            .map { "\($0.id ?? "")\($0.momentPrise ?? "")" }
            .joined(separator: "|")
    }

    var body: some View {
        let prises = RituelDuJour.prises(bilan: duBilan, personnels: choix.personnels, cochees: cochees)
        return VStack(spacing: 0) {
            if prises.isEmpty {
                creation
            } else {
                rituel(prises)
            }
        }
        .signaleSesFeuilles("complements.rituel", ouverte: feuille != nil)
        .sheet(item: $feuille) { feuilleVue($0) }
        .onAppear {
            choix.actualiser()
            relire()
        }
        .onChange(of: signatureDuBilan) { _, _ in relire() }
        // Coché depuis un widget ou une autre page.
        .onReceive(NotificationCenter.default.publisher(for: .healthmapRituelModifie).receive(on: RunLoop.main)) { _ in
            relire()
        }
        // Minuit, changement de fuseau ou d'heure : la clé du jour a pu changer.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            relire()
        }
        .task(id: actif && phase == .active) {
            guard actif, phase == .active else { return }
            choix.actualiser()
            relire()
            await rappel.actualiser()
        }
    }

    // MARK: Le rituel existe

    private func rituel(_ prises: [PriseDuRituel]) -> some View {
        let faites = prises.filter(\.faite).count
        let complet = faites == prises.count
        return VStack(alignment: .leading, spacing: 0) {
            enTete(prises, faites: faites, complet: complet)
            VStack(spacing: 0) {
                ForEach(Array(prises.enumerated()), id: \.element.id) { rang, prise in
                    if rang > 0 { DSSeparator(retrait: 52) }
                    ligne(prise, seuleRestante: faites == prises.count - 1)
                }
            }
            .padding(.top, 8)
            if let titre = RituelDuJour.titreAction(faites: faites, total: prises.count) {
                DSBarreEncre(titre: titre, accessoire: "checkmark") { noterLeReste(prises) }
                    .accessibilityIdentifier("rituel.prise")
                    .padding(.top, 8)
                    .transition(.opacity)
            }
            reglages.padding(.top, 12)
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarte(teinte: complet ? Color.dsCouvert.opacity(0.22) : Color.teinteIode.opacity(0.20))
    }

    private func enTete(_ prises: [PriseDuRituel], faites: Int, complet: Bool) -> some View {
        let vedette = prises.first { !$0.faite } ?? prises[0]
        return DSLigneOuColonne(espacement: 8) {
            VStack(alignment: .leading, spacing: 4) {
                surtitre
                DSGrandChiffre(valeur: "\(faites)", unite: "sur \(prises.count)",
                               couleur: complet ? .dsCouvertTexte : .dsTexte)
                Text(RituelDuJour.phrase(faites: faites, total: prises.count))
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
                if let libelle = SerieRituel.libelle(serie) {
                    Text(libelle)
                        .font(.dsLegendeMoyenne)
                        .foregroundStyle(Color.dsCouvertTexte)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !taille.isAccessibilitySize {
                RituelIllustration(nom: vedette.image, cote: 112)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var surtitre: some View {
        Text("Mon rituel du jour")
            .font(.dsSousTitreFort)
            .tracking(DSTracking.sousTitre)
            .foregroundStyle(Color.dsAccent)
            .accessibilityAddTraits(.isHeader)
    }

    private func ligne(_ prise: PriseDuRituel, seuleRestante: Bool) -> some View {
        Button {
            basculer(prise, termine: !prise.faite && seuleRestante)
        } label: {
            HStack(spacing: 12) {
                Image(prise.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(prise.nom)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(prise.precision)
                        .font(.dsLegende)
                        .tracking(DSTracking.legende)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                CocheRituel(faite: prise.faite)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(prise.nom), \(prise.precision)")
        .accessibilityValue(prise.faite ? "Pris" : "À prendre")
        .accessibilityHint(prise.faite ? "Annule la prise" : "Note la prise")
    }

    // MARK: Pas encore de rituel

    private var creation: some View {
        VStack(alignment: .leading, spacing: 16) {
            DSLigneOuColonne(espacement: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    surtitre
                    Text("À ton rythme")
                        .font(.dsGrandTitre)
                        .tracking(DSTracking.grandTitre)
                        .foregroundStyle(Color.dsTexte)
                    Text("Choisis ce que tu prends déjà, puis ton heure. Ensuite, un toucher suffit pour noter ta prise.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !taille.isAccessibilitySize {
                    RituelIllustration(nom: "RituelCapsules", cote: 112)
                }
            }
            DSBarreEncre(titre: "Créer mon rituel", icone: "plus") { feuille = .creation }
                .accessibilityIdentifier("rituel.creer")
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarte(teinte: Color.teinteIode.opacity(0.20))
    }

    // MARK: Changer l'heure, changer la liste

    /// Une heure est posée, mais aucune notification ne partira.
    private var rappelCoupe: Bool {
        rappel.programme != nil && (rappel.acces == .refuseParIOS || rappel.acces == .coupeDansKiwio)
    }

    private var titreDuRappel: String {
        if let horaire = rappel.horaire { return horaire }
        return rappelCoupe ? "Rappel coupé" : "Me le rappeler"
    }

    private var reglages: some View {
        VStack(alignment: .leading, spacing: 8) {
            DSLigneOuColonne(espacement: 8) {
                petitBouton(titreDuRappel, symbole: rappelCoupe ? "bell.slash" : "bell") { feuille = .rappel }
                    .accessibilityLabel(rappel.horaire.map { "Rappel à \($0)" } ?? titreDuRappel)
                    .accessibilityHint("Règle l'heure du rappel")
                petitBouton("Modifier", symbole: "slider.horizontal.3") { feuille = .modification }
                    .accessibilityLabel("Modifier mon rituel")
            }
            if rappelCoupe {
                Text(rappel.acces == .refuseParIOS
                     ? "Les notifications sont coupées dans les réglages de l'iPhone : le rappel ne partira pas."
                     : "Les notifications sont coupées dans Kiwio : le rappel ne partira pas.")
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func petitBouton(_ titre: String, symbole: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.shared.tap()
            action()
        } label: {
            Label(titre, systemImage: symbole)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsTexte)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                .background(Color.dsRemplissage, in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.dsPress)
    }

    @ViewBuilder
    private func feuilleVue(_ feuille: Feuille) -> some View {
        switch feuille {
        case .creation: RituelEditionSheet(duBilan: duBilan, guidee: true)
        case .modification: RituelEditionSheet(duBilan: duBilan, guidee: false)
        case .rappel: RappelRituelSheet()
        }
    }

    // MARK: Actions

    /// Tout se relit au même endroit : les prises du bilan, les coches du jour
    /// et la série ne peuvent pas se contredire.
    private func relire() {
        let prises = SuiviEngineV4.complementsRituel(complements: dashboardVM.analysisV2?.complements).items
        let coches = RituelStore.todayChecked()
        let jours = SerieRituel.actuelle()
        if duBilan != prises { duBilan = prises }
        if cochees != coches { cochees = coches }
        if serie != jours { serie = jours }
    }

    private func basculer(_ prise: PriseDuRituel, termine: Bool) {
        if termine { HapticService.shared.success() } else { HapticService.shared.selection() }
        withAnimation(reduire ? nil : .kiwiVif) {
            RituelStore.toggle(id: prise.id)
            relire()
        }
        prevenir()
    }

    private func noterLeReste(_ prises: [PriseDuRituel]) {
        // Les coches sont relues ici : un widget a pu en poser une entre-temps,
        // et y toucher de nouveau l'annulerait.
        let dejaPrises = RituelStore.todayChecked()
        withAnimation(reduire ? nil : .kiwiVif) {
            for prise in prises where !dejaPrises.contains(prise.id) {
                RituelStore.toggle(id: prise.id)
            }
            relire()
        }
        HapticService.shared.success()
        prevenir()
    }

    private func prevenir() {
        NotificationCenter.default.post(name: .healthmapRituelModifie, object: nil)
        SynchroWidgets.rafraichir()
    }
}

// MARK: - Créer ou modifier le rituel

/// La création se fait en deux temps, dans la même feuille : ce que je prends,
/// puis l'heure. La modification s'arrête au premier.
struct RituelEditionSheet: View {
    let duBilan: [SuiviEngineV4.RituelItem]
    let guidee: Bool

    @ObservedObject private var choix = ChoixRituel.partage
    @ObservedObject private var rappel = RappelRituel.shared
    @Environment(\.dismiss) private var fermer
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var aLHeure = false

    private var idsDuBilan: Set<String> { Set(duBilan.map(\.id)) }
    private var vide: Bool { choix.personnels.isEmpty && duBilan.isEmpty }

    private var titre: String {
        if !guidee { return "Mon rituel" }
        return aLHeure ? "À quelle heure ?" : "Que prends-tu déjà ?"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if guidee {
                        Text(aLHeure ? "Étape 2 sur 2" : "Étape 1 sur 2")
                            .font(.dsSousTitreFort)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsAccent)
                    }
                    Text(titre)
                        .font(.dsGrandTitre)
                        .tracking(DSTracking.grandTitre)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                DSCloseButton { fermer() }
                    .disabled(rappel.enregistrement)
            }
            .padding(.horizontal, DS.marge)
            .padding(.top, 20)
            .padding(.bottom, 12)

            if aLHeure {
                etapeHeure.transition(.opacity)
            } else {
                etapeChoix.transition(.opacity)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .verreFeuille()
        .interactiveDismissDisabled(rappel.enregistrement)
        .onAppear { choix.actualiser() }
    }

    private var etapeChoix: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Coche seulement ce que tu prends déjà. Tes choix restent sur ton iPhone. Ce n'est pas une recommandation.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                    DSGroupedList {
                        ForEach(Array(NutrientID.allCases.enumerated()), id: \.element.id) { rang, id in
                            if rang > 0 { DSSeparator(retrait: 68) }
                            ligne(id)
                        }
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.bottom, 20)
                .containerRelativeFrame(.horizontal)
            }
            DSCapsuleButton(titre: guidee ? "Choisir mon heure" : "Terminé", hauteur: Verre.hauteurAction) {
                HapticService.shared.selection()
                if guidee {
                    withAnimation(reduire ? nil : .kiwiFluide) { aLHeure = true }
                } else {
                    fermer()
                }
            }
            .disabled(guidee && vide)
            .opacity(guidee && vide ? 0.45 : 1)
            .padding(.horizontal, DS.marge)
            .padding(.vertical, 12)
        }
    }

    private func ligne(_ id: NutrientID) -> some View {
        let propose = idsDuBilan.contains(id.rawValue)
        let choisi = propose || choix.personnels.contains(id)
        return Button {
            HapticService.shared.selection()
            withAnimation(reduire ? nil : .kiwiVif) { choix.basculer(id) }
        } label: {
            HStack(spacing: 12) {
                Image(GuideMarques.image(id))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SupplementEngine.nutrientLabel(for: id))
                        .font(.dsCorps)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    if propose {
                        Text("Déjà là, proposé par ton bilan")
                            .font(.dsLegende)
                            .tracking(DSTracking.legende)
                            .foregroundStyle(Color.dsSecondaire)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: choisi ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(propose ? Color.dsTertiaire : (choisi ? Color.dsAccent : Color.dsTertiaire))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .disabled(propose)
        .accessibilityAddTraits(choisi ? .isSelected : [])
    }

    private var etapeHeure: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.interCarte) {
                ApercuRappelRituel()
                ReglageRappelRituel { fermer() }
                if rappel.programme == nil {
                    Button { fermer() } label: {
                        Text("Sans rappel pour l'instant")
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsSecondaire)
                            .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                    .disabled(rappel.enregistrement)
                }
            }
            .padding(.horizontal, DS.marge)
            .padding(.bottom, DS.marge)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
