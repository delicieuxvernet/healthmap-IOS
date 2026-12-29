import SwiftUI

// MARK: - Standard ou Premium : le tableau aux kiwis (2.2.0)
//
// Première étape de la feuille Premium, à chaque ouverture tant qu'on n'est
// pas abonné. Une vraie feuille, du haut en bas : le titre, la légende des deux
// kiwis, dix lignes, puis l'action et le prix, épinglés.
//
// C'était une carte détachée posée en bas d'une feuille transparente : au-dessus
// d'elle, une grande bande blanche ne disait rien.
//
// Un kiwi frais (`fluent_kiwi`) : c'est inclus. Un kiwi raplapla
// (`fluent_kiwi_ecrase`) : ça ne l'est pas. À l'arrivée, les frais apparaissent
// en tournant, les raplaplas tombent et s'écrasent, ligne après ligne.
//
// Les lignes viennent de `ComparatifPremium.lignes`, le prix de l'App Store :
// rien n'est écrit ici.

struct ComparatifPremiumView: View {
    let onContinuer: () -> Void
    let onPlusTard: () -> Void
    /// « 7 jours gratuits, puis 30,00 € par an. » ; `nil` tant que l'App Store
    /// n'a pas répondu.
    var prix: String?
    /// « J'ai un code promo » en haut : le code doit se voir dès l'ouverture.
    var codePromoEnCours = false
    var onCodePromo: (() -> Void)?

    /// Aux tailles d'accessibilité, un libellé de ligne prend autant de
    /// lignes qu'il lui faut (« Vitamines et minéraux en… », AX3).
    @Environment(\.dynamicTypeSize) private var tailleTexte
    /// Les kiwis se posent, une fois la feuille là.
    @State private var poses = false

    private static let largeurStandard: CGFloat = 72
    private static let largeurPremium: CGFloat = 80

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                enTete
                tableau
                    .padding(.horizontal, DS.paddingCarte)
                    .padding(.vertical, 12)
                    .dsCard()
                    .padding(.top, DS.marge)
            }
            .padding(.horizontal, DS.marge)
            .padding(.bottom, DS.marge)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top, spacing: 0) { barre }
        .safeAreaInset(edge: .bottom, spacing: 0) { action }
        .onAppear { poses = true }
    }

    // MARK: Autour du tableau

    private var barre: some View {
        HStack(alignment: .center, spacing: 8) {
            if let onCodePromo {
                BoutonCodePromo(enCours: codePromoEnCours, action: onCodePromo)
            }
            Spacer(minLength: 0)
            DSCloseButton { onPlusTard() }
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var enTete: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Standard ou Premium ?")
                .font(.dsGrandTitre)
                .tracking(DSTracking.grandTitre)
                .foregroundStyle(Color.dsTexte)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            legende
        }
        .padding(.top, 8)
    }

    /// La clé de lecture : les deux kiwis, chacun avec ce qu'il veut dire.
    private var legende: some View {
        DSLigneOuColonne(alignementLigne: .center, alignementColonne: .leading, espacement: 16) {
            HStack(spacing: 6) {
                Fluent3DIcon(name: Fluent3D.kiwi, size: 22)
                Text("Kiwi frais : inclus")
            }
            HStack(spacing: 6) {
                Image("fluent_kiwi_ecrase")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32)
                    .saturation(1.35)
                    .accessibilityHidden(true)
                Text("Kiwi raplapla : pas inclus")
            }
        }
        .font(.dsLegende)
        .foregroundStyle(Color.dsSecondaire)
        // Chaque ligne du tableau dit déjà « inclus » ou « non inclus ».
        .accessibilityHidden(true)
    }

    private var action: some View {
        VStack(spacing: 4) {
            PremiumAction(titre: "Passer à Premium", action: onContinuer)
                .accessibilityIdentifier("comparatif.continuer")

            // La place du prix est gardée : rien ne saute quand il arrive.
            Text(prix ?? " ")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .accessibilityHidden(prix == nil)

            Button(action: onPlusTard) {
                Text("Plus tard")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsAccent)
                    .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
        }
        .padding(.horizontal, DS.marge)
        .padding(.top, 12)
        .background { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
    }

    // MARK: Le tableau

    private var tableau: some View {
        VStack(spacing: 0) {
            enTeteColonnes
            ForEach(Array(ComparatifPremium.lignes.enumerated()), id: \.element.id) { rang, ligne in
                if rang > 0 {
                    Rectangle()
                        .fill(Color.dsSeparateur)
                        .frame(height: 0.5)
                        .accessibilityHidden(true)
                }
                ligneVue(ligne, rang: rang)
            }
        }
        // La colonne Premium, sur toute la hauteur du tableau.
        .background(alignment: .trailing) { bandePremium }
    }

    private var bandePremium: some View {
        let forme = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VerrePlaque(forme: forme, matiere: VerreMatiere.clairActif)
            .overlay(forme.strokeBorder(Color.teinteKiwi.opacity(0.5), lineWidth: 1))
            .frame(width: Self.largeurPremium)
            .padding(.vertical, -4)
            .accessibilityHidden(true)
    }

    private var enTeteColonnes: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 0)
            Text("Standard")
                .font(Font.dsLegende.weight(.semibold))
                .foregroundStyle(Color.dsSecondaire)
                .frame(width: Self.largeurStandard)
                .padding(.bottom, 8)
            VStack(spacing: 2) {
                KiwiMascotte(animee: true)
                    .frame(width: 48, height: 48)
                Text("Premium")
                    .font(Font.dsLegende.weight(.bold))
                    .foregroundStyle(Color.teinteKiwiTexte)
            }
            .frame(width: Self.largeurPremium)
            .padding(.bottom, 6)
        }
        .frame(height: 72)
        // Les colonnes font 72 et 80 pt : « Standard » et « Premium » y
        // tiennent à la taille d'iOS, pas au-delà (« St… / Pre… » en AX3).
        // L'en-tête garde donc cette taille, comme une barre d'onglets ; chaque
        // ligne dit les deux colonnes à VoiceOver.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }

    private func ligneVue(_ ligne: LigneComparatif, rang: Int) -> some View {
        HStack(spacing: 0) {
            Text(ligne.libelle)
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsTexte)
                .lineLimit(tailleTexte.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: tailleTexte.isAccessibilitySize)
                .frame(maxWidth: .infinity, alignment: .leading)
            cellule(ligne.standard, rang: rang, premium: false)
                .frame(width: Self.largeurStandard)
            cellule(ligne.premium, rang: rang, premium: true)
                .frame(width: Self.largeurPremium)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ComparatifPremium.descriptionVocale(ligne))
    }

    /// Une cellule : le kiwi frais, le kiwi raplapla ou un plafond par jour.
    /// Les kiwis se posent ligne après ligne, la colonne Premium juste après
    /// la colonne Standard.
    @ViewBuilder
    private func cellule(_ offre: OffreComparee, rang: Int, premium: Bool) -> some View {
        // La feuille monte d'abord, les kiwis se posent ensuite.
        let delai = 0.3 + Double(rang) * 0.05 + (premium ? 0.1 : 0)
        switch offre {
        case .inclus:
            KiwiFrais(pose: poses, delai: delai)
        case .absent:
            KiwiRaplapla(pose: poses, delai: delai)
        case .parJour(let nombre):
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(nombre)")
                    .font(Font.dsSousTitreFort.monospacedDigit())
                Text("/j")
                    .font(.dsLegende)
            }
            .foregroundStyle(premium ? Color.teinteKiwiTexte : Color.dsSecondaire)
        }
    }
}

// MARK: - Les deux kiwis

/// Inclus : la tranche de kiwi 3D, qui arrive en tournant.
private struct KiwiFrais: View {
    let pose: Bool
    let delai: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Fluent3DIcon(name: Fluent3D.kiwi, size: 26)
            .shadow(color: Verre.encreOmbre.opacity(0.22), radius: 2, y: 2)
            .scaleEffect(pose ? 1 : 0.3)
            .rotationEffect(.degrees(pose ? 0 : -40))
            .opacity(pose ? 1 : 0)
            .animation(reduceMotion ? nil : Animation.kiwiRebond.delay(delai), value: pose)
    }
}

/// Pas inclus : le même kiwi, raplapla. Il tombe, s'étire en touchant la
/// table, s'écrase, puis se tasse. Sous « Réduire les animations », il est
/// posé d'emblée.
private struct KiwiRaplapla: View {
    let pose: Bool
    let delai: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// L'état de repos : posé, à plat, à sa taille.
    private struct Chute {
        var y: CGFloat = 0
        var largeur: CGFloat = 1
        var hauteur: CGFloat = 1
        var opacite: Double = 1
    }

    private var image: some View {
        Image("fluent_kiwi_ecrase")
            .resizable()
            .scaledToFit()
            .frame(width: 40)
            // Terni, il se confondait avec le fond : on lui rend du vert.
            .saturation(1.35)
            .shadow(color: Verre.encreOmbre.opacity(0.18), radius: 2, y: 1)
            .accessibilityHidden(true)
    }

    var body: some View {
        if reduceMotion {
            image.opacity(pose ? 1 : 0)
        } else {
            image
                .keyframeAnimator(initialValue: Chute(), trigger: pose) { vue, chute in
                    vue
                        .scaleEffect(x: chute.largeur, y: chute.hauteur, anchor: .bottom)
                        .offset(y: chute.y)
                        .opacity(chute.opacite)
                } keyframes: { _ in
                    KeyframeTrack(\.y) {
                        MoveKeyframe(-22)
                        LinearKeyframe(-22, duration: delai)
                        CubicKeyframe(0, duration: 0.28)
                    }
                    KeyframeTrack(\.opacite) {
                        MoveKeyframe(0)
                        LinearKeyframe(0, duration: delai)
                        LinearKeyframe(1, duration: 0.12)
                    }
                    KeyframeTrack(\.largeur) {
                        MoveKeyframe(0.55)
                        LinearKeyframe(0.55, duration: delai)
                        CubicKeyframe(0.7, duration: 0.28)
                        CubicKeyframe(1.18, duration: 0.12)
                        SpringKeyframe(1, duration: 0.3)
                    }
                    KeyframeTrack(\.hauteur) {
                        MoveKeyframe(1.5)
                        LinearKeyframe(1.5, duration: delai)
                        CubicKeyframe(1.35, duration: 0.28)
                        CubicKeyframe(0.7, duration: 0.12)
                        SpringKeyframe(1, duration: 0.3)
                    }
                }
                // Avant que la feuille ne soit montée : rien à voir.
                .opacity(pose ? 1 : 0)
        }
    }
}
