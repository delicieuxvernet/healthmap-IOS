import SwiftUI

// MARK: - Barre d'onglets (verre liquide, 2 octobre 2026)
//
// Capsule de verre flottante : marges 12 à gauche, à droite et en bas,
// hauteur 62, verre `VerreMatiere.barre` (blanc 62 → 40 %, flou vivant, reflet
// haut et bas, liseré). Onglet actif : une PASTILLE de verre blanc (62 × 52)
// qui GLISSE d'un onglet à l'autre sur un ressort, en s'étirant à 80 pendant
// le trajet ; l'icône touchée rebondit à 1,22 ; icône et libellé verts.
// Inactif : `dsSecondaire`. Libellés en 10 pt (600 actif, 500 sinon).
// Haptique `.selection` au changement d'onglet.
//
// Cinq onglets qui nomment des OBJETS, pas des concepts :
// Journal · Progrès · Plan · Compléments · Réglages.
// Le Scan n'est plus un onglet : toute la saisie vit sur la page du Journal
// (`JournalSaisieBloc` : Dicter · Photographier · autres façons d'ajouter).
//
// Posée en overlay bas de `MainTabView`. Les écrans réservent la place
// eux-mêmes via `.kiwiTabBarBottomInset()` (voir plus bas).
struct KiwiFloatingTabBar: View {
    @Binding var selected: MainTabView.Tab
    /// Onglets estompés : avant le questionnaire, Progrès, Plan et Compléments
    /// n'ont aucune donnée perso. Ils restent ouverts (entrée libre) : seule
    /// leur icône pâlit (`dsTertiaire`), le libellé reste lisible.
    var estompes: Set<MainTabView.Tab> = []

    /// Hauteur de la capsule.
    static let barHeight: CGFloat = 62
    /// Largeur de la pastille de l'onglet actif, au repos puis en trajet.
    static let largeurPastille: CGFloat = 62
    static let largeurPastilleEtiree: CGFloat = 80
    /// Marge de la pastille en haut et en bas de la capsule.
    static let margePastille: CGFloat = 5
    /// Marge entre la capsule et le bord bas de la zone sûre.
    static let margeBas: CGFloat = 12
    /// Marge latérale de la capsule.
    static let margeLaterale: CGFloat = 12
    /// Air entre la dernière carte et la capsule : au ras de la barre, le
    /// bouton d'une carte se touchait mal.
    static let airAuDessus: CGFloat = 16
    /// Hauteur de la capsule et de sa marge.
    static var insetBas: CGFloat { barHeight + margeBas }

    private struct Item: Identifiable {
        var id: MainTabView.Tab { tab }
        let tab: MainTabView.Tab
        let icon: String
        let label: String
    }

    private let items: [Item] = [
        Item(tab: .journal, icon: "book.closed", label: "Journal"),
        Item(tab: .progres, icon: "chart.xyaxis.line", label: "Progrès"),
        Item(tab: .plan, icon: "map", label: "Plan"),
        Item(tab: .complements, icon: "pills", label: "Compléments"),
        Item(tab: .reglages, icon: "gearshape", label: "Réglages"),
    ]

    /// Onglet dont l'icône rebondit (celui qu'on vient de toucher).
    @State private var rebond: MainTabView.Tab? = nil
    /// La pastille s'étire pendant le trajet.
    @State private var etiree = false
    @State private var retour: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { tabButton($0) }
        }
        .frame(height: Self.barHeight)
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { geo in
                let pas = geo.size.width / CGFloat(max(1, items.count))
                let largeur = etiree ? Self.largeurPastilleEtiree : Self.largeurPastille
                Color.clear
                    .frame(width: largeur, height: max(0, geo.size.height - 2 * Self.margePastille))
                    .verre(.pastille, forme: Capsule(style: .continuous))
                    .position(
                        x: (CGFloat(selected.position) + 0.5) * pas,
                        y: geo.size.height / 2
                    )
                    .animation(reduceMotion ? nil : Animation.kiwiPastille, value: selected)
                    .animation(reduceMotion ? nil : Animation.kiwiSoft, value: etiree)
            }
        }
        .verre(.barre, forme: Capsule(style: .continuous))
        .padding(.horizontal, Self.margeLaterale)
        .padding(.bottom, Self.margeBas)
        // Comme la barre d'onglets d'iOS, la capsule garde la taille par
        // défaut : dès xxLarge, « Compléments » ne tient plus dans son
        // cinquième de barre (captures AX3 du 9 oct. 2026). Aux tailles
        // d'accessibilité, la loupe de grand contenu prend le relais (appui
        // long sur un onglet).
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .contain)
        .onChange(of: selected) { _, nouvel in
            // Le changement peut venir d'ailleurs que d'un toucher (lien
            // interne, notification) : la barre le joue de la même façon.
            HapticService.shared.selection()
            retour?.cancel()
            guard !reduceMotion else {
                rebond = nil
                etiree = false
                return
            }
            rebond = nouvel
            etiree = true
            retour = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                etiree = false
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return }
                rebond = nil
            }
        }
        .onDisappear {
            retour?.cancel()
            etiree = false
            rebond = nil
        }
    }

    // MARK: - Onglet

    private func couleurIcone(_ item: Item, actif: Bool) -> Color {
        if actif { return Color.dsAccent }
        return estompes.contains(item.tab) ? Color.dsTertiaire : Color.dsSecondaire
    }

    private func tabButton(_ item: Item) -> some View {
        let actif = selected == item.tab
        return Button {
            selected = item.tab
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item.icon)
                    .font(.system(size: 22, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    // Estompé : seule l'icône pâlit (objet graphique, 3:1) ;
                    // le libellé, lui, reste lisible (4,5:1, audit du 9 oct.).
                    .foregroundStyle(couleurIcone(item, actif: actif))
                    .scaleEffect(rebond == item.tab ? KiwiEchelle.iconeOnglet : 1)
                    .animation(reduceMotion ? nil : Animation.kiwiRebond, value: rebond)
                Text(item.label)
                    // 10 pt, comme la barre d'onglets d'iOS : la taille est
                    // bornée par la barre (voir `body`), les grandes tailles
                    // passent par la loupe de grand contenu.
                    .dsPolice(10, actif ? .semibold : .medium)
                    .lineLimit(1)
                    // « Compléments » actif (semibold) dépassait son cinquième
                    // de barre et s'affichait « Complém… » (audit captures).
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(actif ? Color.dsAccent : Color.dsSecondaire)
            .animation(reduceMotion ? nil : Animation.kiwiSoft, value: selected)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
        .accessibilityIdentifier("tab.\(String(describing: item.tab))")
        .accessibilityAddTraits(actif ? [.isButton, .isSelected] : .isButton)
        // Aux tailles d'accessibilité, un appui long montre l'onglet en
        // grand au centre de l'écran (loupe de grand contenu), comme la barre
        // d'onglets d'iOS.
        .accessibilityShowsLargeContentViewer {
            Label(item.label, systemImage: item.icon)
        }
    }
}

// MARK: - Réservation d'espace pour la barre
/// Réserve la hauteur de la capsule, sa marge et un peu d'air (90 pt), plus le
/// bandeau quand il y en a un, pour que le contenu défilant s'arrête AU-DESSUS
/// de la barre.
/// ⚠️ À appliquer au CONTENU RACINE, À L'INTÉRIEUR du NavigationStack de
/// chaque onglet : un inset posé sur le conteneur d'onglets ne se propage pas
/// à la safe area du scroll (hébergement UIKit) — c'était la cause du contenu
/// masqué sous la barre (builds 179→202).
extension View {
    func kiwiTabBarBottomInset() -> some View {
        modifier(PlaceDeLaBarre())
    }
}

private struct PlaceDeLaBarre: ViewModifier {
    @Environment(\.hauteurDuBandeau) private var hauteurDuBandeau

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: KiwiFloatingTabBar.insetBas + KiwiFloatingTabBar.airAuDessus + hauteurDuBandeau)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
