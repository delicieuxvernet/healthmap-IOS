import Combine
import UIKit

/// Journal alimentaire du jour : charge les repas, calcule les totaux,
/// gère l'ajout manuel et la suppression. Lecture/écriture via
/// `MealJournalService` (table `meal_scans`).
@MainActor
final class MealJournalViewModel: ObservableObject {
    @Published var meals: [MealJournalService.MealRecord] = []
    /// 14 derniers jours (semaine courante + précédente) — nourrit le score
    /// de la semaine du Bilan (WeekScoreEngine). `meals` en reste le sous-
    /// ensemble « aujourd'hui », dérivé de la même requête.
    @Published var fortnight: [MealJournalService.MealRecord] = [] { didSet { invaliderJour() } }
    @Published var isLoading = false

    /// Jour affiché par la page d'accueil Scan (jauge kcal / apports / macros /
    /// récents / dernier plat). Toujours borné à la fenêtre `fortnight` réellement
    /// chargée (≈ 2 semaines … aujourd'hui). Le SCAN, lui, agit toujours sur
    /// aujourd'hui — cette navigation ne concerne QUE l'affichage du journal.
    @Published var selectedDay: Date = Calendar.current.startOfDay(for: Date()) { didSet { invaliderJour() } }

    /// Repas HORS quinzaine, chargés à la demande quand on feuillette le
    /// calendrier — en arrière comme en avant. Volontairement séparés de
    /// `fortnight` : ce dernier nourrit le score de la semaine, qui n'a rien à
    /// voir avec la profondeur d'archive que l'utilisateur consulte.
    @Published private(set) var archives: [MealJournalService.MealRecord] = [] { didSet { invaliderJour() } }
    /// Plus ancien jour effectivement chargé (quinzaine, puis archives).
    @Published private(set) var jourLePlusAncienCharge: Date = Calendar.current.startOfDay(for: Date())
    /// Premier jour NON chargé après la fenêtre (borne haute, exclue). Les
    /// repas peuvent être datés dans le futur (on prépare la journée de demain,
    /// ou on saisit le dîner de la veille passé minuit) : sans cette borne
    /// mobile, un repas posé au-delà de la semaine en cours disparaissait au
    /// rechargement suivant.
    @Published private(set) var jourLePlusRecentCharge: Date = Calendar.current.startOfDay(for: Date())
    @Published private(set) var chargeLArchive = false
    /// La dernière lecture des repas a échoué : la page le dit et propose de
    /// réessayer, au lieu de montrer un jour vide comme si rien n'était noté.
    @Published private(set) var lectureEchouee = false

    /// Composition pour 100 g des aliments du journal (`CompositionsStore`) :
    /// ce qui permet de lire tous les micronutriments d'un repas déjà noté.
    @Published private(set) var compositions: Compositions = [:] { didSet { invaliderJour() } }

    // MARK: Ce qui est à l'écran avant d'être enregistré

    /// Repas ajoutés et déjà visibles, le temps que le serveur les confirme.
    @Published private(set) var enAttente: [MealJournalService.MealRecord] = [] { didSet { invaliderJour() } }
    /// Repas que le serveur n'a pas pris : retirés de la journée, gardés pour
    /// que la personne puisse les renvoyer d'un toucher.
    @Published private(set) var nonEnregistres: [MealJournalService.MealRecord] = []
    /// Suppressions et quantités déjà appliquées à l'écran, pas encore au
    /// serveur. `repas` nil : le repas entier est parti.
    @Published private var retouches: [String: Retouche] = [:] { didSet { invaliderJour() } }

    private struct Retouche {
        var repas: MealJournalService.MealRecord?
        var gestesEnCours: Int
    }

    /// Les repas en attente que le serveur a bien reçus : la prochaine lecture
    /// réussie les rend, sous leur vrai identifiant.
    private var enregistres: Set<String> = []
    /// Identifiant provisoire vers identifiant du serveur.
    private var identifiants: [String: String] = [:]

    struct NouvelAjout {
        let repas: MealJournalService.MealRecord
        /// Remis d'un toucher (favori, « comme hier ») : la page propose
        /// d'annuler au lieu de fêter.
        let annulable: Bool
    }

    /// Un repas vient d'entrer dans la journée, tout de suite.
    let ajouts = PassthroughSubject<NouvelAjout, Never>()
    /// Son enregistrement a échoué : il est ressorti.
    let ajoutsRates = PassthroughSubject<String, Never>()

    private let service = MealJournalService.shared

    /// Le jour « aujourd'hui » au dernier passage : sert à suivre minuit.
    private var jourConnu = Calendar.current.startOfDay(for: Date())
    private var suiviDuJour: AnyCancellable?

    init() {
        // App gardée ouverte en arrière-plan toute la nuit : au réveil,
        // « Aujourd'hui » est le bon jour. Seulement au retour au premier plan :
        // à minuit pile, la personne finit peut-être de noter son dîner.
        suiviDuJour = NotificationCenter.default
            .publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.suivreLeJour() }
            }
    }

    private func suivreLeJour(maintenant: Date = Date()) {
        let aujourdhui = Calendar.current.startOfDay(for: maintenant)
        guard aujourdhui != jourConnu else { return }
        let regardaitAujourdhui = Calendar.current.isDate(selectedDay, inSameDayAs: jourConnu)
        jourConnu = aujourdhui
        if regardaitAujourdhui { selectedDay = aujourdhui }
        Task { await load() }
    }

    /// La quinzaine a-t-elle été chargée au moins une fois ? Tant que non, les
    /// bornes ci-dessus valent « aujourd'hui » sans que rien ne soit en main.
    private(set) var quinzaineChargee = false

    /// Quinzaine + archives, chaque repas UNE SEULE fois. Une archive partie
    /// avant le premier `load()` (brief « Ajouter mes repas d'hier » au
    /// démarrage, chevrons après un chargement raté) recouvrait la quinzaine :
    /// toute la journée s'affichait en double (retour d'Arthur du 7 oct. 2026).
    /// La quinzaine, plus fraîche, l'emporte.
    nonisolated static func fusion(_ quinzaine: [MealJournalService.MealRecord],
                       _ archives: [MealJournalService.MealRecord]) -> [MealJournalService.MealRecord] {
        var vus = Set(quinzaine.map(\.id))
        return quinzaine + archives.filter { vus.insert($0.id).inserted }
    }

    /// Ce que le serveur a rendu.
    private var repasDuServeur: [MealJournalService.MealRecord] { Self.fusion(fortnight, archives) }

    /// Ce que l'écran montre : le serveur, les ajouts en route, les retouches
    /// en route.
    private var repasCharges: [MealJournalService.MealRecord] {
        let tous = repasDuServeur + enAttente
        guard !retouches.isEmpty else { return tous }
        return tous.compactMap { repas -> MealJournalService.MealRecord? in
            guard let retouche = retouches[repas.id] else { return repas }
            return retouche.repas
        }
    }

    // MARK: - Mémoïsation du jour affiché
    //
    // `dayMeals` était une propriété calculée : elle reconcaténait
    // `fortnight + archives`, refaisait un `Calendar.current.isDate(...)` par
    // enregistrement puis un tri, À CHAQUE ACCÈS. Le corps de l'accueil Scan
    // en déclenche une vingtaine par passe (kcal, 4 macros, ids de micros,
    // 6 pourcentages…), et ce corps est réévalué 20 à 40 fois par seconde
    // pendant une dictée. On calcule donc une seule fois par état, et le cache
    // tombe dès que `fortnight`, `archives` ou `selectedDay` bougent.
    private let cal = Calendar.autoupdatingCurrent
    private var cacheDayMeals: [MealJournalService.MealRecord]?
    private var cacheDayRepas: [RepasDuCreneau]?
    private var cacheVeille: [RepasDuCreneau]?
    private var cacheDayTotaux: (kcal: Int, prot: Double, carb: Double, fat: Double, fiber: Double)?
    private var cacheDayNutrientIds: [String]?
    private var cacheDayMicroPct: [String: Int] = [:]
    private var cacheMicros: (contexte: ContexteMicros, tableau: TableauMicros)?
    private var cachePersonnel: (facteurs: [String: Double], quinzaine: [MealJournalService.MealRecord])?

    private var cacheIdee: (creneau: MealJournalService.MealSlot, profil: ProfilAlimentaire,
                            courses: [String: Int], idee: IdeeJournal?)?

    /// Comme pour les totaux, ne pas réanalyser les noms des aliments
    /// de la quinzaine à chaque rafraîchissement de la dictée.
    func ideePourLeRepas(_ creneau: MealJournalService.MealSlot, profil: ProfilAlimentaire,
                          courses: [String: Int]) -> IdeeJournal? {
        if let cacheIdee, cacheIdee.creneau == creneau, cacheIdee.profil == profil,
           cacheIdee.courses == courses {
            return cacheIdee.idee
        }
        let idee = IdeeJournal.choisir(creneau: creneau, profil: profil, courses: courses,
                                        repas: fortnight, maintenant: selectedDay)
        cacheIdee = (creneau, profil, courses, idee)
        return idee
    }

    private func invaliderJour() {
        cacheIdee = nil
        cachePersonnel = nil
        cacheDayMeals = nil
        cacheDayRepas = nil
        cacheVeille = nil
        cacheDayTotaux = nil
        cacheDayNutrientIds = nil
        cacheDayMicroPct = [:]
        cacheMicros = nil
    }

    // MARK: - Les repas, à l'échelle de la personne

    /// La quinzaine avec les dix apports en part du besoin de la PERSONNE
    /// (`EchelleApports`) : ce que lisent le score de la semaine, les courbes
    /// de Progrès et la carte d'un repas noté. Le tableau des micronutriments
    /// garde `fortnight` : il convertit lui-même.
    var quinzainePersonnelle: [MealJournalService.MealRecord] {
        let facteurs = EchelleApports.facteurs()
        if let cachePersonnel, cachePersonnel.facteurs == facteurs { return cachePersonnel.quinzaine }
        let quinzaine = EchelleApports.repas(fortnight, compositions: compositions, facteurs: facteurs)
        cachePersonnel = (facteurs, quinzaine)
        return quinzaine
    }

    /// Les repas donnés, à l'échelle de la personne.
    func personnels(_ repas: [MealJournalService.MealRecord]) -> [MealJournalService.MealRecord] {
        EchelleApports.repas(repas, compositions: compositions, facteurs: EchelleApports.facteurs())
    }

    // MARK: - Micronutriments du jour affiché

    /// Le tableau des micronutriments du jour affiché. Mémoïsé comme le reste :
    /// le corps du Journal le relit à chaque passe. `registre` n'est évalué
    /// qu'au recalcul (il rejoue tout le calcul des apports).
    func tableauMicros(
        _ contexte: ContexteMicros,
        registre: () -> [String: DetailApport]
    ) -> TableauMicros {
        if let connu = cacheMicros, connu.contexte == contexte { return connu.tableau }
        let tableau = MicrosDuJour.tableau(
            repas: repasCharges,
            jourAffiche: selectedDay,
            compositions: compositions,
            contexte: contexte,
            registre: registre()
        )
        cacheMicros = (contexte, tableau)
        return tableau
    }

    /// Demande à la base la composition des aliments qu'on ne connaît pas encore.
    private func chargerCompositions() async {
        let connues = await CompositionsStore.shared.completer(pour: repasCharges)
        if connues != compositions { compositions = connues }
    }

    // MARK: - Chargement

    // Les lectures qui se recouvrent (Journal, Progrès, Bilan, rappels) n'en
    // font plus qu'une : voir `LecturesDuJournal`, dans le service.

    /// À appeler juste avant de signaler un changement du journal.
    static func signalerEcriture() {
        LecturesDuJournal.partage.signalerEcriture()
    }

    /// Les derniers repas gardés sur l'appareil, le temps que le serveur
    /// réponde (ou tant qu'il ne répond pas) : hors-ligne, le Journal affichait
    /// 0 kcal comme si rien n'avait été noté.
    private func afficherLaCopie(userId: String) {
        guard !quinzaineChargee, fortnight.isEmpty else { return }
        let repas = CopieDeDemarrage.repas(userId: userId)
        guard !repas.isEmpty else { return }
        compositions = CompositionsStore.shared.connuesSansReseau()
        fortnight = repas
        meals = repas.filter { Calendar.current.isDateInToday($0.consumedAt) }
    }

    func load() async {
        guard let userId = AuthService.shared.cachedCurrentUserIdString else {
            oublier()
            return
        }
        isLoading = true
        afficherLaCopie(userId: userId)
        // Déjà au serveur AVANT cette lecture : elle les contient forcément.
        let confirmes = enregistres
        do {
            let cal = Calendar.current
            let week = WeekScoreEngine.currentWeekInterval(containing: Date())
            // Fenêtre = union de DEUX besoins : la semaine précédente (score
            // hebdo du Bilan) ET 14 jours glissants pleins (axe + seuil
            // « 3 jours d'affilée » du Suivi). Avant : `week.start − 7` seul —
            // en début de semaine l'axe de 14 jours regardait des jours jamais
            // chargés, une série de jours scannés pouvait « disparaître » le
            // lundi et refermer les vraies courbes.
            let solSemaine = cal.date(byAdding: .day, value: -7, to: week.start) ?? week.start
            let solAxe = cal.date(byAdding: .day, value: -13, to: cal.startOfDay(for: Date())) ?? solSemaine
            let from = min(solSemaine, solAxe)
            // Borne haute : la fin de la semaine en cours, ÉTENDUE au jour
            // affiché quand on a navigué plus loin. Un repas préparé pour
            // après-demain doit revenir au rechargement, pas seulement rester à
            // l'écran jusqu'au prochain `load()`.
            let lendemainDuJour = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: selectedDay))
                ?? cal.startOfDay(for: selectedDay)
            // Et jusqu'à l'horizon des rappels, qui réutilisent cette lecture.
            let horizon = cal.date(byAdding: .day, value: RappelsPersonnalises.horizonJours + 1,
                                   to: cal.startOfDay(for: Date())) ?? lendemainDuJour
            let to = max(week.end, lendemainDuJour, horizon)
            let all = try await service.loadRange(userId: userId, from: from, to: to)
            // Déconnexion pendant la lecture : ces repas ne sont plus à montrer,
            // ni à recopier dans les widgets du compte suivant.
            guard AuthService.shared.cachedCurrentUserIdString == userId else {
                isLoading = false
                return
            }
            // Les archives qui recouvrent la fenêtre rechargée sont périmées
            // (repas supprimés ou modifiés depuis) : la quinzaine fait foi.
            let ids = Set(all.map(\.id))
            archives.removeAll { ids.contains($0.id) || ($0.consumedAt >= from && $0.consumedAt < to) }
            fortnight = all
            quinzaineChargee = true
            if lectureEchouee { lectureEchouee = false }
            CopieDeDemarrage.memoriser(repas: all, userId: userId)
            // Le brief du jour se calcule sur cette même quinzaine : on la garde
            // sur le téléphone pour qu'il s'affiche demain matin SANS attendre
            // le réseau (retour d'Arthur du 19 sept. : « il arrive au bout
            // d'une minute »).
            BriefDuJourStore.memoriserRepas(EchelleApports.repas(
                all,
                compositions: CompositionsStore.shared.connuesSansReseau(),
                facteurs: EchelleApports.facteurs()
            ))
            // Et les widgets : les calories par repas d'aujourd'hui.
            SynchroWidgets.memoriserRepas(all)
            meals = all.filter { Calendar.current.isDateInToday($0.consumedAt) }
            jourLePlusAncienCharge = min(jourLePlusAncienCharge, cal.startOfDay(for: from))
            jourLePlusRecentCharge = max(jourLePlusRecentCharge, cal.startOfDay(for: to))
            // On regarde un jour plus ancien que la quinzaine : il se relit
            // aussi, sinon un ajout ou un retrait n'y apparaissait pas.
            if selectedDay < from { await relireLArchive(du: selectedDay) }
            confirmer(confirmes)
        } catch {
            if !Self.estUneAnnulation(error) { lectureEchouee = true }
            AppLogger.database.warning("Journal load failed: \(error.localizedDescription, privacy: .public)")
        }
        // Après la lecture : le renvoi de l'ouverture a eu le temps de partir,
        // et rien ne s'annonce « pas enregistré » pour disparaître aussitôt.
        if AuthService.shared.cachedCurrentUserIdString == userId { relireLaFile(userId: userId) }
        isLoading = false
        // Après l'affichage des repas : les micronutriments arrivent ensuite,
        // sans retarder le Journal.
        await chargerCompositions()
    }

    /// Les repas rangés sur le téléphone que le serveur n'a toujours pas :
    /// l'app a pu être fermée entre-temps. Ceux que le renvoi automatique a fait
    /// partir s'en vont.
    private func relireLaFile(userId: String) {
        nonEnregistres.removeAll { FileDesRepas.estPris($0.id) }
        let connus = Set((enAttente + nonEnregistres).map(\.id))
        let retrouves = FileDesRepas.lire(userId: userId)
            .filter { !connus.contains($0.id) && !FileDesRepas.estPris($0.id) }
        if !retrouves.isEmpty { nonEnregistres += retrouves }
    }

    private func sortirDeLaFile(_ ids: Set<String>) {
        guard let userId = AuthService.shared.cachedCurrentUserIdString else { return }
        FileDesRepas.retirer(ids, userId: userId)
    }

    /// Une lecture qu'on a soi-même arrêtée n'est pas une panne.
    nonisolated private static func estUneAnnulation(_ erreur: Error) -> Bool {
        erreur is CancellationError || (erreur as? URLError)?.code == .cancelled
    }

    /// Plus de compte : rien de l'ancien ne doit rester à l'écran, ni dans les
    /// bornes de ce qui est chargé.
    private func oublier() {
        meals = []
        fortnight = []
        archives = []
        enAttente = []
        nonEnregistres = []
        retouches = [:]
        enregistres = []
        identifiants = [:]
        compositions = [:]
        quinzaineChargee = false
        lectureEchouee = false
        jourLePlusAncienCharge = cal.startOfDay(for: Date())
        jourLePlusRecentCharge = cal.startOfDay(for: Date())
    }

    /// La lecture vient de rendre ces repas sous leur vrai identifiant : la
    /// version provisoire s'en va, ses retouches en cours la suivent.
    private func confirmer(_ provisoires: Set<String>) {
        guard !provisoires.isEmpty else { return }
        for repas in enAttente where provisoires.contains(repas.id) {
            guard let jumeau = jumeauAuServeur(de: repas) else { continue }
            identifiants[repas.id] = jumeau.id
            if let retouche = retouches[repas.id] { retouches[jumeau.id] = retouche }
        }
        enAttente.removeAll { provisoires.contains($0.id) }
        enregistres.subtract(provisoires)
    }

    /// Même moment, mêmes aliments, à deux minutes près : c'est le même repas.
    private func jumeauAuServeur(de repas: MealJournalService.MealRecord) -> MealJournalService.MealRecord? {
        let pris = Set(identifiants.values)
        return repasDuServeur.first {
            !pris.contains($0.id) && $0.slot == repas.slot && $0.foods == repas.foods
                && abs($0.consumedAt.timeIntervalSince(repas.consumedAt)) < 120
        }
    }

    /// Relit UN jour d'archive au serveur, et remplace ce qu'on en avait.
    private func relireLArchive(du date: Date) async {
        let debut = cal.startOfDay(for: date)
        guard let userId = AuthService.shared.cachedCurrentUserIdString,
              let fin = cal.date(byAdding: .day, value: 1, to: debut),
              let repas = try? await service.loadRange(userId: userId, from: debut, to: fin) else { return }
        let quinzaine = Set(fortnight.map(\.id))
        archives.removeAll { $0.consumedAt >= debut && $0.consumedAt < fin }
        archives.append(contentsOf: repas.filter { !quinzaine.contains($0.id) })
    }

    // MARK: - Mutations

    /// Horodatage d'écriture pour le jour AFFICHÉ. Ajouter un aliment en
    /// naviguant sur hier l'écrivait sur aujourd'hui : la navigation ne servait
    /// qu'à lire. C'est justement ce qu'il fallait pour le repas du soir saisi
    /// après minuit.
    func horodatageDeSaisie(slot: MealJournalService.MealSlot) -> Date {
        MealJournalService.horodatage(jour: selectedDay, slot: slot)
    }

    /// Les ÉCRITURES du journal (suppression, quantité, ajout) passent une par
    /// une, dans l'ordre des gestes : deux mutations simultanées sur des données
    /// périmées écriraient des états incohérents (revue P1). Avant le 29 nov.
    /// 2026, un geste fait pendant qu'un autre s'enregistrait était ignoré en
    /// silence ; il attend maintenant son tour.
    private var derniereEcriture: Task<Void, Never>?

    private func aSonTour<T: Sendable>(_ ecriture: @escaping @MainActor () async -> T) async -> T {
        let precedente = derniereEcriture
        let tache = Task { @MainActor () -> T in
            await precedente?.value
            return await ecriture()
        }
        derniereEcriture = Task { _ = await tache.value }
        return await tache.value
    }

    /// Le même tour de passage, sans attendre : le geste est déjà à l'écran.
    private func enFile(_ ecriture: @escaping @MainActor () async -> Void) {
        let precedente = derniereEcriture
        derniereEcriture = Task { @MainActor in
            await precedente?.value
            await ecriture()
        }
    }

    /// L'aliment tel qu'il est MAINTENANT : un geste qui a attendu son tour a
    /// été fait sur une ligne que le précédent a pu changer (deux réglages de
    /// quantité de suite). Pure — testable sans I/O.
    nonisolated static func alimentActuel(
        _ row: MealJournalRow,
        dans repas: [MealJournalService.MealRecord]
    ) -> MealJournalService.FoodEntry? {
        guard let index = row.itemIndex, row.record.items.indices.contains(index) else { return nil }
        let vu = row.record.items[index]
        guard let frais = repas.first(where: { $0.id == row.record.id })?.items else { return vu }
        if frais.contains(vu) { return vu }
        if frais.indices.contains(index), frais[index].name == vu.name { return frais[index] }
        return vu
    }

    /// Suppressions demandées et pas encore faites : un double toucher sur le
    /// même bouton ne retire pas un second aliment du même nom.
    private var suppressionsEnCours: Set<String> = []

    /// Ce que devient le repas sans cette ligne. nil : il n'en reste rien. Pur.
    nonisolated static func sans(_ row: MealJournalRow) -> MealJournalService.MealRecord? {
        guard !row.deletesWholeRecord, let index = row.itemIndex,
              row.record.items.indices.contains(index) else { return nil }
        var items = row.record.items
        items.remove(at: index)
        return recompose(row.record, items: items)
    }

    /// Ce que devient le repas avec cette nouvelle quantité. nil : la ligne
    /// n'a pas de portion de base, on ne l'invente pas. Pur.
    nonisolated static func avec(_ row: MealJournalRow, grammes: Double) -> MealJournalService.MealRecord? {
        guard let index = row.itemIndex, row.record.items.indices.contains(index),
              let aliment = row.record.items[index].rescaled(to: grammes) else { return nil }
        var items = row.record.items
        items[index] = aliment
        return recompose(row.record, items: items)
    }

    /// Les totaux du repas, refaits comme le fait l'enregistrement.
    nonisolated private static func recompose(
        _ repas: MealJournalService.MealRecord,
        items: [MealJournalService.FoodEntry]
    ) -> MealJournalService.MealRecord {
        guard items.allSatisfy({ $0.macros != nil }) else { return repas }
        let totaux = MealJournalService.aggregatesFromItems(items)
        return MealJournalService.MealRecord(id: repas.id, consumedAt: repas.consumedAt, slot: repas.slot,
                                             items: items, macros: totaux.macros, micros: totaux.micros)
    }

    /// Applique un geste à l'écran avant de l'envoyer.
    private func retoucher(_ id: String, par repas: MealJournalService.MealRecord?) {
        // Un repas confirmé entre-temps s'affiche sous son vrai identifiant.
        let cle = identifiants[id] ?? id
        let deja = retouches[cle]?.gestesEnCours ?? 0
        retouches[cle] = Retouche(repas: repas, gestesEnCours: deja + 1)
    }

    /// Le geste est enregistré, ou il a échoué : l'écran relit le serveur.
    private func relacher(_ id: String) {
        for cle in [id, identifiants[id]].compactMap({ $0 }) {
            guard var retouche = retouches[cle] else { continue }
            retouche.gestesEnCours -= 1
            retouches[cle] = retouche.gestesEnCours > 0 ? retouche : nil
        }
    }

    /// L'identifiant du serveur. Un geste sur un repas ajouté à l'instant a
    /// attendu son tour : l'ajout est passé, son vrai identifiant est connu.
    private func identifiantAuServeur(_ id: String) -> String? {
        id.hasPrefix(Self.prefixeProvisoire) ? identifiants[id] : id
    }

    /// L'aliment visé, tel que le serveur le connaît. Un repas ajouté à
    /// l'instant n'a pas la même écriture ici et là-bas : on le retrouve par
    /// sa place et son nom.
    private func alimentAuServeur(_ row: MealJournalRow, recordId: String) -> MealJournalService.FoodEntry? {
        guard recordId != row.record.id else { return Self.alimentActuel(row, dans: repasDuServeur) }
        guard let index = row.itemIndex,
              let items = repasDuServeur.first(where: { $0.id == recordId })?.items else { return nil }
        if items.indices.contains(index), items[index].name == row.name { return items[index] }
        return items.first { $0.name == row.name }
    }

    /// Retire une LIGNE du journal : l'aliment seul quand le repas porte le
    /// détail par aliment, le repas entier sinon (soft delete). Elle disparaît
    /// tout de suite ; si l'envoi échoue, elle revient et l'app le dit.
    func delete(_ row: MealJournalRow) async {
        let geste = "\(row.id)|\(row.name)|\(row.record.items.count)"
        guard suppressionsEnCours.insert(geste).inserted else { return }
        let id = row.record.id
        retoucher(id, par: Self.sans(row))
        await aSonTour { @MainActor [self] () async -> Void in
            defer {
                suppressionsEnCours.remove(geste)
                relacher(id)
            }
            // Son ajout a échoué entre-temps : il n'y a rien à retirer au serveur.
            if nonEnregistres.contains(where: { $0.id == id }) {
                nonEnregistres.removeAll { $0.id == id }
                sortirDeLaFile([id])
                return
            }
            guard let recordId = identifiantAuServeur(id) else {
                ToastService.shared.confirmer("Suppression non enregistrée. Vérifie ta connexion et réessaie.")
                return
            }
            // « Dernier aliment » à l'écran, mais peut-être pas au serveur : le
            // retrait d'avant a pu échouer. On ne retire alors que celui-ci.
            let encoreLa = repasDuServeur.first { $0.id == recordId }?.items.count ?? 1
            do {
                if row.itemIndex == nil || (row.deletesWholeRecord && encoreLa <= 1) {
                    try await service.softDelete(id: recordId)
                    Self.signalerEcriture()
                    meals.removeAll { $0.id == recordId }
                    fortnight.removeAll { $0.id == recordId }
                    archives.removeAll { $0.id == recordId }
                } else if let aliment = alimentAuServeur(row, recordId: recordId) {
                    let removed = try await service.deleteItem(recordId: recordId, item: aliment)
                    if !removed {
                        AppLogger.database.info("Journal deleteItem: item introuvable (état périmé), rien écrit")
                    }
                    Self.signalerEcriture()
                    await load()
                }
                Self.postJournalChanged()
            } catch {
                ToastService.shared.confirmer("Suppression non enregistrée. Vérifie ta connexion et réessaie.")
                AppLogger.database.warning("Journal delete failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Change la quantité (grammes) d'une ligne : l'écran suit tout de suite,
    /// l'enregistrement derrière. Ne fait rien si la ligne n'a pas de portion
    /// de base.
    func updateQuantity(_ row: MealJournalRow, grams: Double) async {
        guard grams > 0, let nouveau = Self.avec(row, grammes: grams) else { return }
        let id = row.record.id
        retoucher(id, par: nouveau)
        await aSonTour { @MainActor [self] () async -> Void in
            defer { relacher(id) }
            guard let recordId = identifiantAuServeur(id),
                  let aliment = alimentAuServeur(row, recordId: recordId) else {
                ToastService.shared.confirmer("Quantité non enregistrée. Vérifie ta connexion et réessaie.")
                return
            }
            do {
                let updated = try await service.updateItemQuantity(recordId: recordId,
                                                                   item: aliment,
                                                                   newGrams: grams)
                if !updated {
                    AppLogger.database.info("Journal updateQuantity: item introuvable/inéditable, rien écrit")
                }
                Self.signalerEcriture()
                await load()
                Self.postJournalChanged()
            } catch {
                ToastService.shared.confirmer("Quantité non enregistrée. Vérifie ta connexion et réessaie.")
                AppLogger.database.warning("Journal updateQuantity failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Ajouter un repas

    nonisolated static let prefixeProvisoire = "ajout-"

    /// Ajoute un aliment de la recherche au créneau donné. `false` si la fiche
    /// est incomptable (produit sans calories connues) : rien n'est ajouté.
    @discardableResult
    func addFood(detail: MealJournalService.FoodDetail,
                 grams: Double,
                 slot: MealJournalService.MealSlot) async -> Bool {
        guard let entry = MealJournalService.entry(for: detail, grams: grams) else { return false }
        return ajouterRepas([entry], slot: slot) != nil
    }

    /// Le repas entre dans la journée affichée à l'instant du geste ; il
    /// s'enregistre derrière. nil : personne n'est connecté, ou rien à ajouter.
    @discardableResult
    func ajouterRepas(_ aliments: [MealJournalService.FoodEntry],
                      slot: MealJournalService.MealSlot,
                      annulable: Bool = false) -> MealJournalService.MealRecord? {
        guard let userId = AuthService.shared.cachedCurrentUserIdString, !aliments.isEmpty else { return nil }
        // Le jour et l'heure du geste, pas ceux de son tour.
        let repas = Self.provisoire(aliments, slot: slot, quand: horodatageDeSaisie(slot: slot))
        poser(repas, userId: userId, annulable: annulable)
        return repas
    }

    nonisolated static func provisoire(_ aliments: [MealJournalService.FoodEntry],
                                       slot: MealJournalService.MealSlot,
                                       quand: Date) -> MealJournalService.MealRecord {
        let totaux = MealJournalService.aggregatesFromItems(aliments)
        // Un aliment seul s'enregistre avec ses propres chiffres (`insertFood`).
        let seul = aliments.count == 1 ? aliments.first : nil
        return MealJournalService.MealRecord(
            id: prefixeProvisoire + UUID().uuidString,
            consumedAt: quand,
            slot: slot,
            items: aliments,
            macros: seul?.macros ?? totaux.macros,
            micros: seul?.micros ?? totaux.micros
        )
    }

    private func poser(_ repas: MealJournalService.MealRecord, userId: String,
                       annulable: Bool = false, renvoi: Bool = false) {
        // Rangé sur le téléphone avant de partir : une app fermée au milieu de
        // l'envoi ne perd pas le repas.
        FileDesRepas.garder(repas, userId: userId)
        enAttente.append(repas)
        ajouts.send(NouvelAjout(repas: repas, annulable: annulable))
        enFile { [self] in await enregistrer(repas, userId: userId, renvoi: renvoi) }
    }

    private func enregistrer(_ repas: MealJournalService.MealRecord, userId: String, renvoi: Bool) async {
        // Annulé avant d'être parti.
        guard enAttente.contains(where: { $0.id == repas.id }) else { return }
        // Le renvoi automatique s'en est chargé : la relecture le rendra.
        guard FileDesRepas.prendre(repas.id) else {
            enAttente.removeAll { $0.id == repas.id }
            await load()
            return
        }
        envois.insert(repas.id)
        defer {
            envois.remove(repas.id)
            FileDesRepas.laisser(repas.id)
        }
        do {
            // Un premier envoi a pu arriver malgré l'erreur : on regarde d'abord.
            var dejaLa = false
            if renvoi {
                dejaLa = try await FileDesRepas.estAuServeur(repas, userId: userId, sauf: Set(identifiants.values))
            }
            if !dejaLa {
                try await TacheProtegee.executer("Ajout d'un repas") {
                    try await FileDesRepas.envoyer(repas, userId: userId)
                }
            }
            FileDesRepas.noterParti(repas.id, userId: userId)
            Self.signalerEcriture()
            enregistres.insert(repas.id)
            if !renvoi { DecouverteWidgets.repasEnregistre(pour: userId) }
            // Un repas cherché compte dans la série comme un repas dicté ou
            // photographié (il n'y comptait pas avant la 2.2.0).
            if Calendar.current.isDateInToday(repas.consumedAt) {
                GamificationService.shared.recordCheckin()
            }
            await load()
            Self.postJournalChanged()
        } catch {
            AppLogger.database.report(error, context: "Journal ajout d'un repas")
            enAttente.removeAll { $0.id == repas.id }
            // Déconnecté entre-temps : il attend, rangé sous SON compte.
            guard AuthService.shared.cachedCurrentUserIdString == userId else { return }
            nonEnregistres.append(repas)
            ajoutsRates.send(repas.id)
            HapticService.shared.warning()
        }
    }

    /// Renvoie les repas que le serveur n'avait pas pris.
    func renvoyerLesRepas() {
        guard let userId = AuthService.shared.cachedCurrentUserIdString else { return }
        let aRenvoyer = nonEnregistres
        nonEnregistres = []
        for repas in aRenvoyer { poser(repas, userId: userId, renvoi: true) }
    }

    func oublierLesRepasNonEnregistres() {
        sortirDeLaFile(Set(nonEnregistres.map(\.id)))
        nonEnregistres = []
    }

    /// Annule un repas ajouté à l'instant : il quitte l'écran tout de suite, et
    /// le serveur s'il y était déjà.
    func annuler(_ repas: MealJournalService.MealRecord) {
        if enAttente.contains(where: { $0.id == repas.id }),
           !enregistres.contains(repas.id), !envois.contains(repas.id) {
            enAttente.removeAll { $0.id == repas.id }
            sortirDeLaFile([repas.id])
            return
        }
        Task { await delete(MealJournalRow(record: repas, itemIndex: nil)) }
    }

    /// Les repas partis vers le serveur : on ne peut plus les retenir, il faut
    /// les retirer après.
    private var envois: Set<String> = []

    /// Un repas dicté est déjà enregistré quand sa feuille redescend : il
    /// s'affiche sans attendre la relecture, qui le remplacera.
    func accueillir(_ repas: MealJournalService.MealRecord) {
        enAttente.append(repas)
        enregistres.insert(repas.id)
        // La prochaine lecture doit le contenir : jamais une réponse d'avant.
        Self.signalerEcriture()
    }

    /// Le journal a changé (ajout/suppression) → mêmes écouteurs que la fin
    /// d'un scan (accueil Scan, Bilan, Suivi, Plan rechargent leurs données).
    /// Nom hérité : `.healthmapMealScanned` signifie « journal modifié ».
    /// L'écriture a déjà été signalée (`signalerEcriture`) avant la relecture :
    /// les autres écrans réutilisent celle-ci au lieu d'en relancer une.
    private static func postJournalChanged() {
        NotificationCenter.default.post(name: .healthmapMealScanned, object: nil)
    }

    // MARK: - Totaux du jour

    var totalCalories: Int { meals.reduce(0) { $0 + $1.macros.calories } }
    var totalProteins: Double { meals.reduce(0) { $0 + $1.macros.proteins } }
    var totalCarbs: Double { meals.reduce(0) { $0 + $1.macros.carbs } }
    var totalFats: Double { meals.reduce(0) { $0 + $1.macros.fats } }
    var totalFiber: Double { meals.reduce(0) { $0 + $1.macros.fiber } }

    // MARK: - Par créneau

    func meals(in slot: MealJournalService.MealSlot) -> [MealJournalService.MealRecord] {
        meals.filter { $0.slot == slot }
    }

    func calories(in slot: MealJournalService.MealSlot) -> Int {
        meals(in: slot).reduce(0) { $0 + $1.macros.calories }
    }

    /// Lignes affichables du créneau : une par ALIMENT quand le repas porte
    /// le détail (scans photo récents), une par repas entier sinon
    /// (legacy / ajout manuel) — voir `MealJournalRow`.
    func rows(in slot: MealJournalService.MealSlot) -> [MealJournalRow] {
        meals(in: slot).flatMap { record -> [MealJournalRow] in
            guard record.hasItemDetail else {
                return [MealJournalRow(record: record, itemIndex: nil)]
            }
            return record.items.indices.map { MealJournalRow(record: record, itemIndex: $0) }
        }
    }

    // MARK: - Jour sélectionné (page d'accueil Scan)

    /// Repas du jour sélectionné, triés chronologiquement. Recalculé à chaque
    /// accès → suit `selectedDay` et tout rechargement (ex. après un scan).
    /// Puise dans la quinzaine ET dans les mois plus anciens chargés à la
    /// demande par le calendrier.
    var dayMeals: [MealJournalService.MealRecord] {
        if let cacheDayMeals { return cacheDayMeals }
        let jour = repasCharges
            .filter { cal.isDate($0.consumedAt, inSameDayAs: selectedDay) }
            .sorted { $0.consumedAt < $1.consumedAt }
        cacheDayMeals = jour
        return jour
    }

    /// Les moments du jour où quelque chose est noté, dans l'ordre de lecture :
    /// une ligne par moment. Calculé une fois par état, comme `dayMeals`.
    var dayRepas: [RepasDuCreneau] {
        if let cacheDayRepas { return cacheDayRepas }
        let lignes = RepasDuCreneau.lignes(dayMeals)
        cacheDayRepas = lignes
        return lignes
    }

    /// Le même moment, la veille du jour affiché. nil : rien n'y est noté.
    func laVeille(_ slot: MealJournalService.MealSlot) -> RepasDuCreneau? {
        let lignes: [RepasDuCreneau]
        if let cacheVeille {
            lignes = cacheVeille
        } else {
            let veille = cal.date(byAdding: .day, value: -1, to: selectedDay) ?? selectedDay
            lignes = RepasDuCreneau.lignes(
                repasCharges
                    .filter { cal.isDate($0.consumedAt, inSameDayAs: veille) }
                    .sorted { $0.consumedAt < $1.consumedAt }
            )
            cacheVeille = lignes
        }
        return lignes.first { $0.slot == slot }
    }

    /// Les cinq totaux du jour en UNE passe. Ils étaient calculés chacun de leur
    /// côté, donc cinq parcours de `dayMeals` au lieu d'un.
    private var dayTotaux: (kcal: Int, prot: Double, carb: Double, fat: Double, fiber: Double) {
        if let cacheDayTotaux { return cacheDayTotaux }
        var t = (kcal: 0, prot: 0.0, carb: 0.0, fat: 0.0, fiber: 0.0)
        for repas in dayMeals {
            t.kcal += repas.macros.calories
            t.prot += repas.macros.proteins
            t.carb += repas.macros.carbs
            t.fat += repas.macros.fats
            t.fiber += repas.macros.fiber
        }
        cacheDayTotaux = t
        return t
    }

    /// Lignes affichables d'un créneau POUR LE JOUR SÉLECTIONNÉ. `rows(in:)`
    /// reste sur aujourd'hui : c'est ce que lisent les écrans sans navigation
    /// par date.
    func dayRows(in slot: MealJournalService.MealSlot) -> [MealJournalRow] {
        dayMeals
            .filter { $0.slot == slot }
            .flatMap { record -> [MealJournalRow] in
                guard record.hasItemDetail else {
                    return [MealJournalRow(record: record, itemIndex: nil)]
                }
                return record.items.indices.map { MealJournalRow(record: record, itemIndex: $0) }
            }
    }

    func dayCalories(in slot: MealJournalService.MealSlot) -> Int {
        dayMeals.filter { $0.slot == slot }.reduce(0) { $0 + $1.macros.calories }
    }

    // MARK: - Totaux du jour sélectionné

    var dayCalories: Int { dayTotaux.kcal }
    var dayProteins: Double { dayTotaux.prot }
    var dayCarbs: Double { dayTotaux.carb }
    var dayFats: Double { dayTotaux.fat }
    var dayFiber: Double { dayTotaux.fiber }

    /// Part du besoin couverte aujourd'hui pour un micronutriment : somme des
    /// `pctRDA` des repas du jour portant cet id, plafonnée à 100 (formule
    /// canonique, alignée sur WeekScoreEngine / SuiviEngineV4).
    func dayMicroPct(_ id: String) -> Int {
        if let connu = cacheDayMicroPct[id] { return connu }
        let sum = dayMeals
            .flatMap { $0.micros }
            .filter { $0.id == id }
            .reduce(0) { $0 + $1.pctRDA }
        let pct = min(100, sum)
        cacheDayMicroPct[id] = pct
        return pct
    }

    /// Ids des micronutriments présents dans les repas du jour, en ordre
    /// canonique (NutrientData.all) puis le reste (ids hors catalogue, triés).
    var dayNutrientIds: [String] {
        if let cacheDayNutrientIds { return cacheDayNutrientIds }
        let present = Set(dayMeals.flatMap { $0.micros }.map(\.id))
        let canonical = NutrientData.all.map(\.id.rawValue).filter { present.contains($0) }
        let rest = present.subtracting(canonical).sorted()
        let ids = canonical + rest
        cacheDayNutrientIds = ids
        return ids
    }

    // MARK: - Navigation jour par jour (sans borne)

    /// Rien ne borne plus la navigation, ni en arrière ni en avant (retour
    /// utilisateurs du 11 sept. 2026). Deux raisons concrètes : relire une
    /// semaine passée, et surtout saisir le repas du soir après minuit — il faut
    /// alors pouvoir revenir d'un jour, et préparer les jours suivants.
    /// Conservé pour les appelants historiques : il n'y a plus de jour
    /// interdit.
    var canGoNext: Bool { true }

    func goPrevDay() { basculerSur(decale(-1)) }
    func goNextDay() { basculerSur(decale(1)) }

    private func decale(_ jours: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: jours, to: selectedDay) ?? selectedDay
    }

    /// Change le jour AFFICHÉ tout de suite — un chevron doit répondre au doigt
    /// — et complète la fenêtre en arrière-plan si elle ne couvre pas ce jour.
    private func basculerSur(_ date: Date) {
        let jour = Calendar.current.startOfDay(for: date)
        selectedDay = jour
        Task { [weak self] in await self?.chargerArchiveSiBesoin(pour: jour) }
    }

    // MARK: - Calendrier (journal du jour)

    /// Va à une date QUELCONQUE et charge ce qu'il faut pour l'afficher.
    func allerAuJour(_ date: Date) async {
        let jour = Calendar.current.startOfDay(for: date)
        selectedDay = jour
        await chargerArchiveSiBesoin(pour: jour)
    }

    /// Charge le mois du jour demandé s'il tombe hors de la fenêtre déjà en
    /// main, en arrière comme en avant. On charge par MOIS entier : le
    /// calendrier affiche un mois à la fois, et une requête par jour feuilleté
    /// serait absurde.
    func chargerArchiveSiBesoin(pour date: Date) async {
        let cal = Calendar.current
        let jour = cal.startOfDay(for: date)
        // Bornes encore fictives : la quinzaine d'abord (elle couvre déjà le
        // jour affiché), l'archive ensuite seulement si elle manque.
        if !quinzaineChargee {
            await load()
            guard quinzaineChargee else { return }
        }
        let versLePasse = jour < jourLePlusAncienCharge
        let versLeFutur = jour >= jourLePlusRecentCharge
        guard versLePasse || versLeFutur else { return }
        guard let userId = AuthService.shared.cachedCurrentUserIdString else { return }
        guard let debutMois = cal.date(from: cal.dateComponents([.year, .month], from: jour)),
              let finMois = cal.date(byAdding: DateComponents(month: 1), to: debutMois) else { return }

        // La plage demandée recouvre volontairement la fenêtre déjà chargée :
        // le dédoublonnage par `id` s'en charge, et on évite un trou d'un jour
        // à la jointure.
        let from = versLePasse ? debutMois : jourLePlusRecentCharge
        let to = versLePasse ? jourLePlusAncienCharge : finMois
        guard from < to else { return }

        chargeLArchive = true
        defer { chargeLArchive = false }
        do {
            let horsFenetre = try await service.loadRange(userId: userId, from: from, to: to)
            let dejaLa = Set(repasCharges.map(\.id))
            archives.append(contentsOf: horsFenetre.filter { !dejaLa.contains($0.id) })
            if lectureEchouee { lectureEchouee = false }
            await chargerCompositions()
            if versLePasse {
                jourLePlusAncienCharge = min(jourLePlusAncienCharge, debutMois)
            } else {
                jourLePlusRecentCharge = max(jourLePlusRecentCharge, finMois)
            }
        } catch {
            if !Self.estUneAnnulation(error) { lectureEchouee = true }
            AppLogger.database.warning("Archive journal indisponible: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Libellés du jour

    /// Libellé principal : Aujourd'hui / Hier / Avant-hier / Demain /
    /// Après-demain / date courte.
    var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(selectedDay) { return "Aujourd'hui" }
        if cal.isDateInYesterday(selectedDay) { return "Hier" }
        if cal.isDateInTomorrow(selectedDay) { return "Demain" }
        if ecartEnJours == -2 { return "Avant-hier" }
        if ecartEnJours == 2 { return "Après-demain" }
        return Self.shortDayFormatter.string(from: selectedDay)
    }

    /// Sous-libellé : « il y a N jours » / « dans N jours » quand le libellé est
    /// déjà une date, sinon la date courte (ex. « dim. 5 juil. »).
    var daySub: String {
        if ecartEnJours <= -3 { return "il y a \(-ecartEnJours) jours" }
        if ecartEnJours >= 3 { return "dans \(ecartEnJours) jours" }
        return Self.shortDayFormatter.string(from: selectedDay)
    }

    /// Écart signé entre le jour affiché et aujourd'hui : négatif dans le passé,
    /// positif dans le futur.
    private var ecartEnJours: Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: selectedDay).day ?? 0
    }

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f
    }()

    // MARK: - Phrases de synthèse (pures — testables sans I/O)

    /// En-tête de la carte « apports du jour » : nomme les 1-2 apports les plus
    /// bas (< 60 % du besoin). Tout couvert → message positif. Aucun item →
    /// invite à scanner (aujourd'hui) ou constat neutre (jour passé). Formulation
    /// sans article de genre (« ton apport en … ») + relative au jour sélectionné.
    nonisolated static func dayMicroHeadline(_ items: [(id: String, pct: Int)], isToday: Bool) -> String {
        let low = items.filter { $0.pct < 60 }.sorted { $0.pct < $1.pct }
        func label(_ id: String) -> String { (NutrientData.definition(for: id)?.label ?? id).lowercased() }
        let quand = isToday ? "aujourd'hui" : "ce jour-là"
        switch low.count {
        case 0:
            if items.isEmpty {
                return isToday
                    ? "Scanne un repas pour suivre tes apports du jour."
                    : "Aucun repas enregistré ce jour-là."
            }
            return "Tes apports du jour sont bien couverts."
        case 1:
            return "Ton apport en \(label(low[0].id)) est en retard \(quand)."
        default:
            return "Tes apports en \(label(low[0].id)) et \(label(low[1].id)) sont en retard \(quand)."
        }
    }

    /// En-tête de la carte macros : nomme la macro la plus en retard (plus grand
    /// écart cible − apport, en grammes). Rien à combler → journée équilibrée.
    /// Prescriptif pour aujourd'hui (« vise … de plus »), rétrospectif pour un
    /// jour passé (« il manquait … »).
    nonisolated static func dayMacroHeadline(
        prot: (g: Double, target: Int?),
        carb: (g: Double, target: Int?),
        fat: (g: Double, target: Int?),
        fiber: (g: Double, target: Int?),
        isToday: Bool
    ) -> String {
        func gap(_ m: (g: Double, target: Int?)) -> Double {
            guard let t = m.target, t > 0 else { return 0 }
            return max(0, Double(t) - m.g)
        }
        let macros: [(name: String, gap: Double)] = [
            ("protéines", gap(prot)),
            ("glucides", gap(carb)),
            ("lipides", gap(fat)),
            ("fibres", gap(fiber)),
        ]
        guard let worst = macros.max(by: { $0.gap < $1.gap }), worst.gap >= 1 else {
            return isToday ? "Équilibré aujourd'hui." : "Journée équilibrée."
        }
        let g = Int(worst.gap.rounded())
        return isToday
            ? "Vise \(g) g de \(worst.name) de plus aujourd'hui."
            : "Il manquait \(g) g de \(worst.name) ce jour-là."
    }
}

// MARK: - Un moment du jour (la liste « Tes repas »)

/// Tout ce qui a été noté pour UN moment de la journée. Pur et testable.
struct RepasDuCreneau: Identifiable, Equatable {
    let slot: MealJournalService.MealSlot
    /// « Poulet rôti, riz, haricots et 2 autres », sinon le nom du moment.
    let nom: String
    let kcal: Int
    let saisies: [MealJournalService.MealRecord]

    var id: MealJournalService.MealSlot { slot }

    static func lignes(_ repas: [MealJournalService.MealRecord]) -> [RepasDuCreneau] {
        MealJournalService.MealSlot.ordreJournal.compactMap { slot in
            let saisies = repas.filter { $0.slot == slot }
            guard !saisies.isEmpty else { return nil }
            let resume = FicheRepas.resume(saisies.flatMap(\.foods))
            return RepasDuCreneau(
                slot: slot,
                nom: resume.isEmpty ? slot.titreJournal : resume,
                kcal: saisies.reduce(0) { $0 + $1.macros.calories },
                saisies: saisies
            )
        }
    }
}

// MARK: - Ligne du journal (une par aliment quand le détail existe)

/// Une ligne affichable du journal : UN aliment d'un repas riche, ou le repas
/// entier quand le détail par aliment n'existe pas (legacy / ajout manuel).
/// Hors de `MealJournalViewModel` (donc hors @MainActor) — pure et testable.
struct MealJournalRow: Identifiable, Equatable {
    let record: MealJournalService.MealRecord
    /// Index dans `record.items` — nil = ligne « repas entier ».
    let itemIndex: Int?

    var id: String { itemIndex.map { "\(record.id)#\($0)" } ?? record.id }

    var name: String {
        if let i = itemIndex, record.items.indices.contains(i) {
            return record.items[i].name
        }
        let joined = record.foods.prefix(3).joined(separator: ", ")
        return joined.isEmpty ? "Repas" : joined
    }

    /// Portion en grammes — nil = inconnue (jamais inventée, pas affichée).
    var grams: Double? {
        guard let i = itemIndex, record.items.indices.contains(i) else { return nil }
        return record.items[i].portionG
    }

    var calories: Int {
        if let i = itemIndex, record.items.indices.contains(i) {
            return record.items[i].macros?.calories ?? 0
        }
        return record.macros.calories
    }

    /// Macros affichées : celles de l'aliment pour une ligne item, celles du
    /// repas entier pour une ligne agrégée.
    var macros: MealJournalService.MealMacros {
        if let i = itemIndex, record.items.indices.contains(i),
           let m = record.items[i].macros {
            return m
        }
        return record.macros
    }

    /// Id du 1er micro apporté — sert d'icône à la ligne (fourchette sinon).
    var iconMicroId: String? {
        if let i = itemIndex, record.items.indices.contains(i),
           let first = record.items[i].micros?.first {
            return first.id
        }
        return record.micros.first?.id
    }

    /// La suppression retire-t-elle le repas entier ? (ligne agrégée, ou
    /// dernier aliment du repas)
    var deletesWholeRecord: Bool {
        itemIndex == nil || record.items.count == 1
    }

    /// Ligne « repas entier » sans détail par aliment.
    var isAggregate: Bool { itemIndex == nil }

    /// La quantité est-elle modifiable ? (item avec une portion de base
    /// exploitable pour le re-scaling — jamais de base inventée)
    var isQuantityEditable: Bool {
        guard let i = itemIndex, record.items.indices.contains(i),
              let g = record.items[i].portionG else { return false }
        return g > 0 && record.items[i].macros != nil
    }
}
