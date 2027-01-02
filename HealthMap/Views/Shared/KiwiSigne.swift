import SwiftUI

/// Un seul dessin pour l'app, les widgets et les activités en direct.
/// Le catalogue Identite est inclus dans les deux cibles via Partage.
struct KiwiSigne: View {
    enum Variante { case standard, mono }

    var taille: CGFloat? = 44
    var variante: Variante = .standard
    var encre: Color = .dsTexte

    var body: some View {
        Image(variante == .mono ? "OiseauKiwioMono" : "OiseauKiwio")
            .renderingMode(variante == .mono ? .template : .original)
            .resizable()
            .scaledToFit()
            .foregroundStyle(encre)
            .frame(width: taille, height: taille)
            .accessibilityHidden(true)
    }
}

// MARK: - Le nom

/// « Kiwio » en SF Pro Rounded gras, serré comme sur la maquette (-1 pt à 22 pt).
struct KiwiWordmark: View {
    var taille: CGFloat = 22

    var body: some View {
        Text("Kiwio")
            .font(.system(size: taille, weight: .bold, design: .rounded))
            .tracking(-0.045 * taille)
            .foregroundStyle(Color.dsTexte)
    }
}

// MARK: - Les compositions de la maquette

/// Signe au-dessus du nom : l'écran de chargement (72 pt + 22 pt), et les
/// en-têtes qui le prolongent (connexion, page de garde de l'onboarding).
struct KiwiEnTete: View {
    var signe: CGFloat = 72
    var nom: CGFloat = 22

    var body: some View {
        VStack(spacing: signe / 6) {
            KiwiSigne(taille: signe)
            KiwiWordmark(taille: nom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kiwio")
    }
}

/// La barre de l'app : signe 26 pt et nom 19 pt, côte à côte.
struct KiwiLockupBarre: View {
    var body: some View {
        HStack(spacing: 8) {
            KiwiSigne(taille: 26)
            KiwiWordmark(taille: 19)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kiwio")
    }
}

/// Conserve l'espace de la confirmation Premium, avec l'icône sur fond crème.
struct KiwiConfirmation: View {
    var body: some View {
        KiwiSigne(taille: 72)
    }
}

/// Le pied de page : signe 20 pt, le nom, puis ce qu'on lui passe
/// (la version, en petit).
struct KiwiPiedDePage: View {
    let detail: String

    var body: some View {
        HStack(spacing: 8) {
            KiwiSigne(taille: 20)
            KiwiWordmark(taille: 16)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Color.dsTertiaire)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    VStack(spacing: 28) {
        KiwiEnTete()
        KiwiLockupBarre()
        KiwiConfirmation()
        KiwiPiedDePage(detail: "2.2.1")
        KiwiSigne(taille: 26, variante: .mono)
    }
    .padding(30)
    .background(Color.dsFond)
}
