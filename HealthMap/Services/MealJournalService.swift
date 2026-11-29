import Foundation
import Supabase

/// Accès au journal alimentaire du jour — table `meal_scans` (partagée web↔iOS).
/// RLS : l'utilisateur lit / écrit / édite UNIQUEMENT ses propres repas
/// (`user_id = current_user_id()` = `profiles.id`). On passe donc l'id de profil
/// résolu (`AuthService.cachedCurrentUserIdString`).
final class MealJournalService {
    static let shared = MealJournalService()
    private init() {}

    private var client: SupabaseClient { SupabaseService.shared.client }

    // MARK: - Types

    /// Macros d'un repas, stockées dans la colonne jsonb `macros`.
    struct MealMacros: Codable, Equatable {
        var calories: Int = 0
        var proteins: Double = 0
        var carbs: Double = 0
        var fats: Double = 0
        var fiber: Double = 0

        init(calories: Int = 0, proteins: Double = 0, carbs: Double = 0,
             fats: Double = 0, fiber: Double = 0) {
            self.calories = calories
            self.proteins = proteins
            self.carbs = carbs
            self.fats = fats
            self.fiber = fiber
        }

        // Web/Edge peuvent écrire des décimaux ou omettre une clé (ex. fiber) —
        // décodage tolérant, aligné sur `MicroPct`. AVANT : une seule clé
        // manquante faisait échouer TOUT le décodage → macros silencieusement
        // remises à zéro par le `?? MealMacros()` de l'appelant.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let i = try? c.decode(Int.self, forKey: .calories) {
                calories = i
            } else {
                calories = Int(((try? c.decode(Double.self, forKey: .calories)) ?? 0).rounded())
            }
            proteins = (try? c.decode(Double.self, forKey: .proteins)) ?? 0
            carbs = (try? c.decode(Double.self, forKey: .carbs)) ?? 0
            fats = (try? c.decode(Double.self, forKey: .fats)) ?? 0
            fiber = (try? c.decode(Double.self, forKey: .fiber)) ?? 0
        }
    }

    /// Créneau du repas (colonne `meal_type`).
    enum MealSlot: String, Codable, CaseIterable {
        case breakfast, lunch, dinner, snack

        var label: String {
            switch self {
            case .breakfast: return "Matin"
            case .lunch:     return "Midi"
            case .dinner:    return "Soir"
            case .snack:     return "Encas"
            }
        }
        /// Le créneau tel qu'on l'enchaîne après un verbe (« Ajouter … »).
        /// `label.lowercased()` derrière « au » produisait « au encas » et des
        /// tournures bancales (« au matin ») : la préposition dépend du créneau,
        /// elle ne peut pas être collée à l'appel.
        var complementDeTemps: String {
            switch self {
            case .breakfast: return "le matin"
            case .lunch:     return "le midi"
            case .dinner:    return "le soir"
            case .snack:     return "en encas"
            }
        }
        var emoji: String {
            switch self {
            case .breakfast: return "☀️"
            case .lunch:     return "🍽️"
            case .dinner:    return "🌙"
            case .snack:     return "🍎"
            }
        }
        /// Créneau déduit de l'heure (pour un scan ajouté automatiquement).
        static func from(date: Date, calendar: Calendar = .current) -> MealSlot {
            switch calendar.component(.hour, from: date) {
            case 5..<11:  return .breakfast
            case 11..<15: return .lunch
            case 15..<18: return .snack
            default:      return .dinner
            }
        }

        /// Heure de référence du créneau, au milieu de la plage que lit
        /// `from(date:)` — pour qu'un repas daté d'un AUTRE jour retombe sur le
        /// même créneau à la relecture.
        var heureCanonique: (heure: Int, minute: Int) {
            switch self {
            case .breakfast: return (8, 0)
            case .lunch:     return (12, 30)
            case .snack:     return (16, 30)
            case .dinner:    return (20, 0)
            }
        }
    }

    /// Horodatage à écrire pour un repas ajouté sur le jour AFFICHÉ du journal.
    ///
    /// Aujourd'hui → l'instant présent, comme avant (l'heure réelle du repas
    /// vaut mieux qu'une heure de convention). Un autre jour → le jour choisi à
    /// l'heure canonique du créneau : sans ça, saisir le dîner de la veille à
    /// 00h30 posait « 00h30 » sur ce jour-là, et la relecture le rangeait au
    /// créneau `dinner` du mauvais bout de journée.
    static func horodatage(
        jour: Date,
        slot: MealSlot,
        maintenant: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        if calendar.isDate(jour, inSameDayAs: maintenant) { return maintenant }
        let h = slot.heureCanonique
        return calendar.date(
            bySettingHour: h.heure,
            minute: h.minute,
            second: 0,
            of: calendar.startOfDay(for: jour)
        ) ?? calendar.startOfDay(for: jour)
    }

    /// Apport d'un repas à UN nutriment, persisté dans la colonne jsonb
    /// `micros` (format Edge/web : `[{id, amount, unit, pctRDA}]`).
    /// `amount`/`unit` sont CONSERVÉS quand ils existent : le backend
    /// `day_summary` (compteur calories) somme les `amount` — les perdre à la
    /// réécriture mettrait la contribution du repas à zéro (revue P1).
    struct MicroPct: Codable, Equatable {
        let id: String
        let pctRDA: Int
        /// Quantité absolue (µg/mg/g selon le nutriment) — écrite par l'Edge,
        /// recalculée à la réécriture (pct/100 × RDA canonique, miroir Edge).
        let amount: Double?
        let unit: String?

        init(id: String, pctRDA: Int, amount: Double? = nil, unit: String? = nil) {
            self.id = id
            self.pctRDA = pctRDA
            self.amount = amount
            self.unit = unit
        }

        // `pctRDA` peut arriver en décimal selon la source (web) — on arrondit.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            if let i = try? c.decode(Int.self, forKey: .pctRDA) {
                pctRDA = i
            } else {
                pctRDA = Int(((try? c.decode(Double.self, forKey: .pctRDA)) ?? 0).rounded())
            }
            amount = try? c.decode(Double.self, forKey: .amount)
            unit = try? c.decode(String.self, forKey: .unit)
        }

        /// Le pourcentage pour une portion `facteur` fois plus grande, borné à
        /// 0-100.
        ///
        /// Un pourcentage enregistré s'arrête à 100 : 100 g de foie portent
        /// « 100 % » de B12 quand ils en apportent trente fois le repère. Le
        /// ramener à 10 g donnait 10 % au lieu de 100 %. Quand le plafond est
        /// atteint et que la vraie quantité est connue, on part d'elle — sauf si
        /// elle contredit le pourcentage (vieilles lignes en µg pour la
        /// vitamine D, dont le repère est en UI).
        func pctRamene(facteur: Double) -> Int {
            var base = Double(pctRDA)
            if pctRDA >= 100, let amount, let repere = MealJournalService.canonRDA[id], repere > 0 {
                base = max(base, amount / repere * 100)
            }
            return max(0, min(100, Int((base * facteur).rounded())))
        }
    }

    /// Un aliment d'un repas, tel que persisté dans la colonne jsonb
    /// `detected_foods`. DEUX formes coexistent en base :
    ///   • chaîne nue `"Poulet rôti"`            → ajouts manuels, lignes web/legacy
    ///   • objet `{name_fr, portion_g, macros, micros, …}` → scans photo (Edge ≥ v5)
    /// Décodage tolérant aux deux. À la RÉÉCRITURE, un item objet est réémis
    /// depuis son JSON BRUT (`raw`) : les clés que l'Edge écrit et que le web
    /// lit (`ciqual_code`, `confidence`, `nova_class`, `match_similarity`,
    /// `micros[].amount/.unit`…) sont conservées telles quelles (revue P1 :
    /// les perdre cassait le re-score web et le compteur `day_summary`).
    struct FoodEntry: Codable, Equatable {
        let name: String
        /// Portion en grammes — base du futur re-scaling de quantité.
        let portionG: Double?
        /// Macros de CET aliment (pas du repas). nil = détail indisponible.
        let macros: MealMacros?
        let micros: [MicroPct]?
        /// JSON brut de l'item objet (passthrough intégral à la réécriture).
        /// nil pour la forme chaîne nue et les items construits par iOS.
        let raw: [String: AnyJSON]?

        init(name: String, portionG: Double? = nil,
             macros: MealMacros? = nil, micros: [MicroPct]? = nil,
             raw: [String: AnyJSON]? = nil) {
            self.name = name
            self.portionG = portionG
            self.macros = macros
            self.micros = micros
            self.raw = raw
        }

        private enum CodingKeys: String, CodingKey {
            case nameFr = "name_fr"
            case name
            case portionG = "portion_g"
            case macros, micros
        }

        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) {
                name = s
                portionG = nil
                macros = nil
                micros = nil
                raw = nil
                return
            }
            // Élément inattendu (null, nombre…) → entrée vide, FILTRÉE en
            // aval — ne JAMAIS lever : une seule entrée corrompue viderait
            // tout le journal (incident historique du décodage strict).
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                name = ""
                portionG = nil
                macros = nil
                micros = nil
                raw = nil
                return
            }
            name = (try? c.decode(String.self, forKey: .nameFr))
                ?? (try? c.decode(String.self, forKey: .name))
                ?? ""
            portionG = try? c.decode(Double.self, forKey: .portionG)
            macros = try? c.decode(MealMacros.self, forKey: .macros)
            micros = try? c.decode([MicroPct].self, forKey: .micros)
            raw = try? decoder.singleValueContainer().decode([String: AnyJSON].self)
        }

        func encode(to encoder: Encoder) throws {
            // Passthrough + fusion : les clés annexes de l'item d'origine
            // (ciqual_code, confidence, nova_class…) repartent telles quelles,
            // et les champs TYPÉS (nom, portion, macros, micros) écrasent les
            // leurs — c'est ce qui rend le re-scaling de quantité trivial :
            // `rescaled(to:)` ne touche que les champs typés.
            if var dict = raw {
                dict["name_fr"] = .string(name)
                if let p = portionG { dict["portion_g"] = .double(p) }
                if let m = macros, let j = Self.anyJSON(m) { dict["macros"] = j }
                if let mi = micros, let j = Self.anyJSON(mi) { dict["micros"] = j }
                var c = encoder.singleValueContainer()
                try c.encode(dict)
                return
            }
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .nameFr)
            try c.encodeIfPresent(portionG, forKey: .portionG)
            try c.encodeIfPresent(macros, forKey: .macros)
            try c.encodeIfPresent(micros, forKey: .micros)
        }

        private static func anyJSON<T: Encodable>(_ value: T) -> AnyJSON? {
            guard let data = try? JSONEncoder().encode(value) else { return nil }
            return try? JSONDecoder().decode(AnyJSON.self, from: data)
        }

        /// Ce même aliment ramené à `newGrams` : re-scaling LINÉAIRE des
        /// macros, des `pctRDA` (borné 0-100) et des `amount` (valeur vraie,
        /// × facteur — pas re-dérivée d'un pct plafonné). nil si l'item n'a
        /// pas de base exploitable (pas de portion ou pas de macros) ou si
        /// `newGrams` est invalide. Les clés annexes du JSON brut restent
        /// intactes (voir `encode`). Pure — testable sans I/O.
        func rescaled(to newGrams: Double) -> FoodEntry? {
            guard let oldGrams = portionG, oldGrams > 0,
                  let om = macros, newGrams > 0 else { return nil }
            let k = newGrams / oldGrams
            func r1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
            func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
            let nm = MealMacros(
                calories: Int((Double(om.calories) * k).rounded()),
                proteins: r1(om.proteins * k),
                carbs: r1(om.carbs * k),
                fats: r1(om.fats * k),
                fiber: r1(om.fiber * k)
            )
            let nmi = (micros ?? []).map { mp in
                MicroPct(id: mp.id,
                         pctRDA: mp.pctRamene(facteur: k),
                         amount: mp.amount.map { r2($0 * k) },
                         unit: mp.unit)
            }
            return FoodEntry(name: name, portionG: newGrams,
                             macros: nm, micros: micros == nil ? nil : nmi, raw: raw)
        }
    }

    /// Un repas du journal, prêt pour l'UI.
    struct MealRecord: Identifiable, Equatable {
        let id: String
        let consumedAt: Date
        let slot: MealSlot
        /// Aliments du repas — riches (portion/macros/micros) pour les scans
        /// photo Edge ≥ v5 et les écritures iOS récentes, nom seul sinon.
        let items: [FoodEntry]
        let macros: MealMacros
        /// Vide pour les repas antérieurs à la persistance des micros
        /// (scans d'avant juillet 2026, ajouts manuels, lignes web).
        var micros: [MicroPct] = []

        /// Noms seuls — compat call-sites historiques (listes, titres, tests).
        var foods: [String] { items.map(\.name).filter { !$0.isEmpty } }

        /// Détail PAR aliment exploitable ? (chaque item porte ses macros —
        /// condition pour supprimer/éditer par aliment ; sinon les opérations
        /// restent au niveau du repas entier.)
        var hasItemDetail: Bool {
            !items.isEmpty && items.allSatisfy { $0.macros != nil }
        }

        init(id: String, consumedAt: Date, slot: MealSlot,
             items: [FoodEntry], macros: MealMacros, micros: [MicroPct] = []) {
            self.id = id
            self.consumedAt = consumedAt
            self.slot = slot
            self.items = items
            self.macros = macros
            self.micros = micros
        }

        /// Compat : construction par noms seuls (ajouts manuels, tests).
        init(id: String, consumedAt: Date, slot: MealSlot,
             foods: [String], macros: MealMacros, micros: [MicroPct] = []) {
            self.init(id: id, consumedAt: consumedAt, slot: slot,
                      items: foods.map { FoodEntry(name: $0) },
                      macros: macros, micros: micros)
        }
    }

    // MARK: - Insert (un scan ou un ajout manuel rejoint la journée)

    func insertScan(userId: String,
                    foods: [String],
                    macros: MealMacros,
                    slot: MealSlot,
                    micros: [MicroPct] = [],
                    consumedAt: Date = Date()) async throws {
        struct InsertRow: Encodable {
            let userId: String
            let consumedAt: String
            let mealType: String
            let detectedFoods: [String]
            let macros: MealMacros
            let micros: [MicroPct]
            enum CodingKeys: String, CodingKey {
                case userId = "user_id"
                case consumedAt = "consumed_at"
                case mealType = "meal_type"
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }
        let row = InsertRow(
            userId: userId,
            consumedAt: Self.iso.string(from: consumedAt),
            mealType: slot.rawValue,
            detectedFoods: foods,
            macros: macros,
            micros: micros
        )
        try await client.from("meal_scans").insert(row).execute()
    }

    func insertManual(userId: String,
                      name: String,
                      calories: Int,
                      slot: MealSlot,
                      consumedAt: Date = Date()) async throws {
        try await insertScan(userId: userId,
                             foods: [name],
                             macros: MealMacros(calories: calories),
                             slot: slot,
                             consumedAt: consumedAt)
    }

    /// Insère UN aliment (recherche) comme ligne mono-aliment, en forme
    /// RICHE (`detected_foods` = objet avec portion/macros/micros) : la ligne
    /// est ensuite éditable en quantité et ses `amount` comptent pour le
    /// backend `day_summary`. Agrégats de la ligne = l'item (mono-aliment).
    func insertFood(userId: String,
                    entry: FoodEntry,
                    slot: MealSlot,
                    consumedAt: Date = Date()) async throws {
        struct InsertRow: Encodable {
            let userId: String
            let consumedAt: String
            let mealType: String
            let detectedFoods: [FoodEntry]
            let macros: MealMacros
            let micros: [MicroPct]
            enum CodingKeys: String, CodingKey {
                case userId = "user_id"
                case consumedAt = "consumed_at"
                case mealType = "meal_type"
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }
        let row = InsertRow(
            userId: userId,
            consumedAt: Self.iso.string(from: consumedAt),
            mealType: slot.rawValue,
            detectedFoods: [entry],
            macros: entry.macros ?? MealMacros(),
            micros: entry.micros ?? []
        )
        try await client.from("meal_scans").insert(row).execute()
    }

    /// Insère PLUSIEURS aliments comme UN SEUL repas (une ligne `meal_scans`
    /// multi-aliments), à l'image d'un scan photo — c'est la forme d'un repas
    /// dicté : « poulet, pâtes et un yaourt » est un repas, pas trois.
    /// Agrégats de la ligne recalculés depuis les items via `aggregatesFromItems`,
    /// donc cohérents avec l'édition de quantité et avec `day_summary`.
    @discardableResult
    func insertFoods(userId: String,
                     entries: [FoodEntry],
                     slot: MealSlot,
                     consumedAt: Date = Date()) async throws -> Bool {
        guard !entries.isEmpty else { return false }

        struct InsertRow: Encodable {
            let userId: String
            let consumedAt: String
            let mealType: String
            let detectedFoods: [FoodEntry]
            let macros: MealMacros
            let micros: [MicroPct]
            enum CodingKeys: String, CodingKey {
                case userId = "user_id"
                case consumedAt = "consumed_at"
                case mealType = "meal_type"
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }
        let agg = Self.aggregatesFromItems(entries)
        let row = InsertRow(
            userId: userId,
            consumedAt: Self.iso.string(from: consumedAt),
            mealType: slot.rawValue,
            detectedFoods: entries,
            macros: agg.macros,
            micros: agg.micros
        )
        try await client.from("meal_scans").insert(row).execute()
        return true
    }

    // MARK: - Lecture des repas (jour ou plage)

    func loadDay(userId: String, day: Date = Date(), calendar: Calendar = .current) async throws -> [MealRecord] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return try await loadRange(userId: userId, from: start, to: end, calendar: calendar)
    }

    /// Repas d'une plage `[from, to)` — nourrit le score de la semaine (14
    /// derniers jours : semaine courante + précédente pour la comparaison). Une lecture
    /// en cours, ou tout juste finie, qui couvre cette plage est réutilisée.
    func loadRange(userId: String, from: Date, to: Date, calendar: Calendar = .current) async throws -> [MealRecord] {
        try await LecturesDuJournal.partage.lire(userId: userId, from: from, to: to) { [self] in
            try await lireAuServeur(userId: userId, from: from, to: to, calendar: calendar)
        }
    }

    private func lireAuServeur(userId: String, from: Date, to: Date, calendar: Calendar) async throws -> [MealRecord] {
        // `detected_foods` a DEUX formes en base (voir `FoodEntry`) : chaînes
        // nues (manuel/web/legacy) ou objets riches (scans photo Edge ≥ v5).
        // `FoodEntry` décode les deux — et conserve portion/macros/micros des
        // objets riches (lignes par aliment du journal). Historique : un type
        // strict `[String]` faisait ÉCHOUER le décodage de TOUTE la page dès
        // qu'un scan photo (objet) était présent → journal VIDE partout (score
        // hebdo, « Ta journée », Suivi, Plan à 0). Rester tolérant, toujours.
        struct RemoteRow: Decodable {
            let id: String
            let consumedAt: String
            let mealType: String?
            let detectedFoods: [FoodEntry]?
            let macros: MealMacros?
            let micros: [MicroPct]?
            enum CodingKeys: String, CodingKey {
                case id
                case consumedAt = "consumed_at"
                case mealType = "meal_type"
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }

        // `deleted_at IS NULL` : sans ce filtre les repas supprimés (soft
        // delete) réapparaissaient au rechargement suivant du journal.
        let rows: [RemoteRow] = try await client
            .from("meal_scans")
            .select("id, consumed_at, meal_type, detected_foods, macros, micros")
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .gte("consumed_at", value: Self.iso.string(from: from))
            .lt("consumed_at", value: Self.iso.string(from: to))
            .order("consumed_at", ascending: true)
            .execute()
            .value

        return rows.compactMap { r -> MealRecord? in
            // Un timestamp illisible ne doit JAMAIS rabattre le repas sur le
            // début de la fenêtre : rangé sur le mauvais jour, il polluait le
            // journal et cassait « 3 jours d'affilée » du Suivi. On écarte la
            // ligne en le disant — jamais un repas posé sur un jour inventé.
            guard let date = Self.parseTimestamp(r.consumedAt) else {
                AppLogger.database.warning("Journal: consumed_at illisible, ligne écartée (\(r.consumedAt, privacy: .public))")
                return nil
            }
            let slot = MealSlot(rawValue: r.mealType ?? "") ?? MealSlot.from(date: date, calendar: calendar)
            let items = (r.detectedFoods ?? []).filter { !$0.name.isEmpty }
            return MealRecord(id: r.id,
                              consumedAt: date,
                              slot: slot,
                              items: items,
                              macros: r.macros ?? MealMacros(),
                              micros: r.micros ?? [])
        }
    }

    // MARK: - Édition par aliment (suppression d'un item)

    /// RDA canoniques — MIROIR EXACT de `NUTRIENTS_RDA` de l'Edge
    /// `analyze-meal-photo/ciqual.ts` (sert à dériver `amount` depuis le
    /// pctRDA). Ne JAMAIS modifier sans changer l'Edge en même temps.
    /// ⚠️ vitD est en UI (1000), PAS en µg : l'ancienne valeur 15 (µg)
    /// divisait par ~66 l'amount vitD à chaque édition d'un repas (2 août 2026).
    static let canonRDA: [String: Double] = [
        "vitD": 1000, "vitB12": 2.4, "iron": 18, "magnesium": 400, "omega3": 1.6,
        "vitC": 90, "calcium": 1000, "zinc": 11, "iodine": 150, "fiber": 30,
    ]

    /// Agrégats du repas RECOMPOSÉS depuis ses items — miroir exact de
    /// l'Edge (`buildMealFromVision`) : macros = Σ items (arrondi 0,1 g) ;
    /// micros par id = min(100, Σ pct des items) dans l'ordre de première
    /// apparition, `amount = round2(pct/100 × RDA)`, `unit = ""` (contrat
    /// Edge, consommé par `day_summary`). ⚠️ NE PAS soustraire ligne − item :
    /// le plafond à 100 rend la soustraction fausse (revue P1 : deux items à
    /// 80 % → ligne 100 ; en retirer un doit laisser 80, pas 20).
    /// Pure — testable sans I/O.
    static func aggregatesFromItems(_ items: [FoodEntry]) -> (macros: MealMacros, micros: [MicroPct]) {
        func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
        var m = MealMacros()
        for it in items {
            guard let im = it.macros else { continue }
            m.calories += im.calories
            m.proteins += im.proteins
            m.carbs += im.carbs
            m.fats += im.fats
            m.fiber += im.fiber
        }
        m.proteins = round1(m.proteins)
        m.carbs = round1(m.carbs)
        m.fats = round1(m.fats)
        m.fiber = round1(m.fiber)

        var order: [String] = []
        var sums: [String: Int] = [:]
        for it in items {
            for mp in it.micros ?? [] {
                if sums[mp.id] == nil { order.append(mp.id) }
                sums[mp.id, default: 0] += mp.pctRDA
            }
        }
        let micros = order.map { id -> MicroPct in
            let pct = max(0, min(100, sums[id] ?? 0))
            let amount = Self.canonRDA[id].map { (Double(pct) / 100 * $0 * 100).rounded() / 100 }
            return MicroPct(id: id, pctRDA: pct, amount: amount, unit: amount != nil ? "" : nil)
        }
        return (m, micros)
    }

    /// Supprime UN aliment d'un repas. La ligne est RELUE d'abord (état
    /// autoritatif) et l'item retiré par VALEUR — jamais par index sur un
    /// snapshot UI potentiellement périmé (revue P1 : deux suppressions
    /// rapprochées ressuscitaient l'aliment déjà retiré). Les agrégats
    /// `macros`/`micros` sont recomposés depuis les items restants (le Bilan
    /// hebdo et `day_summary` lisent ces colonnes). Dernier aliment réel →
    /// soft delete du repas. Retourne `false` si l'item n'existe plus dans la
    /// ligne fraîche ou si la recomposition serait malhonnête (item restant
    /// sans macros) — l'appelant recharge et n'écrit rien.
    func deleteItem(recordId: String, item: FoodEntry) async throws -> Bool {
        struct FreshRow: Decodable {
            let detectedFoods: [FoodEntry]?
            enum CodingKeys: String, CodingKey {
                case detectedFoods = "detected_foods"
            }
        }
        let fresh: [FreshRow] = try await client
            .from("meal_scans")
            .select("detected_foods")
            .eq("id", value: recordId)
            .is("deleted_at", value: nil)
            .execute()
            .value
        guard let row = fresh.first else { return false }

        // Les items « fantômes » (nom vide) sont évacués à la réécriture :
        // ils n'ont aucune ligne UI, les garder rendrait les agrégats
        // recomposés ≠ somme des lignes visibles.
        var items = (row.detectedFoods ?? []).filter { !$0.name.isEmpty }
        guard let idx = items.firstIndex(of: item) else { return false }
        items.remove(at: idx)

        if items.isEmpty {
            try await softDelete(id: recordId)
            return true
        }
        guard items.allSatisfy({ $0.macros != nil }) else { return false }

        let (m, mm) = Self.aggregatesFromItems(items)
        struct UpdateRow: Encodable {
            let detectedFoods: [FoodEntry]
            let macros: MealMacros
            let micros: [MicroPct]
            enum CodingKeys: String, CodingKey {
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }
        try await client
            .from("meal_scans")
            .update(UpdateRow(detectedFoods: items, macros: m, micros: mm))
            .eq("id", value: recordId)
            .execute()
        return true
    }

    /// Change la QUANTITÉ d'un aliment d'un repas. Même patron sûr que la
    /// suppression : ligne relue fraîche, item retrouvé par VALEUR, re-scaling
    /// linéaire (`FoodEntry.rescaled`), agrégats recomposés depuis les items.
    /// `false` = item introuvable dans la ligne fraîche ou base inexploitable
    /// → l'appelant recharge sans écrire.
    func updateItemQuantity(recordId: String, item: FoodEntry, newGrams: Double) async throws -> Bool {
        struct FreshRow: Decodable {
            let detectedFoods: [FoodEntry]?
            enum CodingKeys: String, CodingKey {
                case detectedFoods = "detected_foods"
            }
        }
        let fresh: [FreshRow] = try await client
            .from("meal_scans")
            .select("detected_foods")
            .eq("id", value: recordId)
            .is("deleted_at", value: nil)
            .execute()
            .value
        guard let row = fresh.first else { return false }
        var items = (row.detectedFoods ?? []).filter { !$0.name.isEmpty }
        guard let idx = items.firstIndex(of: item),
              let updated = items[idx].rescaled(to: newGrams),
              items.allSatisfy({ $0.macros != nil }) else { return false }
        items[idx] = updated

        let (m, mm) = Self.aggregatesFromItems(items)
        struct UpdateRow: Encodable {
            let detectedFoods: [FoodEntry]
            let macros: MealMacros
            let micros: [MicroPct]
            enum CodingKeys: String, CodingKey {
                case detectedFoods = "detected_foods"
                case macros, micros
            }
        }
        try await client
            .from("meal_scans")
            .update(UpdateRow(detectedFoods: items, macros: m, micros: mm))
            .eq("id", value: recordId)
            .execute()
        return true
    }

    // MARK: - Recherche d'aliments (RPC unifiée CIQUAL ∪ Open Food Facts)

    /// Un résultat de recherche (léger). `id` = "ciqual:<code>" ou
    /// "off:<code-barres>" — clé de `foodDetail(id:)`.
    struct FoodHit: Identifiable, Decodable, Equatable {
        let id: String
        let source: String
        let name: String
        let brand: String?
        let kcal100g: Double?
        /// Photo de l'emballage (Open Food Facts). nil pour un générique CIQUAL.
        var image: String? = nil
        /// « A » à « E », seulement quand le produit en a un.
        var nutriscore: String? = nil
        /// Famille CIQUAL du générique (« produits céréaliers »).
        var groupe: String? = nil
        /// Sous-famille CIQUAL (« pâtes, riz et céréales »).
        var sousGroupe: String? = nil
        /// Score du classement serveur : départage les deux sections.
        var score: Double? = nil
        enum CodingKeys: String, CodingKey {
            case id, source, image, nutriscore, groupe, score
            case name = "nom"
            case brand = "marque"
            case kcal100g = "kcal_100g"
            case sousGroupe = "sous_groupe"
        }

        /// Ce que la vignette de la ligne affiche.
        var repere: RepereAliment {
            RechercheVisuelle.repere(source: source, image: image, nom: name,
                                     groupe: groupe, sousGroupe: sousGroupe)
        }

        /// « Barilla · 359 kcal / 100 g » ; « Viandes crues · 131 kcal / 100 g ».
        var sousTitre: String {
            RechercheVisuelle.sousTitre(source: source, marque: brand, groupe: groupe,
                                        sousGroupe: sousGroupe, kcal100g: kcal100g)
        }
    }

    /// Fiche complète d'un aliment, valeurs POUR 100 g. Les `micros` arrivent
    /// avec `amount`/`unit`/`pctRDA` DÉJÀ calculés côté SQL (RDA server-side,
    /// vitD en UI) — on les consomme tels quels et on re-scale ×(g/100),
    /// JAMAIS de recalcul de pct côté client. OFF : `microsIncomplets` = seule
    /// la fibre est connue (étiquette produit).
    struct FoodDetail: Decodable, Equatable {
        let id: String
        let source: String
        let name: String
        let brand: String?
        let kcal100g: Double?
        let proteins100g: Double?
        let carbs100g: Double?
        let fats100g: Double?
        let fiber100g: Double?
        let micros100g: [MicroPct]
        let microsIncomplets: Bool
        /// Portions humaines de la fiche (« 1 tranche », « 1 pot »…), telles que
        /// `get_food` les renvoie déjà. Servent à proposer la quantité en unités
        /// (`UnitPortionCatalog`) ; vide si la fiche n'en a pas.
        let portions: [FoodPortion]

        enum CodingKeys: String, CodingKey {
            case id, source, micros, portions
            case name = "nom"
            case brand = "marque"
            case kcal100g = "kcal_100g"
            case proteins100g = "proteines"
            case carbs100g = "glucides"
            case fats100g = "lipides"
            case fiber100g = "fibres"
            case microsIncomplets = "micros_incomplets"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            source = (try? c.decode(String.self, forKey: .source)) ?? ""
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            brand = try? c.decode(String.self, forKey: .brand)
            kcal100g = try? c.decode(Double.self, forKey: .kcal100g)
            proteins100g = try? c.decode(Double.self, forKey: .proteins100g)
            carbs100g = try? c.decode(Double.self, forKey: .carbs100g)
            fats100g = try? c.decode(Double.self, forKey: .fats100g)
            fiber100g = try? c.decode(Double.self, forKey: .fiber100g)
            micros100g = (try? c.decode([MicroPct].self, forKey: .micros)) ?? []
            microsIncomplets = (try? c.decode(Bool.self, forKey: .microsIncomplets)) ?? false
            portions = (try? c.decode([FoodPortion].self, forKey: .portions)) ?? []
        }

        init(id: String, source: String, name: String, brand: String? = nil,
             kcal100g: Double?, proteins100g: Double? = nil, carbs100g: Double? = nil,
             fats100g: Double? = nil, fiber100g: Double? = nil,
             micros100g: [MicroPct] = [], microsIncomplets: Bool = false,
             portions: [FoodPortion] = []) {
            self.id = id
            self.source = source
            self.name = name
            self.brand = brand
            self.kcal100g = kcal100g
            self.proteins100g = proteins100g
            self.carbs100g = carbs100g
            self.fats100g = fats100g
            self.fiber100g = fiber100g
            self.micros100g = micros100g
            self.microsIncomplets = microsIncomplets
            self.portions = portions
        }
    }

    /// Portion « humaine » d'une fiche aliment (`get_food`) : « 1 tranche » = 30 g.
    struct FoodPortion: Decodable, Equatable, Hashable {
        let label: String
        let grammes: Double
    }

    /// Recherche unifiée `search_foods` (CIQUAL ∪ OFF, 103k produits, scoring
    /// FTS+trigrammes+popularité server-side). Remplace l'ancien ilike sur
    /// `ciqual_foods` seul — les produits de marque arrivent d'OFF.
    /// Sert au repli de `searchFoodsVisuel`, et partout où l'on veut LE meilleur
    /// résultat, toutes sources mêlées.
    func searchFoods(query: String, limit: Int = 20) async throws -> [FoodHit] {
        struct Params: Encodable {
            let q: String
            let maxResults: Int
            enum CodingKeys: String, CodingKey {
                case q
                case maxResults = "max_results"
            }
        }
        return try await client
            .rpc("search_foods", params: Params(q: query, maxResults: limit))
            .execute()
            .value
    }

    /// La recherche des écrans à vignettes : `search_foods_visuel` ramène les
    /// meilleurs génériques ET les meilleurs produits de marque (deux sections),
    /// avec la photo, le Nutri-Score et la famille CIQUAL. Même classement que
    /// `search_foods`, qu'elle enveloppe. Si elle ne répond pas, on retombe sur
    /// `search_foods` : la recherche marche, sans ses repères.
    func searchFoodsVisuel(query: String, aliments: Int = 12, produits: Int = 12) async throws -> [FoodHit] {
        struct Params: Encodable {
            let q: String
            let maxAliments: Int
            let maxProduits: Int
            enum CodingKeys: String, CodingKey {
                case q
                case maxAliments = "max_aliments"
                case maxProduits = "max_produits"
            }
        }
        do {
            return try await client
                .rpc("search_foods_visuel",
                     params: Params(q: query, maxAliments: aliments, maxProduits: produits))
                .execute()
                .value
        } catch {
            // Une frappe de plus a annulé celle-ci : ne pas relancer pour rien.
            if Task.isCancelled || error is CancellationError { throw error }
            AppLogger.database.warning("search_foods_visuel failed, repli: \(error.localizedDescription, privacy: .public)")
            return try await searchFoods(query: query)
        }
    }

    /// La recherche de la feuille d'ajout (7 oct. 2026) : `search_foods_rapide`
    /// rend les mêmes colonnes que `search_foods_visuel`, mais un mot en cours
    /// de frappe compte (« céré »), les marques connues passent devant et les
    /// aliments infantiles ne sortent plus en tête. Si elle ne répond pas, on
    /// retombe sur `searchFoodsVisuel`.
    func searchFoodsRapide(query: String, aliments: Int = 12, produits: Int = 12) async throws -> [FoodHit] {
        struct Params: Encodable {
            let q: String
            let maxAliments: Int
            let maxProduits: Int
            enum CodingKeys: String, CodingKey {
                case q
                case maxAliments = "max_aliments"
                case maxProduits = "max_produits"
            }
        }
        do {
            return try await client
                .rpc("search_foods_rapide",
                     params: Params(q: query, maxAliments: aliments, maxProduits: produits))
                .execute()
                .value
        } catch {
            if Task.isCancelled || error is CancellationError { throw error }
            AppLogger.database.warning("search_foods_rapide failed, repli: \(error.localizedDescription, privacy: .public)")
            return try await searchFoodsVisuel(query: query, aliments: aliments, produits: produits)
        }
    }

    /// Fiche 100 g d'un aliment (`get_food`), pour la fiche portion. Gardée sur
    /// l'appareil (`FichesAliments`) : la feuille d'ajout redemandait les mêmes
    /// six à dix fiches à chaque ouverture.
    func foodDetail(id: String) async throws -> FoodDetail {
        if let connue = await FichesAliments.partage.connue(id) { return connue }
        struct Params: Encodable {
            let pFoodId: String
            enum CodingKeys: String, CodingKey {
                case pFoodId = "p_food_id"
            }
        }
        let reponse: PostgrestResponse<Void> = try await client
            .rpc("get_food", params: Params(pFoodId: id))
            .execute()
        let fiche = try JSONDecoder().decode(FoodDetail.self, from: reponse.data)
        await FichesAliments.partage.retenir(fiche, donnees: reponse.data, pour: id)
        return fiche
    }

    /// Construit l'item à insérer pour `grams` grammes d'un aliment de la
    /// fiche : macros ×(g/100) arrondies comme l'Edge, micros re-scalés
    /// (amount ×f arrondi 0,01 ; pct ×f borné 0-100) — les pct/amount/unit
    /// de la fiche sont la vérité server-side, PAS de recalcul RDA client.
    /// Les micros à 0 sont écartés (même règle que l'ajout manuel legacy).
    /// nil si la fiche n'a pas de kcal exploitables (produit OFF incomplet —
    /// on n'enregistre JAMAIS un aliment qu'on ne sait pas compter).
    /// Pure — testable sans I/O.
    static func entry(for detail: FoodDetail, grams: Double) -> FoodEntry? {
        guard grams > 0, let kcal100 = detail.kcal100g else { return nil }
        let f = grams / 100.0
        func r1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
        func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        let macros = MealMacros(
            calories: Int((kcal100 * f).rounded()),
            proteins: r1((detail.proteins100g ?? 0) * f),
            carbs: r1((detail.carbs100g ?? 0) * f),
            fats: r1((detail.fats100g ?? 0) * f),
            fiber: r1((detail.fiber100g ?? 0) * f)
        )
        let micros: [MicroPct] = detail.micros100g.compactMap { mp in
            let pct = mp.pctRamene(facteur: f)
            let amount = mp.amount.map { r2($0 * f) }
            guard pct > 0 || (amount ?? 0) > 0 else { return nil }
            return MicroPct(id: mp.id, pctRDA: pct, amount: amount, unit: mp.unit)
        }
        let name = detail.brand.map { "\(detail.name) · \($0)" } ?? detail.name
        // L'identifiant de l'aliment voyage avec l'item (`food_id`) : c'est lui
        // qui permet de relire sa composition complète (`micros_detail_100g`).
        return FoodEntry(name: name, portionG: grams, macros: macros, micros: micros,
                         raw: identite(detail.id))
    }

    /// L'identifiant de l'aliment, tel qu'il voyage avec l'item (`food_id`).
    static func identite(_ foodId: String?) -> [String: AnyJSON]? {
        guard let foodId, !foodId.isEmpty else { return nil }
        return ["food_id": .string(foodId)]
    }

    // MARK: - Composition détaillée des aliments (tous les micronutriments)

    /// Composition pour 100 g des aliments demandés (`micros_detail_100g`) :
    /// vitamines, minéraux et acides gras de la table Ciqual. Un apport non
    /// renseigné est ABSENT de la réponse, jamais à zéro. Un aliment inconnu
    /// revient avec une composition vide, pour ne pas être redemandé.
    func compositions(ids: [String]) async throws -> Compositions {
        guard !ids.isEmpty else { return [:] }
        struct Params: Encodable {
            let pFoodIds: [String]
            enum CodingKeys: String, CodingKey {
                case pFoodIds = "p_food_ids"
            }
        }
        struct Ligne: Decodable {
            let id: String
            let amount: Double
        }
        struct Entree: Decodable {
            let estime: Bool?
            let apports: [Ligne]?
        }
        let brut: [String: Entree] = try await client
            .rpc("micros_detail_100g", params: Params(pFoodIds: ids))
            .execute()
            .value
        var sortie: Compositions = [:]
        for id in ids {
            var apports: [String: Double] = [:]
            for ligne in brut[id]?.apports ?? [] {
                apports[ligne.id] = ligne.amount
            }
            sortie[id] = CompositionAliment(estime: brut[id]?.estime ?? false, apports: apports)
        }
        return sortie
    }

    // MARK: - Suppression douce (deleted_at)

    func softDelete(id: String) async throws {
        struct DelRow: Encodable {
            let deletedAt: String
            enum CodingKeys: String, CodingKey { case deletedAt = "deleted_at" }
        }
        try await client
            .from("meal_scans")
            .update(DelRow(deletedAt: Self.iso.string(from: Date())))
            .eq("id", value: id)
            .execute()
    }

    // MARK: - Helpers

    private static let iso = ISO8601DateFormatter()
    private static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// `consumed_at` arrive au format PostgREST, avec une fraction de seconde
    /// ABSENTE (ligne iOS), en millisecondes (ligne Edge), TRONQUÉE de ses
    /// zéros finaux (« .71 » — comportement Postgres, observé en prod) ou en
    /// microsecondes (« .717013 » — écriture/édition SQL ou web).
    /// ISO8601DateFormatter ne lit que 0 ou 3 chiffres : on normalise la
    /// fraction à 3 chiffres avant de re-tenter, plutôt que de perdre le repas.
    /// Interne (pas `private`) : testé directement avec les chaînes réelles.
    static func parseTimestamp(_ s: String) -> Date? {
        isoFraction.date(from: s)
            ?? iso.date(from: s)
            ?? isoFraction.date(from: normalizedFraction(s))
    }

    /// Ramène la fraction de seconde à EXACTEMENT 3 chiffres (complète ou
    /// tronque), sans toucher au reste de la chaîne. Pure — testable.
    private static func normalizedFraction(_ s: String) -> String {
        guard let dot = s.firstIndex(of: ".") else { return s }
        let debut = s.index(after: dot)
        var fin = debut
        while fin < s.endIndex, s[fin].isNumber { fin = s.index(after: fin) }
        guard fin > debut else { return s }
        let trois = String((String(s[debut..<fin]) + "000").prefix(3))
        return String(s[..<debut]) + trois + String(s[fin...])
    }
}
