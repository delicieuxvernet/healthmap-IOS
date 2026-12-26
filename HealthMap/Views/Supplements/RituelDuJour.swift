import SwiftUI

// MARK: - Le rituel du jour : ce qui se prend, ce qui est pris, la série
//
// Une seule liste pour tout l'onglet. Elle réunit les prises que le bilan
// propose (`SuiviEngineV4.complementsRituel`, les mêmes que sur les widgets) et
// les compléments que la personne dit déjà prendre (`ChoixRituel`). Avant, ces
// deux listes vivaient dans deux cartes voisines, qui comptaient chacune de
// leur côté.
//
// Les coches restent celles de `RituelStore` : une clé par compte et par jour,
// à l'heure du téléphone. Rien d'autre n'est écrit.

/// Une prise du rituel, prête à afficher et à cocher.
struct PriseDuRituel: Identifiable, Equatable {
    let id: String
    let nom: String
    /// « matin », « midi », « soir », ou « jour » quand rien n'est précisé.
    let moment: String
    let image: String
    /// Proposée par le bilan (`false` : ajoutée par la personne).
    let duBilan: Bool
    let faite: Bool

    var precision: String {
        duBilan ? "\(RituelDuJour.quand(moment)) · proposé par ton bilan" : RituelDuJour.quand(moment)
    }
}

enum RituelDuJour {

    /// Le moment par défaut d'un complément ajouté par la personne : elle n'a
    /// donné aucune heure, on n'en invente pas.
    static let sansMoment = "jour"

    /// La liste du jour, du matin au soir. Un complément proposé par le bilan
    /// ET déjà pris n'apparaît qu'une fois.
    static func prises(bilan: [SuiviEngineV4.RituelItem],
                       personnels: [NutrientID],
                       cochees: Set<String>) -> [PriseDuRituel] {
        var vus: Set<String> = []
        var liste: [PriseDuRituel] = []
        for item in bilan where vus.insert(item.id).inserted {
            liste.append(PriseDuRituel(
                id: item.id,
                nom: item.nom,
                moment: item.moment,
                image: NutrientID(rawValue: item.id).map { GuideMarques.image($0) } ?? "RituelFlacon",
                duBilan: true,
                faite: cochees.contains(item.id)
            ))
        }
        for id in personnels where vus.insert(id.rawValue).inserted {
            liste.append(PriseDuRituel(
                id: id.rawValue,
                nom: SupplementEngine.nutrientLabel(for: id),
                moment: sansMoment,
                image: GuideMarques.image(id),
                duBilan: false,
                faite: cochees.contains(id.rawValue)
            ))
        }
        // Tri stable : à moment égal, l'ordre d'arrivée est gardé.
        return liste.enumerated()
            .sorted { a, b in
                let ra = rang(a.element.moment), rb = rang(b.element.moment)
                return ra == rb ? a.offset < b.offset : ra < rb
            }
            .map(\.element)
    }

    private static func rang(_ moment: String) -> Int {
        switch moment {
        case "matin": return 0
        case "midi": return 1
        case "soir": return 2
        default: return 3
        }
    }

    static func quand(_ moment: String) -> String {
        switch moment {
        case "matin": return "Le matin"
        case "midi": return "Le midi"
        case "soir": return "Le soir"
        case sansMoment, "": return "Dans la journée"
        default: return moment.capitalizedFirstLetter
        }
    }

    /// La phrase sous le grand chiffre.
    static func phrase(faites: Int, total: Int) -> String {
        let reste = max(0, total - faites)
        switch reste {
        case 0: return "Tout est pris pour aujourd'hui."
        case 1: return "Il te reste une prise."
        default: return "Il te reste \(reste) prises."
        }
    }

    /// L'action de la barre : elle note tout ce qui reste. `nil` quand il ne
    /// reste rien.
    static func titreAction(faites: Int, total: Int) -> String? {
        let reste = max(0, total - faites)
        if reste == 0 { return nil }
        if reste == 1 { return "Noter ma prise" }
        return faites == 0 ? "J'ai tout pris" : "J'ai pris le reste"
    }
}

// MARK: - La série

/// Les jours de suite avec au moins une prise notée. Lue dans les coches déjà
/// rangées par `RituelStore`, jamais comptée à part : elle ne peut pas dire
/// autre chose que ce qui a été noté.
enum SerieRituel {

    /// Le jour en cours ne casse pas la série tant qu'il n'est pas fini : sans
    /// prise aujourd'hui, on compte depuis hier.
    static func jours(aujourdhui: Date = Date(),
                      calendrier: Calendar = .current,
                      note: (Date) -> Bool) -> Int {
        var jour = calendrier.startOfDay(for: aujourdhui)
        if !note(jour) {
            guard let veille = calendrier.date(byAdding: .day, value: -1, to: jour) else { return 0 }
            jour = veille
        }
        var compte = 0
        while compte < 366, note(jour) {
            compte += 1
            guard let veille = calendrier.date(byAdding: .day, value: -1, to: jour) else { break }
            jour = veille
        }
        return compte
    }

    /// Même clé que `RituelStore` : compte, puis jour à l'heure du téléphone.
    static func cle(compte: String, jour: Date, format: DateFormatter) -> String {
        "healthmap_rituel_checked_\(compte)_\(format.string(from: jour))"
    }

    static func formatDuJour(fuseau: TimeZone = .current) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = fuseau
        format.dateFormat = "yyyy-MM-dd"
        return format
    }

    @MainActor
    static func actuelle(dans base: UserDefaults = .standard) -> Int {
        let compte = AuthService.shared.cachedCurrentUserIdString ?? "anonymous"
        let format = formatDuJour()
        return jours { jour in
            !(base.stringArray(forKey: cle(compte: compte, jour: jour, format: format)) ?? []).isEmpty
        }
    }

    /// Une série commence à deux jours.
    static func libelle(_ jours: Int) -> String? {
        jours >= 2 ? "\(jours) jours de suite" : nil
    }
}

// MARK: - La case d'une prise

/// Un cercle vide, puis un rond vert où la coche se trace. La gerbe et le
/// rebond ne partent qu'en cochant ; décocher vide la case, c'est tout.
struct CocheRituel: View {
    let faite: Bool

    @State private var salve = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(faite ? Color.dsCouvertTexte : Color.clear)
                .animation(reduceMotion ? nil : Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.25), value: faite)
            Circle()
                .strokeBorder(Color.dsTertiaire, lineWidth: 2)
                .opacity(faite ? 0 : 1)
                .animation(nil, value: faite)
            TraceDeCoche()
                .trim(from: 0, to: faite ? 1 : 0)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 16, height: 16)
                .animation(reduceMotion ? nil : Animation.kiwiSoft.delay(faite ? 0.1 : 0), value: faite)
        }
        .frame(width: 28, height: 28)
        .verrePop(salve, creux: 0.75, crete: KiwiEchelle.coche, duree: 0.45)
        .verreGerbe(
            salve,
            couleurs: [Color.dsCouvert, Color.dsAccentVif, Color.teinteVitamineD],
            nombre: 12,
            distance: 30
        )
        .onChange(of: faite) { _, oui in
            if oui { salve += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// Le tracé de la coche, dans un repère de 16 : il part de la gauche, descend,
/// puis remonte vers la droite.
private struct TraceDeCoche: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 3.5 / 16, y: rect.minY + rect.height * 8.5 / 16))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 6.8 / 16, y: rect.minY + rect.height * 11.5 / 16))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 12.5 / 16, y: rect.minY + rect.height * 4.8 / 16))
        return path
    }
}
