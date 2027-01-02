import Combine
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import Supabase

struct ScanQuotaPresentation: Equatable {
    let remaining: Int
    let total: Int

    var used: Int { max(0, total - remaining) }

    init(remaining: Int, dailyLimit: Int?) {
        let resolvedTotal = max(1, dailyLimit ?? max(3, remaining))
        total = resolvedTotal
        self.remaining = min(max(0, remaining), resolvedTotal)
    }
}

/// Matrice bilan × premium — qui voit QUOI autour du quota de scans (V10) :
///
/// ```
///                      | bilan non fait | bilan fait
///  gratuit — compteur  |     rien       | oui (x/3)
///  gratuit — porte     |     rien       | oui (mur + tap pastille → paywall)
///  premium — compteur  |     rien       | oui (x/30)
///  premium — porte     |     rien       | JAMAIS
/// ```
///
/// « Compteur » = information neutre (pastille header, `QuotaMeter`).
/// « Porte » = incitation paywall (`QuotaWall`, tap de la pastille épuisée).
/// Avant le bilan, aucune trace premium à l'écran (décision fondateur V12a —
/// `premiumVisible`) ; un abonné n'est jamais confronté à une porte : à bout
/// de quota il lit un message honnête « ça se recharge demain » (V10 #1).
///
/// Exception (Arthur, 7 oct. 2026) : le MOMENT où une limite tombe (429 du
/// serveur, appui sur un bouton dont le quota est épuisé) ouvre la feuille
/// Premium « Oups ! » (`LimiteDuJour`) pour TOUT non-abonné, bilan fait ou
/// non : un message d'erreur seul était une impasse. La matrice ci-dessus
/// régit ce qui est affiché en permanence, pas cet événement.
enum ScanQuotaUI {
    /// Le compteur (pastille + QuotaMeter) s'affiche dès que le bilan est fait
    /// ET que le serveur a communiqué un quota — premium inclus.
    static func meterVisible(bilanComplete: Bool, remaining: Int?) -> Bool {
        bilanComplete && remaining != nil
    }

    /// La porte paywall (mur de quota, tap de la pastille épuisée) n'existe
    /// que pour un non-premium ayant fait son bilan (= `premiumVisible`).
    static func gateEnabled(bilanComplete: Bool, isPremium: Bool) -> Bool {
        bilanComplete && !isPremium
    }
}

@MainActor
final class MealScanViewModel: ObservableObject {

    // MARK: - State
    /// Photo BRUTE de l'appareil (JPEG q0.95, non redimensionné) : c'est la
    /// matière de l'analyse, jamais la matière de l'affichage. Les vues lisent
    /// `apercuPhoto`, posé avec elle, jamais l'une sans l'autre (`preparerPhoto`).
    @Published private(set) var selectedImage: Data?
    /// La photo arrive (parfois d'iCloud) et se décode : la page le montre,
    /// au lieu de rester immobile comme si le toucher n'avait rien fait.
    @Published private(set) var photoEnPreparation = false
    private var preparationPhoto: Task<Void, Never>?
    private var delaiPhoto: Task<Void, Never>?
    /// Version DÉCODÉE UNE FOIS et réduite à la taille d'écran de la photo
    /// sélectionnée. Les vues appelaient `UIImage(data:)` dans leur corps : à
    /// chaque passe de rendu, un JPEG plein format était re-décodé sur le
    /// thread principal — un hoquet visible à chaque ouverture de sous-feuille
    /// du résultat de scan.
    @Published private(set) var apercuPhoto: UIImage?
    @Published private(set) var isAnalyzing = false
    /// Début de l'attente, pour dire à la personne où elle en est.
    @Published private(set) var analyseDepuis: Date?
    @Published private(set) var analysisResult: MealAnalysisResult?
    /// La feuille du résultat : demandée, refermée, ou avalée par iOS.
    @Published private(set) var presentation = PresentationDuResultat()
    @Published private(set) var errorMessage: String?
    /// Ce que la personne peut faire après `errorMessage`.
    @Published private(set) var suiteErreur: SuiteErreur = .reessayer
    /// Annulée, ratée, ou l'onglet a changé : la photo reste sur la page, mais
    /// elle n'empêche plus rien d'autre de s'ouvrir.
    @Published private var enPause = false
    @Published var selectedTab: MealScanTab = .analyze
    /// Scans restants aujourd’hui, renvoyés par la fonction pour TOUS les
    /// tiers (gratuit 3/j, premium 30/j) ; nil tant que le serveur n’a rien
    /// dit. Le cache n’est réutilisé que le jour où il a été reçu.
    @Published var scansRemaining: Int?
    @Published var scanDailyLimit: Int?
    /// Passe à true quand le quota gratuit est épuisé → la vue ouvre le paywall.
    @Published var quotaExhausted = false

    /// Tenu à jour par la page : le Journal est affiché, l'app est devant et
    /// aucune autre de ses feuilles n'est ouverte.
    var ecranLibre = false {
        didSet { if ecranLibre, !oldValue { presenterSiPossible() } }
    }

    enum SuiteErreur: Equatable {
        /// Relancer avec la même photo.
        case reessayer
        /// Cette photo-là ne passera jamais : il en faut une autre.
        case autrePhoto
        /// Rien à refaire aujourd'hui (quota d'un abonné).
        case compris
    }

    /// Une demande partie au serveur, qu'on la regarde encore ou non.
    private struct EnvoiPhoto {
        let id = UUID()
        let compte: String?
        let photo: Data
        let vignette: UIImage?
        let besoins: [String]
        /// Aucun score personnel (pas de bilan) : repères génériques.
        let sansScores: Bool
        let tache: Task<EdgeMealResponse, Error>
    }

    private let services: ServicesScan
    private var envoi: EnvoiPhoto?
    /// La photo réduite et encodée : relancer envoie EXACTEMENT la même, que le
    /// serveur reconnaît (il ne l'analyse, et ne la compte, qu'une fois).
    private var photoPrete: String?
    /// Avance à chaque annulation, retrait ou nouvelle photo : une réponse qui
    /// revient avec un vieux numéro n'a plus d'écran à remplir.
    private var regard = 0
    private var suiviDuJour: Set<AnyCancellable> = []

    init(services: ServicesScan = ServicesScan()) {
        self.services = services
        relireLeQuotaDuJour()
        // App gardée ouverte la nuit : « scans épuisés » restait affiché le
        // lendemain, et le bouton Photo ouvrait l'offre au lieu de l'appareil.
        for nom in [UIApplication.willEnterForegroundNotification, Notification.Name.NSCalendarDayChanged] {
            NotificationCenter.default.publisher(for: nom)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.relireLeQuotaDuJour()
                    }
                }
                .store(in: &suiviDuJour)
        }
    }

    /// Le compteur gardé sur l'appareil ne vaut que pour ce compte, et pour
    /// aujourd'hui : sinon la personne suivante héritait des scans épuisés de
    /// la précédente.
    private func relireLeQuotaDuJour() {
        let defaults = UserDefaults.standard
        if let recu = defaults.object(forKey: "hm_scan_quota_date") as? Date,
           Calendar.current.isDateInToday(recu),
           defaults.string(forKey: "hm_scan_quota_compte") == services.compte() {
            scansRemaining = defaults.object(forKey: "hm_scans_remaining") as? Int
            scanDailyLimit = defaults.object(forKey: "hm_scan_daily_limit") as? Int
        } else {
            scansRemaining = nil
            scanDailyLimit = nil
            for cle in ["hm_scans_remaining", "hm_scan_daily_limit", "hm_scan_quota_date", "hm_scan_quota_compte"] {
                defaults.removeObject(forKey: cle)
            }
        }
    }

    enum MealScanTab: String, CaseIterable {
        case analyze = "Analyser un repas"
        case search = "Chercher un aliment"
    }

    // MARK: - Models

    struct MealAnalysisResult: Identifiable {
        let id = UUID()
        var detectedFoods: [String]
        /// Détail PAR aliment principal : sa contribution aux besoins de
        /// l'utilisateur (alimente les cartes teintées + jauges de l'écran scan).
        var foods: [DetectedFood]
        var macros: MacroNutrients
        var micros: [MicroNutrient]
        var advice: MealAdvice
        var warnings: [String]
        /// Identifiants des nutriments où l'utilisateur est sous le seuil
        /// (envoyés à l'IA) — sert l'en-tête « À renforcer chez toi ».
        var userNeeds: [String]
        /// Bloc contrat v2 (`scan_v2`, opt-in `contract: "v2"`) : plat nommé,
        /// couverture des besoins, apports ciblés rédigés par le serveur.
        /// nil si le serveur ne l'a pas renvoyé — l'écran scan validé reste
        /// entièrement fonctionnel sans lui.
        var scanV2: ScanV2? = nil
        /// Score déterministe du repas (0-100, `meal_scans.meal_score`).
        /// Calculé côté serveur (score.ts) et stocké depuis toujours — affiché
        /// depuis le Lot 3 (2 août 2026, il ne l'était jamais).
        var mealScore: Int? = nil
        /// Raisons du score (`score_breakdown.reasons`), rédigées en français
        /// par le serveur, préfixées "+N " (gain) ou "-N " (malus).
        var scoreReasons: [String] = []
    }

    struct MacroNutrients {
        var calories: Int
        var proteins: Double
        var carbs: Double
        var fats: Double
        var fiber: Double
    }

    struct MicroNutrient: Identifiable {
        let id = UUID()
        var nutrientId: String
        var label: String
        var emoji: String
        var pctRDA: Int
        var isDeficiency: Bool
        /// Quantité réelle (Lot 3 — transparence) : le serveur l'envoie depuis
        /// toujours, l'UI n'affichait que des %.
        var amount: Double? = nil
        var unit: String? = nil
    }

    /// Un aliment principal détecté dans le plat + ce qu'il apporte aux besoins
    /// de l'utilisateur. La couleur de sa carte est dérivée de `status`.
    struct DetectedFood: Identifiable {
        let id = UUID()
        var name: String
        var emoji: String
        var contributions: [FoodContribution]
        /// Macros de CET aliment (toujours affichées — gratuit).
        var macros: FoodMacros
        /// Forces nutritionnelles réelles de l'aliment (vitamines/minéraux où il
        /// est riche, même hors besoins) — section premium du détail.
        var topNutrients: [FoodContribution]
        /// Confiance de détection du modèle vision (0-1). Lot 3 : affichée dans
        /// la fiche détail pour la transparence (« reconnu à N % »).
        var confidence: Double? = nil
        /// Classe NOVA CIQUAL (4 = ultra-transformé, pénalise le meal_score).
        var novaClass: Int? = nil

        var isUltraProcessed: Bool { (novaClass ?? 1) >= 4 }

        /// Système couleur validé : vert = couvre un besoin (apport ≥ 40 %),
        /// ambre = apport à renforcer (15–39 %), neutre = n'aide aucun besoin
        /// du moment. Basé sur le meilleur apport parmi les besoins couverts.
        var status: FoodStatus {
            guard let best = contributions.map(\.pctRDA).max() else { return .neutral }
            if best >= 40 { return .covers }
            if best >= 15 { return .weak }
            return .neutral
        }
    }

    /// Macros d'un aliment pour la portion vue.
    struct FoodMacros {
        var calories: Int
        var proteins: Double
        var carbs: Double
        var fats: Double
        var fiber: Double
    }

    /// Apport d'un aliment à UN besoin de l'utilisateur (part des besoins du
    /// jour couverte par cet aliment seul).
    struct FoodContribution: Identifiable {
        let id = UUID()
        var nutrientId: String
        var label: String
        var pctRDA: Int
        /// Quantité réelle pour la portion vue (Lot 3 — transparence).
        var amount: Double? = nil
        var unit: String? = nil
    }

    enum FoodStatus {
        case covers   // couvre un besoin
        case weak     // apport à renforcer
        case neutral  // n'aide pas les besoins du moment
    }

    struct MealAdvice {
        var coversDeficiencies: [String]
        var suggestedAdditions: [String]
        var swaps: [String]
    }

    // MARK: - Edge Function Response DTOs (Decodable)

    // Forme RÉELLE de la réponse (vérifiée en prod le 4 juillet 2026) :
    // { scan: <ligne meal_scans>, scan_v2, from_cache, rate_limit } — les champs
    // legacy (detected_foods/macros/micros) vivent SOUS `scan`, pas en racine.
    // L'ancien DTO les lisait en racine → cartes d'aliments et macros vides.
    struct EdgeMealResponse: Decodable {
        let scan: EdgeScan?
        let scanV2: ScanV2?
        let fromCache: Bool?
        let rateLimit: EdgeRateLimit?
        let error: String?

        enum CodingKeys: String, CodingKey {
            case scan, error
            case scanV2 = "scan_v2"
            case fromCache = "from_cache"
            case rateLimit = "rate_limit"
        }
    }

    struct EdgeRateLimit: Decodable {
        let remaining: Int?
        let dailyLimit: Int?

        enum CodingKeys: String, CodingKey {
            case remaining
            case dailyLimit = "daily_limit"
        }
    }

    /// Ligne `meal_scans` renvoyée sous la clé `scan`. Valeurs par aliment dans
    /// `detected_foods[].micros`, totaux dans `macros`/`micros`.
    struct EdgeScan: Decodable {
        /// id de la row insérée — clé de la vignette locale (MealThumbnailStore).
        let id: String?
        let detectedFoods: [EdgeDetectedFood]?
        let macros: EdgeMacros?
        let micros: [EdgeMicro]?
        let mealScore: Int?
        let scoreBreakdown: EdgeScoreBreakdown?
        let perfectMix: EdgePerfectMix?

        enum CodingKeys: String, CodingKey {
            case id
            case detectedFoods = "detected_foods"
            case macros, micros
            case mealScore = "meal_score"
            case scoreBreakdown = "score_breakdown"
            case perfectMix = "perfect_mix"
        }
    }

    /// Décomposition du score (score.ts) — seuls `total` et `reasons` servent
    /// à l'UI ; les autres champs de la colonne sont ignorés volontairement.
    struct EdgeScoreBreakdown: Decodable {
        let total: Int?
        let reasons: [String]?
    }

    struct EdgeDetectedFood: Decodable {
        let nameFr: String?
        let portionG: Double?
        let micros: [EdgeMicro]?
        let macros: EdgeFoodMacros?   // macros de CET aliment (kcal + prot/carbs/fat/fiber)
        /// Confiance vision 0-1 + classe NOVA (Lot 3 — transparence).
        let confidence: Double?
        let novaClass: Int?

        enum CodingKeys: String, CodingKey {
            case nameFr = "name_fr"
            case portionG = "portion_g"
            case micros
            case macros
            case confidence
            case novaClass = "nova_class"
        }
    }

    /// Macros par aliment renvoyées par le backend (déterministes, CIQUAL × portion).
    struct EdgeFoodMacros: Decodable {
        let calories: Int?
        let proteins: Double?
        let carbs: Double?
        let fats: Double?
        let fiber: Double?
    }

    struct EdgeMacros: Decodable {
        let calories: Int?
        let proteins: Double?
        let carbs: Double?
        let fats: Double?
        let fiber: Double?
    }

    /// Micro-nutriment (agrégé ou par aliment). La fonction émet
    /// `{ id, unit, amount, pctRDA }` — ids = catalogue NutrientData.
    struct EdgeMicro: Decodable {
        let id: String?
        let unit: String?
        let amount: Double?
        let pctRDA: Int?
    }

    struct EdgePerfectMix: Decodable {
        let suggestions: [EdgeSuggestion]?
        let remainingDeficits: [String]?

        enum CodingKeys: String, CodingKey {
            case suggestions
            case remainingDeficits = "remaining_deficits"
        }
    }

    struct EdgeSuggestion: Decodable {
        let name: String?
        let fills: [String]?
    }

    // MARK: - Edge Function Request DTOs (Encodable)

    struct MealAnalyzeRequest: Encodable {
        let image: String
        let deficiencies: [String]
        /// Scores NAR déterministes (HealthCalculator) : SOURCE de la
        /// personnalisation serveur (couverture, besoins, manques, perfect_mix).
        /// Sans eux le serveur retombe sur `ai_analysis.scores`, qui peut
        /// manquer, et le scan devient impersonnel en silence (2 août 2026).
        let scores: [String: Int]
        /// "ios" -> active le quota journalier selon le tier côté serveur.
        let client: String
        /// "v2" -> opt-in contrat v2 : la fonction (version 10+) ajoute le
        /// bloc `scan_v2` à sa réponse (les anciennes versions l'ignorent).
        let contract: String
        /// Jour du repas quand le journal n'affiche PAS aujourd'hui (ISO 8601).
        /// L'Edge Function le lit déjà (`body.consumed_at`) et retombe sur
        /// `now()` s'il est absent ou illisible : le scan du jour ne l'envoie
        /// donc pas, et un déploiement plus ancien reste compatible.
        let consumedAt: String?

        enum CodingKeys: String, CodingKey {
            case image, deficiencies, scores, client, contract
            case consumedAt = "consumed_at"
        }
    }

    /// Jour sur lequel poser le prochain scan photo — piloté par la barre de
    /// jour du journal. `nil` (défaut) = aujourd'hui, le serveur horodate.
    var jourDeSaisie: Date?

    private static let isoSaisie: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// `consumed_at` à envoyer : rien pour aujourd'hui, sinon le jour choisi à
    /// l'heure canonique de son créneau (même règle que la saisie manuelle et
    /// la dictée — `MealJournalService.horodatage`).
    private var consumedAtÀEnvoyer: String? {
        guard let jourDeSaisie,
              !Calendar.current.isDateInToday(jourDeSaisie) else { return nil }
        let slot = MealJournalService.MealSlot.from(date: Date())
        return Self.isoSaisie.string(
            from: MealJournalService.horodatage(jour: jourDeSaisie, slot: slot)
        )
    }

    // MARK: - Photo choisie

    /// Au-delà, la photo n'arrivera sans doute pas (iCloud sans réseau) : on le
    /// dit, plutôt que de laisser tourner l'attente sans fin.
    nonisolated static let delaiMaxPhoto: Duration = .seconds(30)

    /// Une photo de la galerie.
    func choisirPhoto(_ item: PhotosPickerItem) {
        preparerPhoto { try? await item.loadTransferable(type: Data.self) }
    }

    /// Une photo de l'appareil.
    func recevoirPhoto(_ data: Data) {
        preparerPhoto { data }
    }

    /// L'appareil rend une image pleine taille : l'encoder prend du temps, donc
    /// hors du fil principal. La caméra se referme sans à-coup.
    func recevoirPhoto(image: UIImage) {
        preparerPhoto {
            // q0.95 : ce JPEG n'est qu'un transport vers `compressImage`, qui
            // ré-encode derrière.
            await Task.detached(priority: .userInitiated) { image.jpegData(compressionQuality: 0.95) }.value
        }
    }

    /// « Annuler » pendant que la photo arrive (iCloud) : rien d'autre ne bouge.
    func annulerLArrivee() {
        annulerPreparation()
    }

    /// Lit la photo puis la décode HORS du fil principal : une photo de 48
    /// mégapixels y figeait l'écran, longtemps sur un iPhone ancien. Une photo
    /// illisible se dit, elle ne disparaît plus en silence.
    private func preparerPhoto(_ lire: @escaping () async -> Data?) {
        annulerPreparation()
        // Une analyse encore à l'écran va au bout en silence : son repas rejoint
        // le journal. Une analyse annulée, elle, ne laisse pas de repas.
        quitterLEnvoi(isAnalyzing ? .garder : .effacer)
        analysisResult = nil
        presentation = PresentationDuResultat()
        enPause = false
        errorMessage = nil
        photoEnPreparation = true
        preparationPhoto = Task { @MainActor in
            let recue = await lire()
            let decodee = await Task.detached(priority: .userInitiated) {
                recue.flatMap { MealScanViewModel.apercu(de: $0) }
            }.value
            guard !Task.isCancelled else { return }
            finirPreparation()
            guard let photo = recue, let vignette = decodee else {
                echouer("Impossible de lire cette photo. Essaie avec une autre.", .autrePhoto)
                return
            }
            photoPrete = nil
            apercuPhoto = vignette
            selectedImage = photo
        }
        delaiPhoto = Task { @MainActor in
            try? await Task.sleep(for: Self.delaiMaxPhoto)
            guard !Task.isCancelled, photoEnPreparation else { return }
            annulerPreparation()
            echouer("Cette photo met trop de temps à arriver. Vérifie ta connexion, ou essaie avec une autre.", .autrePhoto)
        }
    }

    private func finirPreparation() {
        delaiPhoto?.cancel()
        delaiPhoto = nil
        preparationPhoto = nil
        photoEnPreparation = false
    }

    private func annulerPreparation() {
        preparationPhoto?.cancel()
        finirPreparation()
    }

    // MARK: - Où en est la photo

    /// La photo demande encore l'attention de la personne : rien d'automatique
    /// ne se pose par-dessus. Redevient toujours faux après une annulation, une
    /// erreur, un changement d'onglet ou une feuille avalée.
    var occupeLEcran: Bool {
        photoEnPreparation || isAnalyzing || presentation.demandee
            || (selectedImage != nil && analysisResult == nil && !enPause)
    }

    /// L'analyse est prête, et la feuille n'a pas (encore) pu s'ouvrir.
    var resultatEnAttente: Bool {
        analysisResult != nil && !presentation.demandee && !presentation.fermee
    }

    /// La personne a changé d'onglet : la photo l'attend, sans rien retenir.
    func mettreEnPause() {
        if selectedImage != nil { enPause = true }
    }

    func oublierLErreur() {
        errorMessage = nil
    }

    private func echouer(_ message: String, _ suite: SuiteErreur) {
        errorMessage = message
        suiteErreur = suite
        enPause = true
    }

    // MARK: - La feuille du résultat

    /// Le résultat attend que l'écran soit libre : présentée pendant qu'une
    /// autre feuille est ouverte ou se referme, iOS avale la sienne.
    private func presenterSiPossible() {
        guard resultatEnAttente, ecranLibre, services.rienNeCouvre() else { return }
        presentation.demander()
    }

    /// Une feuille du Journal vient de sortir de l'écran (`onDismiss`) : la
    /// place est libre pour le résultat qui attendait.
    func feuilleSortie() {
        guard resultatEnAttente, ecranLibre else { return }
        presentation.demander()
    }

    /// Autre onglet, retour dans l'app : la personne a la main. Même idée que
    /// la file des surcouches : ce qui a été demandé et n'est pas à l'écran a
    /// été avalé, on le redemande.
    func laPersonneReprendLaMain(a maintenant: Date = Date()) {
        if presentation.fermee {
            if services.rienNeCouvre() { resultatSorti() }
            return
        }
        guard presentation.rattraper(rienNeCouvre: services.rienNeCouvre(), a: maintenant) else {
            presenterSiPossible()
            return
        }
        // Au tour suivant : SwiftUI doit d'abord voir la présentation retombée.
        DispatchQueue.main.async { [weak self] in self?.presenterSiPossible() }
    }

    /// « Voir le résultat », si la feuille ne s'est pas ouverte d'elle-même :
    /// un doigt sur la page prouve que rien ne la couvre.
    func voirLeResultat() {
        guard resultatEnAttente else { return }
        presentation.demander()
    }

    /// La personne referme la feuille : elle redescend avec son contenu.
    func fermerLeResultat() {
        presentation.refermer()
    }

    /// La feuille est sortie de l'écran : la photo a fini son parcours.
    func resultatSorti() {
        guard presentation.fermee else { return }
        reset()
    }

    // MARK: - Image Compression

    /// Resize and compress a UIImage for upload.
    /// - Max 1568 px on longest side : c'est le plafond au-delà duquel l'API
    ///   vision redimensionne elle-même — en dessous on jette du détail utile
    ///   (truite vs cabillaud, haricots vs petits pois) pour rien.
    /// - format.scale = 1 obligatoire : sans lui, UIGraphicsImageRenderer rend
    ///   à l'échelle de l'écran (2-3×) — l'ancien code croyait envoyer 1024 px
    ///   et envoyait ~3072 px, qui dépassaient 2 Mo et déclenchaient la chute
    ///   de qualité JPEG jusqu'à 0.4, détruisant les indices d'espèce.
    /// - Qualité plancher 0.7 : le serveur accepte 5 Mo, inutile de massacrer.
    /// - Returns compressed Data or nil on failure
    nonisolated static func compressImage(_ image: UIImage) -> Data? {
        let maxDimension: CGFloat = 1568
        let size = image.size

        // Resize if needed
        let resizedImage: UIImage
        if max(size.width, size.height) > maxDimension {
            let scale = maxDimension / max(size.width, size.height)
            let newSize = CGSize(width: size.width * scale, height: size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            resizedImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            resizedImage = image
        }

        // Progressive JPEG compression (limite serveur : 5 Mo, marge gardée)
        let maxBytes = Int(3.5 * 1024 * 1024)
        for quality: CGFloat in [0.9, 0.8, 0.7] {
            if let data = resizedImage.jpegData(compressionQuality: quality) {
                if data.count <= maxBytes || quality == 0.7 {
                    return data
                }
            }
        }

        // Fallback — même plancher : en dessous, l'image ment au modèle
        return resizedImage.jpegData(compressionQuality: 0.7)
    }

    // MARK: - Analyze Photo

    /// `scores` / `alertes` : les apports estimés que l'app affiche (audit de
    /// fiabilité, 8 oct. 2026) — le scan personnalise sur EUX. `nil` :
    /// l'ancien calcul du seul questionnaire, seuil 60.
    ///
    /// Sert aussi à « Réessayer » : la photo reste, seul un geste explicite la
    /// retire.
    func analyzePhoto(scores: [String: Int]? = nil, alertes: [String]? = nil) async {
        guard let photo = selectedImage, !isAnalyzing else { return }
        regard += 1
        let vu = regard
        enPause = false
        errorMessage = nil
        isAnalyzing = true
        analyseDepuis = Date()

        // Annulée, puis relancée avec la même photo : la première demande
        // tourne encore. On l'attend de nouveau, sans payer un second scan.
        let demande: EnvoiPhoto
        if let envoi {
            demande = envoi
        } else {
            guard let neuve = await preparerLEnvoi(photo, scores: scores, alertes: alertes, vu: vu) else { return }
            envoi = neuve
            demande = neuve
        }

        let issue = await demande.tache.result
        // Annulée, retirée ou remplacée entre-temps : cette réponse n'a plus
        // d'écran.
        guard vu == regard else { return }
        envoi = nil
        arreterLAttente()
        guard services.compte() == demande.compte else {
            reset()
            return
        }
        switch issue {
        case .success(let reponse): await accueillir(reponse, demande)
        case .failure(let erreur): expliquer(erreur)
        }
    }

    /// « Annuler » pendant l'analyse : l'écran revient à l'état d'avant, photo
    /// comprise. La demande déjà partie ne peut pas se reprendre au serveur ;
    /// elle finit seule, et `analyzePhoto` la retrouve si la personne relance.
    func annulerLAnalyse() {
        guard isAnalyzing else { return }
        regard += 1
        arreterLAttente()
        errorMessage = nil
        enPause = true
        guard let quitte = envoi else { return }
        Task { @MainActor [weak self] in
            let issue = await quitte.tache.result
            guard let self, self.envoi?.id == quitte.id, !self.isAnalyzing else { return }
            switch issue {
            case .success(let reponse): self.updateScanQuota(reponse.rateLimit)
            // Ratée dans son coin : la prochaine fois, on repart à neuf.
            case .failure: self.envoi = nil
            }
        }
    }

    private func arreterLAttente() {
        isAnalyzing = false
        analyseDepuis = nil
    }

    private enum SortDuScan {
        /// Une autre photo a pris la place : ce repas-là compte quand même.
        case garder
        /// Annulée, puis retirée : ce repas ne doit pas apparaître.
        case effacer
    }

    /// La photo quitte la page alors que sa demande est partie. Le serveur
    /// enregistre le repas lui-même : on décide ici de ce qu'il devient.
    private func quitterLEnvoi(_ sort: SortDuScan) {
        regard += 1
        arreterLAttente()
        guard let quitte = envoi else { return }
        envoi = nil
        let services = self.services
        Task { @MainActor [weak self] in
            guard let reponse = try? await quitte.tache.value, reponse.error == nil,
                  services.compte() == quitte.compte else { return }
            self?.updateScanQuota(reponse.rateLimit)
            switch sort {
            case .garder:
                await MealThumbnailStore.save(photo: quitte.photo, apercu: quitte.vignette, mealId: reponse.scan?.id)
                services.noter(quitte.sansScores)
            case .effacer:
                // `fromCache` : la ligne existait avant cette demande, c'est un
                // repas déjà noté. On n'y touche pas.
                guard reponse.fromCache != true, let id = reponse.scan?.id else { return }
                do {
                    try await services.effacer(id)
                } catch {
                    AppLogger.database.report(error, context: "MealScan analyse annulée")
                }
            }
            services.prevenirLeJournal()
        }
    }

    private enum PhotoEncodee: Sendable {
        case prete(String)
        case illisible
        case tropLourde
    }

    /// Lecture, réduction, compression et encodage : tout hors du fil
    /// principal. L'encodage de quelques mégaoctets figeait l'attente.
    nonisolated private static func encoder(_ photo: Data) -> PhotoEncodee {
        guard let image = reduite(photo, cote: 1568) ?? UIImage(data: photo),
              let compressee = compressImage(image) else { return .illisible }
        // Le serveur refuse au-delà de 5 Mo.
        guard compressee.count <= 5 * 1024 * 1024 else { return .tropLourde }
        return .prete(compressee.base64EncodedString())
    }

    /// `nil` : la photo n'est pas partie (message posé, ou plus personne
    /// n'attend).
    private func preparerLEnvoi(_ photo: Data, scores: [String: Int]?, alertes: [String]?, vu: Int) async -> EnvoiPhoto? {
        if photoPrete == nil {
            let encodee = await Task.detached(priority: .userInitiated) { Self.encoder(photo) }.value
            guard vu == regard else { return nil }
            switch encodee {
            case .prete(let texte):
                photoPrete = texte
            case .illisible:
                arreterLAttente()
                echouer("Impossible de préparer cette photo. Essaie avec une autre.", .autrePhoto)
                return nil
            case .tropLourde:
                arreterLAttente()
                echouer("Cette photo est trop lourde. Essaie avec une autre.", .autrePhoto)
                return nil
            }
        }
        guard let image = photoPrete else { return nil }

        // Scores NAR locaux (déterministes) : le serveur personnalise tout le
        // scan avec. Les besoins en sont dérivés (< 60).
        let estimes = scores.flatMap { $0.isEmpty ? nil : $0 }
        let mesScores: [String: Int]
        if let estimes { mesScores = estimes } else { mesScores = await resolveUserScores() }
        guard vu == regard else { return nil }
        let besoins = estimes != nil && alertes != nil
            ? (alertes ?? [])
            : mesScores.filter { $0.value < 60 }.map { $0.key }

        let corps = MealAnalyzeRequest(
            image: image,
            deficiencies: besoins,
            scores: mesScores,
            client: "ios",
            contract: "v2",
            consumedAt: consumedAtÀEnvoyer
        )
        let envoyer = services.envoyer
        return EnvoiPhoto(
            compte: services.compte(),
            photo: photo,
            vignette: apercuPhoto,
            besoins: besoins,
            sansScores: mesScores.isEmpty,
            tache: Task { @MainActor in try await envoyer(corps) }
        )
    }

    private func accueillir(_ response: EdgeMealResponse, _ demande: EnvoiPhoto) async {
        if let brut = response.error {
            // Le texte brut de la fonction Deno n'est ni traduit ni contrôlé :
            // il part au journal, la personne lit une phrase française.
            AppLogger.analysis.warning("MealScan edge error: \(brut, privacy: .public)")
            let sansRepas = brut.lowercased().contains("not a food") || brut.lowercased().contains("analyzable")
            if sansRepas { expliquer(PanneScan.pasUnRepas) } else { expliquer(PanneScan.autre) }
            return
        }
        analysisResult = Self.resultat(de: response, besoins: demande.besoins)
        presentation = PresentationDuResultat()
        presenterSiPossible()

        // Compteur journalier : la fonction renvoie remaining + daily_limit.
        updateScanQuota(response.rateLimit)
        services.noter(demande.sansScores)
        // Vignette LOCALE de la photo : elle ne quitte jamais l'appareil
        // (meal_scans ne stocke aucune image, décision RGPD/coût). Écrite avant
        // de prévenir le journal, qui la cherche en se redessinant.
        await MealThumbnailStore.save(photo: demande.photo, apercu: demande.vignette, mealId: response.scan?.id)
        if response.scan?.id != nil, let compte = demande.compte {
            DecouverteWidgets.repasEnregistre(pour: compte)
        }
        // Le repas est DÉJÀ dans meal_scans, écrit par la fonction Edge (source
        // d'autorité). On ne réécrit donc PAS ici : on prévient les écrans.
        services.prevenirLeJournal()
    }

    /// La réponse du serveur, en français et à l'échelle de la personne.
    private static func resultat(de response: EdgeMealResponse, besoins userDeficiencies: [String]) -> MealAnalysisResult {
        // Les champs legacy vivent sous `scan`. Labels/emojis TOUJOURS depuis
        // NutrientData (règle canonique — jamais l'IA).
        let scan = response.scan
        let macros = MacroNutrients(
            calories: scan?.macros?.calories ?? 0,
            proteins: scan?.macros?.proteins ?? 0,
            carbs: scan?.macros?.carbs ?? 0,
            fats: scan?.macros?.fats ?? 0,
            fiber: scan?.macros?.fiber ?? 0
        )

        // Le serveur compte sur la référence générique : on ramène au besoin
        // de la personne, comme le Journal (`EchelleApports`).
        let facteurs = EchelleApports.facteurs()

        // Micros du repas (totaux) → jauges, ciblées sur les besoins de l'user.
        let micros: [MicroNutrient] = (scan?.micros ?? []).compactMap { m in
            guard let nid = m.id, !nid.isEmpty, let def = NutrientData.definition(for: nid) else { return nil }
            return MicroNutrient(
                nutrientId: nid,
                label: def.label,
                emoji: def.emoji,
                pctRDA: EchelleApports.pourcentage(m.pctRDA ?? 0, id: nid, facteurs: facteurs),
                isDeficiency: userDeficiencies.contains(nid),
                amount: m.amount,
                unit: m.unit
            )
        }

        // Conseils dérivés du perfect mix serveur (l'ancien champ `advice`
        // n'existe plus dans la fonction).
        let advice = MealAdvice(
            coversDeficiencies: userDeficiencies.filter { d in
                EchelleApports.pourcentage((scan?.micros ?? []).first { $0.id == d }?.pctRDA ?? 0, id: d, facteurs: facteurs) >= 25
            },
            suggestedAdditions: (scan?.perfectMix?.suggestions ?? []).compactMap { $0.name }.filter { !$0.isEmpty },
            swaps: []
        )

        // Cartes par aliment : contributions AUX BESOINS de l'user (teinte +
        // jauges) ; forces générales hors besoins dans topNutrients.
        let foods: [DetectedFood] = (scan?.detectedFoods ?? []).compactMap { f in
            guard let name = f.nameFr, !name.isEmpty else { return nil }
            let perFood: [FoodContribution] = (f.micros ?? []).compactMap { n in
                guard let nid = n.id, !nid.isEmpty, let def = NutrientData.definition(for: nid), (n.pctRDA ?? 0) > 0 else { return nil }
                return FoodContribution(
                    nutrientId: nid, label: def.label,
                    pctRDA: EchelleApports.pourcentage(n.pctRDA ?? 0, id: nid, facteurs: facteurs),
                    amount: n.amount, unit: n.unit
                )
            }
            let contributions = perFood.filter { userDeficiencies.contains($0.nutrientId) }.sorted { $0.pctRDA > $1.pctRDA }
            let tops = perFood.filter { !userDeficiencies.contains($0.nutrientId) }.sorted { $0.pctRDA > $1.pctRDA }
            let fm = FoodMacros(
                calories: f.macros?.calories ?? 0,
                proteins: f.macros?.proteins ?? 0,
                carbs: f.macros?.carbs ?? 0,
                fats: f.macros?.fats ?? 0,
                fiber: f.macros?.fiber ?? 0
            )
            return DetectedFood(name: name, emoji: "", contributions: contributions, macros: fm, topNutrients: tops,
                                confidence: f.confidence, novaClass: f.novaClass)
        }

        let detectedNames: [String] = (scan?.detectedFoods ?? []).compactMap { f in
            guard let n = f.nameFr, !n.isEmpty else { return nil }
            return n
        }

        return MealAnalysisResult(
            detectedFoods: detectedNames,
            foods: foods,
            macros: macros,
            micros: micros,
            advice: advice,
            warnings: [],
            userNeeds: userDeficiencies,
            scanV2: response.scanV2,
            mealScore: scan?.mealScore ?? scan?.scoreBreakdown?.total,
            scoreReasons: scan?.scoreBreakdown?.reasons ?? []
        )
    }

    // MARK: - Pannes

    /// Pourquoi l'analyse n'a pas abouti. Pur, testé.
    enum PanneScan: Error, Equatable {
        case quota
        case horsLigne
        /// Partie, jamais revenue : délai dépassé ou réseau coupé en route.
        case reponsePerdue
        case tropLourde
        case pasUnRepas
        case autre
    }

    nonisolated static func panne(_ erreur: Error) -> PanneScan {
        if let connue = erreur as? PanneScan { return connue }
        // Le quota se lit sur le code HTTP : « rate » ou « quota » dans le
        // texte d'une autre erreur faisait annoncer à un abonné qu'il avait
        // épuisé ses scans (audit du 13 oct. 2026).
        if let serveur = erreur as? FunctionsError, case .httpError(let code, _) = serveur {
            switch code {
            case 429: return .quota
            case 413: return .tropLourde
            // « Photo non identifiée comme un repas » : l'app répondait
            // « vérifie ta connexion ».
            case 422: return .pasUnRepas
            case 408, 504: return .reponsePerdue
            default: return .autre
            }
        }
        if PanneReseau.estHorsLigne(erreur) { return .horsLigne }
        if PanneReseau.aPerduLaReponse(erreur) { return .reponsePerdue }
        return .autre
    }

    private func expliquer(_ erreur: Error) {
        switch Self.panne(erreur) {
        case .quota:
            handleDailyQuotaReached()
            return
        case .horsLigne:
            echouer("Pas de connexion. Ta photo est gardée : réessaie dès que le réseau revient.", .reessayer)
        case .reponsePerdue:
            echouer("L'analyse a pris trop de temps. Ta photo est gardée, tu peux réessayer.", .reessayer)
            // Le serveur a parfois fini quand même : le repas est alors dans le
            // journal, et le relancer ne le comptera pas deux fois.
            services.prevenirLeJournal()
        case .tropLourde:
            echouer("Cette photo est trop lourde. Essaie avec une autre.", .autrePhoto)
        case .pasUnRepas:
            echouer("Je ne vois pas de repas sur cette photo. Essaie avec une photo de ton assiette.", .autrePhoto)
        case .autre:
            echouer("L'analyse n'a pas abouti. Ta photo est gardée, réessaie dans un instant.", .reessayer)
        }
        AppLogger.analysis.report(erreur, context: "MealScan analyzePhoto")
    }

    /// Quota du jour atteint alors que l'app voit un abonné : c'est le quota
    /// du GRATUIT (3) que le serveur applique encore, faute d'avoir suivi
    /// l'achat. Une seconde chance une fois le serveur réaligné ; s'il répond
    /// encore 429, c'est la vraie limite (30), et le message le dit.
    static func envoyerEnAbonne(_ requestBody: MealAnalyzeRequest) async throws -> EdgeMealResponse {
        do {
            return try await envoyer(requestBody)
        } catch let erreur as FunctionsError {
            guard case .httpError(let code, _) = erreur, code == 429,
                  await SubscriptionService.shared.realignerLeServeur() else { throw erreur }
            return try await envoyer(requestBody)
        }
    }

    /// Protégée : verrouiller le téléphone pendant l'analyse ne coupe plus
    /// l'envoi (le serveur enregistre le repas lui-même ; une réponse perdue
    /// faisait croire à un échec, puis à un doublon).
    private static func envoyer(_ requestBody: MealAnalyzeRequest) async throws -> EdgeMealResponse {
        try await TacheProtegee.executer("Photo du repas") {
            try await withThrowingTaskGroup(of: EdgeMealResponse.self) { group in
                group.addTask {
                    try await SupabaseService.shared.functions.invoke(
                        "analyze-meal-photo",
                        options: .init(body: requestBody)
                    )
                }

                // Timeout task
                group.addTask {
                    try await Task.sleep(nanoseconds: 130_000_000_000) // 130 seconds
                    throw PanneScan.reponsePerdue
                }

                // Return whichever finishes first; cancel the other
                guard let result = try await group.next() else {
                    group.cancelAll()
                    throw PanneScan.reponsePerdue
                }
                group.cancelAll()
                return result
            }
        }
    }

    /// Décodage + réduction pour l'affichage. 1200 px de côté couvre le plus
    /// grand usage à l'écran (header plein cadre, 393 pt @3x) ; au-delà on ne
    /// ferait que porter des pixels invisibles.
    nonisolated static func apercu(de data: Data) -> UIImage? {
        reduite(data, cote: 1200)
    }

    /// Lit la photo directement à la bonne taille : décoder d'abord une image
    /// de 48 mégapixels prenait près de 200 Mo de mémoire, de quoi faire
    /// fermer l'app par iOS sur un iPhone ancien.
    nonisolated static func reduite(_ data: Data, cote: Int) -> UIImage? {
        let lecture = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, lecture) else { return nil }
        let reduction: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: cote,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, reduction as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // MARK: - Recherche d'aliment
    //
    // La recherche par nom vit dans `FoodSearchViewModel` (feuille partagée
    // `FoodSearchSheet`, 7 oct. 2026) : plus de second moteur ici.

    // L'ancien chemin d'ajout manuel (searchCiqualTable + FoodItem +
    // PortionSize + addManualFood) est REMPLACÉ par la pile journal :
    // `MealJournalService.searchFoods`/`foodDetail` (RPC unifiées) +
    // `MealJournalViewModel.addFood` (ligne riche éditable) + `PortionSheet`
    // (quantité libre). Ne pas le réintroduire : il écrivait des lignes
    // nom-seul (non éditables) et des micros sans `amount` (invisibles pour
    // le compteur `day_summary`).

    // MARK: - Helpers

    /// Quota journalier atteint (HTTP 429 de la fonction scan).
    /// Matrice compteur × porte : voir `ScanQuotaUI` en tête de fichier.
    /// - Gratuit : porte → le paywall s'ouvre (`quotaExhausted`).
    /// - Premium : AUCUNE porte — un abonné à bout de ses 30 scans lit la
    ///   vérité (« ça se recharge demain »), pas « attends quelques secondes »
    ///   (promesse client V10 #1 : le vrai délai est de 24 h, pas de quelques
    ///   secondes, et il n'y a rien à lui vendre).
    private func handleDailyQuotaReached() {
        updateScansRemaining(0)
        if SubscriptionService.shared.isPremium {
            // Le cache de limite peut dater du tier gratuit (3/j) si l'upgrade
            // vient d'avoir lieu — on ne descend jamais sous le plafond premium
            // (30/j) pour ne pas re-mentir à un abonné.
            let limit = max(scanDailyLimit ?? 30, 30)
            if scanDailyLimit != limit {
                scanDailyLimit = limit
                UserDefaults.standard.set(limit, forKey: "hm_scan_daily_limit")
            }
            echouer("Tu as utilisé tes \(limit) scans du jour. Ça se recharge demain.", .compris)
        } else {
            // Pas de message d'erreur : c'est la feuille Premium « Oups ! »
            // (`LimiteDuJour`) qui DIT ce qui se passe (« Tu as utilisé tes 3
            // scans photo du jour », « ça se recharge demain »), puis montre ce
            // que Premium débloque. Un message rouge sous la photo, avec un
            // bouton « Réessayer » voué à l'échec, était une impasse.
            errorMessage = nil
            enPause = true
            quotaExhausted = true
        }
    }

    /// Une autre feuille occupe l'écran : la limite se dit sur la page, plutôt
    /// que dans une feuille Premium qu'iOS avalerait.
    func direLaLimite() {
        echouer("Tu as utilisé tes scans gratuits du jour. Ça se recharge demain.", .compris)
    }

    /// Met à jour + met en cache le compteur de scans restants.
    private func updateScansRemaining(_ value: Int?) {
        guard let value else { return }
        scansRemaining = value
        UserDefaults.standard.set(value, forKey: "hm_scans_remaining")
        UserDefaults.standard.set(Date(), forKey: "hm_scan_quota_date")
        UserDefaults.standard.set(services.compte(), forKey: "hm_scan_quota_compte")
    }

    private func updateScanQuota(_ quota: EdgeRateLimit?) {
        guard let quota else { return }
        updateScansRemaining(quota.remaining)
        if let dailyLimit = quota.dailyLimit {
            scanDailyLimit = dailyLimit
            UserDefaults.standard.set(dailyLimit, forKey: "hm_scan_daily_limit")
        }
    }

    /// Scores NAR déterministes recalculés depuis le profil sauvegardé.
    /// Envoyés ENTIERS au serveur (personnalisation du scan) ; les deficiencies
    /// en sont dérivées côté appelant (< 60, même seuil que le serveur).
    /// Si indisponibles : [:] — l'Edge Function retombe sur ai_analysis.scores.
    private func resolveUserScores() async -> [String: Int] {
        do {
            guard let session = await AuthService.shared.currentSession else { return [:] }
            let userId = session.user.id.uuidString
            guard let profileRow = try await DatabaseService.shared.loadProfile(userId: userId),
                  let questionnaire = profileRow.questionnaireData,
                  questionnaire.completed else {
                return [:]
            }
            // Deterministic local scores (no network).
            return HealthCalculator.analyzeNutrientScores(profile: questionnaire)
        } catch {
            // Best-effort: if we can't compute scores, proceed without them
            AppLogger.database.warning("Could not load scores: \(error.localizedDescription, privacy: .public)")
        }
        return [:]
    }

    // MARK: - Reset

    /// La photo quitte la page : retirée par la personne, ou son parcours est
    /// fini.
    func reset() {
        annulerPreparation()
        quitterLEnvoi(.effacer)
        selectedImage = nil
        photoPrete = nil
        apercuPhoto = nil
        analysisResult = nil
        presentation = PresentationDuResultat()
        errorMessage = nil
        quotaExhausted = false
        enPause = false
    }
}
