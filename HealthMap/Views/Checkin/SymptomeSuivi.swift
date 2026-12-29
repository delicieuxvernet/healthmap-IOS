import SwiftUI
import Foundation

// MARK: - Le suivi d'un symptôme : son sens, ses mots, ses réponses
//
// Sorti de `SuiviView` : le sens d'un symptôme et la persistance des réponses
// servent aussi au moteur (`SuiviEngineV4`) et au Bilan.

// MARK: - Sens d'évolution d'un symptôme (logique métier)
// Un symptôme « problème » (ongles cassants, digestion, cheveux, humeur,
// sommeil, fatigue…) s'améliore quand sa courbe DESCEND. Un objectif positif
// (énergie, concentration…) s'améliore quand sa courbe MONTE.
enum SymptomDir { case lowerBetter, higherBetter }

struct SymptomTrend {
    let dir: SymptomDir
    let noun: String        // « tes ongles », « ton énergie »
    let betterLabel: String // « Moins cassants », « Plus d'énergie »
    let worseLabel: String  // « Plus cassants », « Moins d'énergie »

    /// La question du check-in, TOUJOURS dans le sens du mieux (« Plus nette
    /// qu'avant ? ») : une question neutre ne dit pas ce qu'on espère voir.
    var questionVersLeMieux: String { "\(betterLabel) qu'avant\u{00A0}?" }

    /// Le symbole de l'écran de question.
    var symbole: String {
        switch noun {
        case "ton énergie": return "bolt"
        case "ta concentration": return "brain.head.profile"
        case "tes ongles": return "hand.raised"
        case "tes cheveux": return "comb"
        case "ta digestion": return "fork.knife"
        case "ton humeur": return "face.smiling"
        case "ton sommeil": return "moon"
        case "ta fatigue": return "battery.25percent"
        case "ta peau": return "drop"
        case "ton stress": return "wind"
        default: return "heart.text.square"
        }
    }

    static func make(from symptom: String) -> SymptomTrend {
        let s = symptom.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        func has(_ ks: [String]) -> Bool { ks.contains { s.contains($0) } }
        // Les mots courts se lisent en entier : « las » se cache dans « classe »,
        // « forme » dans « inflammation informe ».
        let mots = Set(s.split { !$0.isLetter }.map(String.init))
        func mot(_ ks: [String]) -> Bool { !mots.isDisjoint(with: ks) }
        if has(["energie", "vitalit", "tonus", "entrain"]) || mot(["peche", "forme"]) {
            return SymptomTrend(dir: .higherBetter, noun: "ton énergie", betterLabel: "Plus d'énergie", worseLabel: "Moins d'énergie")
        }
        if has(["concentr", "memoire", "focus", "clart", "vigilan"]) {
            return SymptomTrend(dir: .higherBetter, noun: "ta concentration", betterLabel: "Plus nette", worseLabel: "Moins nette")
        }
        if has(["ongle"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "tes ongles", betterLabel: "Moins cassants", worseLabel: "Plus cassants")
        }
        // Des cheveux cassants ne tombent pas : la réponse parle de ce qui a été
        // déclaré, pas de chute.
        if has(["cheveu"]), has(["cass", "sec", "terne", "fragil"]), !has(["chute", "perte", "alopec"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "tes cheveux", betterLabel: "Plus solides", worseLabel: "Plus fragiles")
        }
        if has(["cheveu", "chute", "alopec"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "tes cheveux", betterLabel: "Moins de chute", worseLabel: "Plus de chute")
        }
        if has(["digest", "ballonn", "transit", "intestin", "constip"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ta digestion", betterLabel: "Plus légère", worseLabel: "Plus lourde")
        }
        if has(["humeur", "moral", "irritab", "nervos"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ton humeur", betterLabel: "Plus stable", worseLabel: "Moins stable")
        }
        if has(["sommeil", "dormir", "insomn", "reveil"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ton sommeil", betterLabel: "Meilleur", worseLabel: "Moins bon")
        }
        if has(["fatigue", "epuis"]) || mot(["las", "lasse", "lassitude"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ta fatigue", betterLabel: "Moins fatigué", worseLabel: "Plus fatigué")
        }
        if has(["peau", "acne", "bouton", "teint"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ta peau", betterLabel: "Plus nette", worseLabel: "Moins nette")
        }
        if has(["stress", "anxi"]) {
            return SymptomTrend(dir: .lowerBetter, noun: "ton stress", betterLabel: "Moins de stress", worseLabel: "Plus de stress")
        }
        // Un symptôme inconnu garde son nom entier : « tes douleur » n'est pas
        // du français.
        return SymptomTrend(dir: .lowerBetter, noun: symptom.prefix(1).lowercased() + symptom.dropFirst(),
                            betterLabel: "Mieux", worseLabel: "Moins bien")
    }
}

// MARK: - Maths partagées des courbes (lissage Catmull-Rom → Bézier)
// Interne (pas `private`) : partagé avec d'autres courbes du Suivi.
enum SuiviCurveMath {
    static func smoothPath(_ p: [CGPoint]) -> Path {
        var path = Path()
        guard p.count > 1 else { return path }
        path.move(to: p[0])
        for i in 0..<(p.count - 1) {
            let p0 = i > 0 ? p[i - 1] : p[i]
            let p1 = p[i]
            let p2 = p[i + 1]
            let p3 = i + 2 < p.count ? p[i + 2] : p2
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

// MARK: - Store du check-in (persistance locale scopée utilisateur + jour)
//
// Écrit EXACTEMENT dans les mêmes clés que lit `SuiviCheckinHistory` (moteur) :
// « healthmap_suivi_checkin_<uid>_<yyyy-MM-dd> » → dict { "feel_<id>": 0|1|2 }.
// La feuille ne s'ouvre qu'au toucher (2.2.0) : plus de drapeau « présenté ».
@MainActor
enum SuiviCheckinStore {
    static let symptomFeelKey = "symptome_today"   // mirror de SuiviCheckinHistory.feelKey

    private static var uid: String {
        AuthService.shared.cachedCurrentUserIdString ?? "anonymous"
    }
    private static func dayString(_ date: Date = Date()) -> String { CleDuJour.texte(date) }
    private static func checkinKey(_ day: String) -> String {
        "healthmap_suivi_checkin_\(uid)_\(day)"
    }

    /// Réponse du jour déjà enregistrée (au moins un symptôme) ?
    static func hasAnsweredToday() -> Bool {
        guard let dict = UserDefaults.standard.dictionary(forKey: checkinKey(dayString())) as? [String: Int]
        else { return false }
        // Nouveau format : au moins une clé `feel_<id>` ; repli ancien format.
        return dict.keys.contains { $0.hasPrefix("feel_") } || dict[symptomFeelKey] != nil
    }

    /// Enregistre le ressenti de CHAQUE symptôme répondu (`feel_<id>`) dans le
    /// dictionnaire scopé jour. `jour` est celui
    /// où la feuille s'est ouverte : ouverte à 23 h 58 et finie à 0 h 02, la
    /// réponse parle encore d'hier.
    static func saveToday(symptomFeels: [String: Int], jour: Date = Date()) {
        let cle = checkinKey(dayString(jour))
        var dict = (UserDefaults.standard.dictionary(forKey: cle) as? [String: Int]) ?? [:]
        for (sid, feel) in symptomFeels {
            dict[SuiviCheckinHistory.feelKeyFor(sid)] = feel
        }
        UserDefaults.standard.set(dict, forKey: cle)
        // Répondre au pop-up vaut démarrage du suivi : la promesse « ça met
        // tes courbes à jour » ne dépend plus du bandeau « Commencer mon suivi ».
        SuiviTrackingStore.startFromExistingCheckinsIfNeeded()
    }
}
