import SwiftUI

/// Palette Kiwio — couleurs de l'écran Scan et du vocal. Basculée sur Aube le
/// 16 déc. 2026 : `vert*` désigne désormais l'orange d'accent (noms gardés pour
/// les appelants), le bleu des protéines est devenu rouge.
///
/// Un seul accent : l'orange (`vert*` garde son nom pour les appelants). Le
/// rouge `#E5484D` porte les protéines depuis Aube ; il porte aussi l'alerte.
/// `Color+Theme.swift` et `KiwiDS.swift` restent la référence des autres écrans.
enum Kiwio {

    // MARK: - Accent

    /// Vert kiwi — l'unique accent : micro, chips actives, CTA, chiffres en grammes.
    static let vert = Color(hex: "D9640F")
    /// Vert foncé — texte sur fond vert pâle (badges « identifié »).
    static let vertFonce = Color(hex: "A84406")
    /// Vert pâle — fond des badges.
    static let vertPale = Color(hex: "FFE6D2")

    // MARK: - Fonds

    /// Fond d'écran : neutre depuis la refonte du 23 août 2026 (plus de crème).
    static let fond = Color.dsFond
    /// Fond des bottom-sheets : le même gris groupé.
    static let fondSheet = Color.dsFond
    /// Cartes blanches.
    static let carte = Color.dsCarte

    // MARK: - Texte

    static let encre = Color(hex: "2B1D16")
    static let secondaire = Color.dsSecondaire
    static let discret = Color.dsTertiaire

    // MARK: - États

    /// Ambre — « quantité ? », une réponse est attendue.
    static let ambre = Color(hex: "B36B00")
    static let ambreBordure = Color(hex: "FF9500").opacity(0.5)
    static let ambreFond = Color(hex: "FF9500").opacity(0.14)
    /// Rouge — annulation, suppression, surplus de calories.
    static let rouge = Color(hex: "E5484D")

    // MARK: - Surfaces neutres (style Apple natif)

    /// Fond des contrôles non actifs, search bar, pilule de waveform.
    static let neutre = Color(red: 120/255, green: 120/255, blue: 128/255).opacity(0.12)
    static let bordure = Color(hex: "2B1D16").opacity(0.08)

    // MARK: - Pastilles macros — SEUL endroit où le bleu est autorisé

    static let proteines = Color(hex: "E5484D")
    static let proteinesFond = Color(hex: "E5484D").opacity(0.10)
    static let glucides = Color(hex: "876200")
    static let glucidesFond = Color(hex: "F5B82E").opacity(0.14)
    static let lipides = Color(hex: "C2540A")
    static let lipidesFond = Color(hex: "F2701F").opacity(0.12)
}

extension Font {
    /// Chiffres clés (kcal, grammes, minuteur).
    ///
    /// `monospacedDigit()` garde l'alignement quand la valeur change sous les
    /// yeux — sans lui, un total qui passe de 99 à 100 fait sauter toute la
    /// ligne. Mais la police reste **arrondie**, comme les titres : la chasse
    /// fixe (`design: .monospaced`) introduisait une troisième famille, visible
    /// dès qu'un chiffre côtoyait son libellé (retour du 29 juil. 2026). Les
    /// chiffres restent alignés, ils ne changent plus de police.
    static func kiwioMono(_ taille: CGFloat, _ poids: Font.Weight = .semibold) -> Font {
        .system(size: taille, weight: poids, design: .default).monospacedDigit()
    }
}
