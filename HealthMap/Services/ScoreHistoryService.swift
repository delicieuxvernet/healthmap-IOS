import Foundation

// MARK: - Score Snapshot Model (shared)
struct ScoreSnapshot: Identifiable {
    let id: UUID
    let date: Date
    let score: Int
    let source: String
    let topDeficiencies: [(id: String, score: Int)]

    init(date: Date, score: Int, source: String, topDeficiencies: [(id: String, score: Int)] = []) {
        self.id = UUID()
        self.date = date
        self.score = score
        self.source = source
        self.topDeficiencies = topDeficiencies
    }

    private static let jourEtMois: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM"
        return f
    }()

    var dateFormatted: String { Self.jourEtMois.string(from: date) }

    var label: String {
        if score >= 75 { return "Excellent" }
        if score >= 60 { return "Bon" }
        if score >= 40 { return "À améliorer" }
        return "À renforcer"
    }
}

// MARK: - L'historique du score (2.2.0)
//
// « Évolution du score » était vide pour tout le monde : la fonction qui
// enregistre un point existait, personne ne l'appelait. Le tableau de bord
// l'appelle maintenant à la fin de chaque chargement (`noterLeJour`).
//
// Un point par jour et par compte, le premier du jour : la table
// `score_history` n'accepte qu'une ligne par jour, et ses règles ne laissent
// pas modifier une ligne existante. On demande donc « ajoute, sinon ne fais
// rien », jamais « remplace ».
//
// Une seule échelle : le score a changé de sens le 23 déc. 2026
// (`ScoreGlobal`). Nos lignes portent la marque `echelle` ; celles du site, et
// toutes celles d'avant, sont dans une autre unité et ne vont pas sur la
// même courbe. Pour la même raison, rien ne s'écrit plus dans la colonne
// `profiles.score_history`, que le site dessine avec son propre calcul.

/// `UserDefaults` se lit et s'écrit de n'importe quel fil : rien d'autre à garder.
final class ScoreHistoryService: @unchecked Sendable {
    static let shared = ScoreHistoryService()

    /// La marque des points calculés avec `ScoreGlobal` (colonne `trigger`).
    static let echelle = "part_des_besoins"

    /// Un point tel que l'appareil le garde.
    struct Point: Codable, Equatable {
        let jour: String
        let score: Int
    }

    private static let plafond = 90
    private let defauts: UserDefaults

    init(defauts: UserDefaults = .standard) {
        self.defauts = defauts
    }

    // Préfixe `healthmap_` : la déconnexion les efface avec le reste.
    private static func clePoints(_ userId: String) -> String { "healthmap_score_history_\(userId)" }
    private static func cleEnvoi(_ userId: String) -> String { "healthmap_score_envoye_\(userId)" }

    // MARK: - Enregistrer

    /// Garde le score du jour sur l'appareil, puis au serveur. Une fois par
    /// jour ; un échec (réseau, droits) ne dit rien et se retente au prochain
    /// chargement. Hors de la file d'attente hors ligne : elle rejouerait le
    /// point plus tard, à la date du rejeu.
    func noterLeJour(userId: String, score: Int, apportsBas: [(id: String, score: Int)], maintenant: Date = Date()) async {
        guard let jour = garderSurLAppareil(userId: userId, score: score, maintenant: maintenant),
              defauts.string(forKey: Self.cleEnvoi(userId)) != jour,
              let client = SupabaseService.shared.safeClient
        else { return }

        let ligne = LigneAEcrire(
            userId: userId,
            date: jour,
            healthScore: score,
            topDeficiencies: apportsBas.prefix(5).map { LigneAEcrire.Apport(id: $0.id, score: $0.score) },
            trigger: Self.echelle
        )
        do {
            try await client
                .from("score_history")
                .upsert(ligne, onConflict: "user_id,date", returning: .minimal, ignoreDuplicates: true)
                .execute()
            defauts.set(jour, forKey: Self.cleEnvoi(userId))
        } catch {
            AppLogger.database.notice("Score du jour non enregistré au serveur : \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Rend le jour noté, ou `nil` si le score ne se note pas.
    @discardableResult
    func garderSurLAppareil(userId: String, score: Int, maintenant: Date) -> String? {
        guard !userId.isEmpty, (1...100).contains(score) else { return nil }
        let jour = DateFormatters.yyyyMMdd.string(from: maintenant)
        var points = pointsGardes(userId: userId)
        guard !points.contains(where: { $0.jour == jour }) else { return jour }
        points.append(Point(jour: jour, score: score))
        if let donnees = try? JSONEncoder().encode(Array(points.suffix(Self.plafond))) {
            defauts.set(donnees, forKey: Self.clePoints(userId))
        }
        return jour
    }

    func pointsGardes(userId: String) -> [Point] {
        guard let donnees = defauts.data(forKey: Self.clePoints(userId)) else { return [] }
        return (try? JSONDecoder().decode([Point].self, from: donnees)) ?? []
    }

    // MARK: - Lire

    /// Les points qui se comparent entre eux, du plus récent au plus ancien :
    /// ceux du calcul actuel, un par jour.
    func loadHistory(userId: String) async -> [ScoreSnapshot] {
        Self.unParJour(await pointsDeLaTable(userId: userId).filter { $0.source == Self.echelle }
            + pointsDeLAppareil(userId: userId))
    }

    /// TOUT ce que le compte a comme historique, anciennes échelles et site
    /// compris : pour l'export des données, jamais pour une courbe.
    func loadHistoryComplet(userId: String) async -> [ScoreSnapshot] {
        async let table = pointsDeLaTable(userId: userId)
        async let site = pointsDuSite(userId: userId)
        let (deLaTable, duSite) = await (table, site)
        return Self.unParJour(deLaTable + pointsDeLAppareil(userId: userId) + duSite)
    }

    private func pointsDeLaTable(userId: String) async -> [ScoreSnapshot] {
        guard !userId.isEmpty, let client = SupabaseService.shared.safeClient else { return [] }
        do {
            let lignes: [LigneLue] = try await client
                .from("score_history")
                .select("date, health_score, top_deficiencies, trigger")
                .eq("user_id", value: userId)
                .order("date", ascending: false)
                .limit(Self.plafond)
                .execute()
                .value
            return lignes.compactMap(\.releve)
        } catch {
            AppLogger.database.notice("Historique du score illisible (table) : \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func pointsDuSite(userId: String) async -> [ScoreSnapshot] {
        guard !userId.isEmpty else { return [] }
        do {
            return try await DatabaseService.shared.loadWebScoreHistory(userId: userId).compactMap { entree in
                guard let date = DateFormatters.yyyyMMdd.date(from: entree.date) else { return nil }
                return ScoreSnapshot(
                    date: date,
                    score: entree.healthScore,
                    source: entree.trigger ?? "site",
                    topDeficiencies: (entree.topDeficiencies ?? []).map { (id: $0.id, score: $0.score) }
                )
            }
        } catch {
            AppLogger.database.notice("Historique du score illisible (site) : \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func pointsDeLAppareil(userId: String) -> [ScoreSnapshot] {
        pointsGardes(userId: userId).compactMap { point in
            guard let date = DateFormatters.yyyyMMdd.date(from: point.jour) else { return nil }
            return ScoreSnapshot(date: date, score: point.score, source: Self.echelle)
        }
    }

    /// Un point par jour : le premier de la liste gagne (le serveur, puis
    /// l'appareil, puis le site).
    static func unParJour(_ releves: [ScoreSnapshot]) -> [ScoreSnapshot] {
        var vus: Set<String> = []
        return releves
            .filter { vus.insert(DateFormatters.yyyyMMdd.string(from: $0.date)).inserted }
            .sorted { $0.date > $1.date }
    }

    // MARK: - L'écart

    func getScoreDelta(history: [ScoreSnapshot]) -> (delta: Int, weeks: Int, text: String) {
        let parDate = history.sorted { $0.date < $1.date }
        guard parDate.count >= 2, let premier = parDate.first, let dernier = parDate.last else {
            return (delta: 0, weeks: 0, text: "Pas encore assez de données")
        }

        let calendrier = Calendar.current
        let delta = dernier.score - premier.score
        let jours = max(1, calendrier.dateComponents(
            [.day],
            from: calendrier.startOfDay(for: premier.date),
            to: calendrier.startOfDay(for: dernier.date)
        ).day ?? 1)
        let semaines = jours / 7
        // Deux relevés à deux jours d'écart ne font pas « une semaine ».
        let duree = semaines > 0
            ? "\(semaines) semaine\(semaines > 1 ? "s" : "")"
            : "\(jours) jour\(jours > 1 ? "s" : "")"

        let texte: String
        if delta == 0 {
            texte = "Stable sur \(duree)"
        } else {
            texte = "\(delta > 0 ? "+" : "")\(delta) point\(abs(delta) > 1 ? "s" : "") en \(duree)"
        }
        return (delta: delta, weeks: max(1, semaines), text: texte)
    }
}

// MARK: - Les lignes de la table

private struct LigneAEcrire: Encodable, Sendable {
    struct Apport: Encodable, Sendable {
        let id: String
        let score: Int
    }

    let userId: String
    let date: String
    let healthScore: Int
    let topDeficiencies: [Apport]
    let trigger: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case date
        case healthScore = "health_score"
        case topDeficiencies = "top_deficiencies"
        case trigger
    }
}

/// Lecture tolérante : une colonne abîmée n'efface pas tout l'historique.
private struct LigneLue: Decodable, Sendable {
    struct Apport: Decodable, Sendable {
        let id: String
        let score: Int
    }

    let date: String?
    let healthScore: Int?
    let apports: [Apport]
    let trigger: String?

    enum CodingKeys: String, CodingKey {
        case date
        case healthScore = "health_score"
        case apports = "top_deficiencies"
        case trigger
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try? c.decode(String.self, forKey: .date)
        healthScore = try? c.decode(Int.self, forKey: .healthScore)
        apports = (try? c.decode([Apport].self, forKey: .apports)) ?? []
        trigger = try? c.decode(String.self, forKey: .trigger)
    }

    var releve: ScoreSnapshot? {
        guard let date, let healthScore, let jour = DateFormatters.yyyyMMdd.date(from: date) else { return nil }
        return ScoreSnapshot(
            date: jour,
            score: healthScore,
            source: trigger ?? "inconnue",
            topDeficiencies: apports.map { (id: $0.id, score: $0.score) }
        )
    }
}
