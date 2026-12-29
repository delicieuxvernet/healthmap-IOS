import Foundation
import RevenueCat
import StoreKit
import SwiftUI

enum PurchaseOutcome: Equatable {
    case cancelled
    case activated
    /// Achat ABOUTI (transaction StoreKit confirmée) mais confirmation
    /// RevenueCat pas encore lisible (réseau, propagation). L'accès est
    /// considéré actif d'après le résultat d'achat — l'UI montre la même
    /// confirmation qu'un achat lu tout de suite, JAMAIS un échec (promesse
    /// V10 #3).
    case activatedSyncPending
    /// Achat DIFFÉRÉ (Ask to Buy — approbation parentale — ou validation
    /// bancaire SCA) : la transaction attend une approbation externe.
    /// Ni un échec, ni un cas « Restaurer » : l'accès s'activera tout seul
    /// à l'approbation, via le push delegate RevenueCat (promesse V10 #5).
    case deferred
    /// État intermédiaire interne (avant relecture) — `finish` ne le
    /// retourne jamais tel quel.
    case entitlementPending

    static func resolve(userCancelled: Bool, entitlementIsActive: Bool) -> PurchaseOutcome {
        if userCancelled { return .cancelled }
        return entitlementIsActive ? .activated : .entitlementPending
    }
}

/// Issue de la saisie d'un code promo, du point de vue de l'utilisateur.
enum CodePromoOutcome: Equatable {
    /// L'accès Premium est ouvert : le code a été accepté.
    case active
    /// Rien ne s'est ouvert au bout de l'attente. Ce n'est PAS une erreur :
    /// la feuille système ne dit jamais si l'utilisateur a saisi un code,
    /// annulé, ou simplement fermé — on ne peut donc pas afficher
    /// « code invalide », seulement constater qu'il n'y a rien de nouveau.
    case aucuneActivation
}

// MARK: - Filet hors-ligne (promesse V10 #4)
/// Dernier état premium CONNU, persisté à chaque mise à jour fraîche : au
/// cold start sans réseau, un abonné reste traité en abonné (grâce de 3 jours
/// après expiration — retards de facturation, avion, réseau coupé).
struct PremiumSnapshot: Equatable {
    static let premiumKey = "healthmap_premium_cached"
    static let expirationKey = "healthmap_premium_expiration"
    /// 3 jours — même valeur que la grâce historique d'`isPremiumWithGrace`.
    static let gracePeriod: TimeInterval = 3 * 24 * 60 * 60

    let isPremium: Bool
    let expirationDate: Date?

    /// L'accès est-il couvert par ce dernier état connu ?
    func grantsAccess(now: Date = Date()) -> Bool {
        if isPremium {
            // Sans date d'expiration connue, le dernier mot du serveur fait foi.
            guard let expirationDate else { return true }
            return now.timeIntervalSince(expirationDate) < Self.gracePeriod
        }
        // Plus signalé actif : la grâce ne couvre qu'une expiration RÉCENTE
        // (< 3 j) — jamais une date future incohérente (révocation, remboursement).
        guard let expirationDate else { return false }
        let sinceExpiration = now.timeIntervalSince(expirationDate)
        return sinceExpiration >= 0 && sinceExpiration < Self.gracePeriod
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(isPremium, forKey: Self.premiumKey)
        if let expirationDate {
            defaults.set(expirationDate, forKey: Self.expirationKey)
        } else {
            defaults.removeObject(forKey: Self.expirationKey)
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> PremiumSnapshot {
        PremiumSnapshot(
            isPremium: defaults.bool(forKey: premiumKey),
            expirationDate: defaults.object(forKey: expirationKey) as? Date
        )
    }
}

// MARK: - Droit à l'essai gratuit, lisible de partout
/// Le droit à l'essai que Apple a donné, par identifiant de produit. Gardé
/// sous verrou : les fonctions pures qui écrivent les libellés d'offre le
/// lisent sans passer par l'acteur principal. Écrit par
/// `SubscriptionService.rafraichirDroitALEssai` seulement.
final class DroitEssaiGratuit: @unchecked Sendable {
    private let verrou = NSLock()
    private var autorises: [String: Bool] = [:]

    func autorise(_ identifiant: String) -> Bool {
        verrou.lock()
        defer { verrou.unlock() }
        return autorises[identifiant] == true
    }

    func remplacer(par nouveaux: [String: Bool]) {
        verrou.lock()
        autorises = nouveaux
        verrou.unlock()
    }
}

/// La première des deux issues d'une course (réponse ou délai) : `prendre`
/// ne répond vrai qu'une seule fois.
final class PremiereIssue: @unchecked Sendable {
    private let verrou = NSLock()
    private var prise = false

    func prendre() -> Bool {
        verrou.lock()
        defer { verrou.unlock() }
        guard !prise else { return false }
        prise = true
        return true
    }
}

// MARK: - Subscription Service (RevenueCat)
@MainActor
final class SubscriptionService: ObservableObject {
    static let shared = SubscriptionService()

    /// Identifiant de l'entitlement RevenueCat.
    nonisolated static let entitlementId = "premium"

    @Published var isPremium = false
    @Published var offerings: Offerings?
    @Published var customerInfo: CustomerInfo?

    /// Anti-course (V10 #4) : incrémentée à chaque écriture FRAÎCHE de l'état
    /// premium (achat, restore, push delegate, reset). Une lecture réseau
    /// lancée avant une écriture plus récente est jetée à son retour — un
    /// `true` frais n'est jamais écrasé par une réponse ancienne.
    private var premiumGeneration = 0

    /// Repli : produits lus DIRECTEMENT depuis StoreKit par identifiant, quand
    /// l'offering RevenueCat ne renvoie rien d'exploitable (offering « current »
    /// absente, mal configurée, ou ne contenant pas toutes les formules).
    /// Sans ce repli, une erreur de configuration côté tableau de bord rendait
    /// le paywall VIDE dans l'app — c'est ce qu'App Review a constaté (2.1(b) :
    /// « In-app purchase products ... could not be found in the submitted
    /// binary », l'hebdo « Kiwio Hebdo » étant nommément cité).
    @Published var directProducts: [StoreProduct] = []

    /// Identifiants App Store Connect des abonnements (source de vérité ASC).
    /// Utilisés UNIQUEMENT pour le repli ci-dessus ; les prix, durées et essais
    /// restent lus depuis StoreKit, jamais codés en dur.
    ///
    /// Décision du 18 août 2026 : seules DEUX formules sont vendues, l'hebdo et
    /// l'annuel. Le mensuel (`healthmap_monthly`) n'a jamais été approuvé ni
    /// vendu : le charger ici aurait exposé le paywall à proposer un produit
    /// inachetable le jour où l'hebdo ne se chargerait pas.
    static let subscriptionProductIds = [
        "healthmap_weekly",
        "healthmap_annual",
    ]

    // MARK: - Filet StoreKit (incident du 25 août 2026)

    /// Un abonnement que l'app VEND est-il actif d'après Apple, ici, maintenant ?
    ///
    /// Miroir local de `StoreKit.Transaction.currentEntitlements`, rafraîchi au
    /// lancement, à chaque relecture d'abonnement et à chaque transaction
    /// entrante. C'est un FILET, jamais une porte d'entrée : il ne peut
    /// qu'empêcher de RETIRER l'accès à quelqu'un qui paie — jamais l'ouvrir à
    /// quelqu'un qui n'a rien acheté sur cet appareil.
    ///
    /// Pourquoi il existe : du 25 août au 11 septembre 2026, le produit
    /// `healthmap_weekly` n'était rattaché à AUCUN entitlement dans le tableau
    /// de bord RevenueCat. Les 9 abonnés lisaient donc `entitlements: {}` —
    /// l'achat existait chez Apple ET chez RevenueCat, mais l'app les traitait
    /// en gratuits dès le premier retour en avant-plan (le chemin optimiste
    /// post-achat tenait le temps d'une session, pas plus). Un réglage de
    /// tableau de bord ne doit jamais pouvoir couper l'accès à un payeur.
    ///
    /// Portée : l'appareil / l'identifiant Apple, comme l'abonnement lui-même.
    /// Deux comptes Kiwio sur un même iPhone partagent donc ce filet — c'est
    /// exactement ce qu'Apple vend, et l'inverse (verrouiller un payeur) coûte
    /// infiniment plus cher.
    @Published private(set) var abonnementStoreKitActif = false

    /// Droit à l'essai gratuit, par identifiant de produit, tel qu'Apple le
    /// donne pour CET identifiant Apple (App Store 3.1.2, audit du 9 octobre
    /// 2026). Un essai déjà consommé ne se représente pas : Apple facturerait
    /// tout de suite quelqu'un à qui l'écran promettait « 7 jours gratuits ».
    /// Vide tant qu'Apple n'a pas répondu : on n'affiche alors AUCUN essai.
    /// Publié pour que les écrans se redessinent à la réponse ; la valeur se
    /// LIT dans `droitEssai`, accessible aux fonctions pures (`PremiumOffre`).
    @Published private(set) var essaiAutorise: [String: Bool] = [:]

    /// Copie de `essaiAutorise` lisible hors de l'acteur principal.
    nonisolated static let droitEssai = DroitEssaiGratuit()

    /// Fin de la période payée d'après StoreKit — persistée dans le filet
    /// hors-ligne quand RevenueCat ne sait rien en dire.
    private var expirationStoreKit: Date?

    /// Veille sur les transactions StoreKit (achat, renouvellement,
    /// remboursement, approbation Ask to Buy différée). Retenue pour la durée
    /// du processus : ce service est un singleton, il n'est jamais désalloué —
    /// pas de `deinit` à écrire (et pas d'isolation à contourner).
    private var veilleTransactions: Task<Void, Never>?

    /// Veille sur la boutique App Store (pays du compte Apple). Les prix sont
    /// ceux d'UNE boutique : si elle change pendant que l'app tourne, les
    /// formules en mémoire affichaient encore l'ancienne devise (« $US » en
    /// France, 9 octobre 2026). On relit alors les formules.
    private var veilleBoutique: Task<Void, Never>?

    private init() {
        // Filet hors-ligne (V10 #4) : au cold start, l'état premium repart du
        // dernier état CONNU via `isPremiumWithGrace` (cache persisté, grâce
        // de 3 j après expiration) au lieu de false — un abonné en avion reste
        // un abonné jusqu'à preuve réseau du contraire. `checkPremiumStatus`
        // (lancement, retour au premier plan, reconnexion) rafraîchit ensuite.
        isPremium = isPremiumWithGrace

        // Listen to customer info changes
        Purchases.shared.delegate = HMPurchasesDelegate.shared

        // Filet StoreKit : état initial, puis veille sur les transactions.
        Task { [weak self] in await self?.rafraichirFiletStoreKit() }
        veilleTransactions = Task { [weak self] in
            for await _ in StoreKit.Transaction.updates {
                if Task.isCancelled { return }
                await self?.rafraichirFiletStoreKit()
            }
        }
        // `StoreKit.` : RevenueCat déclare aussi un type `Storefront`.
        veilleBoutique = Task { [weak self] in
            for await _ in StoreKit.Storefront.updates {
                if Task.isCancelled { return }
                await self?.loadOfferings()
            }
        }
    }

    /// Relit StoreKit ; si le filet a bougé, réapplique l'état premium.
    func rafraichirFiletStoreKit() async {
        let etat = await Self.abonnementActifSelonStoreKit()
        guard etat.actif != abonnementStoreKitActif || etat.expiration != expirationStoreKit else { return }
        abonnementStoreKitActif = etat.actif
        expirationStoreKit = etat.expiration
        // L'accès dépend maintenant du filet : on le recalcule depuis le
        // `customerInfo` déjà en main, sans aller au réseau.
        applyFresh(customerInfo: customerInfo)
    }

    /// Transaction active, non révoquée, sur un abonnement que l'app vend, avec
    /// sa date de fin quand Apple la connaît. Lecture LOCALE, sans réseau
    /// (StoreKit sert le reçu déjà mis en cache par le système).
    static func abonnementActifSelonStoreKit(
        maintenant: Date = Date()
    ) async -> (actif: Bool, expiration: Date?) {
        let vendus = Set(subscriptionProductIds)
        var actif = false
        var expiration: Date?
        for await resultat in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = resultat,
                  transaction.revocationDate == nil,
                  vendus.contains(transaction.productID) else { continue }
            // `currentEntitlements` ne rend en principe que le courant ; on ne
            // fait quand même confiance qu'à une fin non dépassée (ou absente,
            // cas d'un achat définitif).
            if let fin = transaction.expirationDate, fin <= maintenant { continue }
            actif = true
            expiration = [expiration, transaction.expirationDate].compactMap { $0 }.max()
        }
        return (actif, expiration)
    }

    // MARK: - Fresh state writes

    /// Écriture FRAÎCHE de l'état premium (achat, restore, push delegate,
    /// reset, lecture réseau aboutie). Incrémente la génération anti-course
    /// et persiste le filet hors-ligne.
    /// - Parameter isPremiumOverride: chemin optimiste post-achat (V10 #3) —
    ///   l'achat fait foi même sans confirmation lisible. Dans ce cas aucune
    ///   date d'expiration fiable n'existe : on n'en persiste pas plutôt
    ///   qu'une périmée.
    fileprivate func applyFresh(customerInfo info: CustomerInfo?, isPremiumOverride: Bool? = nil) {
        premiumGeneration += 1
        let etaitPremium = isPremium
        let ancienneFormule = customerInfo?.entitlements[Self.entitlementId]?.productIdentifier
        customerInfo = info
        let entitlement = info?.entitlements[Self.entitlementId]
        // RevenueCat d'abord ; le filet StoreKit ne fait que RATTRAPER un accès
        // que RevenueCat ne sait pas voir (produit non rattaché à l'entitlement,
        // alias d'identité perdu, propagation en retard). Il n'ouvre rien tout
        // seul : sans achat Apple sur cet appareil, il vaut `false`.
        let accesRevenueCat = isPremiumOverride ?? (entitlement?.isActive == true)
        isPremium = accesRevenueCat || abonnementStoreKitActif
        PremiumSnapshot(
            isPremium: isPremium,
            expirationDate: Self.expirationAPersister(
                entitlement: isPremiumOverride == nil ? entitlement?.expirationDate : nil,
                storeKit: abonnementStoreKitActif ? expirationStoreKit : nil
            )
        ).save()

        if Self.doitPrevenirLeServeur(
            etaitPremium: etaitPremium,
            estPremium: isPremium,
            ancienneFormule: ancienneFormule,
            nouvelleFormule: entitlement?.productIdentifier
        ) {
            prevenirLeServeur()
        }
    }

    /// Date d'expiration à persister dans le filet hors-ligne : la PLUS
    /// LOINTAINE des deux sources, faute de quoi une date RevenueCat périmée
    /// (entitlement clos alors que StoreKit paie encore) refermerait la grâce
    /// de 3 jours sur un abonné en cours.
    nonisolated static func expirationAPersister(entitlement: Date?, storeKit: Date?) -> Date? {
        [entitlement, storeKit].compactMap { $0 }.max()
    }

    /// Le serveur doit-il recouper l'abonnement MAINTENANT ?
    ///
    /// `profiles.tier` commande les quotas SERVEUR (30 scans repas par jour en
    /// Premium contre 3 en gratuit). Jusqu'ici seul le chemin d'ACHAT prévenait
    /// le serveur : un accès ouvert par code promo, par restauration ou par
    /// approbation parentale laissait `tier = free`, et l'abonné gardait les
    /// quotas du gratuit sans que rien ne le lui dise.
    ///
    /// - L'accès s'ouvre (false → true) : oui.
    /// - La formule change alors qu'on était déjà abonné (hebdo → annuel) : oui.
    /// - Cold start d'un abonné (l'état vient du cache disque, aucune formule
    ///   connue avant) : non — la vérification périodique de 24 h suffit,
    ///   inutile d'appeler le serveur à chaque lancement.
    nonisolated static func doitPrevenirLeServeur(
        etaitPremium: Bool,
        estPremium: Bool,
        ancienneFormule: String?,
        nouvelleFormule: String?
    ) -> Bool {
        if !etaitPremium && estPremium { return true }
        guard estPremium, let ancienneFormule, let nouvelleFormule else { return false }
        return ancienneFormule != nouvelleFormule
    }

    /// Le serveur vient de répondre comme à un compte gratuit (prise de sang
    /// refusée, quota du gratuit atteint) alors que l'app voit un abonné : son
    /// `profiles.tier` n'a pas encore suivi l'achat (achat à l'instant,
    /// webhook en retard, vérification post-achat tombée sur un réseau
    /// coupé). On lui fait recouper l'abonnement MAINTENANT. Vrai si le
    /// serveur reconnaît désormais l'abonné : l'appelant rejoue alors sa
    /// requête, une seule fois.
    func realignerLeServeur() async -> Bool {
        guard isPremium else { return false }
        // L'achat Apple est peut-être resté sur un ancien compte Kiwio :
        // tant qu'il n'est pas rattaché à celui-ci, RevenueCat ne le voit pas
        // et `verify-receipt` répondrait encore « free ».
        await rattacherAchatApple()
        let tier = await ReceiptValidationService.shared.verifyCurrentEntitlements(
            userId: Purchases.shared.appUserID,
            force: true
        )
        return Self.tierPayant(tier)
    }

    /// Le tier rendu par `verify-receipt` ouvre-t-il le Premium côté serveur ?
    /// Même règle que les fonctions Edge (`tier !== "free"`) ; nil (serveur
    /// injoignable) ne prouve rien.
    nonisolated static func tierPayant(_ tier: String?) -> Bool {
        guard let tier, !tier.isEmpty else { return false }
        return tier != "free"
    }

    /// Demande au serveur de recouper l'abonnement contre RevenueCat et
    /// d'aligner `profiles.tier`. Non bloquant, sans effet visible : c'est le
    /// serveur qui tranche (`verify-receipt` résout l'identité depuis le JWT).
    private func prevenirLeServeur() {
        let identifiant = Purchases.shared.appUserID
        Task {
            await ReceiptValidationService.shared.verifyCurrentEntitlements(
                userId: identifiant,
                force: true
            )
        }
    }

    // MARK: - Achat Apple resté sur un autre compte Kiwio (13 oct. 2026)

    /// Faut-il re-déposer l'achat Apple chez RevenueCat sous le compte courant ?
    ///
    /// Oui quand Apple voit un abonnement actif sur cet appareil alors que
    /// RevenueCat ne donne aucun accès à ce compte : l'abonné a supprimé son
    /// compte Kiwio puis en a recréé un, ou s'est connecté à un autre compte.
    /// L'achat reste alors rattaché, chez RevenueCat, à l'ancien identifiant.
    /// L'app ouvrait l'accès (filet StoreKit) mais le serveur, qui ne lit que
    /// `profiles.tier`, appliquait les quotas du gratuit : 2 dictées par jour
    /// pour un abonné (incident du 13 oct. 2026).
    ///
    /// Une seule tentative réussie par compte et par lancement : jamais de
    /// boucle, même si RevenueCat refuse le transfert.
    nonisolated static func doitRattacherAchatApple(
        storeKitActif: Bool,
        accesRevenueCat: Bool,
        dejaTente: Bool
    ) -> Bool {
        storeKitActif && !accesRevenueCat && !dejaTente
    }

    /// Comptes RevenueCat déjà rattachés (ou dont RevenueCat a refusé le
    /// rattachement) pendant ce lancement.
    private var rattachementsTentes: Set<String> = []

    /// Re-dépose l'achat Apple de cet appareil chez RevenueCat sous le compte
    /// courant. `syncPurchases` n'ouvre aucune fenêtre Apple (contrairement à
    /// « Restaurer ») ; RevenueCat transfère l'abonnement depuis l'ancien
    /// identifiant, et son webhook TRANSFER passe `profiles.tier` en Premium.
    /// - Returns: vrai si l'accès vient d'apparaître chez RevenueCat grâce au
    ///   rattachement (l'appelant prévient alors le serveur).
    @discardableResult
    func rattacherAchatApple() async -> Bool {
        let identifiant = Purchases.shared.appUserID
        guard Self.doitRattacherAchatApple(
            storeKitActif: abonnementStoreKitActif,
            accesRevenueCat: customerInfo?.entitlements[Self.entitlementId]?.isActive == true,
            dejaTente: rattachementsTentes.contains(identifiant)
        ) else { return false }
        do {
            let info = try await Purchases.shared.syncPurchases()
            // Un échec réseau (catch) laisse retenter au prochain retour dans
            // l'app ; une réponse, même sans accès, clôt la tentative.
            rattachementsTentes.insert(identifiant)
            applyFresh(customerInfo: info)
        } catch {
            AppLogger.subscription.report(error, context: "rattacherAchatApple")
            return false
        }
        let rattache = customerInfo?.entitlements[Self.entitlementId]?.isActive == true
        if rattache {
            AppLogger.subscription.notice("Achat Apple rattaché au compte courant chez RevenueCat")
        } else {
            AppLogger.subscription.error("Abonnement actif chez Apple, toujours aucun accès RevenueCat après synchronisation")
            CrashReportingService.shared.captureMessage(
                "active StoreKit subscription not transferred to current RevenueCat user",
                level: .warning
            )
        }
        return rattache
    }

    // MARK: - Code promo (offer code)

    /// Paliers d'attente (en secondes) après l'ouverture de la feuille Apple.
    ///
    /// La feuille de rédemption se referme SANS prévenir l'app, ne rend aucun
    /// résultat, et ne garantit aucun passage par `scenePhase == .active` au
    /// retour. La seule façon fiable de savoir si un code a été accepté est
    /// d'aller relire l'abonnement, plusieurs fois. Les paliers couvrent le
    /// temps réel de saisie (≈ 10 à 60 s) sans marteler le réseau : 11
    /// relectures étalées sur ~1 min. Le premier palier reste court (2 s) pour
    /// le cas fréquent du code déjà dans le presse-papier, collé en un geste.
    ///
    /// ⚠️ Ne pas raccourcir cette fenêtre : une relecture unique à 1 s tombait
    /// pendant que l'utilisateur tapait encore son code, ne voyait donc jamais
    /// l'activation, et l'app restait muette (bug constaté le 21 août 2026).
    nonisolated static let paliersAttenteCodePromo: [Double] = [2, 3, 3, 4, 5, 6, 6, 8, 8, 8, 8]

    /// Paliers où l'on force une resynchronisation StoreKit → RevenueCat au lieu
    /// d'une simple relecture : un code accepté crée une transaction que le SDK
    /// ne remonte pas toujours de lui-même.
    nonisolated static let paliersResync: Set<Int> = [3, 8]

    // La feuille Apple de saisie d'un code est présentée par les écrans
    // (`offerCodeRedemption`, depuis la feuille où l'on se trouve), qui
    // appellent ensuite `attendreActivation`. Elle remplace
    // `Purchases.presentCodeRedemptionSheet()` (13 oct. 2026).

    /// Relit l'abonnement par paliers jusqu'à ce que l'accès s'ouvre.
    func attendreActivation(
        paliers: [Double] = SubscriptionService.paliersAttenteCodePromo
    ) async -> CodePromoOutcome {
        for (index, delai) in paliers.enumerated() {
            try? await Task.sleep(for: .seconds(delai))

            // Le push RevenueCat (ou le retour au premier plan) a pu écrire
            // l'accès pendant l'attente : inutile d'appeler le réseau.
            if isPremium { return .active }

            if Self.paliersResync.contains(index) {
                if let resynchronise = try? await Purchases.shared.syncPurchases() {
                    applyFresh(customerInfo: resynchronise)
                }
            } else if let frais = try? await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent) {
                applyFresh(customerInfo: frais)
            }

            if isPremium { return .active }
        }

        // Dernier recours : StoreKit connaît-il une transaction active sur un de
        // NOS abonnements ? Si oui, le code a bien été accepté par Apple et c'est
        // le rattachement à l'entitlement RevenueCat qui manque. L'accès est
        // accordé quand même (même promesse que l'achat, V10 #3) et l'anomalie
        // est signalée : c'est un réglage de tableau de bord, pas un bug client.
        await rafraichirFiletStoreKit()
        if abonnementStoreKitActif {
            AppLogger.subscription.error("Abonnement actif chez StoreKit mais entitlement « premium » absent chez RevenueCat — vérifier le rattachement des produits à l'entitlement.")
            CrashReportingService.shared.captureMessage(
                "active StoreKit subscription but RevenueCat entitlement missing",
                level: .warning
            )
            return .active
        }

        return .aucuneActivation
    }

    // MARK: - Check Premium Status
    func checkPremiumStatus() async {
        // Le filet StoreKit AVANT la lecture réseau : sans lui, une réponse
        // RevenueCat sans entitlement retirerait l'accès à un abonné le temps
        // d'un aller-retour (voire durablement, si RevenueCat ne le voit
        // jamais — incident `healthmap_weekly`, 25 août 2026).
        await rafraichirFiletStoreKit()

        let generation = premiumGeneration
        do {
            let info = try await Purchases.shared.customerInfo()
            // Anti-course (V10 #4) : une écriture plus fraîche (achat, push
            // delegate…) est passée pendant la lecture réseau — cette réponse
            // est périmée, on la jette.
            guard generation == premiumGeneration else { return }
            applyFresh(customerInfo: info)
        } catch {
            // Hors-ligne : on GARDE l'état courant (initialisé du cache au
            // cold start) — un échec de lecture ne dégrade jamais un abonné.
            AppLogger.subscription.report(error, context: "checkPremiumStatus")
            return
        }

        // Apple voit un abonnement que RevenueCat ne donne pas à ce compte :
        // on le rattache maintenant, avant que le serveur n'applique les
        // quotas du gratuit, puis on lui fait relire l'abonnement.
        if await rattacherAchatApple() {
            prevenirLeServeur()
        }
    }

    // MARK: - Load Offerings (+ repli StoreKit par identifiant)
    func loadOfferings() async {
        do {
            offerings = try await Purchases.shared.offerings()
        } catch {
            AppLogger.subscription.report(error, context: "loadOfferings")
        }

        // Le droit à l'essai, avant que les écrans ne lisent les formules.
        await rafraichirDroitALEssai()

        // L'offering « current » couvre-t-elle bien les 2 formules ? Sinon on
        // complète depuis StoreKit : le paywall doit TOUJOURS pouvoir afficher
        // les abonnements actifs sur App Store Connect, quelle que soit la
        // configuration du tableau de bord RevenueCat.
        let packaged = Set((offerings?.current?.availablePackages ?? []).map(\.storeProduct.productIdentifier))
        let missing = Self.subscriptionProductIds.filter { !packaged.contains($0) }
        guard !missing.isEmpty else {
            directProducts = []
            return
        }

        let fetched = await Purchases.shared.products(missing)
        if !fetched.isEmpty {
            directProducts = fetched
            AppLogger.subscription.info(
                "Repli StoreKit : \(fetched.count, privacy: .public) produit(s) chargé(s) hors offering"
            )
        }
    }

    // MARK: - Droit à l'essai gratuit

    /// Demande à Apple, formule par formule, si cet identifiant Apple peut
    /// encore profiter de l'essai. Appelé à chaque chargement des formules :
    /// l'éligibilité est celle de l'identifiant Apple, pas du compte Kiwio.
    ///
    /// Bornée à `delaiDroitALEssai` : au-delà, on garde ce qu'on savait (rien
    /// = pas d'essai affiché) et le chargement des formules continue, repli
    /// StoreKit compris. Une réponse tardive n'est pas attendue.
    func rafraichirDroitALEssai() async {
        let identifiants = Self.subscriptionProductIds
        guard let autorises = await Self.auPlus(Self.delaiDroitALEssai, {
            let statuts = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: identifiants)
            return Self.droits(statuts.mapValues(\.status))
        }) else {
            AppLogger.subscription.notice("Droit à l'essai : pas de réponse d'Apple dans le délai, aucun essai affiché")
            return
        }
        Self.droitEssai.remplacer(par: autorises)
        essaiAutorise = autorises
    }

    nonisolated static let delaiDroitALEssai: Duration = .seconds(5)

    /// Le résultat de `operation`, ou `nil` si elle n'a pas répondu dans le
    /// délai. L'opération n'est pas attendue au-delà : on ne retient que la
    /// première des deux issues.
    nonisolated static func auPlus<T: Sendable>(
        _ delai: Duration,
        _ operation: @escaping @Sendable () async -> T
    ) async -> T? {
        await withCheckedContinuation { (suite: CheckedContinuation<T?, Never>) in
            let issue = PremiereIssue()
            Task {
                let resultat = await operation()
                if issue.prendre() { suite.resume(returning: resultat) }
            }
            Task {
                try? await Task.sleep(for: delai)
                if issue.prendre() { suite.resume(returning: nil) }
            }
        }
    }

    /// Seul « eligible » ouvre l'essai. Un échec réseau (RevenueCat rend alors
    /// `unknown`), un essai déjà consommé ou une formule sans essai valent un
    /// refus : l'écran montre le prix réel, et l'achat reste possible.
    nonisolated static func droits(_ statuts: [String: IntroEligibilityStatus]) -> [String: Bool] {
        statuts.mapValues { $0 == .eligible }
    }

    /// L'essai gratuit d'un produit, SEULEMENT si Apple dit que la personne y
    /// a droit. `nil` sinon : on affiche alors « Continuer » et le prix réel.
    nonisolated static func essaiGratuit(de produit: StoreProduct?) -> StoreProductDiscount? {
        guard let produit else { return nil }
        return essaiGratuit(de: produit.introductoryDiscount,
                            autorise: droitEssai.autorise(produit.productIdentifier))
    }

    /// La règle seule, sans état : une remise d'essai gratuit ne s'affiche que
    /// si Apple a confirmé le droit. Un statut inconnu vaut un refus.
    nonisolated static func essaiGratuit(de remise: StoreProductDiscount?, autorise: Bool) -> StoreProductDiscount? {
        guard autorise, let remise, remise.paymentMode == .freeTrial else { return nil }
        return remise
    }

    /// La remise payante d'un produit (offre de lancement : un prix réduit, pas
    /// un essai), SEULEMENT si Apple dit que la personne y a droit. Le droit
    /// est le même que celui de l'essai : une offre d'introduction par
    /// abonnement et par identifiant Apple.
    nonisolated static func remiseDeLancement(de produit: StoreProduct?) -> StoreProductDiscount? {
        guard let produit else { return nil }
        return remiseDeLancement(de: produit.introductoryDiscount,
                                 autorise: droitEssai.autorise(produit.productIdentifier))
    }

    nonisolated static func remiseDeLancement(de remise: StoreProductDiscount?, autorise: Bool) -> StoreProductDiscount? {
        guard autorise, let remise, remise.paymentMode != .freeTrial else { return nil }
        return remise
    }

    // MARK: - Purchase
    func purchase(package: Package) async throws -> PurchaseOutcome {
        do {
            return await finish(result: try await Purchases.shared.purchase(package: package))
        } catch let error where Self.isPurchaseDeferred(error) {
            return .deferred
        }
    }

    /// Achat d'un produit chargé hors offering (repli `directProducts`).
    /// Passe par RevenueCat comme l'achat par package : l'entitlement « premium »
    /// est donc suivi à l'identique.
    func purchase(product: StoreProduct) async throws -> PurchaseOutcome {
        do {
            return await finish(result: try await Purchases.shared.purchase(product: product))
        } catch let error where Self.isPurchaseDeferred(error) {
            return .deferred
        }
    }

    /// Ask to Buy / SCA : StoreKit met la transaction en attente d'approbation
    /// et RevenueCat le signale par `paymentPendingError`. Ce n'est PAS un
    /// échec d'achat — sans cette détection, l'utilisateur lisait un message
    /// d'erreur parlant de « Restaurer », faux sur toute la ligne (V10 #5).
    nonisolated static func isPurchaseDeferred(_ error: Error) -> Bool {
        (error as? ErrorCode) == .paymentPendingError
    }

    /// Suite commune aux deux chemins d'achat (entitlement, reprise, vérification).
    /// Ne THROW jamais : dès qu'un `PurchaseResultData` existe, l'achat a
    /// abouti — une relecture RevenueCat qui échoue (réseau) n'est pas un
    /// achat raté et ne doit JAMAIS s'afficher comme tel (promesse V10 #3).
    private func finish(result: PurchaseResultData) async -> PurchaseOutcome {
        // Un achat fait DANS l'app ne passe pas par `Transaction.updates`
        // (réservé aux achats faits ailleurs, aux renouvellements et aux
        // approbations) : le filet StoreKit l'ignorait. Or le 9 octobre 2026,
        // l'hebdo n'était toujours rattaché à aucun entitlement RevenueCat :
        // sans cette relecture, son achat n'ouvrait l'accès qu'après deux
        // relectures RevenueCat vaines (3 s), et par le chemin optimiste.
        if !result.userCancelled {
            await rafraichirFiletStoreKit()
        }
        applyFresh(customerInfo: result.customerInfo)

        var outcome = PurchaseOutcome.resolve(
            userCancelled: result.userCancelled,
            entitlementIsActive: isPremium
        )

        // RevenueCat peut confirmer la transaction quelques instants avant de
        // rafraîchir l'entitlement : 2 relectures espacées, cache contourné
        // (`.fetchCurrent`, la politique la plus fraîche du SDK), en `try?` —
        // un échec de lecture ne remonte jamais comme échec d'achat.
        if outcome == .entitlementPending {
            for attempt in 1...2 {
                if attempt > 1 {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
                guard let refreshed = try? await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent) else {
                    continue
                }
                applyFresh(customerInfo: refreshed)
                if isPremium {
                    outcome = .activated
                    break
                }
            }
        }

        // Toujours pas de confirmation lisible ? L'achat, lui, a réussi : le
        // résultat d'achat fait foi, l'accès est accordé. Le webhook RevenueCat
        // + verify-receipt corrigeront côté serveur si besoin.
        if outcome == .entitlementPending {
            applyFresh(customerInfo: customerInfo, isPremiumOverride: true)
            outcome = .activatedSyncPending
        }

        // La vérification serveur post-achat (`verify-receipt`, force: true) est
        // désormais déclenchée par `applyFresh` dès que l'accès s'ouvre — donc
        // ici, mais aussi après un code promo, une restauration ou une
        // approbation Ask to Buy, qui en étaient privées.
        return outcome
    }

    // MARK: - Restore Purchases
    func restorePurchases() async throws {
        let info = try await Purchases.shared.restorePurchases()
        applyFresh(customerInfo: info)
        // Les droits d'Apple, lus sur l'appareil : sans eux, un achat valide que
        // RevenueCat ne connaît pas encore passait pour « aucun abonnement ».
        await rafraichirFiletStoreKit()
    }

    // MARK: - Grace Period
    /// Accès premium avec filet : entitlement actif, OU dernier état connu
    /// (RevenueCat en mémoire, sinon cache disque `PremiumSnapshot`) encore
    /// couvert par la grâce de 3 jours. Consultée au cold start pour
    /// initialiser `isPremium` (V10 #4) — un retard de facturation ou une
    /// absence de réseau ne dégrade pas un abonné.
    var isPremiumWithGrace: Bool {
        if isPremium { return true }
        if abonnementStoreKitActif { return true }
        if let entitlement = customerInfo?.entitlements[Self.entitlementId] {
            return PremiumSnapshot(
                isPremium: entitlement.isActive,
                expirationDate: entitlement.expirationDate
            ).grantsAccess()
        }
        return PremiumSnapshot.load().grantsAccess()
    }

    // MARK: - Reset (for sign out)
    /// Clears the in-memory premium status and logs out of RevenueCat so
    /// the next user starts with a clean subscription state. Without this,
    /// User B would briefly see User A's premium entitlements after sign-out.
    /// Le filet hors-ligne est purgé aussi (`applyFresh(nil)`) — le cache
    /// d'un utilisateur ne doit jamais couvrir le suivant.
    func reset() async {
        // Le filet StoreKit tombe aussi : à la déconnexion, l'écran ne doit
        // rien laisser paraître de l'abonné précédent. Il se réarme tout seul
        // à la prochaine relecture (`checkPremiumStatus`) s'il y a bien un
        // abonnement Apple actif sur cet appareil.
        abonnementStoreKitActif = false
        expirationStoreKit = nil
        applyFresh(customerInfo: nil)
        offerings = nil
        do {
            // RevenueCat logOut resets to an anonymous user.
            let info = try await Purchases.shared.logOut()
            applyFresh(customerInfo: info)
        } catch {
            AppLogger.subscription.report(error, context: "reset/logOut")
        }
    }

    // MARK: - Link RevenueCat to Supabase User
    func identify(userId: String) async {
        do {
            let (info, _) = try await Purchases.shared.logIn(userId)
            applyFresh(customerInfo: info)
        } catch {
            AppLogger.subscription.report(error, context: "identify")
        }
    }
}

// MARK: - Purchases Delegate
private class HMPurchasesDelegate: NSObject, PurchasesDelegate {
    static let shared = HMPurchasesDelegate()

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        // Capture the singleton inside the MainActor task body so Swift 6
        // strict-concurrency does not flag a cross-actor reference: the closure
        // body itself is `@MainActor`, so `SubscriptionService.shared` (a
        // `@MainActor` property) is reachable without any nonisolated hop.
        // Push RevenueCat = source fraîche : passe par `applyFresh` (génération
        // anti-course + persistance du filet hors-ligne, V10 #4).
        Task { @MainActor in
            SubscriptionService.shared.applyFresh(customerInfo: customerInfo)
        }
    }
}
