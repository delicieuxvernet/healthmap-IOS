import SwiftUI

// MARK: - Onboarding View (page de garde + 3 pages)
/// Page de garde avec le signe Kiwio et son nom, puis trois pages, en
/// apparitions douces étagées.
/// Verre liquide (2 octobre 2026) : fond de verre qui respire (teinte kiwi),
/// action principale en verre teinté vert, icône de chaque page dans un
/// disque de verre clair.
/// Reduce Motion → tout est statique (fond figé, apparitions instantanées).
struct OnboardingView: View {
    @Binding var hasSeenOnboarding: Bool
    @State private var currentPage = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let featurePages: [OnboardingPage] = [
        OnboardingPage(
            vignette: .apports,
            title: "Analyse ton alimentation",
            description: "Réponds à quelques questions sur ton mode de vie et ton alimentation. Notre algorithme évalue 10 nutriments essentiels."
        ),
        OnboardingPage(
            vignette: .score,
            title: "Détecte tes points faibles",
            description: "Découvre ton score nutritionnel global, les nutriments à renforcer et les interactions entre tes habitudes."
        ),
        OnboardingPage(
            vignette: .plan,
            title: "Plan d'action personnalisé",
            description: "Reçois un plan sur mesure : aliments à privilégier, compléments recommandés et astuces pratiques."
        ),
    ]

    /// Page de garde + pages features
    private var pageCount: Int { featurePages.count + 1 }

    var body: some View {
        ZStack {
            // Le fond de verre de l'app (teinte kiwi : on est hors onglets).
            VerreFond()

            VStack(spacing: 0) {
                // Skip button
                HStack {
                    Spacer()
                    if currentPage < pageCount - 1 {
                        Button {
                            withAnimation(reduceMotion ? .none : .healthMapSpring) {
                                hasSeenOnboarding = true
                            }
                        } label: {
                            // Cible de 44 pt DANS le label : le libellé seul
                            // n'en fait qu'une vingtaine de haut.
                            Text("Passer")
                                .font(.dsSousTitreFort)
                                .foregroundStyle(Color.dsAccent)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.dsPress)
                    }
                }
                .padding(.horizontal, Theme.spacingLG)
                .padding(.top, Theme.spacingSM)
                .frame(height: 44)

                // Page content
                TabView(selection: $currentPage) {
                    OnboardingCoverPageView()
                        .tag(0)
                    ForEach(Array(featurePages.enumerated()), id: \.offset) { index, page in
                        OnboardingPageView(page: page)
                            .tag(index + 1)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? .none : .healthMapSpring, value: currentPage)

                // Page indicators (capsule allongée pour la page active)
                HStack(spacing: 8) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        Capsule()
                            .fill(index == currentPage ? Color.dsAccent : Color.dsTertiaire)
                            .frame(width: index == currentPage ? 22 : 8, height: 8)
                            .animation(reduceMotion ? .none : .healthMapQuick, value: currentPage)
                    }
                }
                .padding(.bottom, Theme.spacingLG)

                // CTA : le verre teinté vert de l'action principale.
                Button {
                    withAnimation(reduceMotion ? .none : .healthMapSpring) {
                        if currentPage < pageCount - 1 {
                            currentPage += 1
                        } else {
                            hasSeenOnboarding = true
                        }
                    }
                } label: {
                    Text(ctaLabel)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: Verre.hauteurAction)
                        .verrePrincipal()
                        .contentShape(Capsule())
                }
                .buttonStyle(.dsPress)
                .padding(.horizontal, Theme.spacingLG)
                .padding(.bottom, Theme.spacingXL)
            }
        }
    }

    private var ctaLabel: String {
        if currentPage == 0 { return "C'est parti" }
        return currentPage == pageCount - 1 ? "Commencer" : "Suivant"
    }
}

// MARK: - Data Model
private struct OnboardingPage {
    let vignette: OnboardingVignette.Genre
    let title: String
    let description: String
}

// MARK: - Cover Page (page de garde)
/// Signe Kiwio grand + son nom + promesse + marqueurs de confiance,
/// avec apparitions étagées douces.
private struct OnboardingCoverPageView: View {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.spacingLG) {
            Spacer()

            // Badge (miroir du badge hero web "Bilan nutritionnel personnalisé")
            Text("Bilan nutritionnel personnalisé")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsSecondaire)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.dsRemplissage))
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            .animation(staged(0), value: appeared)

            // Le signe Kiwio, en grand (maquette « un seul logo, partout »)
            KiwiSigne(taille: 120)
                .scaleEffect(appeared ? 1.0 : 0.7)
                .opacity(appeared ? 1 : 0)
                .animation(staged(0.08), value: appeared)

            // Le nom, dessiné comme sous le signe de l'écran de chargement
            KiwiWordmark(taille: 34)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 16)
                .animation(staged(0.16), value: appeared)

            // Promesse (copy du hero web)
            Text("Découvre la cause de tes symptômes. Réponds à quelques questions, reçois un plan micro-nutrition sur mesure.")
                .font(.dsCorps)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.spacingXL)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 16)
                .animation(staged(0.24), value: appeared)

            // Marqueurs de confiance (miroir web : Gratuit / Données privées / 5 min)
            HStack(spacing: Theme.spacingMD) {
                trustMarker(icon: "shield.fill", text: "Gratuit")
                trustMarker(icon: "lock.fill", text: "Données privées")
                trustMarker(icon: "bolt.fill", text: "5 min")
            }
            .opacity(appeared ? 1 : 0)
            .animation(staged(0.32), value: appeared)

            Spacer()
            Spacer()
        }
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
    }

    private func trustMarker(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.dsSecondaire)
            Text(text)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
        }
    }

    /// Apparition étagée — instantanée si Reduce Motion.
    private func staged(_ delay: Double) -> Animation? {
        reduceMotion ? nil : .healthMapSpring.delay(delay)
    }
}

// MARK: - Feature Page View
private struct OnboardingPageView: View {
    let page: OnboardingPage
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.spacingLG) {
            Spacer()

            // Vignette : un aperçu de ce que la page promet, en carte de verre.
            OnboardingVignette(genre: page.vignette)
                .padding(.horizontal, Theme.spacingLG)
                .scaleEffect(appeared ? 1.0 : 0.92)
                .opacity(appeared ? 1 : 0)
                .animation(staged(0), value: appeared)

            // Title
            Text(page.title)
                .font(.dsSection)
                .tracking(DSTracking.section)
                .foregroundStyle(Color.dsTexte)
                .multilineTextAlignment(.center)
                .offset(y: appeared ? 0 : 20)
                .opacity(appeared ? 1 : 0)
                .animation(staged(0.10), value: appeared)

            // Description
            Text(page.description)
                .font(.dsCorps)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.spacingXL)
                .offset(y: appeared ? 0 : 20)
                .opacity(appeared ? 1 : 0)
                .animation(staged(0.18), value: appeared)

            Spacer()
            Spacer()
        }
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
    }

    /// Apparition étagée — instantanée si Reduce Motion.
    private func staged(_ delay: Double) -> Animation? {
        reduceMotion ? nil : .healthMapSpring.delay(delay)
    }
}

// MARK: - Vignettes (aperçus décoratifs des pages)
/// Aperçu miniature de ce que promet chaque page. Purement décoratif :
/// masqué à VoiceOver (le titre et la description portent le sens), et sans
/// couleur écrite en dur (teintes de nutriments et tokens `ds`).
private struct OnboardingVignette: View {
    enum Genre { case apports, score, plan }
    let genre: Genre

    var body: some View {
        Group {
            switch genre {
            case .apports: apports
            case .score: score
            case .plan: plan
            }
        }
        .padding(Theme.spacingMD)
        .frame(maxWidth: .infinity)
        .verreCarte()
        .accessibilityHidden(true)
    }

    // Les apports suivis, chacun avec sa teinte.
    private var apports: some View {
        let puces: [(String, Color)] = [
            ("Fer", .teinteFer), ("B12", .teinteB12), ("Vitamine D", .teinteVitamineD),
            ("Vitamine C", .teinteVitamineC), ("Magnésium", .teinteMagnesium), ("Zinc", .teinteZinc),
            ("Oméga-3", .teinteOmega3), ("Iode", .teinteIode), ("Calcium", .teinteCalcium),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Theme.spacingSM)],
                         spacing: Theme.spacingSM) {
            ForEach(puces, id: \.0) { puce in
                HStack(spacing: 6) {
                    Circle().fill(puce.1).frame(width: 8, height: 8)
                    Text(puce.0)
                        .font(.dsLegendeMoyenne)
                        .foregroundStyle(Color.dsTexte)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, minHeight: 36)
                .verreClair()
            }
        }
    }

    // Un score global et trois apports à des niveaux différents.
    private var score: some View {
        HStack(spacing: Theme.spacingMD) {
            ZStack {
                Circle().stroke(Verre.pisteAnneau, lineWidth: 9)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color.dsAccent, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("72")
                    .font(.dsValeur24)
                    .foregroundStyle(Color.dsTexte)
            }
            .frame(width: 88, height: 88)

            VStack(spacing: Theme.spacingSM) {
                barre("Fer", 0.35, .teinteFer)
                barre("B12", 0.62, .teinteB12)
                barre("Oméga-3", 0.9, .teinteOmega3)
            }
        }
    }

    private func barre(_ nom: String, _ niveau: CGFloat, _ teinte: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(nom)
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsSecondaire)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsRemplissage)
                    Capsule().fill(teinte).frame(width: geo.size.width * niveau)
                }
            }
            .frame(height: 6)
        }
    }

    // Les trois volets du plan.
    private var plan: some View {
        VStack(spacing: Theme.spacingSM) {
            ligne("leaf.fill", "Aliments à privilégier", .teinteFibres)
            ligne("pills.fill", "Compléments adaptés", .teinteKiwi)
            ligne("lightbulb.fill", "Astuces du quotidien", .teinteGlucides)
        }
    }

    private func ligne(_ symbole: String, _ libelle: String, _ teinte: Color) -> some View {
        HStack(spacing: Theme.spacingSM) {
            Image(systemName: symbole)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(teinte)
                .frame(width: 36, height: 36)
                .background(Circle().fill(teinte.opacity(0.16)))
            Text(libelle)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsTexte)
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.dsCouvert)
        }
    }
}

#Preview {
    OnboardingView(hasSeenOnboarding: .constant(false))
}
