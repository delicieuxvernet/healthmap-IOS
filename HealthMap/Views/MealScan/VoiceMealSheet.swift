import SwiftUI

/// La fonction phare de Kiwio : on dicte son repas, l'app compte les calories.
///
/// L'écoute vit hors de cette feuille (la bulle d'`EcouteDictee.swift`) : une
/// dictée y est transcrite, sur l'appareil, et la feuille monte avec ce texte.
/// Maquette « Motion v3 - Verre liquide » du 2 octobre 2026 : une feuille de
/// verre DÉTACHÉE des bords (marges de 8, rayon 44), posée en bas, à la taille
/// de ce qu'elle montre.
///   1. saisie    — « Écrire » du Journal : un champ, clavier levé.
///   1'. relecture — après une dictée : ce qui a été compris, modifiable, puis
///                  « Lancer l'analyse » ou « Recommencer la dictée ». Rien ne
///                  part au serveur (`parse-meal-voice`, payant) sans ce
///                  geste : une dictée ratée se corrige AVANT l'appel
///                  (retour d'Arthur, 7 octobre 2026).
///   2. analyse   — le texte relu ou écrit part au serveur.
///   3. résultat  — « Ton déjeuner » en UN SEUL écran, ajouté en un toucher
///                 (maquette « un toucher » validée par Arthur le 8 octobre
///                 2026 : « trop de freins, trop de clics »). Tout arrive déjà
///                 compté : une quantité non dite prend la portion standard,
///                 un aliment incertain la proposition la plus probable, un
///                 repas non dit celui de l'heure (le titre se touche pour le
///                 changer). Seuls ces doutes se montrent — point ambré,
///                 « Portion estimée » / « Type estimé », et leurs choix juste
///                 dessous, la réponse probable déjà cochée : un toucher
///                 corrige, sinon rien à faire. Toucher une ligne ouvre son
///                 réglage fin (règle graduée en grammes).
/// À l'ajout, la feuille redescend aussitôt : c'est la capsule du haut de
/// l'écran (`PastilleConfirmation`) qui confirme.
///
/// Cette vue ne calcule AUCUNE valeur nutritionnelle de son cru : tout part des
/// valeurs pour 100 g renvoyées par l'edge function (base CIQUAL/OpenFoodFacts),
/// et les lignes réellement enregistrées repassent par `get_food` comme un ajout
/// depuis la recherche.
struct VoiceMealSheet: View {

    let userId: String
    /// Jour sur lequel écrire — celui qu'affiche le journal, pas forcément
    /// aujourd'hui (dictée du dîner de la veille, saisie passé minuit).
    var jour: Date = Date()
    /// « Écrire » du Journal : la feuille s'ouvre sur un champ de texte, clavier
    /// levé, et analyse ce qui y est écrit — aucune transcription. La saisie vit
    /// ICI et non sur la page : l'app ignore la zone du clavier à sa racine, un
    /// champ posé sur la page finissait caché derrière lui, sans sortie.
    var saisieAuClavier = false
    /// Cibles du jour (profil) : les étiquettes de « ce que le repas apporte »
    /// disent à VoiceOver quelle part de la journée ce repas couvre. `nil` =
    /// les grammes seuls : jamais d'objectif inventé.
    var cibleProteines: Int? = nil
    var cibleGlucides: Int? = nil
    var cibleLipides: Int? = nil
    /// Ce que ce repas change aujourd'hui (apports, série), calculé par
    /// l'appelant sur le journal déjà chargé. `nil` = rien d'honnête à dire :
    /// la confirmation se contente alors de dire que c'est compté.
    var gratification: ((MealJournalService.MealRecord) -> GratificationRepas?)? = nil
    /// La dictée, déjà transcrite sous la bulle : la feuille monte directement
    /// sur sa relecture (ou sur l'échec). `nil` : la feuille fait le travail
    /// elle-même (saisie au clavier).
    var depart: Depart? = nil
    /// « Recommencer la dictée » : la feuille redescend et l'appelant rouvre
    /// aussitôt la bulle. `nil` (saisie au clavier) : la feuille se referme
    /// seulement.
    var onRedicter: (() -> Void)? = nil
    /// Capture audio possédée par l'appelant. Elle est injectée — et non créée
    /// ici — pour que la dictée puisse DÉMARRER sur l'accueil, le doigt posé sur
    /// « Dicte ton repas », et se terminer dans cette feuille.
    @ObservedObject var speech: SpeechCaptureService
    /// Appelé après enregistrement, juste avant que la feuille ne redescende.
    var onAdded: (Ajout) -> Void
    /// La limite gratuite du jour est atteinte (429 du serveur, non-abonné) :
    /// la feuille redescend et l'appelant ouvre la feuille Premium « Oups ! »
    /// (`LimiteDuJour`), au lieu d'un message d'erreur sans issue.
    var onLimiteAtteinte: (() -> Void)? = nil

    /// Ce que la feuille vient d'enregistrer.
    struct Ajout: Equatable {
        let nombre: Int
        let kcal: Int
        let creneau: MealJournalService.MealSlot
        /// « Fer et vitamine C en hausse » : ce que la capsule de confirmation
        /// dit sous son titre.
        let sousLigne: String
    }

    /// Ce qu'une dictée a donné avant que la feuille ne monte : un texte à
    /// relire, ou un échec de transcription. Jamais une analyse : le serveur
    /// n'est appelé qu'une fois le texte relu.
    enum Depart: Equatable {
        case transcription(String)
        case echec(message: String, transcript: String)
        /// Le serveur refuse : limite du jour atteinte (HTTP 429).
        case limiteAtteinte(transcript: String)
    }

    @Environment(\.dismiss) private var dismiss
    /// L'étape « vérifier » du tutoriel pose sa bulle sous la feuille.
    @ObservedObject private var tutoriel = TutorielService.partage

    @State private var phase: Phase = .analyzing
    /// `depart` a été appliqué (une fois, à l'apparition).
    @State private var amorce = false
    @State private var texteEcrit = ""
    @FocusState private var champActif: Bool
    /// « Recommencer la dictée » : à la disparition, la feuille passe la main
    /// à l'appelant au lieu de clore la dictée.
    @State private var redicter = false
    @State private var items: [VoiceMealService.Item] = []
    @State private var grams: [Int: Double] = [:]      // index item → grammes retenus
    @State private var removed: Set<Int> = []
    // Quantités en unités (« 2 œufs », « 1 banane ») — voir UnitPortionCatalog.
    // Les grammes restent la seule valeur enregistrée ; l'unité n'est qu'une
    // façon de les choisir. `tailles` = index de la taille retenue (petit /
    // moyen / gros), `enGrammes` = aliments que l'utilisateur préfère peser.
    @State private var unites: [Int: UnitPortionCatalog.Unite] = [:]
    @State private var tailles: [Int: Int] = [:]
    @State private var enGrammes: Set<Int> = []
    /// Quantités non dites, pré-remplies avec la portion standard et pas
    /// encore touchées : la ligne dit « Portion estimée ».
    @State private var estimees: Set<Int> = []
    /// Lignes dont les choix (portions, aliments) restent posés sous la ligne
    /// repliée. Un doute tranché les replie, après un court instant pour que
    /// la coche se voie.
    @State private var choixQuantiteVisibles: Set<Int> = []
    @State private var choixAlimentVisibles: Set<Int> = []
    /// Index de la seule ligne déployée (réglage fin). Une seule à la fois :
    /// deux règles ouvertes, et on ne sait plus laquelle on tient.
    @State private var deployee: Int?
    /// Repas retenu : celui du vocal, sinon celui de l'heure. Plus jamais
    /// deviné EN SILENCE (retour d'Arthur, 30 sept. 2026 — « il faut que je
    /// puisse choisir ») : il est le titre de la feuille, et le titre se
    /// touche pour en changer (8 oct. 2026 : plus d'action bloquée pour lui).
    @State private var slot: MealJournalService.MealSlot?
    /// Vrai quand le repas vient du vocal (« ce midi »).
    @State private var slotDit = false
    /// Aliments « à vérifier » que la personne a tranchés (gardés ou remplacés).
    /// Non tranché, un aliment à vérifier compte avec la proposition la plus
    /// probable, et sa ligne dit « Type estimé ».
    @State private var confirmes: Set<Int> = []
    /// Aliment pour lequel la recherche de remplacement est ouverte.
    @State private var remplacementPour: RemplacementCible?
    @State private var remplacements = RemplacementsDictee()
    @State private var ajoutEnCours = false
    @State private var fiches: [String: Task<MealJournalService.FoodDetail?, Never>] = [:]
    @State private var errorMessage: String?
    @State private var isSaving = false
    /// Ce qui a raté : chaque panne a sa phrase et sa suite, jamais un bouton
    /// voué à l'échec.
    @State private var panne: Panne = .analyse
    /// L'analyse en route : annulée par la personne, ou quand la feuille part.
    @State private var tacheAnalyse: Task<Void, Never>?
    /// L'aliment choisi en remplacement n'a pas pu être chargé.
    @State private var remplacementRate = false
    /// Aliments extraits au-delà du plafond serveur, donc non analysés.
    /// La coupe ne doit JAMAIS être silencieuse (règle du 2 août 2026).
    @State private var alimentsIgnoresServeur = 0

    /// Dernière transcription obtenue : permet de relancer l'analyse après un
    /// échec serveur sans redemander à l'utilisateur de reparler.
    @State private var dernierTranscript = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let journal = MealJournalService.shared

    // Plus de phase « écoute » ici : depuis le 2 août 2026, l'enregistrement
    // vit ENTIÈREMENT sur l'accueil. Depuis le 2 octobre 2026, la
    // transcription d'une dictée aussi (sous la bulle). Depuis le 7 octobre,
    // la feuille s'ouvre sur `.relecture` : l'analyse n'est lancée qu'à la
    // demande. La phase « ajouté » (célébration dans la feuille, 1er octobre)
    // a disparu : la feuille redescend, la capsule du haut de l'écran confirme.
    enum Phase { case saisie, relecture, analyzing, results, failed }

    private enum Panne {
        /// Micro ou reconnaissance vocale refusés.
        case micro
        /// La dictée n'existe pas sur cet appareil : la refaire ne sert à rien.
        case sansDictee
        /// Rien entendu, ou coupée en route : aucun texte à reprendre.
        case rienEntendu
        /// Le texte est arrivé, aucun aliment dedans : le relancer tel quel
        /// donnerait la même réponse.
        case rienReconnu
        /// Limite du jour d'un abonné.
        case limite
        /// Réseau ou serveur : le même texte peut repartir.
        case analyse
        /// L'analyse a réussi, c'est l'ENREGISTREMENT qui a échoué : on propose
        /// de réenregistrer le repas tel qu'il a été corrigé, pas de relancer
        /// l'analyse (qui coûte une dictée et efface les corrections).
        case enregistrement
    }

    struct RemplacementCible: Identifiable {
        let index: Int?
        var id: Int? { index }
    }

    /// Marge entre la feuille et les bords de l'écran.
    private static let marge: CGFloat = 8
    /// Marge latérale du contenu, dans la feuille.
    private static let margeInterieure: CGFloat = 20

    // MARK: - Corps

    var body: some View {
        VStack(spacing: 8) {
            plaque
            // Étape « vérifier » du tutoriel : la bulle se pose sous la
            // feuille, sans voile — la seule question posée est déjà mise en
            // avant, et le bouton d'enregistrement reste accessible.
            if bulleDuTutoriel {
                TutorielBulleVerifier(service: tutoriel)
            }
        }
        .padding(.horizontal, bulleDuTutoriel ? 0 : Self.marge)
        .padding(.top, 6)
        .padding(.bottom, bulleDuTutoriel ? 0 : Self.marge)
        // La feuille se pose en bas, à la taille de ce qu'elle montre.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        // Au-dessus d'elle, la présentation est vide : presque rien, mais
        // touchable, pour que le glissé qui referme parte aussi de là.
        .background(Color.black.opacity(0.001))
        .ignoresSafeArea(.container, edges: bordsIgnores)
        // La présentation elle-même est transparente et sans poignée : la
        // feuille de verre dessine la sienne.
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled(isSaving)
        .sheet(item: $remplacementPour) { cible in
            RemplacementAlimentSheet(dit: cible.index.map { libelleDit($0) } ?? "",
                                     ajout: cible.index == nil) { hit in
                remplacementPour = nil
                if let index = cible.index {
                    remplacer(index, par: hit.id)
                } else {
                    ajouterAliment(hit.id)
                }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .verreFeuille()
        }
        // Le fond est celui de la feuille vocale, pas celui de la recherche
        // imbriquée. La vue translucide laisse voir le Journal au-dessus.
        .presentationBackground { Color.black.opacity(0.001).ignoresSafeArea() }
        .onAppear { amorcer() }
        .task { await demarrer() }
        .onDisappear {
            if !isSaving { interrompreFiches() }
            tacheAnalyse?.cancel()
            tacheAnalyse = nil
            remplacements = RemplacementsDictee()
            ajoutEnCours = false
            // On redicte : l'appelant rouvre la bulle, qui remet la capture à
            // zéro elle-même, et le tutoriel reste à son étape — la nouvelle
            // dictée y mène toujours.
            guard !redicter else { return }
            speech.reset()
            // Feuille refermée sans enregistrement : le tutoriel saute la
            // « valeur » (aucun repas) et passe à la suite.
            TutorielService.partage.dicteeAbandonnee()
        }
    }

    /// La bulle du tutoriel est à l'écran, sous la feuille.
    private var bulleDuTutoriel: Bool {
        phaseAffichee == .results && tutoriel.etape == .verifier
    }

    /// La feuille descend jusqu'à 8 pt du bord bas de l'écran. Avec la bulle
    /// du tutoriel dessous, elle reste dans la zone sûre.
    private var bordsIgnores: Edge.Set {
        bulleDuTutoriel ? [] : .bottom
    }

    /// Saisie au clavier : tant que rien n'a été envoyé, la feuille montre le
    /// champ — dès sa première image, sans passer par « analyse en cours ».
    /// Dictée : dès sa première image aussi, elle montre ce que la bulle a
    /// compris.
    private var phaseAffichee: Phase {
        if !amorce, let depart {
            switch depart {
            case .transcription: return .relecture
            case .echec, .limiteAtteinte: return .failed
            }
        }
        return saisieAuClavier && phase == .analyzing && dernierTranscript.isEmpty ? .saisie : phase
    }

    // MARK: - La feuille de verre

    private var plaque: some View {
        VStack(spacing: 0) {
            poignee
            contenuDePhase
        }
        .frame(maxWidth: .infinity)
        .verreFeuilleDetachee()
        .padding(.horizontal, bulleDuTutoriel ? Self.marge : 0)
        .animation(reduceMotion ? nil : Animation.kiwiFondu, value: phaseAffichee)
    }

    private var poignee: some View {
        Capsule(style: .continuous)
            .fill(Color.dsSecondaire.opacity(0.25))
            .frame(width: 36, height: 5)
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var contenuDePhase: some View {
        switch phaseAffichee {
        case .saisie:    saisieView
        case .relecture: relectureView
        case .analyzing: analyzingView
        case .results:   resultsView.disabled(isSaving)
        case .failed:    errorView
        }
    }

    /// Referme la feuille. Le voile de la dictée s'éteint avec elle, sans
    /// attendre qu'elle ait fini de descendre.
    private func fermer() {
        EcouteCentre.partage.fermer()
        dismiss()
    }

    // MARK: - 1. Saisie au clavier

    private var texteUtile: String {
        texteEcrit.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var saisieView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Écris ton repas")
                        .dsPolice(24, .bold)
                        .tracking(-0.6)
                        .foregroundStyle(Color.dsTexte)
                    Text("Comme tu le dirais : on identifie les aliments et les quantités.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                DSCloseButton { fermer() }
            }

            TextField("Ex. : 150 g de poulet, du riz, une orange", text: $texteEcrit, axis: .vertical)
                .font(.dsCorps)
                .lineLimit(3...8)
                .focused($champActif)
                .padding(DS.paddingCarte)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .dsCard()
                .padding(.top, 18)
                .accessibilityLabel("Écris ce que tu as mangé")
                .accessibilityIdentifier("journal.texte")

            piedDEnvoi(identifiant: "journal.texte")
                .padding(.top, 12)

            // Le clavier est levé : la feuille prend toute la hauteur, le
            // champ reste en haut.
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.margeInterieure)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .onAppear { champActif = true }
    }

    private func envoyerLeTexte() {
        let texte = texteUtile
        guard !texte.isEmpty, phaseAffichee == .saisie || phaseAffichee == .relecture else { return }
        if saisieAuClavier { HapticService.shared.primary() }
        champActif = false
        lancerLAnalyse(texte)
    }

    /// Le pied commun à « Écrire » et à la relecture d'une dictée (variante B
    /// validée par Arthur le 7 octobre 2026) : la même phrase, puis « Effacer »
    /// et « Lancer l'analyse ». Le texte se corrige à la main dans le champ
    /// au-dessus ; seul « Lancer l'analyse » appelle `parse-meal-voice`.
    private func piedDEnvoi(identifiant: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("C'est bien ça ? Rien ne part avant ton feu vert.")
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    effacerLeTexte()
                } label: {
                    Text("Effacer")
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                        .padding(.horizontal, 22)
                        .frame(height: DS.hauteurBouton)
                        .background { Color.clear.verreClair() }
                        .contentShape(Capsule())
                }
                .buttonStyle(.dsPress)
                .disabled(texteEcrit.isEmpty)
                .opacity(texteEcrit.isEmpty ? 0.5 : 1)
                .accessibilityHint("Vide le champ pour tout réécrire")
                .accessibilityIdentifier("\(identifiant).effacer")

                DSCapsuleButton(titre: "Lancer l'analyse") {
                    envoyerLeTexte()
                }
                .disabled(texteUtile.isEmpty)
                .opacity(texteUtile.isEmpty ? 0.5 : 1)
                .accessibilityHint("Envoie ce texte pour identifier les aliments et les quantités")
                .accessibilityIdentifier("\(identifiant).analyser")
            }
        }
    }

    /// « Effacer » : le champ se vide et le clavier se lève pour réécrire.
    private func effacerLeTexte() {
        HapticService.shared.tap()
        texteEcrit = ""
        champActif = true
    }

    /// Referme la feuille pour redicter. Avec un appelant qui sait rouvrir la
    /// bulle, elle se rouvre d'elle-même ; sinon on redicte depuis le Journal.
    private func recommencerDictee() {
        HapticService.shared.tap()
        champActif = false
        redicter = onRedicter != nil
        fermer()
        onRedicter?()
    }

    // MARK: - 1'. Relecture de la dictée

    /// La dictée est transcrite (sur l'appareil, gratuitement) mais rien n'est
    /// encore parti au serveur. On montre ce qui a été compris, on laisse le
    /// corriger au clavier, et l'analyse ne part que sur « Lancer l'analyse ».
    private var relectureView: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Vérifie ta phrase")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                Spacer()
                DSCloseButton { fermer() }
            }
            ViewThatFits(in: .vertical) {
                // La largeur idéale du champ ne doit pas élargir la carte.
                // Ici le conteneur est la feuille entière. En défilement,
                // c'est la zone intérieure, déjà réduite des deux marges.
                texteRelu.containerRelativeFrame(.horizontal) { largeur, _ in
                    max(0, largeur - 2 * (Self.marge + Self.margeInterieure))
                }
                ScrollView { texteRelu.containerRelativeFrame(.horizontal) }
            }
            DSBarreEncre(titre: "Analyser mon repas") { envoyerLeTexte() }
                .disabled(texteUtile.isEmpty)
                .opacity(texteUtile.isEmpty ? 0.5 : 1)
                .accessibilityHint("Envoie le texte pour identifier les aliments et les quantités")
                .accessibilityIdentifier("dictee.relecture.analyser")
        }
        .padding(.horizontal, Self.margeInterieure)
        .padding(.vertical, 12)
    }

    private var texteRelu: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("C’est bien ça ?")
                .dsPolice(24, .bold)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 8) {
                TextField("Ce que tu as mangé", text: $texteEcrit, axis: .vertical)
                    .dsPolice(19, .medium)
                    .lineLimit(3...7)
                    .focused($champActif)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                    .accessibilityLabel("Ta dictée, modifiable")
                    .accessibilityIdentifier("dictee.relecture.texte")
                HStack {
                    Button { effacerLeTexte() } label: {
                        Text("Effacer").frame(minHeight: DS.cibleTactile).contentShape(Rectangle())
                    }
                        .disabled(texteEcrit.isEmpty)
                        .accessibilityIdentifier("dictee.relecture.effacer")
                    Spacer()
                    Button { recommencerDictee() } label: {
                        Label("Redicter", systemImage: "mic")
                            .frame(minHeight: DS.cibleTactile)
                    }
                    .accessibilityHint("Jette ce texte et rouvre le micro")
                    .accessibilityIdentifier("dictee.relecture.redicter")
                }
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .buttonStyle(.dsPress)
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.top, DS.paddingCarte)
            .padding(.bottom, 4)
            .dsCard()
            Label("Tu peux corriger le texte avant de l’envoyer.", systemImage: "pencil")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 2. Analyse

    private var analyzingView: some View {
        VStack(spacing: 14) {
            Text(dernierTranscript.isEmpty ? "Transcription en cours…" : "Je retrouve tes aliments…")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            if !dernierTranscript.isEmpty {
                Text(dernierTranscript)
                    .font(.dsCorps)
                    .foregroundStyle(Color.dsSecondaire)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
            }
            OndeTranscription().frame(width: 84, height: 32)
            lien("Annuler") { annulerLAnalyse() }
                .accessibilityIdentifier("dictee.analyse.annuler")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Self.margeInterieure)
        .padding(.top, 22)
        .padding(.bottom, 12)
    }

    // MARK: - 3. Résultat

    /// À la taille de son contenu tant qu'il tient à l'écran ; au-delà (une
    /// longue dictée, une ligne déployée), il défile dans la feuille.
    private var resultsView: some View {
        VStack(spacing: 0) {
            HStack {
                Button { corrigerLeTexte() } label: {
                    Label("Revoir la phrase", systemImage: "chevron.left")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.dsAccent)
                        .frame(minHeight: DS.cibleTactile)
                }
                .buttonStyle(.dsPress)
                .accessibilityIdentifier("dictee.resultat.revoir")
                Spacer()
                DSCloseButton { fermer() }
            }
            .padding(.horizontal, Self.margeInterieure)
            ViewThatFits(in: .vertical) {
                resultatsContenu
                ScrollView { resultatsContenu.containerRelativeFrame(.horizontal) }
            }
            ctaBlock
                .padding(.horizontal, Self.margeInterieure)
                .padding(.bottom, 16)
                .layoutPriority(1)
        }
    }

    private var resultatsContenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            enTeteResultats
            let n = visibleItems.count
            if n > 0 {
                Text(n == 1 ? "1 aliment · Touche la ligne pour le modifier." : "\(n) aliments · Touche une ligne pour la modifier.")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                    .padding(.vertical, 4)
            }
            lignesAliments
            avertissements
            totalLigne
            etiquettesApports
            if !bulleDuTutoriel {
                Button { remplacementPour = RemplacementCible(index: nil) } label: {
                    HStack {
                        if ajoutEnCours { ProgressView() }
                        Label(ajoutEnCours ? "Ajout en cours…" : "Ajouter un aliment", systemImage: "plus")
                    }
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
                .disabled(ajoutEnCours)
                .accessibilityIdentifier("dictee.resultat.completer")
            }
        }
        .padding(.horizontal, Self.margeInterieure)
        .padding(.vertical, 4)
    }

    // MARK: Le titre

    /// « Ton déjeuner » : le repas choisi. Tant qu'il ne l'est pas, « Ton repas ».
    private var titreRepas: String {
        guard let slot else { return "Ton repas" }
        switch slot {
        case .breakfast: return "Ton petit-déjeuner"
        case .lunch: return "Ton déjeuner"
        case .dinner: return "Ton dîner"
        case .snack: return "Ton encas"
        }
    }

    /// Le titre EST le choix du repas : « Ton dîner ⌄ », l'illustration du
    /// repas (la même que la capsule de confirmation) et un menu pour en
    /// changer. Plus de rangée de quatre tuiles : la dernière décision ne
    /// prend plus la place de la première.
    private var enTeteResultats: some View {
        Menu {
            ForEach(MealJournalService.MealSlot.ordreJournal, id: \.self) { s in
                Button {
                    HapticService.shared.selection()
                    slot = s
                    slotDit = false
                } label: {
                    Label(s.titreJournal, systemImage: slot == s ? "checkmark" : s.symboleJournal)
                }
            }
        } label: {
            HStack(spacing: 8) {
                if let slot {
                    Fluent3DIcon(name: Fluent3D.asset(pour: slot), size: 28)
                }
                Text(titreRepas)
                    .dsPolice(28, .bold)
                    .tracking(-0.8)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(width: 28, height: 28)
                    .verreClair(Circle())
                    .accessibilityHidden(true)
            }
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(titreRepas)
        .accessibilityValue(slotDit ? "dit dans ta dictée" : "d'après l'heure")
        .accessibilityHint("Touche pour changer de repas")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("dictee.resultat.repas")
    }

    // MARK: Les lignes

    private var lignesAliments: some View {
        VStack(spacing: 0) {
            ForEach(visibleItems) { item in
                ligne(item)
            }
        }
        .padding(.horizontal, 12)
        .dsCard()
        .padding(.top, 4)
    }

    private func ligne(_ item: VoiceMealService.Item) -> some View {
        let index = item.index
        let ouverte = deployee == index
        let alimentEnChoix = ouverte ? !(item.alternatives ?? []).isEmpty : choixAlimentVisibles.contains(index)
        let quantiteEnChoix = ouverte || choixQuantiteVisibles.contains(index)
        return VoiceItemRow(
            item: item,
            grams: grams[index],
            unite: enGrammes.contains(index) ? nil : unites[index],
            taille: tailles[index],
            // Calculés pour les seules lignes qui les montrent.
            choixQuantite: quantiteEnChoix
                ? Self.choixQuantite(pour: item, unite: unites[index], taille: tailles[index])
                : [],
            unitesProposees: ouverte ? Self.unitesProposees(pour: item) : [],
            deployee: ouverte,
            montrerChoixAliment: alimentEnChoix,
            typeEstime: typeEstime(item),
            quantiteEstimee: estimees.contains(index),
            remplacementEnCours: remplacements.enCours(index),
            teinte: Self.teinte(pour: item),
            onTap: { basculer(index) },
            onGarder: { garder(index) },
            onRemplacer: { id in remplacer(index, par: id) },
            onChercher: { remplacementPour = RemplacementCible(index: index) },
            onChoix: { choisirQuantite($0, pour: index) },
            onGrammes: { regler($0, pour: index) },
            onChoisirUnite: { choisirUnite($0, pour: index) },
            onRemove: { retirer(index) }
        )
    }

    // MARK: Les avertissements

    @ViewBuilder
    private var avertissements: some View {
        if remplacementRate {
            bandeau("Cet aliment n'a pas pu être chargé. Vérifie ta connexion, puis choisis-le à nouveau.")
        }

        if !estimatedNames.isEmpty {
            bandeau(
                estimatedNames.count == 1
                ? "« \(estimatedNames[0]) » n'a pas de fiche exacte : les valeurs sont estimées. C'est bien compté dans ta journée."
                : "\(estimatedNames.count) aliments n'ont pas de fiche exacte : leurs valeurs sont estimées. Ils sont bien comptés.",
                couleur: Color.dsSecondaire
            )
        }

        if !ignoredNames.isEmpty {
            bandeau(
                ignoredNames.count == 1
                ? "Je n'arrive pas à chiffrer « \(ignoredNames[0]) ». Retire-le ou reformule."
                : "Je n'arrive pas à chiffrer \(ignoredNames.count) aliments. Retire-les ou reformule."
            )
        }

        if alimentsIgnoresServeur > 0 {
            bandeau(
                alimentsIgnoresServeur == 1
                ? "Ta dictée était très riche : 1 aliment n'a pas pu être analysé. Redicte-le dans un second repas."
                : "Ta dictée était très riche : \(alimentsIgnoresServeur) aliments n'ont pas pu être analysés. Redicte-les dans un second repas."
            )
        }
    }

    /// Avertissement de la feuille. Il porte une information que l'utilisateur
    /// DOIT lire (une valeur estimée, un aliment non chiffré) : il ne peut pas
    /// rester au plus petit corps de l'écran.
    private func bandeau(_ texte: String, couleur: Color = .dsAccent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityHidden(true)
            Text(texte)
                .dsPolice(13, .medium)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(couleur)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsEncart, in: RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous))
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }

    // MARK: Le total et ce que le repas apporte

    private var totalLigne: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Total")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
            Spacer(minLength: 8)
            Text("\(totaux.kcal)")
                .contentTransition(reduceMotion ? .identity : .numericText())
                .dsPolice(34, .bold, design: .rounded, chiffres: true)
                .tracking(-0.9)
                .foregroundStyle(Color.dsTexte)
                .animation(reduceMotion ? nil : Animation.kiwiVif, value: totaux.kcal)
            Text(" kcal")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
        }
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Total du repas : \(totaux.kcal) kilocalories")
    }

    /// Les macros du repas, face aux cibles du jour quand le profil en donne.
    /// Mêmes noms, mêmes couleurs et même référence de fibres que la carte
    /// Énergie du Journal : c'est elle qui va bouger à l'enregistrement.
    private var apportsDuRepas: [JournalMacrosCard.Ligne] {
        let repas = totaux
        return JournalMacrosCard.lignesDuJour(
            proteines: repas.proteines, glucides: repas.glucides,
            lipides: repas.lipides, fibres: repas.fibres,
            cibleProteines: cibleProteines, cibleGlucides: cibleGlucides, cibleLipides: cibleLipides,
            veutDuMuscle: false
        )
    }

    @ViewBuilder
    private var etiquettesApports: some View {
        let lignes = apportsDuRepas.filter { $0.grammes >= 0.5 }
        if !lignes.isEmpty {
            DSFlow(espacement: 6) {
                ForEach(lignes, id: \.id) { ligne in
                    EtiquetteApport(ligne: ligne)
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: L'action

    /// L'action est TOUJOURS là, au même endroit : « Ajouter au dîner ». Plus
    /// rien ne la bloque (8 oct. 2026) — une quantité non dite a sa portion
    /// standard, un aliment incertain sa proposition la plus probable, le
    /// repas celui de l'heure — et chaque estimation se lit sur sa ligne.
    @ViewBuilder
    private var ctaBlock: some View {
        if visibleItems.isEmpty {
            VStack(spacing: 12) {
                Text("Plus aucun aliment.")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                // La feuille n'écoute plus (2 août 2026) : recommencer =
                // fermer, et le Journal rouvre la bulle.
                DSCapsuleButton(titre: saisieAuClavier ? "Réécrire mon repas" : "Recommencer la dictée") {
                    recommencerDictee()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
        } else {
            boutonAjouter(slot ?? MealJournalService.MealSlot.from(date: Date()))
                .padding(.top, 16)
        }
    }

    private func boutonAjouter(_ slot: MealJournalService.MealSlot) -> some View {
        let nombre = savableItems.count
        let titre = Self.titreAjout(slot)
        return DSBarreEncre(titre: "Ajouter au Journal", valeur: "\(totaux.kcal) kcal", chargement: isSaving) {
            Task { await save() }
        }
        .disabled(nombre == 0 || !remplacements.termines)
        .opacity(nombre == 0 || !remplacements.termines ? 0.5 : 1)
        .accessibilityLabel(isSaving
            ? "Enregistrement en cours"
            : "\(titre), \(nombre) aliment\(nombre > 1 ? "s" : ""), \(totaux.kcal) kilocalories")
    }

    // MARK: - Erreur

    private var errorView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(titreDePanne)
                        .dsPolice(24, .bold)
                        .tracking(-0.6)
                        .foregroundStyle(Color.dsTexte)
                        .accessibilityAddTraits(.isHeader)
                    Text(messageDePanne)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                DSCloseButton { fermer() }
            }
            if panne == .analyse || panne == .rienReconnu, !dernierTranscript.isEmpty {
                Text("« \(dernierTranscript) »")
                    .font(.dsLegende)
                    .foregroundStyle(Color.dsSecondaire)
                    .lineLimit(3)
                    .padding(.top, 12)
            }
            suiteDePanne
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.margeInterieure)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var titreDePanne: String {
        switch panne {
        case .micro: return "Le micro est bloqué"
        case .sansDictee: return "Dictée indisponible"
        case .rienEntendu: return "Dictée à refaire"
        case .rienReconnu: return "Aucun aliment reconnu"
        case .limite: return "Limite du jour atteinte"
        case .analyse: return "L'analyse n'a pas abouti"
        case .enregistrement: return "Repas pas encore noté"
        }
    }

    /// Le titre dit déjà ce qui se passe : la phrase dit quoi faire.
    private var messageDePanne: String {
        switch panne {
        case .rienReconnu: return "Dis ou écris par exemple : « ce midi, du poulet avec du riz »."
        case .limite: return "Ça se recharge demain. D'ici là, tu peux chercher tes aliments par leur nom."
        case .micro, .sansDictee, .rienEntendu, .analyse, .enregistrement:
            return errorMessage ?? "Je n'ai pas réussi à analyser ton repas."
        }
    }

    /// Une action principale par panne : celle qui a une chance de marcher.
    @ViewBuilder
    private var suiteDePanne: some View {
        switch panne {
        case .micro:
            DSCapsuleButton(titre: "Ouvrir les réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            lien("Écrire à la place") { ecrireALaPlace() }
        case .sansDictee:
            DSCapsuleButton(titre: "Écrire mon repas") { ecrireALaPlace() }
        case .rienEntendu:
            DSCapsuleButton(titre: "Recommencer la dictée") { recommencerDictee() }
            lien("Écrire à la place") { ecrireALaPlace() }
        case .rienReconnu:
            DSCapsuleButton(titre: "Corriger le texte") { corrigerLeTexte() }
            if !saisieAuClavier {
                lien("Redire mon repas") { recommencerDictee() }
            }
        case .limite:
            DSCapsuleButton(titre: "D'accord") { fermer() }
        case .analyse:
            // Relancer l'ANALYSE sur ce qui a déjà été dit, sans refaire
            // parler : l'échec vient presque toujours du réseau ou du serveur.
            DSCapsuleButton(titre: "Relancer l'analyse") { lancerLAnalyse(dernierTranscript) }
            lien("Corriger le texte") { corrigerLeTexte() }
        case .enregistrement:
            DSCapsuleButton(titre: "Réessayer l'enregistrement") {
                phase = .results
                Task { await save() }
            }
            lien("Revenir à mon repas") { phase = .results }
        }
    }

    /// L'action secondaire d'une panne ou d'une attente.
    private func lien(_ titre: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.shared.tap()
            action()
        } label: {
            Text(titre)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Le micro ne sert à rien ici : le même repas s'écrit.
    private func ecrireALaPlace() {
        texteEcrit = ""
        errorMessage = nil
        phase = .saisie
    }

    // MARK: - Interaction

    /// Toucher une ligne ouvre (ou referme) son réglage fin.
    private func basculer(_ index: Int) {
        HapticService.shared.selection()
        withAnimation(reduceMotion ? nil : Animation.kiwiFluide) {
            deployee = (deployee == index) ? nil : index
        }
    }

    /// Une pastille de portion touchée : la quantité est tranchée.
    private func choisirQuantite(_ choix: ChoixQuantite, pour index: Int) {
        HapticService.shared.selection()
        if let taille = choix.taille { tailles[index] = taille }
        if choix.parUnite { enGrammes.remove(index) }
        grams[index] = choix.grammes
        quantiteTranchee(index)
    }

    /// La règle graduée : des grammes au gramme près (au pas de la règle).
    private func regler(_ g: Double, pour index: Int) {
        grams[index] = max(0.1, min(2000, g))
        quantiteTranchee(index)
    }

    private func quantiteTranchee(_ index: Int) {
        guard estimees.contains(index) else { return }
        estimees.remove(index)
        replierLesChoix(index)
    }

    /// Un doute tranché : ses choix restent un instant, le temps que la coche
    /// se voie, puis la ligne se replie d'elle-même.
    private func replierLesChoix(_ index: Int) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(reduceMotion ? nil : Animation.kiwiFluide) {
                if !estimees.contains(index) { choixQuantiteVisibles.remove(index) }
                if let item = items.first(where: { $0.index == index }), !typeEstime(item) {
                    choixAlimentVisibles.remove(index)
                }
            }
        }
    }

    private func retirer(_ index: Int) {
        remplacements.annuler(index)
        HapticService.shared.tap()
        withAnimation(reduceMotion ? nil : Animation.kiwiFluide) {
            removed.insert(index)
            if deployee == index { deployee = nil }
        }
    }

    /// La recherche enrichit la dictée en cours. Seul « Ajouter au Journal »
    /// écrit le repas. Les numéros des lignes retirées restent réservés.
    private func ajouterAliment(_ foodId: String) {
        guard phase == .results, !isSaving, !ajoutEnCours else { return }
        let index = Self.prochainIndex(items.map(\.index))
        let jeton = remplacements.demarrer(index)
        ajoutEnCours = true
        remplacementRate = false
        Task { @MainActor in
            let detail = try? await journal.foodDetail(id: foodId)
            guard remplacements.terminer(index, demande: jeton) else { return }
            ajoutEnCours = false
            guard let detail, let kcal = detail.kcal100g else {
                remplacementRate = true
                return
            }
            let ligne = VoiceMealService.Item(
                index: index, foodId: detail.id, nom: detail.name, marque: detail.brand,
                grammes: nil, besoinQuantite: true, confiance: 1, kcal: nil,
                portions: detail.portions.map { .init(label: $0.label, grammes: $0.grammes) },
                per100: .init(kcal: kcal, proteines: detail.proteins100g ?? 0,
                              glucides: detail.carbs100g ?? 0, lipides: detail.fats100g ?? 0,
                              fibres: detail.fiber100g ?? 0),
                libelle: nil, statut: "compris", alternatives: nil, quantiteDite: nil)
            let unite = Self.unite(pour: ligne)
            unites[index] = unite
            tailles[index] = unite?.tailleParDefaut
            grams[index] = Self.portionEstimee(pour: ligne, unite: unite)
            estimees.insert(index)
            choixQuantiteVisibles.insert(index)
            items.append(ligne)
            HapticService.shared.selection()
        }
    }

    static func prochainIndex(_ occupes: [Int]) -> Int {
        let pris = Set(occupes)
        var libre = 0
        while pris.contains(libre) { libre += 1 }
        return libre
    }

    // MARK: Aliment retenu

    /// À vérifier et pas encore tranché : il compte avec la proposition la
    /// plus probable, et sa ligne le dit (« Type estimé »).
    private func typeEstime(_ item: VoiceMealService.Item) -> Bool {
        item.aVerifier && !confirmes.contains(item.index)
    }

    /// Ce que la personne a dit pour cet aliment (« aiguillettes de poulet »).
    private func libelleDit(_ index: Int) -> String {
        guard let item = items.first(where: { $0.index == index }) else { return "" }
        return item.libelle ?? item.nom
    }

    /// « C'est bien ça » : l'aliment proposé est gardé tel quel.
    private func garder(_ index: Int) {
        remplacements.annuler(index)
        HapticService.shared.selection()
        confirmes.insert(index)
        replierLesChoix(index)
    }

    /// Remplace l'aliment retenu par un autre de la base (alternative proposée
    /// ou recherche), SANS toucher à la quantité dite : on change ce qui est
    /// compté, pas ce qui a été mangé. Les valeurs repartent de `get_food`.
    private func remplacer(_ index: Int, par foodId: String) {
        guard !isSaving, phase == .results, visibleItems.contains(where: { $0.index == index }) else { return }
        // Réserver la ligne avant de rendre la main au bouton Ajouter.
        let demande = remplacements.demarrer(index)
        remplacementRate = false
        Task { await chargerRemplacement(index, par: foodId, demande: demande) }
    }

    private func chargerRemplacement(_ index: Int, par foodId: String, demande: UUID) async {
        do {
            let detail = try await journal.foodDetail(id: foodId)
            guard remplacements.terminer(index, demande: demande),
                  let pos = items.firstIndex(where: { $0.index == index }) else { return }
            var item = items[pos]
            item.foodId = detail.id
            item.nom = detail.name
            item.marque = detail.brand
            item.portions = detail.portions.map { .init(label: $0.label, grammes: $0.grammes) }
            item.per100 = VoiceMealService.Per100(
                kcal: detail.kcal100g ?? 0,
                proteines: detail.proteins100g ?? 0,
                glucides: detail.carbs100g ?? 0,
                lipides: detail.fats100g ?? 0,
                fibres: detail.fiber100g ?? 0
            )
            item.statut = "compris"
            items[pos] = item
            confirmes.insert(index)
            // L'unité suit l'aliment, sauf si elle vient de la quantité dite
            // (« 2 c. à soupe » reste 2 c. à soupe, quel que soit l'aliment).
            let unite = Self.unite(pour: item)
            unites[index] = unite
            tailles[index] = unite?.tailleParDefaut
            // Une portion encore estimée suit le nouvel aliment : la portion
            // standard d'un fromage n'est pas celle d'une salade.
            if estimees.contains(index) {
                grams[index] = Self.portionEstimee(pour: item, unite: unite)
            }
            HapticService.shared.primary()
            replierLesChoix(index)
        } catch {
            guard remplacements.terminer(index, demande: demande) else { return }
            AppLogger.analysis.error("get_food(\(foodId, privacy: .public)) indisponible pour un remplacement")
            HapticService.shared.warning()
            remplacementRate = true
        }
    }

    /// Unité de saisie proposée d'office : la première de `unitesProposees(pour:)`.
    static func unite(pour item: VoiceMealService.Item) -> UnitPortionCatalog.Unite? {
        unitesProposees(pour: item).first
    }

    /// Unités proposées en pastilles pour un aliment : d'abord celle de la
    /// quantité TELLE QU'ELLE A ÉTÉ DITE (code + poids d'une unité fournis par
    /// le serveur), puis les autres unités du catalogue. Voir
    /// `UnitPortionCatalog.unites(dites:…)`.
    static func unitesProposees(pour item: VoiceMealService.Item) -> [UnitPortionCatalog.Unite] {
        let portions = item.portions.map { (label: $0.label, grammes: $0.grammes) }
        let catalogue = UnitPortionCatalog.unites(pourNom: item.nom, portions: portions)
        guard let dite = item.quantiteDite else { return catalogue }
        return UnitPortionCatalog.unites(dites: dite.unite,
                                         singulier: dite.singulier,
                                         pluriel: dite.pluriel,
                                         poidsUnite: dite.poidsUniteG,
                                         parmi: catalogue)
    }

    // MARK: Portions estimées et pastilles de portion

    /// Une pastille de portion sous une ligne : « Moyenne · 200 g », « 2 œufs
    /// · 100 g », ou une portion de la base.
    struct ChoixQuantite: Identifiable, Equatable {
        let id: Int
        let libelle: String
        let detail: String
        let grammes: Double
        /// Taille de l'unité que ce choix impose (pastilles de taille).
        let taille: Int?
        /// Le choix s'exprime dans l'unité de l'aliment (il la rétablit si la
        /// personne était passée aux grammes).
        let parUnite: Bool
        /// Pastilles de taille : la même assiette, l'aliment plus ou moins
        /// gros dedans (0 → 1). `nil` : pas d'assiette dessinée.
        let echelle: Double?
    }

    /// Portion retenue d'office quand la quantité n'a pas été dite : une unité
    /// de taille moyenne (« 1 assiette moyenne »), sinon la portion du milieu
    /// de la base, sinon 100 g. Elle est affichée « estimée » et se corrige
    /// d'un toucher.
    static func portionEstimee(pour item: VoiceMealService.Item,
                               unite: UnitPortionCatalog.Unite?) -> Double {
        if let unite {
            let poids = unite.poids(taille: unite.tailleParDefaut)
            if poids > 0 { return poids }
        }
        let portions = item.portions.filter { $0.grammes > 0 }
        if !portions.isEmpty { return portions[portions.count / 2].grammes }
        return portionParDefautG
    }

    /// Dernier recours, sans unité ni portion connue : 100 g, la référence
    /// de toutes les valeurs nutritionnelles.
    static let portionParDefautG: Double = 100

    /// Les pastilles de portion d'un aliment :
    ///   · un contenant ou une pièce qui a des tailles (« assiette », « bol »,
    ///     « tasse ») → ses trois tailles, une unité chacune ;
    ///   · ce qui se compte (« œuf », « tranche », « c. à soupe ») → 1, 2, 3 ;
    ///   · sans unité → jusqu'à trois portions de la base.
    /// Vide : la ligne ne propose que la règle graduée.
    static func choixQuantite(pour item: VoiceMealService.Item,
                              unite: UnitPortionCatalog.Unite?,
                              taille: Int?) -> [ChoixQuantite] {
        if let unite {
            if unite.code != "piece", unite.tailles.count >= 2 {
                let tailles = Array(unite.tailles.prefix(3))
                return tailles.enumerated().map { rang, t in
                    ChoixQuantite(id: rang,
                                  libelle: t.libelle,
                                  detail: "\(UnitPortionCatalog.formater(t.grammes)) g",
                                  grammes: t.grammes,
                                  taille: rang,
                                  parUnite: true,
                                  echelle: tailles.count > 1 ? Double(rang) / Double(tailles.count - 1) : 0.5)
                }
            }
            let poids = unite.poids(taille: taille ?? unite.tailleParDefaut)
            guard poids > 0 else { return [] }
            return (1...3).map { nombre in
                // Au dixième : deux amandes pèsent 2,4 g, pas 2 g.
                let g = (Double(nombre) * poids * 10).rounded() / 10
                return ChoixQuantite(id: nombre,
                                     libelle: unite.libelle(nombre: Double(nombre)),
                                     detail: "\(UnitPortionCatalog.formater(g)) g",
                                     grammes: g,
                                     taille: nil,
                                     parUnite: true,
                                     echelle: nil)
            }
        }
        return item.portions.filter { $0.grammes > 0 }.prefix(3).enumerated().map { rang, p in
            ChoixQuantite(id: rang,
                          libelle: p.label,
                          detail: "\(UnitPortionCatalog.formater(p.grammes)) g",
                          grammes: p.grammes,
                          taille: nil,
                          parUnite: false,
                          echelle: nil)
        }
    }

    /// Une pastille d'unité touchée (`nil` = « g »). D'une unité à l'autre, le
    /// nombre reste et les grammes suivent (« 2 pièces » → « 2 poignées ») ;
    /// depuis les grammes, on retombe sur le nombre entier d'unités le plus
    /// proche. Sur « g », les grammes retenus ne bougent pas.
    private func choisirUnite(_ nouvelle: UnitPortionCatalog.Unite?, pour index: Int) {
        guard let nouvelle else {
            enGrammes.insert(index)
            return
        }
        let taille = nouvelle.tailleParDefaut
        if let g = grams[index], g > 0 {
            let nombre: Double
            if !enGrammes.contains(index), let actuelle = unites[index] {
                nombre = max(1, UnitPortionCatalog.nombre(grammes: g, poidsUnite: actuelle.poids(taille: tailles[index])))
            } else {
                nombre = max(1, UnitPortionCatalog.nombre(grammes: g, poidsUnite: nouvelle.poids(taille: taille)).rounded())
            }
            grams[index] = min(2000, (nombre * nouvelle.poids(taille: taille) * 10).rounded() / 10)
        }
        unites[index] = nouvelle
        tailles[index] = taille
        enGrammes.remove(index)
    }

    // MARK: - Données dérivées

    private var visibleItems: [VoiceMealService.Item] {
        items.filter { !removed.contains($0.index) }
    }
    /// Enregistrable = on a un grammage ET de quoi le chiffrer : soit un aliment
    /// de la base, soit l'estimation du serveur. Un aliment absent de la base
    /// n'est plus jeté — le jeter faussait le total de la journée. Un aliment
    /// « à vérifier » non tranché compte avec la proposition la plus probable.
    private var savableItems: [VoiceMealService.Item] {
        visibleItems.filter {
            (grams[$0.index] ?? 0) > 0 && ($0.foodId != nil || $0.per100 != nil)
        }
    }
    /// Vraiment inexploitables : ni fiche, ni estimation. Devenu rare.
    private var ignoredNames: [String] {
        visibleItems.filter { $0.foodId == nil && $0.per100 == nil }.map(\.nom)
    }
    /// Comptés à partir d'une estimation plutôt que d'une fiche — on le dit,
    /// sans alarmer : l'aliment EST enregistré.
    private var estimatedNames: [String] {
        visibleItems.filter { $0.foodId == nil && $0.per100 != nil }.map(\.nom)
    }

    /// Total recalculé à chaque interaction, à partir des valeurs pour 100 g.
    private var totaux: (kcal: Int, proteines: Double, glucides: Double, lipides: Double, fibres: Double) {
        var k = 0.0, p = 0.0, g = 0.0, l = 0.0, fi = 0.0
        for item in visibleItems {
            guard let poids = grams[item.index], poids > 0, let cent = item.per100 else { continue }
            let f = poids / 100
            k += cent.kcal * f
            p += cent.proteines * f
            g += cent.glucides * f
            l += cent.lipides * f
            fi += cent.fibres * f
        }
        return (Int(k.rounded()), (p * 10).rounded() / 10, (g * 10).rounded() / 10,
                (l * 10).rounded() / 10, (fi * 10).rounded() / 10)
    }

    // MARK: - Actions

    /// À l'apparition : la dictée déjà chiffrée sous la bulle se pose telle
    /// quelle. Fait avant la première image, pour que la feuille monte
    /// directement sur son contenu.
    private func amorcer() {
        guard !amorce else { return }
        amorce = true
        guard let depart else { return }
        appliquer(depart)
    }

    /// Saisie au clavier : la feuille attend le texte. Dictée déjà transcrite :
    /// rien à faire. Sinon (aucun texte fourni), on transcrit l'audio ici.
    private func demarrer() async {
        guard depart == nil, !saisieAuClavier else { return }
        await finishListening()
    }

    private func finishListening() async {
        // L'audio est transcrit MAINTENANT, en une fois, sur le fichier complet.
        // C'est ce qui garantit qu'une pause au milieu de la phrase ne coûte
        // plus rien : il n'y a jamais eu qu'un seul enregistrement.
        phase = .analyzing
        let resultat = await Self.transcrire(speech: speech) { _ in }
        guard !Task.isCancelled else { return }
        appliquer(resultat)
    }

    /// Pose ce qu'une dictée a donné : le texte à relire, ou son échec.
    private func appliquer(_ depart: Depart) {
        switch depart {
        case .transcription(let texte):
            texteEcrit = texte
            errorMessage = nil
            phase = .relecture
        case .echec(let message, let transcript):
            dernierTranscript = transcript
            errorMessage = message.isEmpty ? nil : message
            switch message {
            case SpeechCaptureService.CaptureError.permissionDenied.message: panne = .micro
            case SpeechCaptureService.CaptureError.recognizerUnavailable.message: panne = .sansDictee
            default: panne = transcript.isEmpty ? .rienEntendu : .analyse
            }
            phase = .failed
        case .limiteAtteinte(let transcript):
            // Un non-abonné n'arrive pas ici (la Page ouvre « Oups ! » sans
            // monter la feuille) ; un abonné au bout de son plafond lit la
            // vérité, il n'y a rien à lui vendre.
            dernierTranscript = transcript
            if onLimiteAtteinte != nil, !SubscriptionService.shared.isPremium {
                limiteAtteinte()
            } else {
                panne = .limite
                phase = .failed
            }
        }
    }

    /// Après un échec d'analyse : le texte envoyé revient dans le champ, à
    /// corriger avant de relancer.
    private func corrigerLeTexte() {
        tacheAnalyse?.cancel()
        interrompreFiches()
        ajoutEnCours = false
        remplacements = RemplacementsDictee()
        texteEcrit = dernierTranscript
        errorMessage = nil
        phase = saisieAuClavier ? .saisie : .relecture
        champActif = true
    }

    /// Limite gratuite du jour : on aligne le compteur local sur le serveur,
    /// la feuille redescend, l'appelant ouvre la feuille Premium.
    private func limiteAtteinte() {
        VoiceMealService.QuotaStore.marquerÉpuisé(userId: userId)
        onLimiteAtteinte?()
        fermer()
    }

    /// Une seule analyse à la fois, et on en garde la main : annulée, sa
    /// réponse ne remplace plus rien.
    private func lancerLAnalyse(_ texte: String) {
        remplacements = RemplacementsDictee()
        tacheAnalyse?.cancel()
        dernierTranscript = texte
        phase = .analyzing
        errorMessage = nil
        tacheAnalyse = Task { await analyser(texte) }
    }

    /// « Annuler » : le texte revient dans son champ. Pendant la transcription
    /// il n'y a encore aucun texte : la feuille se referme.
    private func annulerLAnalyse() {
        tacheAnalyse?.cancel()
        tacheAnalyse = nil
        guard !dernierTranscript.isEmpty else {
            fermer()
            return
        }
        texteEcrit = dernierTranscript
        phase = saisieAuClavier ? .saisie : .relecture
    }

    /// Analyse d'un texte déjà transcrit. Séparé de la capture pour qu'un échec
    /// serveur se rejoue d'un bouton, au lieu d'imposer une nouvelle dictée.
    private func analyser(_ text: String) async {
        #if targetEnvironment(simulator)
        if userId == "recette-locale-220" {
            func aliment(_ index: Int, _ nom: String, _ g: Double, _ k: Double, _ p: Double) -> VoiceMealService.Item {
                .init(index: index, foodId: nil, nom: nom, marque: nil, grammes: g,
                      besoinQuantite: false, confiance: 1, kcal: nil, portions: [],
                      per100: .init(kcal: k, proteines: p, glucides: 0, lipides: 0, fibres: 0),
                      libelle: nom, statut: "compris", alternatives: nil, quantiteDite: nil)
            }
            appliquer(VoiceMealService.Analysis(
                transcript: text, repas: "diner",
                aliments: [aliment(0, "Pâtes à la tomate", 250, 140, 5), aliment(1, "Petits pois", 80, 80, 5)],
                totaux: .init(kcal: 414, proteines: 16.5, glucides: 0, lipides: 0),
                complet: true, nonAlimentaire: false, alimentsIgnores: nil))
            return
        }
        #endif
        do {
            let analysis = try await VoiceMealService.shared.analyze(transcript: text)
            guard !Task.isCancelled else { return }
            appliquer(analysis)
        } catch {
            guard !Task.isCancelled else { return }
            switch error as? VoiceMealService.VoiceError {
            case .rateLimited:
                appliquer(Depart.limiteAtteinte(transcript: text))
                return
            case .noFood, .tooShort:
                panne = .rienReconnu
            case .unavailable, .connexion, nil:
                panne = .analyse
            }
            errorMessage = error.localizedDescription
            phase = .failed
        }
    }

    /// Pose le résultat d'une analyse à l'écran.
    private func appliquer(_ analysis: VoiceMealService.Analysis) {
        let lignes = VoiceMealService.Item.lignesDistinctes(analysis.aliments)
        items = lignes
        remplacements = RemplacementsDictee()
        removed = []
        remplacementRate = false
        unites = Dictionary(lignes.compactMap { item in
            Self.unite(pour: item).map { (item.index, $0) }
        }, uniquingKeysWith: { premier, _ in premier })
        tailles = unites.compactMapValues { $0.tailleParDefaut }
        // Une quantité non dite prend la portion standard, marquée « estimée »
        // sur sa ligne : on ne bloque plus l'ajout pour elle (8 oct. 2026).
        var retenus: [Int: Double] = [:]
        var estimeesAuDepart: Set<Int> = []
        for item in lignes {
            if let g = item.grammes, g > 0 {
                retenus[item.index] = g
            } else {
                retenus[item.index] = Self.portionEstimee(pour: item, unite: unites[item.index])
                estimeesAuDepart.insert(item.index)
            }
        }
        grams = retenus
        estimees = estimeesAuDepart
        choixQuantiteVisibles = estimeesAuDepart
        choixAlimentVisibles = Set(lignes
            .filter { $0.aVerifier && !($0.alternatives ?? []).isEmpty }
            .map(\.index))
        enGrammes = []
        confirmes = []
        // Le repas du vocal, sinon celui de l'heure — affiché en titre, il se
        // change d'un toucher.
        let dit = VoiceMealService.slotDit(analysis.repas)
        slot = dit ?? MealJournalService.MealSlot.from(date: Date())
        slotDit = dit != nil
        alimentsIgnoresServeur = analysis.alimentsIgnores ?? 0
        phase = .results
        deployee = nil
        interrompreFiches()
        // Pendant la vérification des portions, amorcer les lectures utiles
        // au bouton Ajouter. Jamais de nouvel appel d'analyse.
        let journal = self.journal
        for id in Self.aPreparer(lignes.compactMap(\.foodId)) {
            fiches[id] = Task { try? await journal.foodDetail(id: id) }
        }
    }

    static func aPreparer(_ ids: [String]) -> [String] {
        var vus: Set<String> = []
        return Array(ids.filter { !$0.isEmpty && vus.insert($0).inserted }.prefix(6))
    }

    private func interrompreFiches() {
        for tache in fiches.values { tache.cancel() }
        fiches.removeAll()
    }

    private func save() async {
        #if targetEnvironment(simulator)
        guard userId != "recette-locale-220" else { return }
        #endif
        guard !isSaving, remplacements.termines, phase == .results else { return }
        let lignes = savableItems
        let poids = grams
        guard !lignes.isEmpty else { return }
        // Le même repli que le libellé du bouton : sans repas choisi, il disait
        // « Ajouter au dîner » et ne faisait rien.
        let slot = self.slot ?? MealJournalService.MealSlot.from(date: Date())
        isSaving = true
        defer { isSaving = false }

        // Aliments de la base : on repasse par get_food, le MÊME chemin que
        // l'ajout depuis la recherche (micros et arrondis identiques). Toutes
        // les fiches en même temps : une par une, cinq aliments faisaient cinq
        // allers-retours à la suite, longs quand la base sature (19 oct. 2026).
        let journal = self.journal
        let ids = Set(lignes.compactMap(\.foodId))
        let lectures = fiches
        let details = await withTaskGroup(of: (String, MealJournalService.FoodDetail?).self) { groupe in
            for id in ids {
                groupe.addTask {
                    if let lecture = lectures[id], let detail = await lecture.value { return (id, detail) }
                    return (id, try? await journal.foodDetail(id: id))
                }
            }
            var sortie: [String: MealJournalService.FoodDetail] = [:]
            for await (id, detail) in groupe {
                if let detail { sortie[id] = detail }
            }
            return sortie
        }

        // On enregistre le grammage choisi à l'écran, qui peut différer de celui
        // résolu par le serveur.
        var entries: [MealJournalService.FoodEntry] = []
        for item in lignes {
            guard let g = poids[item.index], g > 0 else { continue }

            if let foodId = item.foodId {
                if let detail = details[foodId], let entry = MealJournalService.entry(for: detail, grams: g) {
                    entries.append(entry)
                    continue
                }
                AppLogger.analysis.error("get_food(\(foodId, privacy: .public)) indisponible")
            }

            // Aliment absent de la base (« cœurs de canard ») : on l'enregistre
            // quand même à partir de l'estimation du serveur. `meal_scans` stocke
            // les aliments en JSONB, sans contrainte de code produit — rien
            // n'oblige à le jeter, et le jeter faussait le total de la journée.
            if let p = item.per100 {
                let f = g / 100.0
                func r1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
                entries.append(MealJournalService.FoodEntry(
                    name: item.nom,
                    portionG: g,
                    macros: MealJournalService.MealMacros(
                        calories: Int((p.kcal * f).rounded()),
                        proteins: r1(p.proteines * f),
                        carbs: r1(p.glucides * f),
                        fats: r1(p.lipides * f),
                        fiber: r1(p.fibres * f)
                    ),
                    micros: [],
                    // Fiche illisible à l'instant : l'identifiant reste, et le
                    // Journal relit la composition de l'aliment plus tard.
                    raw: MealJournalService.identite(item.foodId)
                ))
            }
        }

        guard entries.count == lignes.count else {
            errorMessage = "Ces aliments n'ont pas pu être préparés. Vérifie ta connexion, puis réessaie."
            panne = .enregistrement
            phase = .failed
            return
        }

        do {
            // Protégé : verrouiller le téléphone pendant l'enregistrement ne
            // le coupe plus.
            _ = try await TacheProtegee.executer("Enregistrement du repas dicté") {
                try await journal.insertFoods(
                    userId: userId,
                    entries: entries,
                    slot: slot,
                    consumedAt: MealJournalService.horodatage(jour: jour, slot: slot)
                )
            }

            // Parité avec le scan photo (MealScanViewModel) : un repas dicté est
            // un repas comme un autre. Avant le 2 août 2026, la voix ne postait
            // ni notification (Dashboard/Suivi/Plan figés jusqu'au prochain
            // onAppear) ni gamification/analytics (la récolte ignorait la dictée).
            GamificationService.shared.recordCheckin()
            DecouverteWidgets.repasEnregistre(pour: userId)
            AnalyticsService.shared.track(.mealScanned)
            GamificationService.shared.unlockMealScanned()
            MealJournalViewModel.signalerEcriture()
            NotificationCenter.default.post(name: .healthmapMealScanned, object: nil)

            // Le repas compte : vibration de succès, puis la feuille redescend
            // aussitôt. C'est la capsule du haut de l'écran qui confirme, avec
            // ce que ce repas change aujourd'hui.
            HapticService.shared.success()
            let agregats = MealJournalService.aggregatesFromItems(entries)
            let repas = MealJournalService.MealRecord(
                id: "ajout-\(UUID().uuidString)",
                consumedAt: MealJournalService.horodatage(jour: jour, slot: slot),
                slot: slot,
                items: entries,
                macros: agregats.macros,
                micros: agregats.micros
            )
            let sousLigne = Self.sousLigneAjout(gratification: gratification?(repas))
            TutorielService.partage.repasEnregistre()
            onAdded(Ajout(nombre: entries.count, kcal: agregats.macros.calories, creneau: slot, sousLigne: sousLigne))
            fermer()
        } catch {
            AppLogger.database.report(error, context: "Enregistrement du repas dicté")
            errorMessage = PanneReseau.estReseau(error)
                ? "Pas de connexion. Ton repas reste ici : réessaie dès que le réseau revient."
                : "Ton repas reste ici, avec tes corrections. Réessaie dans un instant."
            panne = .enregistrement
            phase = .failed
        }
    }
}

/// Une réponse tardive ne peut pas écraser le choix suivant, même si deux
/// dictées successives ont toutes les deux une ligne numéro zéro.
struct RemplacementsDictee {
    private var demandes: [Int: UUID] = [:]

    var termines: Bool { demandes.isEmpty }
    func enCours(_ index: Int) -> Bool { demandes[index] != nil }

    mutating func demarrer(_ index: Int) -> UUID {
        let demande = UUID()
        demandes[index] = demande
        return demande
    }

    mutating func annuler(_ index: Int) { demandes[index] = nil }

    mutating func terminer(_ index: Int, demande: UUID) -> Bool {
        guard demandes[index] == demande else { return false }
        annuler(index)
        return true
    }
}

// MARK: - Ce que la feuille dit du repas

extension VoiceMealSheet {
    /// « Fer et vitamine C en hausse » : ce que la capsule de confirmation dit
    /// sous « Ajouté au déjeuner ». Les apports nommés sont ceux que ce repas
    /// fait réellement bouger aujourd'hui ; sans rien d'honnête à en dire, la
    /// capsule confirme seulement que c'est compté.
    static func sousLigneAjout(gratification: GratificationRepas?) -> String {
        let noms = (gratification?.gains ?? []).map(\.nom)
        guard let premier = noms.first else { return "C'est compté dans ta journée." }
        guard noms.count > 1 else { return "\(premier) en hausse" }
        let second = noms[1]
        let suite = second.prefix(1).lowercased() + String(second.dropFirst())
        return "\(premier) et \(suite) en hausse"
    }

    /// « Ajouter au déjeuner » : l'action de la feuille. Même formulation que
    /// la confirmation (`libelleAjout`), à l'infinitif.
    static func titreAjout(_ slot: MealJournalService.MealSlot) -> String {
        switch slot {
        case .breakfast: return "Ajouter au petit-déjeuner"
        case .lunch: return "Ajouter au déjeuner"
        case .dinner: return "Ajouter au dîner"
        case .snack: return "Ajouter en encas"
        }
    }

    /// La teinte de la pastille d'une ligne. Le serveur ne dit pas la famille
    /// de l'aliment : on lit ses valeurs pour 100 g. Les protéines d'abord
    /// (viande, poisson, œufs), puis le peu d'énergie (fruits, légumes), sinon
    /// la macro qui porte le plus de calories. `nil` : pastille neutre.
    static func teinte(pour item: VoiceMealService.Item) -> Color? {
        guard let cent = item.per100 else { return nil }
        let proteines = cent.proteines * 4
        let glucides = cent.glucides * 4
        let lipides = cent.lipides * 9
        if proteines > 0, proteines >= glucides, proteines >= lipides { return Color.teinteEnergie }
        if cent.kcal < 90 { return Color.teinteVitamineC }
        if glucides >= lipides { return Color.teinteGlucidesTrait }
        return Color.teinteLipides
    }

    /// Transcrit une dictée, AVANT que la feuille ne monte : la bulle se
    /// contracte et tourne pendant ce temps (`EcouteDictee.swift`).
    /// `onTranscrit` reçoit ce qui a été dit dès que la transcription existe,
    /// pour que la carte le relise.
    ///
    /// ⚠️ N'appelle PAS le serveur : la transcription se fait sur l'appareil
    /// et ne coûte rien ; `parse-meal-voice`, lui, est payant. La feuille
    /// montre d'abord le texte (`.relecture`) et l'analyse ne part que quand
    /// la personne l'a relu — une dictée ratée se corrige ou se refait sans
    /// rien coûter (retour d'Arthur, 7 octobre 2026).
    @MainActor
    static func transcrire(speech: SpeechCaptureService,
                           onTranscrit: (String) -> Void) async -> Depart {
        // L'audio est transcrit en une fois, sur le fichier complet : une
        // pause au milieu de la phrase ne coûte rien.
        let texte = await speech.finishAndTranscribe()
        guard !texte.isEmpty else {
            return .echec(message: speech.error?.message ?? "Je n'ai rien entendu. Réessaie.",
                          transcript: "")
        }
        // La dictée a été abandonnée entre-temps : on ne relit rien (une
        // nouvelle dictée a pu commencer).
        guard !Task.isCancelled else {
            return .echec(message: "", transcript: texte)
        }
        onTranscrit(texte)
        return .transcription(texte)
    }
}

// MARK: - Ligne d'aliment

/// Une ligne d'aliment (maquette « un toucher », 8 octobre 2026).
///
/// Repliée : vignette 3D, nom, quantité — ou, en ambre, ce qui a été estimé —
/// et kcal. Un doute pose ses choix juste dessous, la réponse probable déjà
/// cochée : un toucher corrige, sinon il n'y a rien à faire. Toucher la ligne
/// ouvre son réglage fin : unités, grammes et kcal en grand, règle graduée,
/// « Changer d'aliment », « Retirer ».
private struct VoiceItemRow: View {
    let item: VoiceMealService.Item
    let grams: Double?
    /// Unité de saisie (« œuf », « assiette »…) ; nil = on saisit en grammes.
    let unite: UnitPortionCatalog.Unite?
    /// Index de la taille retenue dans `unite.tailles`.
    let taille: Int?
    /// Pastilles de portion à poser sous la ligne ; vide = aucune.
    let choixQuantite: [VoiceMealSheet.ChoixQuantite]
    /// Unités proposées (ligne ouverte seulement), « g » en dernier.
    let unitesProposees: [UnitPortionCatalog.Unite]
    let deployee: Bool
    /// L'aliment retenu et ses autres possibles sont posés sous la ligne.
    let montrerChoixAliment: Bool
    /// « À vérifier » pas encore tranché : compte avec l'aliment retenu.
    let typeEstime: Bool
    /// Quantité non dite : la portion standard, pas encore touchée.
    let quantiteEstimee: Bool
    let remplacementEnCours: Bool
    /// Teinte du symbole de repli, quand l'aliment n'a pas d'illustration 3D.
    let teinte: Color?
    let onTap: () -> Void
    let onGarder: () -> Void
    let onRemplacer: (String) -> Void
    let onChercher: () -> Void
    let onChoix: (VoiceMealSheet.ChoixQuantite) -> Void
    let onGrammes: (Double) -> Void
    /// Pastille d'unité touchée ; `nil` = « g ».
    let onChoisirUnite: (UnitPortionCatalog.Unite?) -> Void
    let onRemove: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Pas de la règle, figé à l'ouverture : il ne doit pas changer sous le
    /// doigt (1 g pour les petites quantités, 5 g au-delà).
    @State private var pasFige: Double?

    private var g: Double { grams ?? 0 }

    private var illustration: String? { MealScanFluent.asset(forFoodName: item.nom) }

    private var pas: Double { pasFige ?? (g < 40 ? 1 : 5) }

    /// Nombre d'unités retenu.
    private var nombre: Double {
        guard let unite else { return 0 }
        return UnitPortionCatalog.nombre(grammes: g, poidsUnite: unite.poids(taille: taille))
    }

    /// « 1 assiette moyenne · 200 g », « 2 œufs · 100 g », « 150 g ».
    private var quantite: String {
        let grammes = "\(UnitPortionCatalog.formater(g)) g"
        guard let unite else { return grammes }
        guard abs(nombre * unite.poids(taille: taille) - g) < 0.051 else { return grammes }
        var compte = unite.libelle(nombre: nombre)
        // La taille ne s'accorde qu'au singulier : « 1 assiette moyenne ».
        if nombre <= 1, unite.tailles.count > 1, let taille, unite.tailles.indices.contains(taille) {
            compte += " \(unite.tailles[taille].libelle.lowercased())"
        }
        return "\(compte) · \(grammes)"
    }

    /// Ce que la ligne a estimé à la place de la personne ; `nil` = rien.
    private var estimation: String? {
        switch (typeEstime, quantiteEstimee) {
        case (true, true): return "Type et portion estimés"
        case (true, false): return "Type estimé · \(quantite)"
        case (false, true): return "Portion estimée"
        case (false, false): return nil
        }
    }

    /// kcal pour la quantité retenue, depuis les valeurs pour 100 g.
    private var kcal: Int {
        guard g > 0 else { return 0 }
        if let cent = item.per100 { return Int((cent.kcal * g / 100).rounded()) }
        guard let kcal = item.kcal, let base = item.grammes, base > 0 else { return 0 }
        return Int((Double(kcal) * g / base).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            entete

            if montrerChoixAliment {
                choixAliment
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if !choixQuantite.isEmpty {
                pastillesQuantite
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if deployee {
                reglage
                    .padding(.bottom, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Rectangle()
                .fill(Color.dsSeparateur)
                .frame(height: 0.5)
                .accessibilityHidden(true)
        }
    }

    // MARK: L'en-tête

    private var entete: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                vignette

                VStack(alignment: .leading, spacing: 2) {
                    Text(NomAliment.affiche(item.nom))
                        .font(.dsHeadline)
                        .foregroundStyle(Color.dsTexte)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let estimation {
                        HStack(spacing: 6) {
                            PointEstimation()
                            Text(estimation)
                                .font(Font.dsLegende.monospacedDigit())
                                .foregroundStyle(Color.dsAccent)
                                .lineLimit(1)
                        }
                    } else {
                        // Chiffres en chasse fixe : la ligne ne saute pas
                        // quand la valeur change sous les yeux.
                        Text(quantite)
                            .font(Font.dsLegende.monospacedDigit())
                            .foregroundStyle(Color.dsSecondaire)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                Text("\(kcal) kcal")
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .font(Font.dsHeadline.monospacedDigit())
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(1)
                    .animation(reduceMotion ? nil : Animation.kiwiVif, value: kcal)

                Image(systemName: deployee ? "chevron.up" : "pencil")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.dsSecondaire)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.nom), \(estimation ?? quantite), \(kcal) kilocalories")
        .accessibilityHint(deployee ? "Touche pour refermer le réglage" : "Touche pour régler la quantité")
    }

    /// Vignette de verre : l'illustration 3D de l'aliment, sinon un couvert
    /// dans la teinte de sa famille.
    private var vignette: some View {
        ZStack {
            if let photo = PhotoPortion.nom(pour: item.nom) {
                Image(photo).resizable().scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if let illustration {
                Fluent3DIcon(name: illustration, size: 30)
            } else {
                Image(systemName: "fork.knife")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(teinte ?? Color.dsSecondaire)
            }
        }
        .frame(width: 48, height: 48)
        .verre(.carte, forme: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    // MARK: L'aliment retenu

    /// Les autres aliments plausibles, sans celui qui est retenu.
    private var autresAliments: [VoiceMealService.Alternative] {
        (item.alternatives ?? []).filter { $0.foodId != item.foodId }
    }

    private func nomAliment(_ nom: String, _ marque: String?) -> String {
        marque.map { "\(nom) · \($0)" } ?? nom
    }

    /// L'aliment retenu, coché, puis ses autres possibles : un toucher garde
    /// ou remplace, sans refaire la dictée.
    private var choixAliment: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pastilleAliment(nomAliment(item.nom, item.marque), retenue: true, action: onGarder)
                ForEach(autresAliments, id: \.self) { alt in
                    pastilleAliment(nomAliment(alt.nom, alt.marque), retenue: false) {
                        onRemplacer(alt.foodId)
                    }
                }
                if remplacementEnCours {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, 4)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
        .disabled(remplacementEnCours)
    }

    private func pastilleAliment(_ titre: String, retenue: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(titre)
                    .font(Font.dsLegende.weight(.semibold))
                    .lineLimit(1)
                if retenue {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(retenue ? Color.teinteKiwiTexte : Color.dsTexte)
            .padding(.horizontal, 16)
            .frame(maxWidth: 240, minHeight: 40)
            .background {
                VerrePlaque(forme: Capsule(style: .continuous),
                            matiere: retenue ? VerreMatiere.clairActif : VerreMatiere.clair)
            }
            .overlay {
                if retenue {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.teinteKiwi, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.dsPress)
        .accessibilityAddTraits(retenue ? .isSelected : [])
    }

    // MARK: La portion

    /// Trois pastilles de portion, la retenue cochée de vert.
    private var pastillesQuantite: some View {
        HStack(spacing: 8) {
            ForEach(choixQuantite) { choix in
                let retenue = abs(g - choix.grammes) < 0.05
                Button {
                    onChoix(choix)
                } label: {
                    HStack(spacing: 8) {
                        if let echelle = choix.echelle {
                            AssietteMiniature(illustration: illustration, teinte: teinte, echelle: echelle)
                        }
                        VStack(alignment: choix.echelle == nil ? .center : .leading, spacing: 0) {
                            Text(choix.libelle)
                                .font(Font.dsLegende.weight(.semibold))
                                .foregroundStyle(Color.dsTexte)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(choix.detail)
                                .font(Font.dsLegende.monospacedDigit())
                                .foregroundStyle(Color.dsSecondaire)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background {
                        VerrePlaque(forme: RoundedRectangle(cornerRadius: 18, style: .continuous),
                                    matiere: retenue ? VerreMatiere.clairActif : VerreMatiere.carte)
                    }
                    .overlay {
                        if retenue {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.teinteKiwi, lineWidth: 2)
                        }
                    }
                    .scaleEffect(retenue ? 1.03 : 1)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.dsPress)
                .accessibilityLabel("\(choix.libelle), \(choix.detail)")
                .accessibilityAddTraits(retenue ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : Animation.kiwiRebond, value: g)
    }

    // MARK: Le réglage fin

    private var reglage: some View {
        VStack(spacing: 8) {
            // Les unités de l'aliment, « g » en dernier.
            if unitesProposees.count > 1 {
                PastillesUnites(unites: unitesProposees, active: unite, onChoisir: onChoisirUnite)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(UnitPortionCatalog.formater(g))
                    .font(.system(.title, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.dsTexte)
                    .contentTransition(.numericText())
                Text("g")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.dsSecondaire)
                Text("·")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.dsTertiaire)
                    .padding(.horizontal, 4)
                Text("\(kcal)")
                    .font(Font.dsHeadline.monospacedDigit())
                    .foregroundStyle(Color.dsTexte)
                    .contentTransition(.numericText())
                Text("kcal")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : Animation.kiwiVif, value: g)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(UnitPortionCatalog.formater(g)) grammes, \(kcal) kilocalories")

            RegleGrammes(grammes: g,
                         pas: pas,
                         maximum: 2000,
                         reperes: choixQuantite.map(\.grammes),
                         onChange: onGrammes)

            HStack(spacing: 24) {
                Button(action: onChercher) {
                    Label("Changer d'aliment", systemImage: "arrow.left.arrow.right")
                        .frame(minHeight: DS.cibleTactile)
                        .contentShape(Rectangle())
                }
                Button(action: onRemove) {
                    Label("Retirer", systemImage: "trash")
                        .frame(minHeight: DS.cibleTactile)
                        .contentShape(Rectangle())
                }
            }
            .font(.dsLegende)
            .foregroundStyle(Color.dsSecondaire)
            .buttonStyle(.plain)
            .disabled(remplacementEnCours)
        }
        .onAppear {
            if pasFige == nil { pasFige = g < 40 ? 1 : 5 }
        }
    }
}

/// Le point ambré d'une estimation, cerné d'un halo qui respire.
private struct PointEstimation: View {
    var body: some View {
        Circle()
            .fill(Color.teinteVitamineD)
            .frame(width: 6, height: 6)
            .background {
                VerreHaloQuiRespire(couleur: Color.teinteVitamineD.opacity(0.7))
                    .frame(width: 12, height: 12)
            }
            .accessibilityHidden(true)
    }
}

/// Une petite assiette, l'aliment plus ou moins gros dedans : la portion se
/// voit avant de se lire.
private struct AssietteMiniature: View {
    let illustration: String?
    let teinte: Color?
    /// 0 → 1 : de la petite à la grande portion.
    let echelle: Double

    private var cote: CGFloat { 16 + CGFloat(echelle) * 12 }

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
            Circle()
                .strokeBorder(Color.dsBoutonNeutre, lineWidth: 2)
                .padding(3)
            if let illustration {
                Fluent3DIcon(name: illustration, size: cote)
            } else {
                Image(systemName: "fork.knife")
                    .font(.system(size: cote * 0.6, weight: .medium))
                    .foregroundStyle(teinte ?? Color.dsSecondaire)
            }
        }
        .frame(width: 32, height: 32)
        .overlay(Circle().strokeBorder(Color.dsTrait, lineWidth: 0.5))
        .shadow(color: Verre.encreOmbre.opacity(0.18), radius: 3, y: 2)
        .accessibilityHidden(true)
    }
}

/// Règle graduée en grammes (maquette du 8 octobre 2026) : on la fait glisser
/// sous le curseur vert. Un trait par pas, un grand tous les dix, une valeur
/// tous les vingt ; les portions proposées y sont marquées d'un point vert.
/// Chaque pas franchi donne un tic haptique. VoiceOver la règle d'un pas en
/// balayant vers le haut ou le bas.
private struct RegleGrammes: View {
    let grammes: Double
    let pas: Double
    let maximum: Double
    let reperes: [Double]
    let onChange: (Double) -> Void

    /// Grammes au début du glissé en cours.
    @State private var depart: Double?
    /// Points entre deux traits.
    private static let ecart: CGFloat = 10

    var body: some View {
        Canvas { contexte, taille in
            let milieu = taille.width / 2
            let demi = Int((milieu / Self.ecart).rounded(.up)) + 1
            let centre = Int((grammes / pas).rounded())
            let encre = Color.dsSecondaire
            for k in max(0, centre - demi)...(centre + demi) {
                let valeur = Double(k) * pas
                if valeur > maximum { break }
                let x = milieu + CGFloat((valeur - grammes) / pas) * Self.ecart
                let grand = k % 10 == 0
                let trait = CGRect(x: x - 1, y: 10, width: 2, height: grand ? 18 : 10)
                contexte.fill(Path(roundedRect: trait, cornerRadius: 1),
                              with: .color(encre.opacity(grand ? 0.38 : 0.2)))
                if k % 20 == 0 {
                    contexte.draw(Text(UnitPortionCatalog.formater(valeur))
                                    .font(Font.caption2.monospacedDigit())
                                    .foregroundStyle(Color.dsSecondaire),
                                  at: CGPoint(x: x, y: 42))
                }
                if reperes.contains(where: { abs($0 - valeur) < pas / 2 }) {
                    contexte.fill(Path(ellipseIn: CGRect(x: x - 2, y: 2, width: 4, height: 4)),
                                  with: .color(Color.teinteKiwi))
                }
            }
        }
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.22),
                .init(color: .black, location: 0.78),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        }
        .overlay(alignment: .top) {
            // Le repère du curseur : un objet à voir (3:1), en vert forêt.
            Capsule(style: .continuous)
                .fill(Color.dsAccent)
                .frame(width: 4, height: 30)
                .padding(.top, 4)
        }
        .frame(height: 52)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { geste in
                    let origine = depart ?? grammes
                    if depart == nil { depart = grammes }
                    let brut = origine - Double(geste.translation.width / Self.ecart) * pas
                    let valeur = min(maximum, max(pas, (brut / pas).rounded() * pas))
                    guard abs(valeur - grammes) >= pas / 2 else { return }
                    HapticService.shared.selection()
                    onChange(valeur)
                }
                .onEnded { _ in depart = nil }
        )
        .accessibilityElement()
        .accessibilityLabel("Quantité en grammes")
        .accessibilityValue("\(UnitPortionCatalog.formater(grammes)) grammes")
        .accessibilityAdjustableAction { sens in
            switch sens {
            case .increment: onChange(min(maximum, grammes + pas))
            case .decrement: onChange(max(pas, grammes - pas))
            @unknown default: break
            }
        }
    }
}

// MARK: - Une étiquette de « ce que le repas apporte »

/// « Protéines +42 g » : le nom et les grammes, dans la teinte de la macro
/// (fond à 10 %, texte dans sa version foncée). Quand le profil donne une
/// cible, VoiceOver dit aussi la part de l'objectif du jour.
private struct EtiquetteApport: View {
    let ligne: JournalMacrosCard.Ligne

    private var grammes: Int { Int(ligne.grammes.rounded()) }

    private var teinte: Color { ligne.teintes.first ?? Color.teinteKiwi }

    private var encre: Color {
        switch ligne.id {
        case "proteines": return Color.teinteProteinesTexte
        case "glucides": return Color.teinteGlucidesTexte
        case "lipides": return Color.teinteLipidesTexte
        case "fibres": return Color.teinteFibresTexte
        default: return Color.teinteKiwiTexte
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Text(ligne.nom)
                .font(.system(.footnote, design: .default).weight(.semibold))
            Text("+\(DS.entier(grammes)) g")
                .font(.system(.footnote, design: .default).weight(.bold).monospacedDigit())
        }
        .foregroundStyle(encre)
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(minHeight: 30)
        .background(Capsule(style: .continuous).fill(teinte.opacity(0.10)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(libelleVocal)
    }

    private var libelleVocal: String {
        guard let cible = ligne.cible, cible > 0 else { return "\(ligne.nom) : \(grammes) grammes." }
        let part = Int((min(1, ligne.grammes / cible) * 100).rounded())
        return "\(ligne.nom) : \(grammes) grammes, \(part) pour cent de ton objectif du jour."
    }
}

// MARK: - Remplacer un aliment dicté

/// Recherche dans la base pour remplacer l'aliment retenu d'une ligne dictée.
/// Contrairement à `FoodSearchSheet`, rien n'est enregistré ici : on renvoie
/// l'aliment choisi, et la ligne garde la quantité dite.
private struct RemplacementAlimentSheet: View {
    /// Ce que la personne a dit : sert de première recherche.
    let dit: String
    var ajout = false
    let onChoisir: (MealJournalService.FoodHit) -> Void

    @StateObject private var vm = FoodSearchViewModel()
    @Environment(\.dismiss) private var dismiss

    // Même habillage que `FoodSearchSheet` (JournalEditorComponents.swift) :
    // le champ en capsule de verre clair, puis UNE carte de verre par section
    // de résultats, les lignes séparées d'un filet. Pas de « + » ni de
    // chevron : toucher une ligne la choisit et referme la feuille.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.spacingMD) {
                    champ
                    contenu
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, Theme.spacingMD)
                .containerRelativeFrame(.horizontal)
            }
            .navigationTitle(ajout ? "Ajouter un aliment" : "Changer d'aliment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.dsTexte)
                }
            }
        }
        .onAppear {
            guard vm.query.isEmpty, !dit.isEmpty else { return }
            vm.query = dit
            vm.search()
        }
        .onDisappear { vm.arreter() }
    }

    private var champ: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.dsSecondaire)
                .accessibilityHidden(true)
            TextField("Rechercher un aliment", text: $vm.query)
                .font(Theme.bodyFont)
                .autocorrectionDisabled()
                .accessibilityLabel("Rechercher un aliment")
                .onChange(of: vm.query) { _, _ in vm.search() }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .verreClair()
    }

    /// Sous le champ : l'attente, le vide ou les résultats, rangés dans les
    /// deux sections de la recherche du Journal. Comme elle, la liste reste à
    /// l'écran pendant qu'une nouvelle frappe cherche.
    @ViewBuilder
    private var contenu: some View {
        if vm.hits.isEmpty && vm.isSearching {
            RechercheEnAttente()
        } else if vm.hits.isEmpty && vm.echecReseau {
            RechercheHorsLigne { vm.search() }
        } else if vm.hits.isEmpty && vm.query.count >= 2 {
            RechercheSansResultat()
        } else {
            ForEach(RechercheVisuelle.sections(vm.hits, source: \.source, score: \.score,
                                               sousGroupe: { $0.sousGroupe })) { section in
                VStack(spacing: 8) {
                    RechercheSectionTitre(titre: section.titre)
                    sectionCarte(section.lignes)
                }
            }
            if vm.hits.contains(where: { $0.source == "off" }) {
                RechercheCreditPhotos()
            }
        }
    }

    /// Les lignes d'une section, dans une carte de verre, séparées d'un filet
    /// aligné sur le texte (12 + vignette 48 + 12).
    private func sectionCarte(_ lignes: [MealJournalService.FoodHit]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lignes.enumerated()), id: \.element.id) { index, hit in
                if index > 0 {
                    DSSeparator(retrait: 72)
                }
                Button {
                    HapticService.shared.tap()
                    onChoisir(hit)
                } label: {
                    FoodHitContenu(hit: hit)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
                .kiwiEntrance(index)
            }
        }
        .frame(maxWidth: .infinity)
        .dsCard()
    }
}

// MARK: - Feuille de verre détachée des bords

extension VerreMatiere {
    /// La feuille détachée des bords (résultats de dictée, gratification) :
    /// crème 94 → 86 % sur un flou vivant, reflet blanc sur l'arête haute,
    /// liseré intérieur, et une ombre qui monte vers la page.
    static let feuilleDetachee: VerreMatiere = {
        var matiere = VerreMatiere.carteFlottante
        matiere.arrets = [
            Gradient.Stop(color: Color.dsFeuilleOpaque.opacity(0.94), location: 0),
            Gradient.Stop(color: Color.dsFeuilleOpaque.opacity(0.86), location: 1),
        ]
        matiere.refletHaut = 1
        matiere.lisere = 0.8
        matiere.ombre = VerreOmbre(couleur: Color.black.opacity(0.16), rayon: 20, y: -10)
        matiere.opaque = .dsFeuilleOpaque
        return matiere
    }()
}

extension View {
    /// Feuille de verre détachée des bords : rayon 44, contenu rogné à la
    /// feuille. Les marges de 8 pt autour sont à poser par l'appelant.
    func verreFeuilleDetachee() -> some View {
        let forme = RoundedRectangle(cornerRadius: Verre.rayonFeuilleDetachee, style: .continuous)
        return clipShape(forme).verre(VerreMatiere.feuilleDetachee, forme: forme)
    }
}
