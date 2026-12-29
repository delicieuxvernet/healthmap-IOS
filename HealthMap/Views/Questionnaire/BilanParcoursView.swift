import SwiftUI

// MARK: - Le questionnaire en quatre étapes (refonte du 1er octobre 2026)
//
// Remplace l'ancien parcours (une question par écran, retiré en 2.2.0). Ce que la
// refonte change, d'après les retours d'Arthur :
//
//   • on sait où on en est : quatre segments qui ne repartent jamais de zéro,
//     le nom de l'étape, le temps qui reste ;
//   • on sait à quoi ça sert : une raison sous chaque titre, et une carte qui
//     dit ce que la réponse vient d'apprendre (la bulle du kiwi, `BilanKiwi`) ;
//   • ça paraît plus court : une vingtaine d'écrans à thème au lieu d'une
//     trentaine de questions, sans animation imposée entre deux sections ;
//   • on ne le quitte plus par accident, et on reprend là où on s'est arrêté.
//
// Les DONNÉES, elles, ne changent pas : mêmes clés, mêmes valeurs, même envoi
// (`QuestionnaireViewModel.submitQuestionnaire`). La couche données vit dans le
// ViewModel et dans `ParcoursBilan` ; cette vue ne fait que la présentation.
//
// Verre liquide (2 octobre 2026) : le fond est celui de l'app, les halos qui
// respirent, et c'est LEUR teinte qui dit l'étape (ciel, aube, orchidée, kiwi),
// en fondu de 0,9 s. Les réponses sont en verre clair, l'action du bas en
// verre vert. Les écrans se suivent sur la glisse des pages (`kiwiGlisse`).
//
// Questionnaire ludique (3 octobre 2026) : un chemin à quatre stations dans
// l'en-tête, le kiwi qui parle sur chaque écran, une question à la fois, et
// une journée de repas sous un ciel qui passe du matin au soir
// (`BilanLudique.swift`).
struct BilanParcoursView: View {
    @EnvironmentObject var viewModel: QuestionnaireViewModel
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Sens de la dernière navigation : l'écran entre par la droite en
    /// avançant, par la gauche en reculant.
    @State private var versLAvant = true
    @State private var confirmeFermeture = false
    @State private var debutTrace = false
    /// L'écran courant a fini d'arriver : c'est là que le clavier peut monter.
    @State private var ecranPose = true

    private var ecran: EcranBilan { viewModel.ecran }
    private var teinte: TeinteBilan { ecran.teinte }

    var body: some View {
        ZStack {
            fond

            if viewModel.isSubmitting || viewModel.suiteEnPreparation {
                BilanEnvoiView(enregistre: viewModel.suiteEnPreparation, plusTard: fermer)
            } else {
                VStack(spacing: 0) {
                    enTete
                    corps
                    pied
                }
            }
        }
        .environment(\.teinteBilan, teinte)
        // La teinte du fond suit l'étape, pour tout ce que la feuille contient.
        .environment(\.verreTeinte, ecran.teinteVerre)
        .environment(\.bilanEcranPose, ecranPose)
        .onAppear {
            // Le prénom que le compte connaît déjà (inscription par e-mail ou
            // Sign in with Apple) est repris tel quel : son écran ne se montre
            // pas (App Review, Guideline 4).
            let prenomDuCompte = dashboardVM.firstName
            if !prenomDuCompte.isEmpty {
                viewModel.adopterPrenomDuCompte(prenomDuCompte)
            }
            if !debutTrace {
                debutTrace = true
                // Un envoi arrivé pendant que la feuille était fermée est fini.
                if !viewModel.isSubmitting { viewModel.suiteEnPreparation = false }
                AnalyticsService.shared.track(.questionnaireStarted, properties: nil)
            }
        }
        // Le film se fond par-dessus la feuille : pas de glissement, il ouvre
        // sur le noir.
        .fullScreenCover(item: $viewModel.filmPret) { film in
            FilmBilanView(film: film, bouton: boutonDuFilm(film)) { auBout in
                sortirDuFilm(film, auBout: auBout)
            }
            .onDisappear(perform: filmSorti)
            .presentationBackground(.clear)
        }
        .confirmationDialog(
            "Quitter le bilan ?",
            isPresented: $confirmeFermeture,
            titleVisibility: .visible
        ) {
            Button("Reprendre plus tard") { fermer() }
            Button("Continuer mon bilan", role: .cancel) { }
        } message: {
            Text(messageDeFermeture)
        }
    }

    // MARK: - Fond

    /// Le fond de verre de l'app. Ses halos prennent la teinte de l'étape
    /// (lue dans l'environnement) : c'est ce qui change quand on change de
    /// chapitre. Le fondu d'une teinte à l'autre est celui de `VerreFond`.
    private var fond: some View {
        VerreFond()
    }

    // MARK: - En-tête

    private var enTete: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                if ecran == .accueil {
                    Color.clear
                        .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                    Spacer(minLength: 0)
                } else {
                    Button {
                        reculer()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.dsAccent)
                            .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                    .accessibilityLabel("Retour")

                    // Le chemin des quatre étapes (questionnaire ludique,
                    // 3 octobre 2026) à la place de la barre à segments.
                    BilanChemin(
                        avancements: ParcoursBilan.avancements(ecran: ecran, viewModel.contexteBilan),
                        courante: ParcoursBilan.rangEtape(ecran)
                    )
                }

                // La seule sortie avec « Explorer d'abord » : la feuille ne se
                // ferme pas en glissant, la croix confirme avant de quitter.
                DSCloseButton { demanderFermeture() }
            }

            if let chapitre {
                HStack(alignment: .center, spacing: 6) {
                    Text(chapitre)
                        .font(Font.dsLegendeMoyenne.weight(.semibold))
                        .foregroundStyle(teinte.encre)
                    if !viewModel.resteDuParcours.isEmpty {
                        Text("· \(viewModel.resteDuParcours)")
                            .font(.dsLegende)
                            .foregroundStyle(Color.dsSecondaire)
                    }
                    Spacer(minLength: 6)
                    pilule
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chapitreVocal(chapitre))
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
    }

    /// La même ligne, dite à voix haute : « ~2 min » se lit mal.
    private func chapitreVocal(_ chapitre: String) -> String {
        var phrase = chapitre
        let reste = ParcoursBilan.texteResteVocal(
            secondes: ParcoursBilan.secondesRestantes(depuis: ecran, viewModel.contexteBilan)
        )
        if !reste.isEmpty { phrase += ", \(reste)" }
        let pistes = viewModel.lectureBilan.pistes.count
        if pistes > 0 { phrase += pistes == 1 ? ", 1 piste repérée" : ", \(pistes) pistes repérées" }
        return phrase
    }

    /// Le nom de l'étape en cours. `nil` sur l'accueil et sur la fin.
    private var chapitre: String? {
        if let etape = ecran.etape { return etape.titre }
        return ecran.estAffinage ? "Pour affiner" : nil
    }

    /// « 2 pistes » : ce que les réponses ont déjà fait apparaître.
    @ViewBuilder
    private var pilule: some View {
        let nombre = viewModel.lectureBilan.pistes.count
        if nombre > 0 {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Verre.iconeNeutre)
                Text(nombre == 1 ? "1 piste" : "\(nombre) pistes")
                    .font(.system(.caption, design: .default).weight(.semibold))
                    .foregroundStyle(Color.dsTexte)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .verreClair()
            .kiwiImpulsion(nombre)
            .transition(.opacity)
        }
    }

    // MARK: - Corps

    private var corps: some View {
        ZStack {
            BilanEcranView(ecran: ecran, avancer: avancer)
                .id(identite)
                .transition(transition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // L'écran qui glisse ne passe ni sur l'en-tête ni sur le bouton.
        .clipped()
    }

    /// Les quatre repas partagent la même identité : passer de l'un à l'autre
    /// change le contenu sans faire glisser l'écran.
    private var identite: String {
        ecran.repas == nil ? ecran.rawValue : "repas"
    }

    private var transition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: versLAvant ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: versLAvant ? .leading : .trailing).combined(with: .opacity)
        )
    }

    /// Les écrans sont des pages : ils se suivent sur la glisse.
    private var animationDEcran: Animation {
        reduceMotion ? Animation.kiwiSoft : Animation.kiwiGlisse
    }

    // MARK: - Pied

    private var pied: some View {
        VStack(spacing: 0) {
            if ecran == .fin, let erreur = viewModel.errorMessage {
                echecDEnvoi(erreur)
            }

            Button {
                avancer()
            } label: {
                // Le bouton reste vert d'un bout à l'autre : la couleur de
                // l'étape habille l'écran, pas ce qui fait avancer. Verre
                // teinté vert quand on peut avancer ; verre clair, libellé
                // estompé, tant que l'écran attend une réponse.
                Text(libelleDuBouton)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(viewModel.ecranComplet ? Color.white : Color.dsTertiaire)
                    .frame(maxWidth: .infinity)
                    .frame(height: Verre.hauteurAction)
                    .verre(
                        viewModel.ecranComplet ? VerreMatiere.principal : VerreMatiere.clair,
                        forme: Capsule(style: .continuous)
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.dsPress)
            .disabled(!viewModel.ecranComplet)
            .animation(reduceMotion ? nil : Animation.kiwiVif, value: viewModel.ecranComplet)
            .accessibilityHint(viewModel.ecranComplet ? "" : "Réponds d'abord aux questions de cet écran.")

            if ecran == .accueil && !dashboardVM.bilanComplete {
                lien("Explorer d'abord", indication: "Découvre l'app d'abord, ton bilan t'attendra ici.") {
                    HapticService.shared.tap()
                    fermer()
                }
            } else if ecran == .fin && viewModel.resteAAffiner {
                lien("Affiner d'abord", indication: "Quelques questions de plus sur tes traitements et tes habitudes à table.") {
                    affiner()
                }
            }
        }
        .padding(.horizontal, DS.marge)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    /// L'envoi n'est pas passé : dit ici, au-dessus du bouton qui réessaie,
    /// sans fenêtre à fermer.
    private func echecDEnvoi(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .foregroundStyle(Color.dsAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsTexte)
                if !viewModel.sousAgeMinimum {
                    Text("Tes réponses sont gardées sur ton téléphone.")
                        .font(.dsLegende)
                        .foregroundStyle(Color.dsSecondaire)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .verreCarte()
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }

    private func lien(_ titre: String, indication: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(titre)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(maxWidth: .infinity)
                .frame(height: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityHint(indication)
    }

    private var libelleDuBouton: String {
        switch ecran {
        case .accueil: return "Commencer"
        case .provisoire: return "Passer à table"
        case .petitDej, .midi, .gouter:
            let suivant = ParcoursBilan.suivant(apres: ecran, viewModel.contexteBilan)?.repas
            return suivant.map { "Repas suivant : \($0.onglet)" } ?? "Repas suivant"
        case .soir: return "J'ai fini ma journée"
        case .fin: return viewModel.errorMessage == nil ? "Voir mon bilan" : "Réessayer"
        default:
            return ParcoursBilan.suivant(apres: ecran, viewModel.contexteBilan) == .fin ? "Terminer" : "Continuer"
        }
    }

    // MARK: - Navigation

    private func avancer() {
        guard viewModel.ecranComplet else { return }
        if ecran == .fin {
            HapticService.shared.strong()
            envoyer()
            return
        }

        versLAvant = true
        var avance = false
        glisser { avance = viewModel.ecranSuivant() }
        guard avance else { return }
        // Une étape qui se ferme se fête ; le reste se contente d'un appui.
        if viewModel.ecran.estFinDEtape || viewModel.ecran == .fin {
            HapticService.shared.success()
        } else {
            HapticService.shared.primary()
        }
    }

    private func reculer() {
        HapticService.shared.tap()
        versLAvant = false
        glisser { viewModel.ecranPrecedent() }
    }

    private func affiner() {
        HapticService.shared.primary()
        versLAvant = true
        glisser { viewModel.affiner() }
    }

    /// Change d'écran, et dit quand le nouveau a fini d'arriver.
    private func glisser(_ changement: () -> Void) {
        ecranPose = false
        withAnimation(animationDEcran, completionCriteria: .logicallyComplete) {
            changement()
        } completion: {
            ecranPose = true
        }
    }

    // MARK: - Fermeture

    /// Tant que rien n'a été répondu, la croix sort sans friction ; ensuite
    /// elle confirme, pour qu'un geste malheureux ne coûte pas le fil.
    private func demanderFermeture() {
        HapticService.shared.tap()
        if ecran == .accueil && ParcoursBilan.rienDeRepondu(viewModel.contexteBilan) {
            fermer()
        } else {
            confirmeFermeture = true
        }
    }

    private var messageDeFermeture: String {
        if let etape = ecran.etape {
            return "Tes réponses sont gardées. Tu reprendras là où tu en es, à l'étape \(etape.numero) sur \(EtapeBilan.allCases.count)."
        }
        return "Tes réponses sont gardées. Tu reprendras là où tu en es."
    }

    /// Referme la feuille. Le brouillon est sauvegardé en continu par le
    /// ViewModel, écran courant compris : rien n'est perdu.
    private func fermer() {
        dashboardVM.questionnaireOuvert = false
    }

    // MARK: - Envoi du bilan

    /// Sauvegarde confirmée par le serveur, scores locaux calculés AVANT de
    /// basculer, puis l'analyse part en parallèle. Pendant qu'elle travaille,
    /// le film raconte ce qu'on vient d'apprendre ; la feuille se referme à sa
    /// fin (ou tout de suite s'il n'est pas là).
    ///
    /// Sur une connexion lente, la feuille peut se refermer pendant l'envoi :
    /// tout passe donc par les deux modèles, jamais par l'état de cette vue.
    private func envoyer() {
        guard !viewModel.isSubmitting, !viewModel.suiteEnPreparation else { return }
        let questionnaire = viewModel, tableau = dashboardVM
        Task {
            guard await questionnaire.submitQuestionnaire() else {
                HapticService.shared.error()
                return
            }
            HapticService.shared.success()
            tableau.adopterQuestionnaire(questionnaire.profile)
            tableau.computeLocalScores()
            tableau.hasCompletedQuestionnaire = true
            // Le récap animé se jouera dès que le bilan arrivera.
            tableau.recapArme = true
            // Feuille refermée pendant l'envoi : le bilan suit son cours, et
            // aucun film ne se lance sur un écran qui n'est plus là (il
            // retiendrait le résultat sans jamais finir).
            guard tableau.questionnaireOuvert else {
                await tableau.triggerAnalysis()
                return
            }
            tableau.filmCommence()
            Task { await tableau.triggerAnalysis() }
            guard let pret = await tableau.filmDeFin(), tableau.questionnaireOuvert else {
                tableau.filmTermine()
                return
            }
            var sansGlisser = Transaction()
            sansGlisser.disablesAnimations = true
            withTransaction(sansGlisser) { questionnaire.filmPret = pret }
        }
    }

    // MARK: - Le film

    /// Noter un repas n'est possible que si rien n'attend : au tout premier
    /// bilan, l'écran qui suit est le bilan.
    private func meneAuRepas(_ film: FilmBilan) -> Bool {
        dashboardVM.bilanDejaRecu && film.scenes.last?.bouton == "Noter un repas"
    }

    private func boutonDuFilm(_ film: FilmBilan) -> String {
        meneAuRepas(film) ? "Noter un repas" : "Voir mon bilan"
    }

    private func sortirDuFilm(_ film: FilmBilan, auBout: Bool) {
        if auBout {
            viewModel.destinationApresLeFilm = meneAuRepas(film) ? .scanner : .bilan
        }
        dashboardVM.filmTermine()
    }

    /// Le film et la feuille ont quitté l'écran : c'est là qu'on change
    /// d'onglet, pas au bout d'un délai deviné.
    private func filmSorti() {
        viewModel.filmPret = nil
        guard let destination = viewModel.destinationApresLeFilm else { return }
        viewModel.destinationApresLeFilm = nil
        NotificationCenter.default.post(name: .healthmapNavigateToTab, object: destination.rawValue)
    }
}

#Preview {
    BilanParcoursView()
        .environmentObject(QuestionnaireViewModel())
        .environmentObject(DashboardViewModel())
}
