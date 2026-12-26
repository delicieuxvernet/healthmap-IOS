import SwiftUI

// MARK: - Tutoriel du premier lancement (maquette « Kiwio - Tutoriel », 23 août 2026)
//
// Quatre gestes appris en trente secondes : le tutoriel ne raconte pas
// l'application, il FAIT FAIRE. À chaque étape, l'écran se voile sauf la
// cible (voile découpé par `.blendMode(.destinationOut)`), une bulle dit
// quoi en attendre, et la personne touche la VRAIE commande — jamais un
// bouton « Suivant » factice. Elle apprend en produisant sa première donnée,
// ce qui règle du même coup l'écran vide.
//
// Le voile est celui du système (`VerreVoile` : encre brune à 22 % sur un flou
// vivant). La cible ressort parce qu'elle est la seule chose NETTE de l'écran.
// La bulle et la carte de bienvenue sont du verre flottant ; leurs actions,
// l'orange de l'action principale.
//
// Règles de la maquette :
//   • « Passer » visible à chaque étape ;
//   • un seul geste attendu par étape ;
//   • le voile ne bloque que ce qui n'est pas la cible ;
//   • l'étape franchie se marque dans UserDefaults (reprise si l'app est tuée) ;
//   • relançable depuis Réglages ;
//   • jamais d'écran sans issue : le voile ne tombe que si la cible est
//     vraiment à l'écran, et la bulle (donc « Passer ») y tient toujours en
//     entier (`TutorielGeometrie`).
//
// 24 décembre 2026 : la carte « Apports à suivre » est passée tout en bas du
// Journal (refonte « À table », 2.1.0). L'étape 5 la visait hors de l'écran :
// voile plein, défilement bloqué, « Passer » sous le bord du téléphone, et
// l'étape mémorisée rejouait le blocage à chaque lancement. D'où les trois
// verrous ci-dessus, le Journal qui amène lui-même la cible sous les yeux, et
// la reprise de l'étape 5 qui va droit à la dernière.
//
// Les étapes 1, 2, 5 et 6 vivent en surcouche de MainTabView ; l'étape 4 dans
// la feuille de dictée (une feuille est son propre arbre de vues, une surcouche
// racine ne la couvrirait pas).
//
// 2.2.0 : la racine n'affiche le tutoriel que quand la file lui donne son tour
// (`FileDesSurcouches`). Une photo, une dictée, une feuille ou un autre onglet
// le retirent de l'écran ; il revient ensuite à la même étape. Et l'étape 4,
// qui n'a pas d'écran à la racine, ne peut plus rester orpheline : si la
// dictée se referme sans rien dire, `reprendreLaMain()` passe à la suite.
//
// 20 septembre 2026 : le « + » flottant et sa feuille d'ajout ont quitté le
// Journal, la saisie est sur la page. L'étape 2 vise donc le bouton « Dicter »
// lui-même, et l'ancienne étape 3 (« Dicter mon repas » dans la feuille) n'est
// plus jamais atteinte : son numéro reste réservé, parce que l'étape en cours
// est PERSISTÉE par son numéro — la renuméroter ferait reprendre un tutoriel
// interrompu à la mauvaise étape.

// MARK: - Étapes et service

enum TutorielEtape: Int {
    case bienvenue = 1   // carte centrée, sans découpe
    case bouton = 2      // découpe sur le bouton « Dicter » du Journal
    case dicter = 3      // RÉSERVÉ : ancienne étape de la feuille d'ajout, plus atteinte
    case verifier = 4    // dans la feuille de dictée, bulle sans découpe
    case valeur = 5      // découpe sur la carte « Apports à renforcer »
    case suite = 6       // découpe sur la barre d'onglets + « J'ai compris »

    /// Position dans les points de progression (l'étape 1 n'en a pas :
    /// la carte de bienvenue porte ses propres boutons).
    var point: Int? {
        switch self {
        case .bienvenue: return nil
        case .bouton, .dicter: return 0
        case .verifier: return 1
        case .valeur: return 2
        case .suite: return 3
        }
    }
}

extension TutorielEtape {
    /// L'étape a un écran à la racine. Les autres vivent dans leur feuille.
    var seMontreALaRacine: Bool {
        switch self {
        case .bienvenue, .bouton, .valeur, .suite: return true
        case .dicter, .verifier: return false
        }
    }
}

/// État du tutoriel, partagé entre MainTabView et les feuilles.
/// Persistance : 0 = jamais lancé · 1-6 = étape en cours · 7 = terminé.
@MainActor
final class TutorielService: ObservableObject {
    static let partage = TutorielService()

    @Published private(set) var etape: TutorielEtape?

    /// Fini pendant cette ouverture de l'app. Les arguments de lancement des
    /// captures masquent ce qu'on écrit dans les préférences : sans ce drapeau,
    /// le tutoriel se réarmerait aussitôt fermé.
    private var finiCetteFois = false

    private let cle = "tutoriel.premier.etape"
    private var defauts: UserDefaults { .standard }

    private init() {}

    // MARK: Cycle de vie

    /// A-t-il encore quelque chose à dire ? La racine ne lui garde une place
    /// dans la file que dans ce cas.
    var resteADire: Bool {
        #if DEBUG
        if Self.enCaptures { return etape != nil || !relancePourCapturesFaite }
        #endif
        return etape != nil || (!finiCetteFois && defauts.integer(forKey: cle) < 7)
    }

    /// Armé par la racine quand la file lui donne son tour : le Journal est à
    /// l'écran, rien ne le couvre. `ancienTourVu` : les comptes qui ont déjà
    /// vu l'ancien tour d'onglets ne reçoivent pas le tutoriel d'office —
    /// il reste relançable depuis Réglages.
    func armer(ancienTourVu: Bool) {
        guard etape == nil, resteADire else { return }
        #if DEBUG
        // Rejoué même sur le compte d'audit, qui a « déjà vu » l'ancien tour.
        if Self.enCaptures {
            relancerPourCaptures()
            return
        }
        #endif
        let stocke = defauts.integer(forKey: cle)
        if stocke == 0 {
            if ancienTourVu {
                defauts.set(7, forKey: cle)
                return
            }
            aller(.bienvenue)
        } else if let reprise = TutorielEtape(rawValue: stocke) {
            // L'étape 4 vit dans une feuille fermée au relancement (et la 3
            // n'existe plus) : la reprise repart du bouton « Dicter ».
            aller(Self.reprise(depuis: reprise))
        }
    }

    /// L'étape où reprendre un tutoriel interrompu. La 5 commente le repas
    /// qu'on vient de noter : à la relance ce moment est passé, on finit sur
    /// « la suite ».
    nonisolated static func reprise(depuis etape: TutorielEtape) -> TutorielEtape {
        switch etape {
        case .dicter, .verifier: return .bouton
        case .valeur: return .suite
        case .bienvenue, .bouton, .suite: return etape
        }
    }

    /// « Passer », à n'importe quelle étape — ou « Plus tard » de la carte.
    func passer() { terminer() }

    func terminer() {
        etape = nil
        finiCetteFois = true
        defauts.set(7, forKey: cle)
    }

    /// Réglages → « Revoir le tutoriel ».
    func relancer() { aller(.bienvenue) }

    #if DEBUG
    /// Captures d'écran (`-captureTutoriel`) : rejoue le tutoriel une seule
    /// fois par lancement, même marqué terminé. Absent du binaire App Store.
    private static let enCaptures = ProcessInfo.processInfo.arguments.contains("-captureTutoriel")
    private var relancePourCapturesFaite = false
    private func relancerPourCaptures() {
        guard !relancePourCapturesFaite, etape == nil else { return }
        relancePourCapturesFaite = true
        // `-captureTutorielEtape 5` ouvre directement une étape.
        aller(TutorielEtape(rawValue: defauts.integer(forKey: "captureTutorielEtape")) ?? .bienvenue)
    }
    #endif

    // MARK: Événements du parcours (chacun ne réagit qu'à SON étape)

    func commencer() { if etape == .bienvenue { aller(.bouton) } }
    /// La dictée a réellement démarré (autorisations et quota passés) : le
    /// voile se lève, la bulle d'enregistrement prend la main.
    func dicteeDemarree() { if etape == .bouton { aller(.verifier) } }
    /// Enregistrement jeté ou trop court, avant toute feuille : la découpe
    /// revient sur « Dicter ».
    func dicteeJetee() { if etape == .verifier { aller(.bouton) } }
    func repasEnregistre() { if etape == .verifier { aller(.valeur) } }
    /// Dictée abandonnée (feuille fermée sans enregistrer) : on saute la
    /// valeur — elle n'existe pas sans repas — et on montre la suite.
    func dicteeAbandonnee() { if etape == .verifier { aller(.suite) } }
    /// La racine a retrouvé la main (aucune dictée, aucune feuille) alors que
    /// l'étape vit dans une feuille : cette feuille s'est refermée sans
    /// prévenir. Même issue qu'une dictée abandonnée.
    func reprendreLaMain() { dicteeAbandonnee() }
    func apportOuvert() { if etape == .valeur { aller(.suite) } }
    /// Pas de carte d'apports sur le Journal (bilan absent ou en préparation) :
    /// l'étape 5 n'a rien à montrer.
    func valeurIndisponible() { if etape == .valeur { aller(.suite) } }
    /// Changer d'onglet pendant « la suite », c'est déjà explorer : le
    /// tutoriel a fini son travail.
    func ongletChange() { if etape == .suite { terminer() } }

    private func aller(_ nouvelle: TutorielEtape) {
        // Hors d'une vue : la préférence se lit auprès du système.
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .kiwiSnap) { etape = nouvelle }
        defauts.set(nouvelle.rawValue, forKey: cle)
    }
}

// MARK: - Ancres des cibles

enum TutorielCible: Hashable {
    case boutonDicter
    case carteApports
    case barreOnglets
}

struct TutorielCibleKey: PreferenceKey {
    static var defaultValue: [TutorielCible: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TutorielCible: Anchor<CGRect>],
                       nextValue: () -> [TutorielCible: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, plusProche in plusProche }
    }
}

extension View {
    /// Déclare la vue comme cible possible du tutoriel.
    func cibleTutoriel(_ cible: TutorielCible) -> some View {
        anchorPreference(key: TutorielCibleKey.self, value: .bounds) { [cible: $0] }
    }

    /// Variante conditionnelle : la vue n'est une cible que pendant l'étape
    /// qui la montre. Le reste du temps, sa position ne remonte pas à la racine
    /// à chaque image du défilement.
    func cibleTutoriel(_ cible: TutorielCible, si condition: Bool) -> some View {
        anchorPreference(key: TutorielCibleKey.self, value: .bounds) { condition ? [cible: $0] : [:] }
    }
}

// MARK: - Géométrie (pure, testée)

/// Où poser la bulle, et quand voiler l'écran. Des fonctions pures : elles
/// portent la promesse « jamais d'écran sans issue ».
enum TutorielGeometrie {
    enum Cote { case dessus, dessous }

    /// Air entre la bulle et la cible : la marge de la découpe, plus un peu.
    static let ecart: CGFloat = 20
    /// Marge entre la bulle et les bords de la zone utile.
    static let margeDuBord: CGFloat = 12

    /// La part visible de la cible dans la zone utile (l'écran moins la barre
    /// d'onglets), ou `nil` si on n'en voit pas assez pour la toucher.
    static func cibleVisible(_ cible: CGRect?, dans zone: CGRect) -> CGRect? {
        guard let cible, !cible.isEmpty, !zone.isEmpty else { return nil }
        let vue = cible.intersection(zone)
        guard !vue.isNull, !vue.isEmpty else { return nil }
        let assezHaute = vue.height >= min(cible.height * 0.6, zone.height * 0.5)
        let assezLarge = vue.width >= cible.width * 0.6
        return assezHaute && assezLarge ? vue : nil
    }

    /// Le haut de la bulle : du côté préféré si elle y tient, sinon de l'autre,
    /// sinon là où il y a le plus de place. Toujours entière dans la zone ;
    /// plus haute que la zone (très grands textes), elle se cale en haut, où
    /// se trouve « Passer ».
    static func hautDeLaBulle(
        hauteur: CGFloat,
        cible: CGRect?,
        dans zone: CGRect,
        prefere: Cote
    ) -> CGFloat {
        let haut = zone.minY + margeDuBord
        let bas = max(haut, zone.maxY - margeDuBord - hauteur)
        guard let cible else { return bas }

        let dessus = cible.minY - ecart - hauteur
        let dessous = cible.maxY + ecart
        // Les deux bornes : une cible sortie par le haut ou par le bas ne doit
        // pas entraîner la bulle avec elle.
        let tientDessus = dessus >= haut && dessus <= bas
        let tientDessous = dessous >= haut && dessous <= bas
        switch prefere {
        case .dessus:
            if tientDessus { return dessus }
            if tientDessous { return dessous }
        case .dessous:
            if tientDessous { return dessous }
            if tientDessus { return dessus }
        }
        return cible.minY - zone.minY >= zone.maxY - cible.maxY ? haut : bas
    }

    /// Les zones qui absorbent les touches : quatre rectangles autour du trou,
    /// tout l'écran sans trou (carte de bienvenue). Un trou hors de l'écran ne
    /// bloque RIEN : la personne garde sa page.
    static func bloqueurs(autour trou: CGRect?, dans plein: CGRect) -> [CGRect] {
        guard let trou else { return [plein] }
        let vu = trou.intersection(plein)
        guard !vu.isNull, !vu.isEmpty else { return [] }
        return [
            CGRect(x: 0, y: 0, width: plein.width, height: max(0, vu.minY)),
            CGRect(x: 0, y: vu.maxY, width: plein.width, height: max(0, plein.height - vu.maxY)),
            CGRect(x: 0, y: vu.minY, width: max(0, vu.minX), height: vu.height),
            CGRect(x: vu.maxX, y: vu.minY, width: max(0, plein.width - vu.maxX), height: vu.height),
        ].filter { $0.width > 0 && $0.height > 0 }
    }
}

/// Pose la bulle avec `TutorielGeometrie`, sur sa vraie hauteur (le texte
/// grossit avec les réglages d'iOS).
private struct TutorielPlacement: Layout {
    let cible: CGRect?
    let zone: CGRect
    let prefere: TutorielGeometrie.Cote
    static let margeLaterale: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: zone.size)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let largeur = max(0, bounds.width - 2 * Self.margeLaterale)
        for bulle in subviews {
            let taille = bulle.sizeThatFits(ProposedViewSize(width: largeur, height: nil))
            let y = TutorielGeometrie.hautDeLaBulle(hauteur: taille.height, cible: cible, dans: zone, prefere: prefere)
            bulle.place(
                at: CGPoint(x: bounds.minX + Self.margeLaterale, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: largeur, height: taille.height)
            )
        }
    }
}

// MARK: - Voile découpé

/// Forme de la découpe posée sur la cible.
enum TutorielDecoupe {
    case cercle
    case arrondi(CGFloat)

    fileprivate func chemin(dans rect: CGRect) -> Path {
        switch self {
        case .cercle:
            let cote = max(rect.width, rect.height)
            let carre = CGRect(x: rect.midX - cote / 2, y: rect.midY - cote / 2,
                               width: cote, height: cote)
            return Path(ellipseIn: carre)
        case .arrondi(let rayon):
            // Jamais plus que la demi-hauteur : au-delà, la découpe est une
            // capsule (le bouton « Dicter » et la barre d'onglets en sont).
            let borne = max(0, min(rayon, min(rect.width, rect.height) / 2))
            return Path(roundedRect: rect, cornerRadius: borne, style: .continuous)
        }
    }
}

/// Le voile du tutoriel : le voile de verre du système (flou vivant, encre à
/// 22 %), la cible restant nette et touchable. Pas de calque troué au
/// hit-testing : le visuel ignore les touches, et quatre bloqueurs
/// transparents entourent la découpe — le voile ne bloque que ce qui n'est
/// pas la cible.
struct TutorielVoile: View {
    /// Cadre de la cible en coordonnées GLOBALES (écran) ; nil = voile plein.
    var trou: CGRect?
    var forme: TutorielDecoupe = .cercle
    /// Marge autour de la cible, pour que la découpe respire.
    var marge: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let plein = CGRect(origin: .zero, size: geo.size)
            // Global → repère du voile (qui ignore les safe areas ; dans une
            // feuille, son origine est celle de la feuille, pas de l'écran).
            let origine = geo.frame(in: .global).origin
            let trouElargi = trou?
                .offsetBy(dx: -origine.x, dy: -origine.y)
                .insetBy(dx: -marge, dy: -marge)
            ZStack {
                // Visuel : le voile de verre, MASQUÉ par un plein dont on a
                // retiré la cible (destinationOut dans un compositingGroup).
                // Un masque et non une surimpression : le flou vivant ne se
                // troue pas autrement.
                VerreVoile()
                    .mask {
                        Rectangle()
                            .fill(Color.black)
                            .overlay {
                                if let trouElargi {
                                    forme.chemin(dans: trouElargi)
                                        .fill(Color.black)
                                        .blendMode(.destinationOut)
                                }
                            }
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)

                // Bloqueurs : tout sauf la découpe absorbe les touches.
                ForEach(Array(TutorielGeometrie.bloqueurs(autour: trouElargi, dans: plein).enumerated()),
                        id: \.offset) { _, zone in
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: zone.width, height: zone.height)
                        .position(x: zone.midX, y: zone.midY)
                        .onTapGesture {}
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Bulle

/// La bulle de la maquette, en verre flottant (elle se pose sur le voile,
/// au-dessus d'un contenu vivant) : points de progression + « Passer »,
/// titre 19/700, texte 15 secondaire, CTA capsule optionnel (dernière étape).
struct TutorielBulle: View {
    let etape: TutorielEtape
    let titre: String
    let texte: Text
    /// CTA plein (« J'ai compris ») ; nil = le geste attendu est sur l'écran.
    var actionTitre: String? = nil
    var action: (() -> Void)? = nil
    var onPasser: (() -> Void)? = nil

    private static let nombreDePoints = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if etape.point != nil || onPasser != nil {
                HStack(alignment: .center) {
                    if let actif = etape.point {
                        HStack(spacing: 5) {
                            ForEach(0..<Self.nombreDePoints, id: \.self) { index in
                                Capsule()
                                    .fill(index == actif ? Color.dsAccent : Color.dsTexte.opacity(0.22))
                                    .frame(width: index == actif ? 18 : 6, height: 6)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    if let onPasser {
                        Button(action: onPasser) {
                            Text("Passer")
                                .dsPolice(15, .medium)
                                .foregroundStyle(Color.dsSecondaire)
                                // La cible déborde du libellé pour atteindre
                                // 44 pt sans grandir l'en-tête : la marge est
                                // DANS le label (posée sur le bouton, elle
                                // n'étendrait pas la zone touchable), puis
                                // reprise à l'extérieur. Elle reste dans les
                                // 16 pt de marge de la bulle, qui rogne.
                                .padding(13)
                                .contentShape(Rectangle())
                                .padding(-13)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text(titre)
                .dsPolice(19, .bold)
                .tracking(-0.45)
                .lineSpacing(2)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 11)

            texte
                .dsPolice(15)
                .lineSpacing(3)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)

            if let actionTitre, let action {
                Button(action: action) {
                    Text(actionTitre)
                        .dsPolice(17, .semibold)
                        .tracking(-0.4)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .verrePrincipal()
                        .contentShape(Capsule())
                }
                .buttonStyle(.dsPress)
                .padding(.top, 14)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarteFlottante(rayon: Verre.rayonCarte)
        .accessibilitySortPriority(1)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Carte de bienvenue (étape 1)

struct TutorielCarteBienvenue: View {
    let onCommencer: () -> Void
    let onPlusTard: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.dsAccentPale)
                    .frame(width: 56, height: 56)
                Image(systemName: "hand.tap")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.dsAccent)
                    .accessibilityHidden(true)
            }

            Text("Ton premier repas, maintenant")
                .dsPolice(24, .bold)
                .tracking(-0.7)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)

            Text("Quatre étapes pour dicter un plat et voir ce qu'il couvre de tes besoins. Tu peux arrêter quand tu veux.")
                .dsPolice(16)
                .lineSpacing(3)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            Button(action: onCommencer) {
                Text("Commencer")
                    .dsPolice(17, .semibold)
                    .tracking(-0.4)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DS.hauteurBouton)
                    .verrePrincipal()
                    .contentShape(Capsule())
            }
            .buttonStyle(.dsPress)
            .padding(.top, 20)

            Button(action: onPlusTard) {
                Text("Plus tard")
                    .dsPolice(15, .medium)
                    .foregroundStyle(Color.dsSecondaire)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 12)
        .verreCarteFlottante()
        .accessibilitySortPriority(1)
    }
}

// MARK: - Surcouche principale (étapes 1, 2, 5 et 6 — MainTabView)

/// Posée après la barre d'onglets pour la couvrir aussi. Les cibles arrivent
/// par `TutorielCibleKey`. Une cible absente de l'écran ne voile et ne bloque
/// rien : la bulle attend en bas, « Passer » compris, pendant que le Journal
/// amène la cible (`JournalView.amenerLaCible`).
struct TutorielOverlayPrincipal: View {
    @ObservedObject var service: TutorielService
    let ancres: [TutorielCible: Anchor<CGRect>]
    let proxy: GeometryProxy
    /// C'est son tour dans la file de la racine : le Journal est à l'écran et
    /// rien ne le couvre. Les onglets restent tous montés, leurs ancres
    /// existent donc même hors écran.
    let aSonTour: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Cadre de la cible dans le repère de la surcouche (pour poser la bulle).
    private func cadreLocal(_ cible: TutorielCible) -> CGRect? {
        ancres[cible].map { proxy[$0] }
    }

    /// Repère de la surcouche → coordonnées globales (celles du voile).
    private func global(_ cadre: CGRect) -> CGRect {
        let base = proxy.frame(in: .global).origin
        return cadre.offsetBy(dx: base.x, dy: base.y)
    }

    private var ecran: CGRect { CGRect(origin: .zero, size: proxy.size) }

    /// L'écran moins la barre d'onglets : ce que la page montre vraiment.
    private var zoneDeLaPage: CGRect {
        guard let barre = cadreLocal(.barreOnglets), barre.minY > 0 else { return ecran }
        return CGRect(x: 0, y: 0, width: ecran.width, height: min(ecran.height, barre.minY))
    }

    /// Le cadre de la barre d'onglets comprend ses marges (12 pt de chaque
    /// côté et dessous) : on les retire pour retrouver la capsule de verre.
    private func capsuleDeLaBarre(_ cadre: CGRect?) -> CGRect? {
        guard let cadre else { return nil }
        return CGRect(
            x: cadre.minX + KiwiFloatingTabBar.margeLaterale,
            y: cadre.minY,
            width: max(0, cadre.width - 2 * KiwiFloatingTabBar.margeLaterale),
            height: max(0, cadre.height - KiwiFloatingTabBar.margeBas)
        )
    }

    var body: some View {
        if aSonTour, let etape = service.etape, etape.seMontreALaRacine {
            contenu(etape)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.99)))
                // Le geste de sortie de VoiceOver marche aussi, à toute étape.
                .accessibilityAction(.escape) { service.passer() }
        }
    }

    @ViewBuilder
    private func contenu(_ etape: TutorielEtape) -> some View {
        switch etape {
        case .bienvenue:
            ZStack {
                TutorielVoile(trou: nil)
                // Aux très grands textes, la carte défile : ses deux boutons
                // restent toujours atteignables.
                ViewThatFits(in: .vertical) {
                    carteDeBienvenue
                    ScrollView { carteDeBienvenue.padding(.vertical, 12) }
                        .scrollIndicators(.hidden)
                }
            }

        case .bouton:
            // Le bouton « Dicter » a des coins de 30 pt : la découpe y ajoute sa
            // marge.
            etapeDuJournal(cible: .boutonDicter, forme: .arrondi(36), marge: 6, prefere: .dessus) {
                TutorielBulle(
                    etape: etape,
                    titre: "Parle-lui comme à un ami",
                    texte: Text("Touche Dicter et dis simplement : « ce midi, 150 g de poulet rôti, une assiette de pâtes et un yaourt ». Donne les quantités si tu les connais, sinon on te les demandera."),
                    onPasser: { service.passer() }
                )
            }

        case .valeur:
            etapeDuJournal(cible: .carteApports, forme: .arrondi(DS.rayonCarte + 4), marge: 4, prefere: .dessous) {
                TutorielBulle(
                    etape: etape,
                    titre: "Voilà pourquoi tu es là",
                    texte: Text("Pas seulement des calories : ce que ton repas couvre de tes besoins. Touche un apport pour savoir pourquoi il est bas et comment le remonter."),
                    onPasser: { service.passer() }
                )
            }

        case .suite:
            // La découpe épouse la capsule de verre de la barre, pas son cadre
            // (qui compte ses marges).
            let barre = capsuleDeLaBarre(cadreLocal(.barreOnglets))
            surLeVoile(trou: barre, forme: .arrondi(KiwiFloatingTabBar.barHeight), marge: 4) {
                TutorielPlacement(cible: barre, zone: ecran, prefere: .dessus) {
                    TutorielBulle(
                        etape: etape,
                        titre: "Reviens demain",
                        texte: Text("Deux repas suivis et ")
                            + Text("Progrès").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.dsTexte)
                            + Text(" trace tes courbes. ")
                            + Text("Plan").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.dsTexte)
                            + Text(" te dira quoi changer, symptôme par symptôme."),
                        actionTitre: "J'ai compris",
                        action: { service.terminer() }
                    )
                }
            }

        case .dicter, .verifier:
            // Ces étapes vivent dans leurs feuilles ; ici, rien à couvrir.
            EmptyView()
        }
    }

    private var carteDeBienvenue: some View {
        TutorielCarteBienvenue(
            onCommencer: { service.commencer() },
            onPlusTard: { service.passer() }
        )
        .padding(.horizontal, 24)
    }

    /// Le voile, et la bulle par-dessus. Le voile est monté dès le début,
    /// invisible et inerte tant que la cible n'est pas à l'écran : inséré après
    /// coup dans une pile, ses bloqueurs passaient DEVANT la bulle pour les
    /// touchers, et « Passer » se voyait sans répondre (24 déc. 2026). Deux
    /// surcouches successives : la bulle est toujours la première touchée.
    private func surLeVoile<Bulle: View>(
        trou: CGRect?,
        forme: TutorielDecoupe,
        marge: CGFloat,
        @ViewBuilder bulle: () -> Bulle
    ) -> some View {
        let contenuDeLaBulle = bulle()
        return Color.clear
            .allowsHitTesting(false)
            .overlay {
                TutorielVoile(trou: trou.map { global($0) }, forme: forme, marge: marge)
                    .opacity(trou == nil ? 0 : 1)
                    .allowsHitTesting(trou != nil)
            }
            .overlay { contenuDeLaBulle }
    }

    /// Une étape qui montre un élément du Journal : le voile seulement quand
    /// l'élément est à l'écran, la bulle toujours entière au-dessus de la barre.
    private func etapeDuJournal<Bulle: View>(
        cible: TutorielCible,
        forme: TutorielDecoupe,
        marge: CGFloat,
        prefere: TutorielGeometrie.Cote,
        @ViewBuilder bulle: () -> Bulle
    ) -> some View {
        let zone = zoneDeLaPage
        let vue = TutorielGeometrie.cibleVisible(cadreLocal(cible), dans: zone)
        let contenuDeLaBulle = bulle()
        return surLeVoile(trou: vue, forme: forme, marge: marge) {
            TutorielPlacement(cible: vue, zone: zone, prefere: prefere) {
                contenuDeLaBulle
            }
        }
        .animation(reduceMotion ? nil : .kiwiSnap, value: vue == nil)
    }
}

// MARK: - Bulle de la feuille de dictée (étape 4, sans voile)

/// La liste reste entièrement manipulable : tout y est déjà compté, et les
/// seules estimations (portion non dite, aliment incertain) sont mises en
/// avant par la feuille elle-même, leur choix juste dessous.
struct TutorielBulleVerifier: View {
    @ObservedObject var service: TutorielService

    var body: some View {
        if service.etape == .verifier {
            TutorielBulle(
                etape: .verifier,
                titre: "Tout est déjà compté",
                texte: Text("Un point orange signale ce que Kiwio a estimé à ta place : un appui sur le bon choix suffit pour corriger. Sinon, ajoute directement."),
                onPasser: { service.passer() }
            )
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            // Pas d'ombre ordinaire : la bulle est translucide, elle la
            // laisserait voir. Le verre porte la sienne, découpée.
            .transition(.opacity)
        }
    }
}
