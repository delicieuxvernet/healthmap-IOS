import Foundation
import os

// MARK: - Notification for reconnect
extension Notification.Name {
    static let healthmapDidReconnect = Notification.Name("healthmapDidReconnect")
}

// MARK: - Queued Operation
struct QueuedOperation: Codable, Identifiable, Sendable {
    let id: UUID
    let type: OperationType
    let payload: Data
    let createdAt: Date
    var retryCount: Int

    /// `scoreHistory` et `jsonbScoreHistory` n'étaient plus jamais mis en file.
    /// Une file écrite avant leur retrait se lit encore : l'élément inconnu
    /// tombe, les autres restent (`ElementDeFile`).
    enum OperationType: String, Codable, Sendable {
        case analyticsEvent
        case analyticsPostHog
        case streakSync          // Streak cross-platform sync
    }

    init(type: OperationType, payload: Data) {
        self.id = UUID()
        self.type = type
        self.payload = payload
        self.createdAt = Date()
        self.retryCount = 0
    }
}

/// Un élément illisible (type retiré, champ changé) ne fait pas perdre la file.
private struct ElementDeFile: Codable {
    let operation: QueuedOperation?

    init(from decoder: Decoder) throws {
        operation = try? QueuedOperation(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        try operation?.encode(to: encoder)
    }
}

// MARK: - Analytics Event Payload
// Les CodingKeys collent au schéma DB réel de `analytics_events`
// (user_id / event_name / properties / occurred_at) : le payload est inséré
// tel quel au replay. Les items persistés avec l'ancien schéma échouent au
// decode → drop automatique après `maxRetries` (perte acceptable, ils
// étaient de toute façon rejetés 400 par la DB).
struct AnalyticsEventPayload: Codable, Sendable {
    let userId: String
    let eventName: String
    let properties: [String: String]
    let occurredAt: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case eventName = "event_name"
        case properties
        case occurredAt = "occurred_at"
    }
}

// MARK: - Streak Sync Payload
struct StreakSyncPayload: Codable, Sendable {
    let userId: String
    let currentStreak: Int
    let longestStreak: Int
    let lastActivityDate: String?
}

// MARK: - PostHog Event Payload
/// API key is intentionally excluded from the persisted payload to avoid
/// storing secrets in the offline queue. The key is injected at flush time
/// from `AppConfig.shared.posthogAPIKey`.
struct PostHogEventPayload: Codable, Sendable {
    let event: String
    let distinctId: String
    let properties: [String: String]
    let timestamp: String
}

// MARK: - OfflineQueueService
/// Persists failed Supabase/PostHog writes to UserDefaults and retries them
/// when the network comes back. Observes `.healthmapDidReconnect` from
/// `ConnectivityService` to trigger automatic flushes.
///
/// Queue limits:
///   - Max 100 operations
///   - 30-day expiry per operation
///   - Max 5 retries per operation
///   - Max 10KB payload per operation
///
/// **Concurrency model** : the previous implementation used `NSLock` and re-entered
/// the lock across `await` resumptions inside `flush()`. That is undefined behavior
/// (the resume can happen on a different thread). We now combine two primitives :
///   - `OSAllocatedUnfairLock` (`storageLock`) for the synchronous queue-storage
///     mutations (`enqueue`, `pendingCount`). It is *never* held across an `await`.
///   - The actor's own isolation for the `isFlushing` re-entrancy guard inside
///     `performFlush()`.
final actor OfflineQueueService {

    nonisolated static let shared = OfflineQueueService()

    nonisolated private let userDefaultsKey = "healthmap_offline_queue"
    nonisolated private let maxOperations = 100
    nonisolated private let maxRetries = 5
    nonisolated private let maxPayloadBytes = 10_240 // 10KB
    nonisolated private let expiryInterval: TimeInterval = 30 * 24 * 60 * 60 // 30 days

    /// Protects synchronous queue-storage reads/writes. Held only for the duration
    /// of a `SecureStorageService.load`/`save` call — never across `await`.
    nonisolated private let storageLock = OSAllocatedUnfairLock()

    /// Re-entrancy guard for `performFlush()`. Only mutated inside actor isolation.
    private var isFlushing = false

    /// Forwarder so the static `Selector` can target this actor instance from
    /// `NotificationCenter` (which is a synchronous, non-isolated context).
    /// Lifetimed identically to the singleton.
    nonisolated private let reconnectForwarder = ReconnectForwarder()

    private init() {
        reconnectForwarder.target = self
        NotificationCenter.default.addObserver(
            reconnectForwarder,
            selector: #selector(ReconnectForwarder.handle),
            name: .healthmapDidReconnect,
            object: nil
        )
    }

    // MARK: - Enqueue (synchronous; safe to call from any context)

    /// Adds a failed operation to the persistent queue.
    /// Silently drops if payload exceeds 10KB or queue is at capacity (oldest evicted).
    nonisolated func enqueue(_ operation: QueuedOperation) {
        guard operation.payload.count <= maxPayloadBytes else {
            AppLogger.network.notice("OfflineQueue: dropped oversized payload (\(operation.payload.count) bytes)")
            return
        }

        let newCount: Int = storageLock.withLock {
            var queue = loadQueueLocked()

            // Une série plus récente remplace celle qui attendait : la rejouer
            // après écrirait l'ancienne par-dessus.
            if operation.type == .streakSync {
                queue.removeAll { $0.type == .streakSync }
            }

            // Evict oldest if at capacity : une statistique d'abord.
            if queue.count >= maxOperations {
                queue.remove(at: queue.firstIndex { $0.type != .streakSync } ?? 0)
            }

            queue.append(operation)
            saveQueueLocked(queue)
            return queue.count
        }

        AppLogger.network.debug("OfflineQueue: enqueued \(operation.type.rawValue, privacy: .public) (queue size: \(newCount, privacy: .public))")
    }

    /// Convenience: encodes a Codable payload and enqueues.
    nonisolated func enqueue<T: Encodable>(type: QueuedOperation.OperationType, payload: T) {
        guard let data = try? JSONEncoder().encode(payload) else {
            AppLogger.network.notice("OfflineQueue: failed to encode payload for \(type.rawValue, privacy: .public)")
            return
        }
        enqueue(QueuedOperation(type: type, payload: data))
    }

    // MARK: - Flush (fire-and-forget from sync contexts)

    /// Attempts to execute all queued operations. Successful items are removed;
    /// failed items have their retry count incremented. Called automatically on
    /// reconnect and can be called manually.
    ///
    /// Synchronous fire-and-forget — the actual flush runs inside the actor.
    nonisolated func flush() {
        Task { await self.performFlush() }
        // Les repas ont leur propre file, mais le même signal de départ.
        Task { @MainActor in await FileDesRepas.renvoyer() }
    }

    /// Ce qu'il advient d'un élément qu'on a essayé d'envoyer.
    private enum Issue {
        case partie
        /// Le serveur a dit non : compte dans `maxRetries`.
        case refusee
        /// Un autre compte est connecté, ou la session n'est pas encore là.
        case plusTard
        case sansReseau
    }

    /// Actor-isolated body of `flush()`. The `isFlushing` guard prevents
    /// concurrent flushes from racing on the queue. Heavy work (network
    /// `await`s) runs *outside* `storageLock`.
    private func performFlush() async {
        guard !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }

        // Snapshot the queue under the storage lock, then release it before
        // doing any async work.
        let queue: [QueuedOperation] = storageLock.withLock { loadQueueLocked() }
        guard !queue.isEmpty else { return }

        AppLogger.network.info("OfflineQueue: flushing \(queue.count, privacy: .public) operations")
        CrashReportingService.shared.breadcrumb(
            "offline_queue_flush started (\(queue.count) items)",
            category: "network",
            level: .info
        )

        for op in queue {
            // Drop expired
            if Date().timeIntervalSince(op.createdAt) > expiryInterval {
                AppLogger.network.notice("OfflineQueue: expired \(op.type.rawValue, privacy: .public) (age: \(Int(Date().timeIntervalSince(op.createdAt) / 86400), privacy: .public)d)")
                retirer(op.id)
                continue
            }

            // Drop exhausted retries
            if op.retryCount >= maxRetries {
                AppLogger.network.notice("OfflineQueue: max retries for \(op.type.rawValue, privacy: .public)")
                CrashReportingService.shared.captureMessage(
                    "OfflineQueue operation exhausted retries: \(op.type.rawValue)",
                    level: .warning
                )
                retirer(op.id)
                continue
            }

            // Chaque issue est écrite tout de suite : l'app fermée au milieu ne
            // renvoie pas ce qui est déjà parti.
            switch await executeOperation(op) {
            case .partie:
                retirer(op.id)
            case .refusee:
                compterUnRefus(op.id)
            case .plusTard:
                continue
            case .sansReseau:
                // Les suivantes attendraient chacune leur délai pour rien, et
                // une coupure ne doit pas user les cinq essais.
                AppLogger.network.info("OfflineQueue: network lost, will resume later")
                return
            }
        }
    }

    nonisolated private func retirer(_ id: UUID) {
        storageLock.withLock {
            let current = loadQueueLocked()
            saveQueueLocked(current.filter { $0.id != id })
        }
    }

    nonisolated private func compterUnRefus(_ id: UUID) {
        storageLock.withLock {
            var current = loadQueueLocked()
            guard let index = current.firstIndex(where: { $0.id == id }) else { return }
            current[index].retryCount += 1
            saveQueueLocked(current)
        }
    }

    // MARK: - Queue Info

    /// Current number of pending operations (for UI indicators and tests).
    /// Synchronous snapshot backed by `OSAllocatedUnfairLock` — safe to call
    /// from any thread/actor and always reflects writes performed by `enqueue`
    /// (which run synchronously under the same lock).
    nonisolated var pendingCount: Int {
        storageLock.withLock { loadQueueLocked().count }
    }

    // MARK: - Reconnect Handler

    /// Called by `ReconnectForwarder` when `.healthmapDidReconnect` fires.
    fileprivate nonisolated func handleReconnectFromForwarder() {
        AppLogger.network.info("OfflineQueue: reconnect detected, flushing")
        flush()
    }

    // MARK: - Execute Single Operation

    /// Les droits du serveur ne laissent écrire que son propre compte : une
    /// ligne d'un autre compte serait refusée à chaque essai.
    private func estLeCompteConnecte(_ userId: String) async -> Bool {
        let courant = await AuthService.shared.cachedCurrentUserIdString
        return courant?.caseInsensitiveCompare(userId) == .orderedSame
    }

    private func executeOperation(_ op: QueuedOperation) async -> Issue {
        do {
            switch op.type {
            case .analyticsEvent:
                let payload = try JSONDecoder().decode(AnalyticsEventPayload.self, from: op.payload)
                guard SupabaseService.shared.safeClient != nil,
                      await estLeCompteConnecte(payload.userId) else { return .plusTard }
                try await SupabaseService.shared.client
                    .from("analytics_events")
                    .insert(payload)
                    .execute()
                return .partie

            case .analyticsPostHog:
                let payload = try JSONDecoder().decode(PostHogEventPayload.self, from: op.payload)
                // Inject API key at flush time (never persisted in the queue)
                guard let apiKey = AppConfig.shared.posthogAPIKey else { return .partie } // discard if no key
                guard let url = URL(string: "https://eu.i.posthog.com/capture/") else { return .refusee }
                let jsonPayload: [String: Any] = [
                    "api_key": apiKey,
                    "event": payload.event,
                    "distinct_id": payload.distinctId,
                    "properties": payload.properties,
                    "timestamp": payload.timestamp,
                ]
                guard let body = try? JSONSerialization.data(withJSONObject: jsonPayload) else { return .refusee }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = body
                let (_, reponse) = try await URLSession.shared.data(for: req)
                let code = (reponse as? HTTPURLResponse)?.statusCode ?? 0
                return (200..<300).contains(code) ? .partie : .refusee

            case .streakSync:
                let payload = try JSONDecoder().decode(StreakSyncPayload.self, from: op.payload)
                guard await estLeCompteConnecte(payload.userId) else { return .plusTard }
                // Une série écrite entre-temps (autre jour, autre appareil) est
                // plus fraîche que celle qui attendait.
                let auServeur = try await DatabaseService.shared.loadStreakData(userId: payload.userId)
                guard Self.serieAEcrire(payload, auServeur: (auServeur.currentStreak, auServeur.lastActivityDate)) else {
                    return .partie
                }
                try await DatabaseService.shared.syncStreakData(
                    userId: payload.userId,
                    currentStreak: payload.currentStreak,
                    longestStreak: payload.longestStreak,
                    lastActivityDate: payload.lastActivityDate
                )
                return .partie
            }
        } catch {
            AppLogger.network.notice("OfflineQueue: execute \(op.type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            if error is CancellationError { return .plusTard }
            return PanneReseau.estReseau(error) ? .sansReseau : .refusee
        }
    }

    /// Vrai si la série en attente en dit plus que le serveur. Les dates
    /// « yyyy-MM-dd » se comparent comme du texte. Pure.
    nonisolated static func serieAEcrire(_ attente: StreakSyncPayload,
                                         auServeur: (serie: Int, dernierJour: String?)) -> Bool {
        guard let dernierJour = auServeur.dernierJour.map({ String($0.prefix(10)) }) else { return true }
        guard let jour = attente.lastActivityDate else { return false }
        return jour == dernierJour ? attente.currentStreak > auServeur.serie : jour > dernierJour
    }

    // MARK: - Persistence (SecureStorageService)
    //
    // All accesses are synchronous and protected by `storageLock`. They are
    // marked `nonisolated` so they can be called from the synchronous
    // `enqueue` / `pendingCount` paths.

    /// Must be called while holding `storageLock`.
    nonisolated private func loadQueueLocked() -> [QueuedOperation] {
        // Try loading from SecureStorageService first
        if let queue: [ElementDeFile] = SecureStorageService.shared.load(forKey: userDefaultsKey) {
            return queue.compactMap(\.operation)
        }

        // Migration: check for legacy UserDefaults data
        if let legacyData = UserDefaults.standard.data(forKey: userDefaultsKey),
           let legacyQueue = (try? JSONDecoder().decode([ElementDeFile].self, from: legacyData))?
               .compactMap(\.operation) {
            AppLogger.network.info("OfflineQueue: migrating \(legacyQueue.count, privacy: .public) items from UserDefaults to SecureStorage")
            SecureStorageService.shared.save(legacyQueue, forKey: userDefaultsKey)
            UserDefaults.standard.removeObject(forKey: userDefaultsKey)
            return legacyQueue
        }

        return []
    }

    /// Must be called while holding `storageLock`.
    nonisolated private func saveQueueLocked(_ queue: [QueuedOperation]) {
        SecureStorageService.shared.save(queue, forKey: userDefaultsKey)
    }
}

// MARK: - ReconnectForwarder
/// Tiny `NSObject` shim so `NotificationCenter` (which dispatches synchronously
/// on the posting thread) can target the actor without using `@objc` on the
/// actor itself (which would forbid `nonisolated` actor methods being `@objc`
/// accessible). The forwarder simply hops back into the actor via the
/// `nonisolated` `flush()` entry point.
private final class ReconnectForwarder: NSObject {
    weak var target: OfflineQueueService?

    @objc func handle() {
        target?.handleReconnectFromForwarder()
    }
}
