import SwiftUI
import PhotosUI

// MARK: - Journal « À table »
// En-tête et raccourcis, idée du moment, saisie, bilan et repas, puis suivi.
// La machinerie (quota, résultat immersif du scan, recherche, fiche portion,
// dictée mains libres) est inchangée. « Écrire » emprunte le chemin d'analyse
// de la dictée, texte en main au lieu d'un enregistrement.

/// Les cartes que les pastilles et le tutoriel savent atteindre.
private enum AncreJournal: Hashable {
    case haut
    case saisie
    case poids
    case eau
    case apports

    /// La maquette pose la cible (le titre « Poids et eau », la carte de
    /// l'eau, celle de la prise de sang) à 64 pt du haut du téléphone, soit
    /// environ 5 pt sous le bord de la zone sûre, où `scrollTo(_, anchor:
    /// .top)` aligne l'ancre.
    static let ecartSousLeBord: CGFloat = 5
}

private extension View {
    /// Le repère que vise une puce : un point sans taille, posé `retrait` sous
    /// le haut de la vue, DANS sa marge du haut. La marge elle-même (30 pt
    /// avant un titre de section, 12 entre deux cartes) passe ainsi au-dessus
    /// du bord, comme dans la maquette qui vise le haut de l'élément, marge
    /// non comprise. L'`id` se pose avant le décalage : c'est le point qui est
    /// visé, pas sa marge.
    func repereDeDefilement(_ ancre: AncreJournal, retrait: CGFloat) -> some View {
        overlay(alignment: .top) {
            Color.clear
                .frame(width: 1, height: 1)
                .id(ancre)
                .padding(.top, max(0, retrait))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct JournalView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @StateObject private var viewModel = MealScanViewModel()
    @StateObject private var journal = MealJournalViewModel()
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var gamification = GamificationService.shared
    /// Ne publie qu'aux changements d'étape : rien à payer en temps normal.
    @ObservedObject private var tutoriel = TutorielService.partage
    @ObservedObject private var favoris = RepasFavorisStore.shared
    /// Un favori ou le repas d'hier vient d'être remis : on peut l'annuler.
    @State private var annulable: MealJournalService.MealRecord?
    @State private var selectedItem: PhotosPickerItem?
    /// Choix appareil photo / galerie, déclenché par « Scanner mon plat ».
    @State private var showCaptureChoice = false
    @State private var showCamera = false
    @State private var showPhotoLibrary = false
    /// Quand le choix de la photo s'est ouvert, pour repérer une présentation
    /// qu'iOS a avalée.
    @State private var choixDePhotoLe = Date.distantPast
    @State private var showPaywall = false
    /// Carte des micronutriments touchée en gratuit : l'abonnement, avec sa
    /// zone de suivi (`journal_micros`).
    @State private var porteMicros = false
    /// Une limite gratuite du jour vient d'être atteinte (scans, dictées,
    /// repas écrits) : la feuille Premium s'ouvre sur « Oups ! » et ses
    /// captures (`LimiteDuJour.swift`), jamais sur un simple message d'erreur.
    @State private var limiteAtteinte: LimiteDuJour?
    /// Limite constatée DANS la feuille de dictée : elle redescend d'abord,
    /// la feuille Premium monte à sa fermeture (jamais deux feuilles à la fois).
    @State private var limiteApresFeuille: LimiteDuJour?
    @State private var selectedFood: MealScanViewModel.DetectedFood?
    @State private var impactDetail: MealScanViewModel.MicroNutrient?
    /// Repas ouvert depuis la mosaïque (« Midi » → la fiche du déjeuner).
    @State private var repasOuvert: MealJournalService.MealSlot?
    /// Calendrier plein écran de la barre de jour (aucune date interdite).
    @State private var montreCalendrier = false
    /// Recherche d'aliment présentée en bottom-sheet.
    /// La requête et le créneau voyagent ensemble, dès la première ouverture.
    private struct RechercheJournal: Identifiable {
        let id = UUID()
        var texte = ""
        var slot = MealJournalService.MealSlot.from(date: Date())
    }
    @State private var recherche: RechercheJournal?
    /// Scanner de code-barres.
    @State private var showBarcode = false
    /// Code lu, en attente de résolution produit. Passe par un `@State` plutôt
    /// qu'un appel direct depuis la feuille : la résolution démarre pendant que
    /// le scanner se referme, la fiche portion s'ouvre donc sur un écran libre.
    @State private var scannedBarcode: String?
    @State private var barcodeDetail: MealJournalService.FoodDetail?
    /// Un code vient d'être lu, sa fiche arrive.
    @State private var chercheUnProduit = false
    @State private var echecCodeBarres: EchecCodeBarres?
    @State private var showVoice = false
    /// Capture audio : démarre mains libres depuis la feuille d'ajout et se
    /// termine dans la feuille vocale, à qui on la passe.
    /// ⚠️ Détenu par une BOÎTE non observante, pas par un `@StateObject` direct.
    /// `SpeechCaptureService` publie `level` ET `duree` toutes les 50 ms
    /// pendant un enregistrement : observé ici, il invalidait TOUTE la page
    /// 20 fois par seconde. Seule la bulle d'écoute a besoin de ce flux :
    /// elle s'y abonne elle-même (`EcouteDictee.swift`).
    @StateObject private var dicteeBox = DicteeBox()
    private var speech: SpeechCaptureService { dicteeBox.speech }
    /// Miroir local de `speech.error` : la page ne suivant plus le service, le
    /// message d'échec est recopié ici.
    @State private var erreurDictee: SpeechCaptureService.CaptureError?
    /// Première dictée : les deux autorisations (micro + reconnaissance vocale)
    /// se demandent AVANT d'enregistrer, jamais pendant.
    @State private var demandeAutorisationVocale = false
    @State private var dicteeEnCours = false
    @State private var dicteeTropCourte = false
    /// La dictée lancée depuis la feuille d'ajout est TOUJOURS mains libres :
    /// la bulle et ses boutons (jeter / analyser) prennent la main.
    @State private var dicteeVerrouillee = false
    @State private var dicteeAnnulee = false
    private var glissementDictee: CGSize {
        get { dicteeBox.geste.glissement }
        nonmutating set { dicteeBox.geste.glissement = newValue }
    }
    @State private var demarrageDictee: Task<Void, Never>?
    /// Fin d'écoute : la transcription tourne ici, sous la bulle contractée.
    /// La feuille ne monte qu'avec son texte, à relire avant toute analyse.
    @State private var calculDictee: Task<Void, Never>?
    /// Ce que la transcription a donné : la feuille de dictée s'ouvre dessus.
    @State private var departDictee: VoiceMealSheet.Depart?
    /// « Recommencer la dictée » depuis la feuille : la bulle se rouvre dès
    /// que la feuille est redescendue.
    @State private var redicterApresFeuille = false
    /// Le repas que la feuille de dictée vient d'enregistrer. La page ne bouge
    /// qu'à la fermeture de la feuille : c'est là que la pastille confirme et
    /// que la carte des calories compte jusqu'à sa nouvelle valeur.
    @State private var ajoutVocal: VoiceMealSheet.Ajout?
    /// Le même repas, tel qu'il a été enregistré : la page l'affiche dès que la
    /// feuille redescend, sans attendre la relecture.
    @State private var repasDicte: MealJournalService.MealRecord?
    /// Ce que la feuille ouverte a ajouté, et la journée d'avant : la carte de
    /// gratification se calcule dessus et monte quand la feuille redescend.
    @State private var aCelebrer: AjoutsACelebrer?
    /// Compteur d'ajouts : fait gonfler la carte des calories (1,035).
    @State private var impulsionKcal = 0
    /// Découverte (V12e) : la porte bilan du résultat de scan doit d'abord
    /// refermer le sheet résultat — ce drapeau fait ouvrir la feuille
    /// questionnaire (racine) à la fermeture, jamais par-dessus le sheet.
    @State private var bilanApresFermeture = false
    /// Apports quotidiens (score) des 7 derniers jours — courbe du résultat de scan.
    @State private var curve: [Int] = []
    /// Énergie active du jour (Apple Santé) → élargit le budget kcal.
    /// nil = Santé non lié / rien partagé → jamais un « 0 » trompeur.
    @State private var activeEnergyToday: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Les cinq onglets restent montés : c'est ce signal qui dit qu'on vient
    /// d'arriver sur le Journal, pour actualiser le créneau.
    @Environment(\.estOngletActif) private var estOngletActif

    /// L'entrée de la page est jouée : les repas montent en cascade, les
    /// anneaux des apports se tracent. L'entrée se rejoue au changement de jour.
    @State private var entree = false
    @State private var entreeEnAttente: Task<Void, Never>?
    /// La carte qu'une puce d'en-tête vient de viser : la page y défile.
    @State private var ancreDemandee: AncreJournal?
    /// La carte que le tutoriel commente : la page l'amène sous les yeux, avec
    /// la place de la bulle au-dessus.
    @State private var ancreDuTutoriel: AncreJournal?
    @State private var cadrageDuTutoriel: Task<Void, Never>?
    /// « Déjeuner ajouté · 3 aliments » : la sous-ligne de la carte Énergie
    /// juste après un ajout. Elle rend la place à l'objectif au bout de
    /// quelques secondes, ou dès qu'on change de jour.
    @State private var ajoutRecent: String?
    @State private var effacementAjout: Task<Void, Never>?

    @State private var bilanDeplie = false
    @State private var ideeEcartee: MealJournalService.MealSlot?
    @State private var creneau = MealJournalService.MealSlot.from(date: Date())
    /// Le premier chargement est passé : avant lui, TOUS les repas sembleraient
    /// nouveaux, et l'app fêterait l'ouverture.
    @State private var journalCharge = false
    /// Feuille d'analyse ouverte sur un texte écrit (même feuille que la dictée).
    @State private var showTexte = false
    @State private var showActivite = false
    /// Fiche apport ouverte depuis « Apports à renforcer ».
    @State private var selectedApport: ApportV2?
    /// Micronutriment touché dans la carte du Journal : sa présence OUVRE sa
    /// page. `.sheet(isPresented:)` lisait une capture encore vide au premier
    /// toucher → feuille blanche, il fallait la rouvrir (retour d'Arthur du
    /// 7 oct. 2026). Même correctif que le Bilan en juin : `.sheet(item:)`.
    @State private var selectedMicro: LigneMicro?
    /// La page d'un micronutriment est ouverte.
    private var microPoussee: Bool { selectedMicro != nil }
    /// Geste demandé par un widget pendant que cette page était ouverte : il se
    /// sert dès qu'elle est redescendue.
    @State private var lienApresMicro: LienKiwio?
    /// Bilan complet (ex-onglet), présenté par « Tout afficher ».
    @State private var showBilanComplet = false
    /// Prise de sang (Premium) : import + « Tes repères ».
    @State private var showPriseDeSang = false
    @AppStorage("healthkit_linked") private var healthLinked = false
    /// Gobelets d'eau bus le jour affiché (gardés sur le téléphone, `SuiviEau`).
    @State private var gobeletsEau = 0
    /// Le profil pendant qu'on règle un poids : la page suit le doigt sans
    /// réveiller les quatre autres onglets, le vrai profil ne bouge qu'une
    /// fois le geste fini. nil hors réglage.
    @State private var profilRegle: UserProfile?
    @State private var sauvegardePoids: Task<Void, Never>?

    // MARK: - Gratification après un ajout

    /// Une feuille de saisie est encore à l'écran : la gratification attend
    /// qu'elle soit redescendue, sinon elle jouerait cachée derrière. Une
    /// dictée en cours de calcul (la bulle tourne) compte aussi : sa feuille
    /// va monter.
    private var saisieOuverte: Bool {
        showVoice || showTexte || recherche != nil || showBarcode || repasOuvert != nil
            || barcodeDetail != nil || selectedFood != nil || viewModel.presentation.demandee
            || calculDictee != nil || chercheUnProduit
    }

    private struct AjoutsACelebrer {
        let avant: [MealJournalService.MealRecord]
        var nouveaux: [MealJournalService.MealRecord]
    }

    /// Une saisie ou une feuille du Journal est à l'écran : l'accueil n'ouvre
    /// rien par-dessus (tutoriel, brief, offre).
    private var journalOccupe: Bool {
        photoEnCours || saisieOuverte || dicteeEnCours || feuilleDeLecture
    }

    /// Les feuilles qu'on consulte, sans rien y saisir.
    private var feuilleDeLecture: Bool {
        showPriseDeSang || showBilanComplet || showActivite || montreCalendrier
            || showPaywall || porteMicros || demandeAutorisationVocale
            || limiteAtteinte != nil || selectedMicro != nil || selectedApport != nil
    }

    /// Du choix de la photo à la fermeture de son résultat. Sur un autre onglet
    /// la photo ne couvre rien : elle attend, sans retenir le reste de l'app.
    private var photoEnCours: Bool {
        choixDePhotoOuvert || (estOngletActif && viewModel.occupeLEcran)
    }

    private var choixDePhotoOuvert: Bool {
        showCaptureChoice || showCamera || showPhotoLibrary
    }

    /// Le résultat d'une photo peut-il se présenter ? Pas pendant qu'une autre
    /// feuille est là : iOS avalerait la seconde.
    private var libreePourLeResultat: Bool {
        estOngletActif && !choixDePhotoOuvert && !dicteeEnCours && calculDictee == nil
            && !chercheUnProduit && echecCodeBarres == nil && !feuilleDeLecture
            && !showVoice && !showTexte && recherche == nil && !showBarcode
            && repasOuvert == nil && barcodeDetail == nil
    }

    /// À la sortie de CHAQUE feuille du Journal : le résultat qui attendait son
    /// tour se présente, une fois l'écran vraiment rendu.
    private func feuilleSortie() {
        viewModel.ecranLibre = libreePourLeResultat
        viewModel.feuilleSortie()
    }

    private func oublierLeChoixDePhoto() {
        showCaptureChoice = false
        showCamera = false
        showPhotoLibrary = false
    }

    /// La personne change d'onglet ou revient dans l'app : ce qui a été demandé à iOS et ne s'est jamais affiché rend sa place. Sans
    /// ça, le Journal se croyait occupé pour toujours et le bouton Photo ne
    /// rouvrait plus l'appareil.
    private func rattraperLaPhoto() {
        if choixDePhotoOuvert, EcranPresente.rienNeCouvre,
           Date().timeIntervalSince(choixDePhotoLe) > PresentationDuResultat.delaiDApparition {
            oublierLeChoixDePhoto()
        }
        viewModel.ecranLibre = libreePourLeResultat
        viewModel.laPersonneReprendLaMain()
    }

    /// `.healthmapMealScanned` veut dire « journal modifié » : ajout, retrait ou
    /// quantité corrigée. Un repas que la page ne connaissait pas (une photo, un
    /// ajout fait ailleurs) se fête ici ; ceux que la page ajoute elle-même se
    /// fêtent au moment du geste (`celebrer`).
    private func rechargerEtCelebrer() async {
        // La feuille de dictée fête elle-même son ajout, et la page ne se met à
        // jour qu'à sa fermeture (`apresFeuilleVocale`) : sinon les calories
        // compteraient cachées derrière elle.
        guard !showVoice, !showTexte else { return }

        let avant = journal.dayMeals
        let jour = journal.selectedDay
        let connus = Set(avant.map(\.id))
        // Rien n'a encore été lu : tous les repas sembleraient nouveaux.
        let dejaLu = journal.quinzaineChargee
        // Un ajout est encore en route : il s'est déjà fêté, et la relecture
        // va le rendre sous un autre identifiant.
        let enRoute = !journal.enAttente.isEmpty
        await journal.load()
        let entres = journal.dayMeals.filter { !connus.contains($0.id) }
        guard dejaLu, !enRoute, journal.selectedDay == jour,
              entres.count == 1, let nouveau = entres.first else { return }
        celebrer(nouveau, avant: avant)
    }

    /// Un repas vient d'entrer dans la journée affichée : la carte du haut
    /// gonfle et compte, puis la gratification monte dès que l'écran est libre.
    private func celebrer(_ nouveau: MealJournalService.MealRecord, avant: [MealJournalService.MealRecord]) {
        impulsionKcal += 1
        signalerAjout(nouveau.slot, aliments: nouveau.items.count)
        guard isTodaySelected, TutorielService.partage.etape == nil,
              !GamificationService.shared.isZenMode else { return }
        if aCelebrer == nil {
            aCelebrer = AjoutsACelebrer(avant: avant, nouveaux: [nouveau])
        } else {
            aCelebrer?.nouveaux.append(nouveau)
        }
        servirLaGratification()
    }

    /// La page vient d'ajouter un repas elle-même : il se fête, ou s'annule
    /// d'un toucher s'il a été remis d'un toucher.
    private func saluer(_ ajout: MealJournalViewModel.NouvelAjout) {
        let repas = ajout.repas
        guard ajout.annulable else {
            celebrer(repas, avant: journal.dayMeals.filter { $0.id != repas.id })
            return
        }
        impulsionKcal += 1
        signalerAjout(repas.slot, aliments: repas.items.count)
        withAnimation(reduceMotion ? nil : Animation.kiwiVif) { annulable = repas }
    }

    /// Appelé au geste, puis à la fermeture de chaque feuille de saisie : la
    /// carte monte à la première occasion, sans délai ni attente du réseau.
    /// Plusieurs aliments ajoutés d'affilée ne font qu'une carte.
    private func servirLaGratification() {
        guard !saisieOuverte, let ajouts = aCelebrer else { return }
        aCelebrer = nil
        guard let dernier = ajouts.nouveaux.last else { return }
        let aliments = ajouts.nouveaux.flatMap(\.items)
        let totaux = MealJournalService.aggregatesFromItems(aliments)
        let ensemble = ajouts.nouveaux.count == 1 ? dernier : MealJournalService.MealRecord(
            id: dernier.id, consumedAt: dernier.consumedAt, slot: dernier.slot,
            items: aliments, macros: totaux.macros, micros: totaux.micros
        )
        GratificationCentre.partage.courante = gratificationDe(ensemble, avant: ajouts.avant)
    }

    /// L'envoi a échoué : le repas est ressorti de la journée, il ne se fête
    /// plus.
    private func retirerDeLaFete(_ id: String) {
        aCelebrer?.nouveaux.removeAll { $0.id == id }
        ajoutRecent = nil
        if annulable?.id == id { annulable = nil }
        // Le bandeau qui propose de le renvoyer est en haut de la page.
        ancreDemandee = .haut
        if GratificationCentre.partage.courante?.id == id { GratificationCentre.partage.courante = nil }
    }

    /// Ce que le repas dicté change aujourd'hui, calculé sur le journal déjà
    /// chargé (aucun réseau) : la feuille s'en sert pour ses étiquettes.
    private func gratificationDe(_ repas: MealJournalService.MealRecord,
                                 avant: [MealJournalService.MealRecord]? = nil) -> GratificationRepas? {
        GratificationRepas.calculer(
            nouveau: journal.personnels([repas]).first ?? repas,
            repasDuJour: journal.personnels(avant ?? journal.dayMeals),
            apportsARenforcer: dashboardVM.apportsEnAlerte,
            quinzaine: journal.fortnight
        )
    }

    /// La feuille de dictée (ou d'écriture) vient de redescendre. Si elle a
    /// enregistré un repas : la pastille confirme en haut de l'écran, la page
    /// se recharge, la carte des calories gonfle et compte.
    private func apresFeuilleVocale() {
        // La feuille est redescendue : le voile de la dictée s'éteint (c'est
        // déjà fait si elle s'est refermée d'elle-même), et son résultat ne
        // doit pas resservir à la prochaine.
        EcouteCentre.partage.fermer()
        departDictee = nil
        if redicterApresFeuille {
            redicterApresFeuille = false
            // Mains libres : aucun doigt ne tient le bouton.
            demarrerDictee(verrouillee: true)
            return
        }
        if let limite = limiteApresFeuille {
            limiteApresFeuille = nil
            limiteAtteinte = limite
        }
        guard let ajout = ajoutVocal else { return }
        ajoutVocal = nil
        // Pendant le tutoriel, c'est lui qui parle : pas de pastille par-dessus.
        if TutorielService.partage.etape == nil {
            ConfirmationCentre.partage.courante = ConfirmationAjout(
                creneau: ajout.creneau, kcal: ajout.kcal, sousLigne: ajout.sousLigne
            )
        }
        // Déjà enregistré par la feuille : il s'affiche maintenant, la relecture
        // le remplace derrière.
        if let repas = repasDicte { journal.accueillir(repas) }
        repasDicte = nil
        impulsionKcal += 1
        signalerAjout(ajout.creneau, aliments: ajout.nombre)
        Task { await journal.load() }
    }

    /// Un repas vient d'entrer dans la journée affichée : la carte Énergie le
    /// dit sous son chiffre (« Déjeuner ajouté · 3 aliments ») tant qu'on
    /// reste sur ce jour, comme la maquette ; le changement de jour rend la
    /// place à l'objectif. Seulement aujourd'hui.
    private func signalerAjout(_ creneau: MealJournalService.MealSlot, aliments: Int) {
        guard isTodaySelected else { return }
        effacementAjout?.cancel()
        effacementAjout = nil
        ajoutRecent = creneau.phraseAjout(aliments: aliments)
    }

    /// Rejoue l'entrée de la page : tout se range d'un coup, puis les repas
    /// remontent en cascade et les anneaux des apports se retracent. Sous
    /// « Réduire les animations », rien ne se range : le contenu est là.
    private func rejouerEntree(apres delai: Duration) {
        entreeEnAttente?.cancel()
        guard !reduceMotion else {
            entree = true
            return
        }
        entree = false
        entreeEnAttente = Task { @MainActor in
            try? await Task.sleep(for: delai)
            guard !Task.isCancelled else { return }
            entree = true
        }
    }

    /// Le résultat du scan est présenté en bottom-sheet : ouvert dès qu'une
    /// analyse est prête ET que l'écran est libre ; à sa sortie, la photo a
    /// fini son parcours (`resultatSorti`).
    private var resultBinding: Binding<Bool> {
        Binding(
            get: { viewModel.presentation.demandee && viewModel.analysisResult != nil },
            set: { if !$0 { viewModel.fermerLeResultat() } }
        )
    }

    var body: some View {
        NavigationStack {
            scaffold
                .kiwiTabBarBottomInset()
                // « Modifier » sur la carte de gratification : la fiche de ce repas.
                .onReceive(NotificationCenter.default.publisher(for: .healthmapOuvrirRepas)) { note in
                    guard let brut = note.object as? String,
                          let slot = MealJournalService.MealSlot(rawValue: brut) else { return }
                    repasOuvert = slot
                }
                // Recharge le journal du jour dès qu'un repas est persisté — et,
                // si c'est un AJOUT, dépose de quoi le célébrer.
                .onReceive(NotificationCenter.default.publisher(for: .healthmapMealScanned)) { _ in
                    Task { await rechargerEtCelebrer() }
                    // Les chiffres des apports suivent ce qui vient d'être noté.
                    Task { await dashboardVM.rafraichirApresUnRepas() }
                }
                // Le brief du jour propose d'ajouter les repas d'hier : le
                // journal se positionne sur ce jour-là (les ajouts y seront datés).
                .onReceive(NotificationCenter.default.publisher(for: .healthmapJournalAllerAuJour)) { note in
                    guard let jour = note.object as? Date else { return }
                    Task { await journal.allerAuJour(jour) }
                }
                // Le titre est dessiné dans la page, sur la ligne de la capsule
                // du jour : la barre native est masquée ici. Le titre reste
                // déclaré : c'est le nom de l'écran dans la pile.
                .navigationTitle("Journal")
                .toolbar(.hidden, for: .navigationBar)
                // La page d'un micronutriment s'ouvre en FEUILLE de verre :
                // on la referme en la balayant vers le bas (demande d'Arthur
                // du 3 oct. 2026, plutôt que le retour « ‹ Journal »).
                .sheet(item: $selectedMicro, onDismiss: {
                    guard let lien = lienApresMicro else {
                        feuilleSortie()
                        return
                    }
                    lienApresMicro = nil
                    servirLienWidget(lien)
                }) { ligne in
                    pageMicro(ligne)
                }
                // Le Bilan complet garde sa propre pile de navigation : on le
                // présente en feuille, jamais poussé (pile dans la pile).
                .sheet(isPresented: $showPriseDeSang, onDismiss: feuilleSortie) {
                    PriseDeSangSheet()
                        .environmentObject(dashboardVM)
                        .healthMapFullSheet()
                }
                .sheet(isPresented: $showBilanComplet, onDismiss: feuilleSortie) {
                    DashboardView()
                        .environmentObject(dashboardVM)
                        .healthMapFullSheet()
                }
                .sheet(isPresented: $montreCalendrier, onDismiss: feuilleSortie) { feuilleCalendrier }
                .sheet(isPresented: $showActivite, onDismiss: feuilleSortie) {
                    ActiviteSheet(
                        kcalActives: activeEnergyToday,
                        lie: healthLinked,
                        onLier: { await lierAppleSante() }
                    )
                }
                .sheet(item: $selectedApport, onDismiss: feuilleSortie) { apport in
                    ApportV2DetailSheet(apport: apport)
                }
                .sheet(isPresented: $showVoice, onDismiss: { apresFeuilleVocale(); feuilleSortie() }) {
                    if let uid = AuthService.shared.cachedCurrentUserIdString {
                        VoiceMealSheet(
                            userId: uid,
                            jour: journal.selectedDay,
                            cibleProteines: mesures.macros?.protein,
                            cibleGlucides: mesures.macros?.carbs,
                            cibleLipides: mesures.macros?.fat,
                            gratification: { repas in
                                repasDicte = repas
                                return gratificationDe(repas)
                            },
                            // Déjà transcrite sous la bulle : la feuille monte
                            // sur le texte, à relire avant l'analyse.
                            depart: departDictee,
                            onRedicter: { redicterApresFeuille = true },
                            speech: speech
                        ) { ajout in
                            // Le quota se décompte à « Lancer l'analyse », comme
                            // sur le serveur (VoiceMealService.analyze).
                            ajoutVocal = ajout
                        } onLimiteAtteinte: {
                            limiteApresFeuille = .dictees
                        }
                    } else {
                        JournalSansCompte()
                    }
                }
                .sheet(isPresented: $showTexte, onDismiss: { apresFeuilleVocale(); feuilleSortie() }) {
                    if let uid = AuthService.shared.cachedCurrentUserIdString {
                        VoiceMealSheet(
                            userId: uid,
                            jour: journal.selectedDay,
                            saisieAuClavier: true,
                            cibleProteines: mesures.macros?.protein,
                            cibleGlucides: mesures.macros?.carbs,
                            cibleLipides: mesures.macros?.fat,
                            gratification: { repas in
                                repasDicte = repas
                                return gratificationDe(repas)
                            },
                            speech: speech
                        ) { ajout in
                            // Même quota que la dictée, décompté au même moment.
                            ajoutVocal = ajout
                        } onLimiteAtteinte: {
                            limiteApresFeuille = .ecrits
                        }
                    } else {
                        JournalSansCompte()
                    }
                }
                .modifier(PhotoPresentations(
                    showCamera: $showCamera,
                    showPhotoLibrary: $showPhotoLibrary,
                    selectedItem: $selectedItem,
                    journalOccupe: journalOccupe,
                    onImage: { image in viewModel.recevoirPhoto(image: image) },
                    onChoix: { item in viewModel.choisirPhoto(item) },
                    onSortie: feuilleSortie
                ))
                .modifier(SuiviDuResultat(
                    viewModel: viewModel,
                    libre: libreePourLeResultat,
                    choix: [showCaptureChoice, showCamera, showPhotoLibrary],
                    onChoix: { choixDePhotoLe = Date() },
                    onRetour: { rattraperLaPhoto() }
                ))
                .sheet(isPresented: $showPaywall, onDismiss: feuilleSortie) {
                    PaywallView()
                }
                .sheet(item: $limiteAtteinte, onDismiss: feuilleSortie) { limite in
                    PaywallView(limite: limite).healthMapFullSheet()
                }
                .sheet(item: $repasOuvert, onDismiss: { servirLaGratification(); feuilleSortie() }) { slot in
                    // La fiche de CE repas. Cibles réelles du profil : jamais
                    // d'objectif inventé (nil = les grammes seuls).
                    FicheRepasSheet(
                        slot: slot,
                        journal: journal,
                        cibleProteines: dashboardVM.physicalMetrics.macros?.protein,
                        cibleGlucides: dashboardVM.physicalMetrics.macros?.carbs,
                        cibleLipides: dashboardVM.physicalMetrics.macros?.fat,
                        apportsARenforcer: dashboardVM.apportsEnAlerte
                    )
                }
                // Résultat du scan en bottom-sheet (contenu immersif inchangé).
                .sheet(isPresented: resultBinding, onDismiss: {
                    viewModel.resultatSorti()
                    if bilanApresFermeture {
                        bilanApresFermeture = false
                        aCelebrer = nil
                        dashboardVM.demarrerBilan()
                    } else {
                        servirLaGratification()
                    }
                }) {
                    resultSheet
                }
                .sheet(item: $recherche, onDismiss: { servirLaGratification(); feuilleSortie() }) { demande in
                    searchSheet(demande)
                }
                // La fiche du produit s'ouvre une fois le scanner redescendu :
                // jamais deux feuilles à la fois.
                .sheet(isPresented: $showBarcode, onDismiss: {
                    guard let code = scannedBarcode else {
                        feuilleSortie()
                        return
                    }
                    Task { await résoudreCodeBarres(code) }
                }) {
                    BarcodeScannerSheet { code in scannedBarcode = code }
                }
                .sheet(item: $barcodeDetail, onDismiss: { servirLaGratification(); feuilleSortie() }) { detail in
                    ajoutPortionSheet(detail)
                }
                .modifier(AlerteCodeBarres(echec: $echecCodeBarres) {
                    recherche = RechercheJournal()
                })
                // Autorisations de la dictée : demandées AVANT d'enregistrer.
                .alert("Dicter tes repas", isPresented: $demandeAutorisationVocale) {
                    if SpeechCaptureService.autorisationsRefusees {
                        Button("Ouvrir les Réglages") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        Button("Plus tard", role: .cancel) {}
                    } else {
                        Button("Continuer") {
                            Task { _ = await speech.requestPermissions() }
                        }
                        Button("Plus tard", role: .cancel) {}
                    }
                } message: {
                    Text(SpeechCaptureService.autorisationsRefusees
                         ? "Le micro ou la reconnaissance vocale sont bloqués pour Kiwio. Réactive-les dans les Réglages pour dicter tes repas."
                         : "Pour transformer ta voix en repas, Kiwio a besoin du micro et de la reconnaissance vocale. L'audio est transcrit puis effacé ; seul le texte est envoyé à Kiwio pour reconnaître tes aliments.")
                }
                // Le lien « ajouter » vise les commandes désormais visibles.
                .onReceive(NotificationCenter.default.publisher(for: .healthmapOuvrirAjout)) { _ in
                    allerA(.saisie)
                }
        }
    }

    // MARK: - Sheet résultat du scan (contenu immersif préservé à l'identique)
    @ViewBuilder
    private var resultSheet: some View {
        if let result = viewModel.analysisResult {
            immersiveResult(result)
                .sheet(item: $selectedFood) { food in
                    FoodDetailSheetV4(food: food)
                }
                .sheet(item: $impactDetail) { micro in
                    NeedImpactDetailSheet(micro: micro)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                // Fond de verre et coins de 38 : la feuille ne peint plus d'aplat.
                .verreFeuille()
        }
    }

    // MARK: - Sheet recherche d'aliment
    //
    // La même feuille que « Ajouter » d'un repas (`FoodSearchSheet`) : récents,
    // favoris, « Tes aliments » et la recherche rapide. Le créneau se déduit
    // de l'heure, comme avant.
    private func searchSheet(_ demande: RechercheJournal) -> some View {
        let slot = demande.slot
        return FoodSearchSheet(slot: slot, recents: AlimentsHabituels.recents(journal.fortnight),
                               rechercheInitiale: demande.texte) { detail, grammes in
            await journal.addFood(detail: detail, grams: grammes, slot: slot)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Scaffold

    private var scaffold: some View {
        ZStack {
            DSPageBackground()
            ScrollViewReader { defile in
                ScrollView {
                    journalContent
                        // Épingle la largeur du contenu à celle du conteneur : empêche
                        // toute dérive/scroll horizontal.
                        .containerRelativeFrame(.horizontal)
                }
                // Appui maintenu : la page ne défile pas sous le doigt qui glisse
                // pour verrouiller ou pour jeter.
                .modifier(DefilementJournal())
                .scrollDisabled(dicteeEnCours && !dicteeVerrouillee)
                // Une puce d'en-tête vient de viser une carte : la page y glisse.
                .onChange(of: ancreDemandee) { _, ancre in
                    guard let ancre else { return }
                    if reduceMotion {
                        defile.scrollTo(ancre, anchor: .top)
                    } else {
                        withAnimation(Animation.kiwiGlisse) {
                            defile.scrollTo(ancre, anchor: .top)
                        }
                    }
                    ancreDemandee = nil
                }
                .onChange(of: ancreDuTutoriel) { _, ancre in
                    guard let ancre else { return }
                    withAnimation(reduceMotion ? nil : Animation.kiwiGlisse) {
                        defile.scrollTo(ancre, anchor: UnitPoint(x: 0.5, y: 0.4))
                    }
                    ancreDuTutoriel = nil
                }
                .onChange(of: tutoriel.etape, initial: true) { _, etape in amenerLaCible(etape) }
            }
        }
        .confirmationDialog(
            "Ajouter une photo de ton repas",
            isPresented: $showCaptureChoice,
            titleVisibility: .visible
        ) {
            Button("Prendre une photo") { showCamera = true }
            Button("Choisir dans la galerie") { showPhotoLibrary = true }
            Button("Annuler", role: .cancel) {}
        }
        // Posée ici et non sur la carte : l'achat fait, la carte change de
        // visage et emportait la feuille avec elle.
        .sheet(isPresented: $porteMicros, onDismiss: feuilleSortie) {
            PaywallView(source: "journal_micros")
        }
        .onReceive(journal.ajouts) { ajout in saluer(ajout) }
        // Dix secondes pour changer d'avis ; le repas reste retirable ensuite
        // depuis sa fiche.
        .task(id: annulable?.id) {
            guard annulable != nil else { return }
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : Animation.kiwiVif) { annulable = nil }
        }
        .onReceive(journal.ajoutsRates) { id in retirerDeLaFete(id) }
        // Un widget a demandé un geste du Journal (dicter, photographier, un
        // repas précis). `@Published` émet AVANT d'écrire sa valeur : on la lit
        // au tour suivant. Posé ici, hors de la longue chaîne du `body`.
        .onReceive(RouteurWidgets.partage.$pourLeJournal) { lien in
            guard lien != nil else { return }
            DispatchQueue.main.async { ouvrirDepuisWidget() }
        }
    }

    /// Sert le geste demandé par un widget. Un widget parle toujours
    /// d'AUJOURD'HUI : le journal y revient s'il affichait un autre jour. Une
    /// saisie déjà en cours garde la main.
    private func ouvrirDepuisWidget() {
        guard let lien = RouteurWidgets.partage.prendrePourLeJournal() else { return }
        // La page d'un micronutriment est ouverte : elle se referme d'abord, le
        // geste demandé se sert une fois revenu. Avant la garde du dessous, qui
        // compte cette page parmi les saisies et jetait le geste.
        guard !microPoussee else {
            lienApresMicro = lien
            selectedMicro = nil
            return
        }
        servirLienWidget(lien)
    }

    private func servirLienWidget(_ lien: LienKiwio) {
        guard !saisieOuverte, !dicteeEnCours else { return }
        if !isTodaySelected {
            Task { await journal.allerAuJour(Date()) }
        }
        switch lien {
        case .repas(let brut):
            if let slot = MealJournalService.MealSlot(rawValue: brut) { repasOuvert = slot }
        case .dicter:
            demarrerDictee(verrouillee: true)
        case .photo:
            // « Photo » d'un widget : l'appareil déjà prêt (maquette des
            // widgets), sans passer par le choix appareil / galerie.
            if CameraPicker.isAvailable {
                showCamera = true
            } else {
                showPhotoLibrary = true
            }
        case .rechercher:
            recherche = RechercheJournal()
        case .apport(let id):
            // « Voir le calcul », « Pourquoi ? » : la même fiche que depuis la
            // carte « Apports à renforcer », porte Premium comprise. Un apport
            // que le Journal ne connaît plus (bilan refait depuis) : on reste
            // sur le Journal plutôt que d'ouvrir une fiche vide.
            if let nutriment = dashboardVM.nutrients.first(where: { $0.id == id }) {
                selectedApport = ApportV2.pourLaFiche(nutriment, bilan: dashboardVM.analysisV2?.bilan)
            }
        case .journal, .complements:
            break
        }
    }

    // MARK: - En-tête : le titre et le jour

    /// « Journal » à gauche (34 / 700), la capsule du jour à droite. La barre
    /// de navigation native est masquée : c'est cette ligne qui porte le titre.
    private var enTete: some View {
        // Aux tailles d'accessibilité, la capsule du jour passe sous le titre :
        // à côté, elle se réduisait à « Auj… » (AX3).
        DSLigneOuColonne(alignementLigne: .center, espacement: 8) {
            DSLargeTitle(titre: "Journal")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            capsuleDeJour
        }
    }

    /// Le libellé du jour roule vers le haut quand le jour change : le nouveau
    /// monte de 16 pt en apparaissant, l'ancien cède la place d'un coup (la
    /// maquette le remplace, elle ne superpose pas les deux).
    private var rouleDuJour: AnyTransition {
        reduceMotion
            ? AnyTransition.opacity
            : AnyTransition.asymmetric(
                insertion: AnyTransition.offset(y: 16).combined(with: AnyTransition.opacity),
                removal: AnyTransition.identity
            )
    }

    /// Deux chevrons et le jour, dans une capsule de verre clair de 44 pt. Le
    /// libellé ouvre un calendrier SANS borne : on remonte aussi loin qu'on a
    /// mangé, on avance sur les jours à venir. Demandé le 11 sept. 2026 —
    /// celui qui note son dîner à 00h30 doit pouvoir le poser sur la veille,
    /// et préparer la suite. Le chevron de droite s'estompe donc aujourd'hui
    /// (maquette), mais il répond toujours.
    private var capsuleDeJour: some View {
        HStack(spacing: 0) {
            chevronDeJour("chevron.left", libelle: "Jour précédent", estompe: false) {
                journal.goPrevDay()
            }

            Button {
                HapticService.shared.tap()
                montreCalendrier = true
            } label: {
                HStack(spacing: 5) {
                    ZStack {
                        Text(journal.dayLabel)
                            .font(.dsSousTitreFort)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsTexte)
                            .lineLimit(1)
                            .id(journal.selectedDay)
                            .transition(rouleDuJour)
                    }
                    .clipped()
                    // Le jour se charge depuis l'archive : le libellé respire
                    // au lieu d'afficher un spinner qui décale la capsule.
                    .dsSquelette(journal.chargeLArchive)
                }
                .frame(minWidth: 92, minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(reduceMotion ? Animation.kiwiFondu : Animation.kiwiRebond, value: journal.selectedDay)
            .accessibilityLabel("Choisir une date. Jour affiché : \(journal.dayLabel), \(journal.daySub)")

            chevronDeJour("chevron.right", libelle: "Jour suivant", estompe: isTodaySelected) {
                journal.goNextDay()
            }
        }
        .verreClair()
    }

    private func chevronDeJour(
        _ icone: String,
        libelle: String,
        estompe: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticService.shared.tap()
            action()
        } label: {
            Image(systemName: icone)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.dsAccent)
                .opacity(estompe ? 0.3 : 1)
                .frame(width: 40, height: DS.cibleTactile)
                // 40 pt de large dans la capsule ; la cible, elle, en fait 44.
                .contentShape(Rectangle().inset(by: -2))
        }
        .buttonStyle(.dsPress)
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: estompe)
        .accessibilityLabel(libelle)
    }

    /// Calendrier plein, sans date interdite (`in:` volontairement absent).
    private var feuilleCalendrier: some View {
        NavigationStack {
            VStack(spacing: DS.interCarte) {
                DatePicker(
                    "Jour",
                    selection: Binding(
                        get: { journal.selectedDay },
                        set: { nouveau in Task { await journal.allerAuJour(nouveau) } }
                    ),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .tint(Color.dsAccent)

                Button("Revenir à aujourd'hui") {
                    Task { await journal.allerAuJour(Date()) }
                    montreCalendrier = false
                }
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsAccent)
                .frame(minHeight: 44)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.marge)
            .navigationTitle("Aller à une date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("OK") { montreCalendrier = false }
                        .foregroundStyle(Color.dsAccent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Fond de verre et coins de 38 : la feuille ne peint plus d'aplat.
        .verreFeuille()
    }

    // MARK: - Pastilles (eau, poids, série)

    /// La série ne s'affiche que lorsqu'elle existe : un « 0 » n'encourage
    /// personne.
    private var serieVisible: Int? {
        guard !gamification.isZenMode, gamification.currentStreak > 0 else { return nil }
        return gamification.currentStreak
    }

    private var pastilles: some View {
        JournalPastilles(
            gobelets: gobeletsEau,
            poids: ObjectifPoids.affichage((profilRegle ?? dashboardVM.profile).weightDouble),
            serie: serieVisible,
            // Le gobelet suivant : le même geste que sur la carte de l'eau.
            onBoire: { noterEau(gobeletsEau) },
            onEau: { allerA(.eau) },
            onPoids: { allerA(.poids) }
        )
    }

    /// Une pastille vient d'être touchée : la page défile jusqu'à sa carte.
    private func allerA(_ ancre: AncreJournal) {
        HapticService.shared.tap()
        ancreDemandee = ancre
    }

    /// Le tutoriel vise une carte de la page : on l'amène à l'écran. Le voile
    /// bloque le défilement, la personne ne pourrait pas aller la chercher
    /// elle-même (écran figé de la 2.1.0). Plusieurs passages : après un ajout,
    /// la feuille redescend puis la page se recharge, et la carte bouge.
    private func amenerLaCible(_ etape: TutorielEtape?) {
        cadrageDuTutoriel?.cancel()
        cadrageDuTutoriel = nil
        guard etape == .bouton || etape == .valeur else { return }
        cadrageDuTutoriel = Task { @MainActor in
            for attente in [500, 900, 1400] {
                try? await Task.sleep(for: .milliseconds(attente))
                guard !Task.isCancelled, TutorielService.partage.etape == etape else { return }
                if etape == .valeur {
                    guard dashboardVM.bilanAffichage == .bilan, dashboardVM.analysisV2?.bilan != nil else {
                        TutorielService.partage.valeurIndisponible()
                        return
                    }
                    ancreDuTutoriel = .apports
                } else {
                    ancreDuTutoriel = .saisie
                }
            }
        }
    }

    // MARK: - Contenu

    private var ideeDuMoment: IdeeJournal? {
        guard journalCharge || !journal.fortnight.isEmpty, isTodaySelected, dashboardVM.hasCompletedQuestionnaire,
              !journal.chargeLArchive, creneau != ideeEcartee,
              !journal.dayMeals.contains(where: { $0.slot == creneau }) else { return nil }
        let profil = dashboardVM.profile
        return journal.ideePourLeRepas(
            creneau,
            profil: ProfilAlimentaire(regime: profil.dietType, allergies: profil.allergies,
                                      enceinte: profil.pregnancyStatus == "pregnant"),
            courses: profil.groceries
        )
    }

    private var etatDuHeros: JournalHeros.Etat {
        if !journal.dayMeals.isEmpty { return .chiffres }
        if journal.chargeLArchive || (!journalCharge && journal.fortnight.isEmpty) { return .chargement }
        return journal.lectureEchouee ? .echec : .vide
    }

    private var jourDuHeros: JournalHeros.Jour {
        if isTodaySelected { return .aujourdhui }
        return journal.selectedDay < Date() ? .passe : .futur
    }

    /// Où j'en suis : l'anneau du jour, le grand chiffre, les trois macros.
    private var heros: some View {
        let actives = isTodaySelected ? activeEnergyToday : nil
        return JournalHeros(
            etat: etatDuHeros,
            jour: jourDuHeros,
            creneau: creneau,
            kcal: journal.dayCalories,
            budget: mesures.macros.map { $0.calories + (actives ?? 0) },
            macros: lignesMacros,
            depense: actives,
            santeLiee: healthLinked,
            ajout: isTodaySelected ? ajoutRecent : nil,
            horsConnexion: journal.lectureEchouee,
            impulsion: impulsionKcal,
            ouvert: $bilanDeplie,
            onNoter: { repasOuvert = creneau },
            onActivite: {
                HapticService.shared.tap()
                showActivite = true
            },
            onReessayer: { Task { await reessayer() } }
        )
    }

    /// La dernière lecture a échoué : on relit la quinzaine, puis le jour
    /// affiché s'il est plus loin.
    private func reessayer() async {
        HapticService.shared.tap()
        await journal.load()
        await journal.chargerArchiveSiBesoin(pour: journal.selectedDay)
    }

    private var journalContent: some View {
        VStack(spacing: 0) {
            // Le titre et le jour affiché, tout en haut : le jour commande la
            // page entière (jauges, apports, repas) ET la date des ajouts.
            enTete
                .padding(.top, DS.marge)
                .repereDeDefilement(.haut, retrait: 0)

            // La photo en attente d'analyse vit ici, sous le titre. La dictée,
            // elle, n'est plus dans la page : la bulle d'écoute surgit au-dessus
            // du bouton Dicter, posée par la racine (`EcouteDictee.swift`).
            if let message = messageSaisie {
                Text(message.texte)
                    .font(.dsLegendeMoyenne)
                    .foregroundStyle(message.erreur ? Color.dsACombler : Color.dsAccent)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
                    .transition(.opacity)
            }

            if !journal.nonEnregistres.isEmpty {
                JournalNonEnregistres(
                    repas: journal.nonEnregistres,
                    onRenvoyer: { journal.renvoyerLesRepas() },
                    onOublier: { journal.oublierLesRepasNonEnregistres() }
                )
                .padding(.top, DS.interCarte)
                .transition(.opacity)
            }

            captureBlock

            if dashboardVM.bilanAffichage == .decouverte {
                // Avant le questionnaire : la saisie d'abord (l'entrée est
                // libre), puis la population à la place des chiffres perso.
                saisieAncree
                avantQuestionnaire
            } else {
                // 1. Où j'en suis. 2. Noter. 3. Mes repas. Le reste vient après.
                heros
                    .kiwiEntrance(0)
                    .padding(.top, DS.paddingCarte)
                saisieAncree
                pastilles
                    .padding(.top, DS.interCarte)
                repasDuJour
                favorisSection
                suiteDuJournal
            }

            Color.clear.frame(height: 24)
        }
        .padding(.horizontal, DS.marge)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.8), value: dicteeEnCours)
        .onAppear {
            if !entree { rejouerEntree(apres: .milliseconds(50)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            creneau = .from(date: Date())
            relireActivite()
        }
        // Cet avis peut arriver hors du fil principal.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { @MainActor in
                ideeEcartee = nil
                creneau = .from(date: Date())
                // Les calories dépensées hier ne comptent pas pour aujourd'hui.
                activeEnergyToday = nil
                relireActivite()
            }
        }
        .onChange(of: estOngletActif) { _, actif in
            if !actif { viewModel.mettreEnPause() }
            rattraperLaPhoto()
            if actif {
                creneau = .from(date: Date())
            } else if microPoussee {
                // On quitte l'onglet : la page d'un micronutriment se referme
                // (maquette), le Journal se retrouve sur sa racine au retour.
                selectedMicro = nil
            }
        }
        .onChange(of: journal.selectedDay) { _, _ in
            effacementAjout?.cancel()
            ajoutRecent = nil
            annulable = nil
            bilanDeplie = false
            rejouerEntree(apres: .milliseconds(40))
        }
        .task {
            favoris.charger()
            await journal.load()
            journalCharge = true
            // Énergie active du jour (Apple Santé) pour élargir le budget.
            // Entrée libre (V12a) : sans bilan, on NE présente PAS la feuille
            // HealthKit à froid, on attend que le Journal soit réellement
            // visible (onReceive ci-dessous).
            if dashboardVM.bilanComplete {
                activeEnergyToday = await HealthKitService.shared.todayActiveEnergyKcal()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .healthmapTabDidChange)) { note in
            guard note.object as? String == NavCardDestination.scanner.rawValue else { return }
            Task { activeEnergyToday = await HealthKitService.shared.todayActiveEnergyKcal() }
        }
        // La photo s'affiche en haut de la page : on y va, sinon rien ne
        // semble se passer pour qui avait fait défiler.
        .onChange(of: viewModel.photoEnPreparation) { _, enCours in
            if enCours { ancreDemandee = .haut }
        }
        .onChange(of: viewModel.quotaExhausted) { _, exhausted in
            guard exhausted else { return }
            viewModel.quotaExhausted = false
            // Limite atteinte : « Oups ! » et la feuille Premium, pour tout
            // non-abonné (demande d'Arthur du 7 oct. 2026 — un message
            // d'erreur seul était une impasse). Un abonné lit le message de
            // `handleDailyQuotaReached()` : il n'y a rien à lui vendre.
            if libreePourLeResultat, EcranPresente.rienNeCouvre {
                ouvrirLimiteScans()
            } else {
                viewModel.direLaLimite()
            }
        }
    }

    private var saisieAncree: some View {
        saisieBloc
            .padding(.top, DS.paddingCarte)
            .repereDeDefilement(.saisie, retrait: DS.paddingCarte - AncreJournal.ecartSousLeBord)
    }

    /// Après les repas : l'idée du moment, les micronutriments, le poids et
    /// l'eau, la prise de sang, les apports à suivre.
    @ViewBuilder
    private var suiteDuJournal: some View {
        if let idee = ideeDuMoment, viewModel.selectedImage == nil,
           !viewModel.photoEnPreparation, !viewModel.isAnalyzing {
            JournalATable(idee: idee, creneau: creneau, chercher: {
                recherche = RechercheJournal(texte: idee.plat.recherche, slot: creneau)
            }, passer: {
                withAnimation(reduceMotion ? nil : .kiwiVif) { ideeEcartee = creneau }
            })
            .padding(.top, DS.interCarte)
            .id(idee.plat.rawValue + creneau.rawValue)
        }

        JournalBlocMicros(
            dashboardVM: dashboardVM,
            journal: journal,
            subscriptionService: subscriptionService,
            onOuvrir: { ligne in ouvrirMicro(ligne) },
            onDebloquer: { porteMicros = true }
        )
        .equatable()

        poidsEtEau

        // La prise de sang, sortie de « Autres façons d'ajouter » où personne
        // ne la voyait (1er oct. 2026) : une carte à elle, juste avant les
        // apports qu'elle corrige.
        PriseDeSangCarte(
            prise: dashboardVM.priseDeSang,
            effets: dashboardVM.effetsPriseDeSang(),
            premium: subscriptionService.isPremium,
            // Le Journal a déjà son rappel Premium, sous les micronutriments.
            rappelPremium: false,
            identifiant: "journal.priseDeSang"
        ) {
            showPriseDeSang = true
        }
        .padding(.top, DS.interCarte)

        apportsSection
    }

    // MARK: - Avant le questionnaire (découverte)

    /// La porte vers le questionnaire, les ordres de grandeur français à la
    /// place des chiffres perso, ce que le questionnaire va donner. Les repas
    /// déjà ajoutés aujourd'hui (entrée libre) restent listés en dessous.
    @ViewBuilder
    private var avantQuestionnaire: some View {
        JournalAvantQuestionnaireCard(reprise: dashboardVM.repriseBilan) { dashboardVM.demarrerBilan() }
            .padding(.top, 14)

        DSSectionHeader(titre: "En attendant, en France")
            .padding(.top, -6)
        JournalPopulationCard()

        JournalFinQuestionnaireCard()
            .padding(.top, 18)

        if !journal.dayMeals.isEmpty {
            repasDuJour
        }
    }

    /// Message de suivi de saisie (produit cherché, erreur de dictée) :
    /// une ligne sous le semainier, jamais une fenêtre. Un repas dicté, lui,
    /// est confirmé par la pastille du haut de l'écran (`ConfirmationCentre`).
    private var messageSaisie: (texte: String, erreur: Bool)? {
        if let erreur = erreurDictee { return (erreur.message, true) }
        if dicteeTropCourte { return ("Trop court. Parle un peu plus longtemps, puis touche Terminer.", true) }
        if chercheUnProduit { return ("Je cherche ce produit…", false) }
        return nil
    }

    /// Vrai si le jour affiché par le journal est aujourd'hui.
    private var isTodaySelected: Bool {
        Calendar.current.isDateInToday(journal.selectedDay)
    }

    // MARK: - Micronutriments (sous la saisie : un seul chiffre par apport)

    /// Un micronutriment vient d'être touché : sa page monte.
    private func ouvrirMicro(_ ligne: LigneMicro) {
        HapticService.shared.tap()
        selectedMicro = ligne
    }

    /// La page d'un micronutriment, en feuille de verre pleine hauteur : on
    /// la referme en la balayant vers le bas, ou par sa croix. La vue vit
    /// dans `JournalMicrosComponents.swift`.
    private func pageMicro(_ ligne: LigneMicro) -> some View {
        MicroDuJourSheet(ligne: ligne, apportDuBilan: apportDuBilan(pour: ligne))
            .environmentObject(dashboardVM)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .verreFeuille()
    }

    /// La fiche des causes n'existe que pour les apports du bilan.
    private func apportDuBilan(pour ligne: LigneMicro) -> ApportV2? {
        guard ligne.partDuQuestionnaire,
              let nutriment = dashboardVM.nutrients.first(where: { $0.id == ligne.id }) else { return nil }
        return ApportV2.pourLaFiche(nutriment, bilan: dashboardVM.analysisV2?.bilan)
    }

    // MARK: - Apports à renforcer (le cœur de la valeur, avant les repas)

    @ViewBuilder
    private var apportsSection: some View {
        let immediats = dashboardVM.redFlags.filter { $0.urgency == .immediate }
        if !immediats.isEmpty {
            RedFlagsCardView(flags: immediats)
                .padding(.top, DS.avantSection)
        }

        DSSectionHeader(
            titre: "Apports à suivre",
            lien: dashboardVM.bilanAffichage == .bilan ? "Tout afficher" : nil,
            action: { showBilanComplet = true }
        )

        switch dashboardVM.bilanAffichage {
        case .bilan:
            if let bilan = dashboardVM.analysisV2?.bilan {
                JournalApportsCard(
                    bilan: bilan,
                    scores: dashboardVM.nutrientScores,
                    isPremium: subscriptionService.isPremium,
                    entree: entree,
                    onApport: { apport in
                        HapticService.shared.tap()
                        TutorielService.partage.apportOuvert()
                        selectedApport = apport
                    },
                    onRemonter: {
                        HapticService.shared.tap()
                        NotificationCenter.default.post(
                            name: .healthmapNavigateToTab,
                            object: NavCardDestination.plan.rawValue
                        )
                    }
                )
                .cibleTutoriel(.carteApports, si: tutoriel.etape == .valeur)
                .repereDeDefilement(.apports, retrait: 0)
            }
        case .attente:
            JournalApportsAttenteCard(
                enCours: dashboardVM.isLoadingAnalysisV2,
                erreur: dashboardVM.errorMessageV2,
                onRetry: { Task { await dashboardVM.retryBilanV2() } }
            )
        case .decouverte:
            // Jamais atteint : avant le questionnaire, `journalContent` rend
            // `avantQuestionnaire` à la place de cette section.
            EmptyView()
        }
    }

    // MARK: - Poids et eau

    /// Les cibles du jour, lues sur le profil en cours de réglage s'il y en a
    /// un : calories et macros se recalculent sous le doigt.
    private var mesures: PhysicalMetrics {
        PhysicalMetrics(profile: profilRegle ?? dashboardVM.profile)
    }

    /// Le poids actuel et le poids souhaité, puis l'eau du jour. L'écart entre
    /// les deux poids règle les calories et les macros des cartes du dessus.
    @ViewBuilder
    private var poidsEtEau: some View {
        let profil = profilRegle ?? dashboardVM.profile
        let cibles = mesures

        DSSectionHeader(titre: "Poids et eau")
            // La puce « Poids » mène ici : le titre, puis la carte. Le repère
            // est dans la marge de 30 pt du titre, pas au-dessus d'elle.
            .repereDeDefilement(.poids, retrait: DS.avantSection - AncreJournal.ecartSousLeBord)

        JournalPoidsCard(
            actuel: profil.weightDouble,
            souhaite: profil.targetWeightDouble,
            calories: cibles.macros?.calories,
            phrase: cibles.objectifPoids?.phrase(calories: cibles.macros?.calories, tdee: cibles.tdee)
                ?? "Règle ton poids souhaité : tes calories et tes macros s'ajustent.",
            onActuel: { reglerPoids(actuel: $0) },
            onSouhaite: { reglerPoids(souhaite: $0) }
        )

        JournalEauCard(bus: gobeletsEau, onToucher: { rang in noterEau(rang) })
            .padding(.top, DS.interCarte)
            .task(id: journal.selectedDay) { relireEau() }
            // De l'eau ajoutée ailleurs que sur cette carte (un widget) : la
            // carte relit le compteur du jour affiché.
            .onReceive(NotificationCenter.default.publisher(for: .healthmapEauChange)) { _ in
                relireEau()
            }
            // La puce « Eau » mène ici : la carte, marge non comprise.
            .repereDeDefilement(.eau, retrait: DS.interCarte - AncreJournal.ecartSousLeBord)
    }

    private func relireEau() {
        guard let uid = AuthService.shared.cachedCurrentUserIdString else { return }
        let lus = SuiviEau.gobelets(userId: uid, jour: journal.selectedDay)
        if lus != gobeletsEau { gobeletsEau = lus }
    }

    /// Un pas sur l'un des deux poids. L'écriture attend que le geste soit
    /// fini : chaque pas la repousse, le dernier l'emporte.
    private func reglerPoids(actuel: Double? = nil, souhaite: Double? = nil) {
        var profil = profilRegle ?? dashboardVM.profile
        if let actuel { profil.weight = ObjectifPoids.stockage(actuel) }
        if let souhaite { profil.targetWeight = ObjectifPoids.stockage(souhaite) }
        profilRegle = profil
        let poidsActuel = profil.weight
        let poidsSouhaite = profil.targetWeight

        sauvegardePoids?.cancel()
        sauvegardePoids = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await dashboardVM.enregistrerPoids(actuel: poidsActuel, souhaite: poidsSouhaite)
            // Un nouveau pas est arrivé entre-temps : il enregistrera à son tour.
            guard !Task.isCancelled else { return }
            profilRegle = nil
        }
    }

    /// L'eau se note sur le jour affiché, comme un repas.
    private func noterEau(_ rang: Int) {
        guard let uid = AuthService.shared.cachedCurrentUserIdString else { return }
        HapticService.shared.tap()
        gobeletsEau = SuiviEau.apresToucher(index: rang, actuel: gobeletsEau)
        SuiviEau.noter(gobeletsEau, userId: uid, jour: journal.selectedDay)
    }

    // MARK: - Macros (surplus lu selon l'objectif)

    private var veutDuMuscle: Bool { dashboardVM.profile.goals.contains("muscle") }

    private var lignesMacros: [JournalMacrosCard.Ligne] {
        let macros = mesures.macros
        return JournalMacrosCard.lignesDuJour(
            proteines: journal.dayProteins, glucides: journal.dayCarbs,
            lipides: journal.dayFats, fibres: journal.dayFiber,
            cibleProteines: macros?.protein, cibleGlucides: macros?.carbs, cibleLipides: macros?.fat,
            veutDuMuscle: veutDuMuscle
        )
    }

    // MARK: - Tes repas

    private var repasDuJour: some View {
        JournalRepasDuJour(
            repas: journal.dayRepas,
            enCours: isTodaySelected ? creneau : nil,
            // Jour en cours de lecture : les lignes respirent au lieu de
            // montrer des moments faussement vides.
            chargement: etatDuHeros == .chargement,
            entree: entree,
            favoris: Set(favoris.favoris.map(\.id)),
            hier: isTodaySelected ? journal.laVeille(creneau) : nil,
            onOuvrir: { slot in repasOuvert = slot },
            onEtoile: { favori in
                withAnimation(reduceMotion ? nil : Animation.kiwiVif) { favoris.basculer(favori) }
            },
            onHier: { favori in reprendre(favori) }
        )
    }

    /// Les repas épinglés, puis de quoi annuler : dessous, pour ne pas décaler
    /// la rangée qu'on vient de toucher.
    @ViewBuilder
    private var favorisSection: some View {
        if isTodaySelected, !favoris.favoris.isEmpty {
            JournalFavorisRangee(
                favoris: favoris.favoris,
                creneau: creneau,
                onAjouter: { favori in reprendre(favori) },
                onRetirer: { favori in
                    withAnimation(reduceMotion ? nil : Animation.kiwiVif) { favoris.basculer(favori) }
                }
            )
        }
        if let repas = annulable {
            JournalAjoutAnnulable(repas: repas) {
                journal.annuler(repas)
                ajoutRecent = nil
                withAnimation(reduceMotion ? nil : Animation.kiwiVif) { annulable = nil }
            }
            .padding(.top, DS.interCarte)
            .transition(.opacity)
        }
    }

    private func reprendre(_ favori: RepasFavori) {
        journal.ajouterRepas(favori.aliments, slot: creneau, annulable: true)
    }

    // MARK: - Saisie (sur la page)

    private var saisieBloc: some View {
        JournalSaisieBloc(
            creneau: creneau,
            compteur: compteurScans,
            onDicter: { demarrerDictee(verrouillee: true) },
            onAppuiLong: { appui in
                switch appui {
                case .debut: demarrerDictee(verrouillee: false)
                case .glisse(let deplacement): glisserDictee(deplacement)
                case .fin: relacherDictee()
                }
            },
            onPhotographier: {
                // Plus aucun scan aujourd'hui (le serveur l'a dit au dernier
                // scan) : « Oups ! » tout de suite, plutôt qu'une photo prise
                // pour rien puis un refus.
                if !subscriptionService.isPremium, viewModel.scansRemaining == 0 {
                    ouvrirLimiteScans()
                    return
                }
                HapticService.shared.tap()
                ouvrirLeChoixDePhoto()
            },
            onRechercher: { HapticService.shared.tap(); recherche = RechercheJournal() },
            onCodeBarres: { HapticService.shared.tap(); showBarcode = true },
            onEcrire: { ecrireUnRepas() }
        )
    }

    /// Un doigt sur la page prouve que rien ne la couvre : une demande restée
    /// en l'air est d'abord oubliée, sinon ce toucher ne ferait rien.
    private func ouvrirLeChoixDePhoto() {
        guard choixDePhotoOuvert else {
            montrerLeChoixDePhoto()
            return
        }
        oublierLeChoixDePhoto()
        // Au tour suivant : SwiftUI doit d'abord voir la demande retombée.
        DispatchQueue.main.async { montrerLeChoixDePhoto() }
    }

    private func montrerLeChoixDePhoto() {
        if CameraPicker.isAvailable {
            showCaptureChoice = true
        } else {
            showPhotoLibrary = true
        }
    }

    /// « Écrire » : le texte suit l'analyse de la dictée, donc son quota aussi.
    private func ecrireUnRepas() {
        guard peutDicter else {
            HapticService.shared.warning()
            limiteAtteinte = .ecrits
            return
        }
        HapticService.shared.primary()
        showTexte = true
    }

    /// Scans du jour épuisés : la feuille Premium « Oups ! ». Jamais pour un
    /// abonné (il n'y a rien à lui vendre).
    private func ouvrirLimiteScans() {
        guard !subscriptionService.isPremium else { return }
        HapticService.shared.warning()
        limiteAtteinte = .scans(limite: viewModel.scanDailyLimit ?? 3)
    }

    /// Compteur de scans (info neutre dès le bilan fait, premium inclus).
    private var compteurScans: String? {
        guard ScanQuotaUI.meterVisible(
            bilanComplete: dashboardVM.bilanComplete,
            remaining: viewModel.scansRemaining
        ), let remaining = viewModel.scansRemaining else { return nil }
        if remaining <= 0 { return "Scans du jour épuisés, ça se recharge demain." }
        return "\(remaining) scan\(remaining > 1 ? "s" : "") photo restant\(remaining > 1 ? "s" : "") aujourd'hui."
    }

    /// L'énergie active monte toute la journée : relue à chaque retour dans
    /// l'app, une fois Apple Santé lié. Elle restait celle du lancement.
    private func relireActivite() {
        guard healthLinked, dashboardVM.bilanComplete else { return }
        Task { activeEnergyToday = await HealthKitService.shared.todayActiveEnergyKcal() }
    }

    /// Lie Apple Santé depuis la feuille Activité (même geste que le profil),
    /// puis relit l'énergie active du jour.
    private func lierAppleSante() async {
        let granted = await HealthKitService.shared.requestAuthorization()
        guard granted else { return }
        healthLinked = true
        HapticService.shared.success()
        activeEnergyToday = await HealthKitService.shared.todayActiveEnergyKcal()
    }

    // MARK: - Bloc capture (photo choisie → analyse ; agit sur aujourd'hui)
    @ViewBuilder
    private var captureBlock: some View {
        if viewModel.isAnalyzing {
            attenteDeLAnalyse
        } else if viewModel.photoEnPreparation {
            carteAttente("Ta photo arrive…", detail: "Encore un instant.") { viewModel.annulerLArrivee() }
        } else if viewModel.resultatEnAttente {
            resultatPret
        } else if viewModel.selectedImage != nil, viewModel.analysisResult == nil {
            captureZone
                .padding(.top, DS.marge)
        }

        if let error = viewModel.errorMessage {
            messageDErreur(error)
        }
    }

    private func messageDErreur(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Color.dsAccent)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // La photo est encore là : c'est son bouton qui propose la suite.
            if viewModel.selectedImage == nil || viewModel.suiteErreur == .compris {
                Button(viewModel.suiteErreur == .compris ? "D'accord" : "Choisir une autre photo") {
                    if viewModel.suiteErreur == .compris {
                        viewModel.oublierLErreur()
                    } else {
                        ouvrirLeChoixDePhoto()
                    }
                }
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(minHeight: DS.cibleTactile)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.paddingCarte)
        .dsCard()
        .padding(.top, DS.interCarte)
    }

    /// L'attente dit où elle en est, et se quitte à tout moment.
    private var attenteDeLAnalyse: some View {
        TimelineView(.periodic(from: viewModel.analyseDepuis ?? Date(), by: 1)) { horloge in
            let passe = max(0, horloge.date.timeIntervalSince(viewModel.analyseDepuis ?? horloge.date))
            carteAttente("Analyse en cours…",
                         detail: AttenteAnalyse.message(apres: passe),
                         secondes: Int(passe)) {
                HapticService.shared.lightTap()
                viewModel.annulerLAnalyse()
            }
        }
    }

    /// Le résultat n'a pas pu s'ouvrir tout seul : il ne se perd pas.
    private var resultatPret: some View {
        DSEtatVide(icone: "checkmark", titre: "Ton repas est analysé",
                   texte: "Il est dans ton journal.", bouton: "Voir le résultat") {
            viewModel.voirLeResultat()
        }
        .padding(.top, DS.marge)
    }

    /// La même carte pour les deux attentes : la photo qui arrive, l'analyse.
    private func carteAttente(_ titre: String, detail: String, secondes: Int = 0,
                              annuler: @escaping () -> Void) -> some View {
        VStack(spacing: Theme.spacingMD) {
            KiwiLoader(size: 64)
            Text(titre)
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
            Text(detail)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if secondes >= 6 {
                Text("\(secondes) s")
                    .font(.dsValeurLigne)
                    .foregroundStyle(Color.dsSecondaire)
                    .accessibilityHidden(true)
            }
            Button("Annuler", action: annuler)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(minWidth: 120, minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
                .accessibilityIdentifier("journal.photo.annuler")
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .dsCard()
        .padding(.top, DS.marge)
    }

    // MARK: - Dictée mains libres (depuis la feuille d'ajout)

    /// Reste-t-il une dictée aujourd'hui ? (illimité pour un abonné)
    private var peutDicter: Bool {
        guard let uid = AuthService.shared.cachedCurrentUserIdString else { return true }
        return VoiceMealService.QuotaStore.peutDicter(
            userId: uid,
            isPremium: subscriptionService.isPremium
        )
    }

    /// Le doigt glisse pendant l'appui : à gauche on jette, vers le haut on
    /// verrouille (mains libres). Mêmes seuils que la bulle (`DicteeGeste`).
    private func glisserDictee(_ deplacement: CGSize) {
        guard dicteeEnCours, !dicteeVerrouillee else { return }
        glissementDictee = deplacement
        switch DicteeGeste.decision(pour: deplacement) {
        case .annuler:
            annulerDictee()
        case .verrouiller:
            HapticService.shared.selection()
            glissementDictee = .zero
            dicteeVerrouillee = true
            EcouteCentre.partage.verrouiller()
        case .continuer:
            break
        }
    }

    /// Le doigt se lève : on analyse ce qui vient d'être dit. Verrouillée entre-
    /// temps, la dictée continue mains libres.
    private func relacherDictee() {
        guard dicteeEnCours, !dicteeVerrouillee else { return }
        terminerDictee()
    }

    /// Démarre une dictée. VERROUILLÉE (toucher bref, VoiceOver) : mains
    /// libres, on touche « Terminer » (ou la bulle). Non verrouillée (appui
    /// maintenu) : elle vit tant que le doigt tient. Le bouton devient la
    /// bulle TOUT DE SUITE ; le micro s'ouvre derrière — aucune attente perçue.
    private func demarrerDictee(verrouillee: Bool) {
        // Une dictée en cours de calcul garde la main : sa feuille va monter.
        guard !dicteeEnCours, calculDictee == nil else { return }
        guard peutDicter else {
            HapticService.shared.warning()
            limiteAtteinte = .dictees
            return
        }
        guard SpeechCaptureService.autorisationsAccordees else {
            demandeAutorisationVocale = true
            return
        }
        dicteeTropCourte = false
        dicteeAnnulee = false
        glissementDictee = .zero
        dicteeEnCours = true
        dicteeVerrouillee = verrouillee
        erreurDictee = nil
        // Le bouton devient la bulle : impact doux, comme une surface qui cède.
        HapticService.shared.tap()
        EcouteCentre.partage.ouvrir(
            speech: dicteeBox.speech,
            geste: dicteeBox.geste,
            mainsLibres: verrouillee,
            onTerminer: { terminerDictee() },
            onAnnuler: { annulerDictee() },
            onAbandonner: { abandonnerCalcul() }
        )
        // Autorisations et quota passés : le voile du tutoriel se lève.
        TutorielService.partage.dicteeDemarree()
        Task {
            await speech.start()
            erreurDictee = speech.error
            // Le doigt s'est levé pendant que le micro s'ouvrait : on ne laisse
            // jamais un micro ouvert derrière une bulle fermée.
            guard dicteeEnCours else {
                if speech.state == .listening { speech.reset() }
                return
            }
            if speech.state != .listening {
                dicteeEnCours = false
                dicteeVerrouillee = false
                EcouteCentre.partage.rendreLeBouton()
                TutorielService.partage.dicteeJetee()
            }
        }
    }

    /// Clôt la dictée : trop courte, la bulle retourne dans son bouton sans
    /// faire attendre ; sinon elle se contracte et tourne, le temps de
    /// transcrire ce qui vient d'être dit, et la feuille monte avec le texte.
    /// L'analyse (payante) n'est lancée que depuis la feuille, une fois le
    /// texte relu.
    private func terminerDictee() {
        demarrageDictee?.cancel()
        demarrageDictee = nil
        dicteeEnCours = false
        dicteeVerrouillee = false
        glissementDictee = .zero
        guard speech.duree >= 1 else {
            HapticService.shared.warning()
            speech.reset()
            dicteeTropCourte = true
            EcouteCentre.partage.rendreLeBouton()
            TutorielService.partage.dicteeJetee()
            return
        }
        HapticService.shared.lightTap()
        EcouteCentre.partage.contracter()
        // La transcription se fait ICI, sous la bulle : on referme le micro,
        // on transcrit l'enregistrement entier (sur l'appareil) et la carte le
        // relit. La feuille monte avec ce texte (ou l'échec) : rien n'est
        // encore parti au serveur.
        calculDictee?.cancel()
        calculDictee = Task { @MainActor in
            let depart = await VoiceMealSheet.transcrire(speech: speech) { texte in
                EcouteCentre.partage.transcrire(texte)
            }
            // Abandonné entre-temps (« Annuler » sous la bulle) : rien ne monte.
            guard !Task.isCancelled else { return }
            calculDictee = nil
            // Le serveur refuse : limite gratuite du jour atteinte. Pas de
            // feuille d'erreur (« relance l'analyse » ne pouvait qu'échouer) :
            // la bulle rentre, « Oups ! » et la feuille Premium montent.
            if case .limiteAtteinte = depart, !subscriptionService.isPremium {
                if let uid = AuthService.shared.cachedCurrentUserIdString {
                    VoiceMealService.QuotaStore.marquerÉpuisé(userId: uid)
                }
                speech.reset()
                EcouteCentre.partage.rendreLeBouton()
                TutorielService.partage.dicteeJetee()
                HapticService.shared.warning()
                limiteAtteinte = .dictees
                return
            }
            departDictee = depart
            EcouteCentre.partage.livrer()
            showVoice = true
        }
    }

    /// « Annuler » pendant le calcul : on ne garde rien de cette dictée. La
    /// bulle retourne dans son bouton, comme pour une dictée jetée.
    private func abandonnerCalcul() {
        calculDictee?.cancel()
        calculDictee = nil
        HapticService.shared.warning()
        speech.reset()
        EcouteCentre.partage.rendreLeBouton()
        TutorielService.partage.dicteeJetee()
    }

    /// Annulation volontaire (« Annuler », ou glissé à gauche) : on jette
    /// l'enregistrement sans message d'erreur — c'est un choix, pas un raté.
    /// La bulle retourne dans son bouton, qui reprend sa face.
    private func annulerDictee() {
        demarrageDictee?.cancel()
        demarrageDictee = nil
        dicteeEnCours = false
        dicteeVerrouillee = false
        glissementDictee = .zero
        HapticService.shared.warning()
        speech.reset()
        EcouteCentre.partage.rendreLeBouton()
        TutorielService.partage.dicteeJetee()
    }

    // MARK: - Capture Zone (photo choisie, en attente d'analyse)
    private var captureZone: some View {
        VStack(spacing: Theme.spacingMD) {
            if let uiImage = viewModel.apercuPhoto {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(height: 220)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous))
                    .accessibilityLabel("Photo de ton repas, prête à être analysée")
                    // Une photo en hauteur dépasse du cadre sans se voir : elle
                    // interceptait les touchers sur l'en-tête, juste au-dessus.
                    .allowsHitTesting(false)
                    .overlay(
                        Button {
                            viewModel.reset()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(.white)
                                // (ombre retirée, refonte 23 août 2026)
                                .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                        }
                        .accessibilityLabel("Retirer la photo"),
                        alignment: .topTrailing
                    )
            }

            if viewModel.errorMessage != nil, viewModel.suiteErreur == .autrePhoto {
                DSCapsuleButton(titre: "Choisir une autre photo") { ouvrirLeChoixDePhoto() }
            } else if viewModel.errorMessage == nil || viewModel.suiteErreur == .reessayer {
                boutonAnalyser
            }
        }
    }

    /// « Analyser », puis « Réessayer » après un raté : la même photo repart.
    private var boutonAnalyser: some View {
        DSCapsuleButton(titre: viewModel.errorMessage == nil ? "Analyser ce repas" : "Réessayer") {
            // Le scan suit le jour affiché, comme la recherche et la dictée.
            viewModel.jourDeSaisie = journal.selectedDay
            // Les apports estimés, comme partout ailleurs dans l'app.
            let estimes = dashboardVM.estimation != nil
            let scores = estimes ? dashboardVM.registre.mapValues(\.score) : nil
            let alertes = estimes ? dashboardVM.apportsEnAlerte : nil
            Task { await viewModel.analyzePhoto(scores: scores, alertes: alertes) }
        }
    }

    // MARK: - Résultat immersif (p-scanner)
    private func immersiveResult(_ result: MealScanViewModel.MealAnalysisResult) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                immersiveHeader(result)

                VStack(spacing: Theme.spacingMD) {
                    coverageHero(result)
                        .padding(.horizontal, Theme.spacingMD)

                    // Découverte (V12e) : sans bilan, le serveur n'a aucun
                    // score personnel — couverture, score du repas et % des
                    // besoins reposent sur les références d'un adulte moyen.
                    // On le dit ici, en petit, juste sous le héros.
                    if ReperesGeneriquesMention.estVisible(bilanComplete: dashboardVM.bilanComplete) {
                        ReperesGeneriquesMention()
                            .padding(.horizontal, Theme.spacingLG)
                    }

                    // Lot 3 (2 août 2026) : le meal_score était calculé/stocké
                    // depuis toujours et jamais affiché. Maquette validée.
                    if let score = result.mealScore {
                        mealScoreCard(score: score, reasons: result.scoreReasons)
                            .padding(.horizontal, Theme.spacingLG)
                    }

                    needTilesSection(result.micros)

                    // Lot 3 : besoins ciblés rédigés par le serveur (scan_v2),
                    // payés à chaque scan et jamais rendus avant.
                    if let besoins = result.scanV2?.besoins, !besoins.isEmpty {
                        besoinsScanSection(besoins)
                    }

                    foodTilesSection(result.foods)

                    taJourneeSection

                    MacrosCardV4(macros: result.macros)
                        .padding(.horizontal, Theme.spacingLG)

                    completeMealSection(result)

                    BesoinsCourbeCard(values: curve, insight: result.scanV2?.courbeInsight)
                        .padding(.horizontal, Theme.spacingLG)

                    premiumScanBanner

                    if !result.warnings.isEmpty { warningsCard(result.warnings) }

                    // Découverte (V12e) : LA porte bilan de l'onglet Scan —
                    // uniquement ici, sur le résultat (pas sur l'accueil ni le
                    // journal). Le résultat vit en sheet : on le referme
                    // d'abord, la feuille questionnaire (racine, MainTabView)
                    // s'ouvre à la fermeture (voir `resultBinding.onDismiss`).
                    if ReperesGeneriquesMention.estVisible(bilanComplete: dashboardVM.bilanComplete) {
                        BilanDoorButton(
                            title: BilanDoorButton.Libelle.scan,
                            accessibilityText: "Personnaliser mes repères, faire le bilan en 3 minutes",
                            zone: .scanResultat
                        ) {
                            bilanApresFermeture = true
                            viewModel.fermerLeResultat()
                        }
                        .padding(.horizontal, Theme.spacingLG)
                    }

                    scanAgainButton
                }
                .padding(.top, -28)
                .padding(.bottom, 20)
            }
            // Épingle la largeur du contenu au conteneur → scroll vertical only,
            // aucune dérive horizontale ni marge vide latérale.
            .containerRelativeFrame(.horizontal)
        }
        .ignoresSafeArea(edges: .top)
        // Plus d'aplat ici : le fond est le verre de la feuille (`resultSheet`).
        .task {
            await journal.load()
            if let uid = AuthService.shared.cachedCurrentUserIdString {
                let hist = await ScoreHistoryService.shared.loadHistory(userId: uid)
                curve = Array(hist.sorted { $0.date < $1.date }.suffix(7).map { $0.score })
            }
        }
    }

    // MARK: - Header photo plein cadre
    private func immersiveHeader(_ result: MealScanViewModel.MealAnalysisResult) -> some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let uiImage = viewModel.apercuPhoto {
                    Image(uiImage: uiImage).resizable().scaledToFill()
                        .accessibilityLabel(libellePhoto(result))
                } else {
                    ZStack {
                        Color.dsRemplissage
                        Fluent3DIcon(name: Fluent3D.spaghetti, size: 90)
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(height: 236)
            .frame(maxWidth: .infinity)
            .clipped()

            LinearGradient(
                colors: [.black.opacity(0.34), .clear, .clear, .black.opacity(0.62)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 236)

            VStack {
                HStack {
                    // Résultat présenté en sheet : fermer suffit (reset → retour
                    // à l'accueil). Boutons calendrier/profil retirés (ils vivent
                    // sur l'accueil), par sobriété.
                    headerCircleButton(icon: "xmark") { viewModel.fermerLeResultat() }
                        .accessibilityLabel("Fermer")
                    Spacer()
                }
                .padding(.top, 54)
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    Text(headerTitle(result))
                        .dsPolice(27, .bold)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if let subtitle = headerSubtitle(result) {
                        Text(subtitle)
                            .dsPolice(13, .medium)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
            }
            .padding(.horizontal, 22)
            .frame(height: 236)
        }
        .frame(height: 236)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    private func headerCircleButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.black.opacity(0.28)))
                .contentShape(Circle())
        }
        .buttonStyle(.healthMapPressed)
    }

    private var mealSlotLabel: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "Petit-déjeuner"
        case 11..<15: return "Déjeuner"
        case 15..<18: return "Collation"
        default: return "Dîner"
        }
    }

    /// Titre du header : nom du plat rédigé par le serveur (contrat v2,
    /// `scan_v2.plat.nom`) quand présent — remplace le créneau générique
    /// (Déjeuner, Dîner…), comme le prévoit la maquette. Sinon inchangé.
    /// Ce que VoiceOver dit de la photo : ce qu'on y a reconnu, pas
    /// seulement « image ».
    private func libellePhoto(_ result: MealScanViewModel.MealAnalysisResult) -> String {
        let aliments = result.detectedFoods
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(4)
        guard !aliments.isEmpty else { return "Photo de ton repas" }
        return "Photo de ton repas : " + aliments.joined(separator: ", ")
    }

    private func headerTitle(_ result: MealScanViewModel.MealAnalysisResult) -> String {
        if let nom = result.scanV2?.plat?.nom?.trimmingCharacters(in: .whitespacesAndNewlines),
           !nom.isEmpty {
            return nom
        }
        return mealSlotLabel
    }

    /// Sous-titre du header : description du plat (contrat v2,
    /// `scan_v2.plat.description`) quand présente, sinon la liste des
    /// aliments détectés (rendu historique). nil → pas de sous-titre.
    private func headerSubtitle(_ result: MealScanViewModel.MealAnalysisResult) -> String? {
        if let description = result.scanV2?.plat?.description?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !description.isEmpty {
            return description
        }
        guard !result.detectedFoods.isEmpty else { return nil }
        return result.detectedFoods.prefix(4).joined(separator: " · ")
    }

    // MARK: - Carte « Score de ce repas » (Lot 3 — meal_score + raisons serveur)
    /// Anneau coloré par l'échelle unique (HealthScale) + mot d'état + jusqu'à
    /// 3 raisons rédigées par le serveur (score_breakdown.reasons).
    private func mealScoreCard(score: Int, reasons: [String]) -> some View {
        let color = Color.scoreColor(for: score)
        let title = score >= 70 ? "Bon repas pour toi"
                  : score >= 45 ? "Repas correct pour toi"
                  : "Repas à rééquilibrer"
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.dsTexte.opacity(0.08), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(max(4, min(100, score))) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    // Seul chiffre-héros de l'écran qui n'était ni arrondi ni à
                    // chasse fixe : il l'est comme tous les autres désormais.
                    Text("\(score)")
                        .font(.system(size: 26, weight: .bold, design: .default).monospacedDigit())
                        .foregroundStyle(Color.dsTexte)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text("/100")
                        .font(Theme.chromeFont)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .padding(.horizontal, 6)
            }
            .frame(width: 74, height: 74)

            VStack(alignment: .leading, spacing: 5) {
                // La conclusion de la carte : le pic, jamais tronqué.
                Text(title)
                    .font(Theme.conclusionFont)
                    .tracking(Theme.conclusionTracking)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(reasons.prefix(3).enumerated()), id: \.offset) { _, raison in
                    scoreReasonRow(raison)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(BilanV7CardStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Score de ce repas : \(score) sur 100. \(title).")
    }

    /// Une raison du score : préfixe "+N " = gain (coche verte), "-N " = malus
    /// (triangle ambre). Le texte serveur est affiché tel quel, préfixe retiré.
    private func scoreReasonRow(_ raw: String) -> some View {
        let negative = raw.hasPrefix("-")
        let texte = String(raw.drop(while: { $0 == "+" || $0 == "-" || $0.isNumber }))
            .trimmingCharacters(in: .whitespaces)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: negative ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(negative ? BilanV7.warnInk : Color.dsTexte)
                .accessibilityHidden(true)
            Text(texte)
                .font(Theme.dataSecondaryFont)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - « Tes besoins du jour » (Lot 3 — scan_v2.besoins rédigés serveur)
    private func besoinsScanSection(_ besoins: [BesoinScanV2]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Verre liquide : les titres de cette feuille sont des libellés de
            // catégorie (`ScanCardHeader`) — 15 / 600 dans la teinte foncée de
            // la catégorie, précédés de son icône dans la teinte. Les apports
            // prennent le kiwi, comme la carte Micronutriments du Journal.
            ScanCardHeader(icon: "leaf", title: "Tes besoins du jour",
                           color: Color.teinteKiwiTexte, teinte: Color.teinteKiwi)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                let visibles = Array(besoins.prefix(3))
                ForEach(Array(visibles.enumerated()), id: \.offset) { idx, besoin in
                    besoinScanRow(besoin)
                    if idx < visibles.count - 1 {
                        Divider().overlay(BilanV7.hairline)
                    }
                }
            }
            .padding(.horizontal, 14)
            .modifier(BilanV7CardStyle())
        }
        .padding(.horizontal, Theme.spacingLG)
    }

    private func besoinScanRow(_ besoin: BesoinScanV2) -> some View {
        let pct = max(0, min(100, besoin.pctApporte ?? 0))
        // Label TOUJOURS depuis NutrientData quand l'id est connu (règle
        // canonique) ; le nom serveur ne sert que de repli.
        let label = NutrientData.definition(for: besoin.id ?? "")?.label
            ?? besoin.nom ?? besoin.id ?? "?"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(Theme.sectionLabelFont)
                    .foregroundStyle(Color.dsTexte)
                Spacer()
                // Le chiffre est la raison d'être de la ligne : il passe en
                // donnée-héros (15/heavy mono), son kicker reste de l'habillage.
                (Text("ce plat en apporte ")
                    .font(Theme.chromeFont)
                    .foregroundStyle(Color.dsSecondaire)
                 + Text("\(pct)\u{202F}%")
                    .font(Theme.heroValueRowFont)
                    .foregroundStyle(besoin.statut.v7Ink))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsTexte.opacity(0.07))
                    Capsule()
                        .fill(besoin.statut.v7Color)
                        .frame(width: max(6, geo.size.width * CGFloat(pct) / 100))
                }
            }
            .frame(height: 6)
            if let why = besoin.why, !why.isEmpty {
                Text(why)
                    .dsPolice(12)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let complements = besoin.alimentsComplement, !complements.isEmpty {
                HStack(spacing: 6) {
                    Text("À compléter :")
                        .dsPolice(11.5)
                        .foregroundStyle(Color.dsSecondaire)
                    ForEach(Array(complements.prefix(3).enumerated()), id: \.offset) { _, aliment in
                        if let nom = aliment.nom, !nom.isEmpty {
                            Text(nom)
                                .dsPolice(11.5, .medium)
                                .foregroundStyle(Color.dsTexte)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Verre.remplissage))
                        }
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) : ce plat apporte \(pct) pour cent du besoin.")
    }

    // MARK: - Carte couverture « N de tes besoins » (chevauche le header)
    private func coverageHero(_ result: MealScanViewModel.MealAnalysisResult) -> some View {
        let needs = result.micros.filter { $0.isDeficiency }
        let pool = needs.isEmpty ? result.micros : needs
        let total = pool.count
        let covered = pool.filter { $0.pctRDA >= 60 }.count
        // Contrat v2 : comptes + phrase rédigés par le serveur quand présents
        // (`scan_v2.couverture`) — repli champ par champ sur le calcul local.
        let couverture = result.scanV2?.couverture
        return MealCoverageHero(
            coveredCount: couverture?.nbRenforces ?? covered,
            totalCount: couverture?.totalBesoins ?? total,
            insight: couverture?.insight
        )
    }

    // MARK: - « Ce que ton plat t'apporte » — anneaux 3-up cliquables
    @ViewBuilder
    private func needTilesSection(_ micros: [MealScanViewModel.MicroNutrient]) -> some View {
        let needs = micros.filter { $0.isDeficiency }
        let source = needs.isEmpty ? micros : needs
        let shown = Array(source.sorted { $0.pctRDA > $1.pctRDA }.prefix(3))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    ScanCardHeader(icon: "leaf", title: "Ce que ton plat t'apporte",
                                   color: Color.teinteKiwiTexte, teinte: Color.teinteKiwi)
                        .accessibilityAddTraits(.isHeader)
                        // Le titre garde sa place : sur un écran étroit,
                        // c'est la mention qui se serre.
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    Text("Touche pour le détail")
                        .font(.system(.caption, design: .default))
                        .foregroundStyle(Color.dsSecondaire)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                HStack(spacing: 11) {
                    ForEach(shown) { micro in
                        ScanNeedTile(micro: micro) { impactDetail = micro }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.spacingLG)
        }
    }

    // MARK: - Tuiles par aliment (illustrations 3D, cliquables → détail)
    @ViewBuilder
    private func foodTilesSection(_ foods: [MealScanViewModel.DetectedFood]) -> some View {
        let shown = Array(foods.prefix(6))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ScanCardHeader(icon: "fork.knife", title: "Les aliments de ce repas",
                               color: Color.teinteEnergieTexte, teinte: Color.teinteEnergie)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(shown) { food in
                        FoodTileV4(food: food) { selectedFood = food }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.spacingLG)
        }
    }

    // MARK: - Ta journée (Matin / Midi / Soir)
    private var taJourneeSection: some View {
        TaJourneeCard(slots: journeeSlots)
            .padding(.horizontal, Theme.spacingLG)
    }

    private var journeeSlots: [JourneeSlot] {
        let today = journal.meals
        func done(_ slot: MealJournalService.MealSlot) -> Bool { today.contains { $0.slot == slot } }
        let current = MealJournalService.MealSlot.from(date: Date())
        return [
            JourneeSlot(title: "Matin", asset: Fluent3D.sun, done: done(.breakfast), isCurrent: current == .breakfast),
            JourneeSlot(title: "Midi", asset: Fluent3D.spaghetti, done: done(.lunch), isCurrent: current == .lunch),
            JourneeSlot(title: "Soir", asset: Fluent3D.moon, done: done(.dinner), isCurrent: current == .dinner),
        ]
    }

    // MARK: - « Ce qui manque à ton plat »
    /// Contrat v2 : les `scan_v2.manques` (≤2, suggestion + icône serveur)
    /// priment sur les conseils historiques ; sans eux, rendu inchangé.
    @ViewBuilder
    private func completeMealSection(_ result: MealScanViewModel.MealAnalysisResult) -> some View {
        let advice = result.advice
        let lines: [String] = !advice.suggestedAdditions.isEmpty ? advice.suggestedAdditions : advice.swaps
        let manques = (result.scanV2?.manques ?? []).filter {
            !($0.suggestion ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !lines.isEmpty || !manques.isEmpty {
            CompleteMealCardV4(lines: lines, manques: manques)
                .padding(.horizontal, Theme.spacingLG)
        }
    }

    // MARK: - Bandeau premium (quota — famille 5 : aucune info masquée)
    // Compteur motivant tant qu'il reste des scans ; mur non punitif au bout.
    // Le total et le restant sont lus depuis le quota journalier du serveur.
    @ViewBuilder
    private var premiumScanBanner: some View {
        // Matrice compteur × porte (`ScanQuotaUI`, MealScanViewModel.swift) :
        // le COMPTEUR (QuotaMeter) s'affiche dès le bilan fait, premium inclus
        // (x/30) ; la PORTE (QuotaWall → paywall) est réservée au non-premium.
        // Un abonné à 0 garde son compteur plein — jamais de mur à lui vendre.
        if ScanQuotaUI.meterVisible(
            bilanComplete: dashboardVM.bilanComplete,
            remaining: viewModel.scansRemaining
        ), let remaining = viewModel.scansRemaining {
            let quota = ScanQuotaPresentation(
                remaining: remaining,
                dailyLimit: viewModel.scanDailyLimit
            )
            let gated = ScanQuotaUI.gateEnabled(
                bilanComplete: dashboardVM.bilanComplete,
                isPremium: subscriptionService.isPremium
            )
            if quota.remaining == 0 && gated {
                QuotaWall(
                    message: "Tes scans gratuits du jour sont utilisés. Premium en débloque jusqu’à 30 par jour.",
                    unlockTitle: "Débloquer 30 scans par jour",
                    escapeText: "ou reviens demain, 3 nouveaux scans t’attendent",
                    zone: "scan_quota"
                ) {
                    ouvrirLimiteScans()
                }
                .padding(.horizontal, Theme.spacingLG)
            } else {
                QuotaMeter(
                    used: quota.used,
                    total: quota.total,
                    icon: "camera",
                    label: "Tes scans aujourd’hui",
                    unit: "scan"
                )
                .padding(.horizontal, Theme.spacingLG)
            }
        }
    }

    // Le récap « Dernier repas » et la liste « Scans récents » ont été fondus
    // dans `ScanMangeAujourdhuiCard`, remontée sous la barre de recherche : la
    // page disait deux fois la même chose, et le disait tout en bas.

    // MARK: - Warnings
    private func warningsCard(_ warnings: [String]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacingSM) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.scoreLow)
                Text("Attention").font(Theme.captionBoldFont).foregroundStyle(Color.dsARenforcerTexte)
            }
            ForEach(warnings, id: \.self) { warning in
                Text("• \(warning)")
                    .font(Theme.captionFont)
                    .foregroundStyle(Color.dsTexte)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spacingMD)
        .background(Color.scoreLow.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .padding(.horizontal, Theme.spacingLG)
    }

    /// L'action principale de la feuille résultat : le verre teinté vert, en
    /// capsule, à la hauteur des actions de feuille.
    private var scanAgainButton: some View {
        Button {
            viewModel.fermerLeResultat()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "camera.fill").font(.system(size: 15, weight: .semibold))
                Text("Scanner un autre repas")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Verre.hauteurAction)
            .verrePrincipal()
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.dsPress)
        .padding(.horizontal, Theme.spacingLG)
    }

    // MARK: - Ajout depuis le code-barres

    /// Fiche portion d'ajout du scan de code-barres. La recherche par nom passe
    /// par `FoodSearchSheet`, qui ajoute par le même `journal.addFood`.
    private func ajoutPortionSheet(_ detail: MealJournalService.FoodDetail) -> some View {
        PortionSheet(mode: .add(detail: detail,
                                slot: MealJournalService.MealSlot.from(date: Date())),
                     onAdd: { grams in
                         await journal.addFood(detail: detail,
                                               grams: grams,
                                               slot: MealJournalService.MealSlot.from(date: Date()))
                     })
        // 500 pt, comme la même fiche ouverte depuis `FoodSearchSheet`.
        .presentationDetents([.height(500)])
        .presentationDragIndicator(.visible)
    }

    /// Résout un code-barres par le MÊME chemin que la recherche texte :
    /// `off:<code>` est déjà l'identifiant que renvoient les résultats Open Food
    /// Facts, et `foodDetail` sait le charger. Aucun second moteur produit.
    private func résoudreCodeBarres(_ code: String) async {
        scannedBarcode = nil
        chercheUnProduit = true
        defer { chercheUnProduit = false }
        do {
            barcodeDetail = try await MealJournalService.shared.foodDetail(id: "off:\(code)")
            HapticService.shared.selection()
        } catch {
            AppLogger.analysis.report(error, context: "MealScan code-barres")
            // Le serveur a répondu, sans fiche : le produit n'existe pas chez
            // nous. Toute autre erreur vient de la connexion.
            echecCodeBarres = error is DecodingError ? .introuvable(code) : .connexion
        }
    }
}

// MARK: - Détail d'un besoin du jour (bottom sheet v4)
/// Ouverte depuis un anneau « Ce que ton plat t'apporte » : grand anneau de la
/// part couverte par ce repas, ce que le repas apporte, où trouver ce besoin
/// (sources 3D), et CTA vers le plan. Couleur = statut.
private struct NeedImpactDetailSheet: View {
    let micro: MealScanViewModel.MicroNutrient
    @Environment(\.dismiss) private var dismiss

    private var pct: Int { micro.pctRDA }
    private var color: Color {
        pct >= 60 ? .dsAccent : (pct >= 30 ? .scoreLow : .scoreDeficient)
    }
    private var def: NutrientDefinition? { NutrientData.definition(for: micro.nutrientId) }
    private var label: String { def?.label ?? micro.label }
    private var statusText: String {
        if pct >= 60 { return "bien couvert" }
        if pct >= 30 { return "partiellement couvert" }
        return "à combler"
    }
    private var foods: [Fluent3D.Food] { Fluent3D.foodSources(for: micro.nutrientId) }

    private var why: String {
        if pct >= 60 {
            return "Ce repas couvre déjà \(pct) % de ton besoin du jour en \(label.lowercased()). Beau geste, continue sur cette lancée."
        }
        if pct >= 30 {
            return "Ce repas apporte \(pct) % de ton besoin du jour en \(label.lowercased()). Un peu plus dans la journée et c'est bon."
        }
        // Tournure choisie pour éviter l'élision : « pas de oméga-3 » et
        // « pas de iode » étaient fautifs, le nutriment passe donc en tête.
        return "\(label) : ce repas n'en apporte presque pas. Ajoute un des aliments ci-dessous pour mieux couvrir ce besoin du jour."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                HStack { Spacer(); ring; Spacer() }
                    .padding(.top, 18)

                Text("Ce que ce repas apporte")
                    .dsPolice(13, .bold)
                    .foregroundStyle(Color.dsTexte)
                    .padding(.top, 16)
                    .padding(.bottom, 6)
                Text(why)
                    .dsPolice(13.5, .medium)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)

                if !foods.isEmpty {
                    Text("Pour le compléter")
                        .dsPolice(13, .bold)
                        .foregroundStyle(Color.dsTexte)
                        .padding(.top, 20)
                        .padding(.bottom, 12)
                    HStack(spacing: 10) {
                        ForEach(Array(foods.enumerated()), id: \.offset) { _, food in
                            VStack(spacing: 8) {
                                Fluent3DIcon(name: food.asset, size: 40)
                                Text(food.label)
                                    .dsPolice(12, .semibold)
                                    .foregroundStyle(Color.dsTexte)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .padding(.horizontal, 8)
                            .verreCarte(rayon: 16)
                        }
                    }
                }

                Button {
                    dismiss()
                    NotificationCenter.default.post(name: .healthmapNavigateToTab, object: NavCardDestination.plan.rawValue)
                } label: {
                    HStack(spacing: 8) {
                        Text("Voir mon plan")
                            .font(.dsHeadline)
                            .tracking(DSTracking.corps)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: Verre.hauteurAction)
                    // L'action principale d'une feuille : verre teinté vert.
                    .verrePrincipal()
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.dsPress)
                .padding(.top, 22)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Fond de verre et coins de 38 : la feuille ne peint plus d'aplat.
        .verreFeuille()
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 48, height: 48)
                if let asset = MealScanFluent.asset(forNutrientId: micro.nutrientId) {
                    Fluent3DIcon(name: asset, size: 32)
                } else {
                    Image(systemName: Fluent3D.symbol(for: micro.nutrientId))
                        .font(.system(size: 24))
                        .foregroundStyle(color)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .dsPolice(20, .bold)
                    .foregroundStyle(Color.dsTexte)
                HStack(spacing: 5) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(statusText)
                        .dsPolice(11, .bold)
                        .foregroundStyle(color)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.14)))
            }
            Spacer()
            // Le rond de verre du socle : même croix, même libellé « Fermer ».
            DSCloseButton { dismiss() }
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.16), lineWidth: 12)
                .frame(width: 132, height: 132)
            Circle()
                .trim(from: 0, to: CGFloat(min(100, max(0, pct))) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .frame(width: 132, height: 132)
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text("\(pct)%")
                    .font(.system(size: 34, weight: .bold, design: .default).monospacedDigit())
                    .foregroundStyle(color)
                Text("de ton besoin")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.dsSecondaire)
            }
        }
        .frame(width: 132, height: 132)
    }
}

// MARK: - Onde pulsante du héros micro

// `OndePulsante` (anneaux verts qui s'écartaient en boucle autour du micro) a
// été retiré : à l'usage, l'anneau donnait l'impression d'un cercle qui
// s'envole depuis le milieu de l'écran (retour device du 24 juillet). Le bloc
// à deux colonnes met déjà la dictée en avant, sans animation infinie.

// MARK: - Présentations photo (dialogue · caméra · galerie)
/// Regroupées dans un modificateur posé à la RACINE de l'écran. Attachées
/// auparavant à `captureZone`, elles disparaissaient de la hiérarchie dès que
/// cette zone n'était plus rendue (aucune photo choisie) : le bouton
/// « Scanne ton repas » basculait bien le flag, mais plus rien ne s'ouvrait.
struct PhotoPresentations: ViewModifier {
    @Binding var showCamera: Bool
    @Binding var showPhotoLibrary: Bool
    @Binding var selectedItem: PhotosPickerItem?
    let journalOccupe: Bool
    let onImage: (UIImage) -> Void
    let onChoix: (PhotosPickerItem) -> Void
    /// La caméra ou la galerie est sortie de l'écran.
    let onSortie: () -> Void
    /// Caméra refusée : la galerie monte une fois la caméra redescendue.
    @State private var galerieEnsuite = false
    @Environment(ActiviteJournal.self) private var activite: ActiviteJournal?

    func body(content: Content) -> some View {
        content
            .onChange(of: journalOccupe) { _, occupe in activite?.saisieEnCours = occupe }
            .fullScreenCover(isPresented: $showCamera, onDismiss: {
                if galerieEnsuite {
                    galerieEnsuite = false
                    showPhotoLibrary = true
                } else {
                    onSortie()
                }
            }) {
                CameraPicker(onPhoto: onImage, onGalerie: { galerieEnsuite = true })
            }
            .photosPicker(isPresented: $showPhotoLibrary, selection: $selectedItem, matching: .images)
            .onChange(of: selectedItem) { _, item in
                guard let item else { return }
                // Remis à zéro aussitôt : sinon, rechoisir la même photo ne
                // changeait rien et le toucher restait sans effet.
                selectedItem = nil
                onChoix(item)
            }
    }
}

// MARK: - Le résultat d'une photo suit l'écran

/// Dit au scan si l'écran est libre, et signale chaque retour dans l'app. Posé
/// à part : la page entière n'a pas à se redessiner quand l'app change d'état.
private struct SuiviDuResultat: ViewModifier {
    let viewModel: MealScanViewModel
    let libre: Bool
    /// Menu, caméra, galerie : chaque ouverture remet l'heure à zéro.
    let choix: [Bool]
    let onChoix: () -> Void
    let onRetour: () -> Void
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: libre && phase == .active, initial: true) { _, libre in
                viewModel.ecranLibre = libre
            }
            .onChange(of: choix) { _, ouverts in
                if ouverts.contains(true) { onChoix() }
            }
            .onChange(of: phase) { _, nouvelle in
                if nouvelle == .active { onRetour() }
            }
    }
}

// MARK: - Grammaire du geste de dictée (façon WhatsApp / Instagram)

/// Seuils du geste maintenu, séparés de la vue pour être testables : glisser à
/// gauche annule, glisser vers le haut verrouille (mains libres). Quand les
/// deux seuils sont franchis d'un même mouvement, l'annulation prime — jeter
/// doit toujours rester possible, même en diagonale.
enum DicteeGeste {
    enum Decision: Equatable { case continuer, annuler, verrouiller }

    static let seuilAnnulation: CGFloat = -80
    static let seuilVerrou: CGFloat = -70

    static func decision(pour translation: CGSize) -> Decision {
        if translation.width <= seuilAnnulation { return .annuler }
        if translation.height <= seuilVerrou { return .verrouiller }
        return .continuer
    }
}

#Preview {
    JournalView()
        .environmentObject(DashboardViewModel())
}

// MARK: - Boîte de dictée (détention SANS observation)
/// `JournalView` doit DÉTENIR le service de capture (durée de vie de l'écran)
/// sans s'abonner à ses publications. Cette boîte est un `ObservableObject`
/// volontairement MUET — aucun `@Published` — donc `@StateObject` garantit une
/// seule instance sans jamais réinvalider la page. Les objets qui, eux,
/// publient (le service, le geste) sont observés par la seule bulle.
@MainActor
final class DicteeBox: ObservableObject {
    let speech = SpeechCaptureService()
    let geste = GesteDictee()
}

/// Translation du doigt pendant la dictée. Publiée à haute fréquence, lue par
/// la seule bulle.
@MainActor
final class GesteDictee: ObservableObject {
    @Published var glissement: CGSize = .zero
}
