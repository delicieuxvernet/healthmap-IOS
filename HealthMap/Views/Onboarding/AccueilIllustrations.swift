import SwiftUI

// MARK: - Les images des premiers écrans
//
// Elles montrent les gestes de l'app avec ses vraies icônes. Aucun chiffre
// inventé : ni score, ni pourcentage avant que la personne ait répondu.
// Décoratives, donc muettes pour VoiceOver : le titre dit l'essentiel.

/// Une icône d'aliment sur sa pastille blanche.
struct AccueilAliment: View {
    let image: String
    var taille: CGFloat = 64

    var body: some View {
        Image(image)
            .resizable()
            .scaledToFit()
            .padding(taille * 0.2)
            .frame(width: taille, height: taille)
            .verre(.carte, forme: Circle())
    }
}

/// Le kiwi au milieu de ce qu'on mange : l'image de la porte d'entrée.
struct AccueilCouronne: View {
    /// Fait arriver les aliments un à un.
    let visible: Bool

    private static let aliments = [
        "fluent_avocado", "fluent_fish", "fluent_strawberry", "fluent_egg", "fluent_broccoli", "fluent_cheese",
    ]

    var body: some View {
        GeometryReader { geo in
            let cote = min(geo.size.width, geo.size.height)
            let rayon = cote * 0.38
            ZStack {
                KiwiMascotte(animee: true)
                    .frame(width: cote * 0.36, height: cote * 0.36)
                ForEach(Array(Self.aliments.enumerated()), id: \.element) { rang, image in
                    let angle = Double(rang) / Double(Self.aliments.count) * 2 * Double.pi - Double.pi / 2
                    AccueilAliment(image: image, taille: cote * 0.2)
                        .verreCascade(visible, delai: 0.1 + 0.06 * Double(rang))
                        .offset(x: rayon * CGFloat(cos(angle)), y: rayon * CGFloat(sin(angle)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Une image par promesse de la présentation.
struct AccueilVignette: View {
    enum Genre { case bilan, repas, plan }

    let genre: Genre
    let visible: Bool

    var body: some View {
        Group {
            switch genre {
            case .bilan: bilan
            case .repas: repas
            case .plan: plan
            }
        }
        .frame(maxWidth: 360)
        .accessibilityHidden(true)
    }

    // MARK: Le bilan : on touche ce qu'on mange

    private var bilan: some View {
        let aliments: [(image: String, nom: String, choisi: Bool)] = [
            ("fluent_egg", "Œufs", true), ("fluent_cheese", "Fromage", false), ("fluent_broccoli", "Brocoli", true),
            ("fluent_fish", "Poisson", false), ("fluent_spaghetti", "Pâtes", true), ("fluent_banana", "Banane", false),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
            ForEach(Array(aliments.enumerated()), id: \.element.nom) { rang, aliment in
                VStack(spacing: 8) {
                    Image(aliment.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 40, height: 40)
                    Text(aliment.nom)
                        .font(.dsLegendeMoyenne)
                        .foregroundStyle(Color.dsTexte)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 96)
                .verreCarte()
                .overlay(alignment: .topTrailing) {
                    if aliment.choisi {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.dsHeadline)
                            .foregroundStyle(Color.white, Color.dsAccentVif)
                            .padding(8)
                    }
                }
                .verreCascade(visible, delai: 0.05 * Double(rang))
            }
        }
    }

    // MARK: Le journal : on raconte, c'est noté

    private var repas: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                DSTuileIcone(icone: "mic.fill")
                Text("« Deux œufs, une salade et un kiwi »")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(DS.paddingCarte)
            .verreCarte()
            .verreCascade(visible)

            VStack(spacing: 0) {
                ligne("fluent_egg", "Œufs", rang: 1)
                DSSeparator()
                ligne("fluent_leafygreen", "Salade verte", rang: 2)
                DSSeparator()
                ligne("fluent_kiwi", "Kiwi", rang: 3)
            }
            .padding(.vertical, 4)
            .verreCarte()
            .verreCascade(visible, delai: 0.12)
        }
    }

    // MARK: Le plan : des gestes, pas des chiffres

    private var plan: some View {
        VStack(spacing: 12) {
            carteDuPlan("fluent_fish", "Du poisson", "Deux fois par semaine", rang: 0)
            carteDuPlan("fluent_leafygreen", "Des légumes verts", "Au déjeuner", rang: 1)
            carteDuPlan("fluent_sun", "Un tour dehors", "Le matin, dès qu'il fait beau", rang: 2)
        }
    }

    private func ligne(_ image: String, _ nom: String, rang: Int) -> some View {
        HStack(spacing: 12) {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
            Text(nom)
                .font(.dsCorps)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsCouvertTexte)
                .verreCascade(visible, delai: 0.15 + 0.1 * Double(rang), decalage: 0)
        }
        .padding(.horizontal, DS.paddingCarte)
        .frame(minHeight: 52)
    }

    private func carteDuPlan(_ image: String, _ titre: String, _ quand: String, rang: Int) -> some View {
        HStack(spacing: 12) {
            Image(image)
                .resizable()
                .scaledToFit()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(titre)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text(quand)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.paddingCarte)
        .verreCarte()
        .verreCascade(visible, delai: 0.08 * Double(rang))
    }
}

/// Le gabarit d'un premier écran : une image, un titre, une phrase. Il tient
/// sans défiler sur un petit iPhone, et défile en très grande taille de texte
/// au lieu de couper.
struct AccueilPage<Illustration: View>: View {
    let titre: String
    let texte: String
    /// La part de la hauteur laissée à l'image ; `nil` : sa hauteur à elle.
    var hauteurImage: CGFloat? = nil
    @ViewBuilder let image: () -> Illustration

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 0)
                    image()
                        .frame(maxWidth: .infinity)
                        .frame(height: hauteurImage.map { max(180, geo.size.height * $0) })
                    VStack(spacing: 12) {
                        Text(titre)
                            .font(.dsGrandTitre)
                            .tracking(DSTracking.grandTitre)
                            .foregroundStyle(Color.dsTexte)
                            .accessibilityAddTraits(.isHeader)
                        Text(texte)
                            .font(.dsCorps)
                            .tracking(DSTracking.corps)
                            .foregroundStyle(Color.dsSecondaire)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
