import SwiftUI

// MARK: - Progrès : la toile de tes apports
//
// Habillage pur, aucun calcul : les scores viennent du registre
// (`DashboardViewModel.registre`). Tokens : `KiwiDS.swift` et `KiwiVerre.swift`.

// MARK: - La toile (maquette « Verre liquide », 2 octobre 2026)
//
// Les dix apports sur un radar : un axe par apport, dans l'ordre du canon.
// Le cercle pointillé est le BESOIN (100 %). Comme sur la maquette, le rayon
// est PROPORTIONNEL au score (`rv(v) = RM × v / 100`) : un apport à 58 % se
// pose nettement en dedans, un apport à 100 % sur le cercle. (Retour d'Arthur
// sur le build 714 : la première version écrasait 60 → 100 dans un dixième du
// rayon, un 58 % et un 100 % se touchaient presque.) Le cercle plein, à
// mi-rayon, tombe sur 50 %. La couleur d'un point suit le statut de l'app
// (« à renforcer » sous 60, comme `Color.dsStatut`).
//
// 2.2.0 : le centre reste VIDE. Un « 0/10 » posé sur le tracé cachait la forme
// et se lisait mal ; le compte vit dans le héros, l'apport touché s'écrit SOUS
// la toile. La surface va droit d'un apport à l'autre : une courbe lissée
// dessinait des creux et des bosses qu'aucun chiffre ne dit.

/// Un apport posé sur la toile. `pct` est le score du registre : le seul
/// chiffre de cet apport dans toute l'app.
struct ProgresToileApport: Identifiable, Equatable {
    let id: String
    /// « Vitamine D ».
    let nom: String
    /// « Vit. D » : le libellé posé autour de la toile.
    let court: String
    /// 0 à 100.
    let pct: Int
    /// Le statut de l'estimateur (audit de fiabilité, 8 oct. 2026) : c'est
    /// lui qui décide de la couleur et du mot, jamais un seuil sur `pct`.
    var statut: StatutApport? = nil

    /// Orange : une alerte, ou « à surveiller ». Sans statut, sous 60.
    var aRenforcer: Bool {
        guard let statut else { return pct < ProgresToile.seuil }
        return statut == .aRenforcer || statut == .aSurveiller || statut == .auDessusDeLaLimite
    }

    /// Gris : l'estimation ne permet rien d'affirmer.
    var estAAffiner: Bool { statut == .peuPrecise }

    /// À son besoin : couvert (ou par un complément). Sans statut, 60 et plus.
    var estCouvert: Bool {
        guard let statut else { return pct >= ProgresToile.seuil }
        return !statut.estSousLaReference
    }

    /// Le mot posé sous le chiffre.
    var mot: String {
        if estCouvert { return "à ton besoin" }
        if estAAffiner { return "à affiner" }
        return statut == .aSurveiller ? "à surveiller" : "à renforcer"
    }
}

enum ProgresToile {

    /// Sous ce score, un apport est « à renforcer » : le seuil de l'écran
    /// (`weakNutrientIds`) et des jauges (`Color.dsStatut`).
    static let seuil = 60
    /// En dessous de trois axes, il n'y a pas de surface à dessiner.
    static let axesMinimum = 3
    /// Hauteur du bloc dans la page.
    static let hauteur: CGFloat = 320

    // Repère de la maquette : un cadre de 380 × 360, la toile au centre.
    static let largeurRepere: CGFloat = 380
    static let hauteurRepere: CGFloat = 360
    /// Rayon du cercle pointillé.
    static let rayonBesoin: CGFloat = 118
    /// Rayon où se posent les libellés.
    static let rayonLibelles: CGFloat = 146
    /// Les axes et la toile s'arrêtent à 110 % du besoin (maquette : `min(v, 110)`).
    static let depassement: Double = 1.10

    /// Le besoin : vert, la couleur de « atteint ».
    static let encrePointille = Color.dsCouvert
    static let encreCercle = Color.dsTrait
    static let encreAxe = Color.dsSeparateur
    /// Tous les libellés se lisent de la même force (au-delà de 7:1).
    static let encreLibelle = Color.dsTexte.opacity(0.8)

    /// Le libellé court d'un apport, pour tenir autour de la toile.
    static func libelleCourt(_ id: String, defaut: String) -> String {
        switch id {
        case "vitD": return "Vit. D"
        case "vitB12": return "B12"
        case "vitC": return "Vit. C"
        default: return defaut
        }
    }

    /// « Vitamine D » → « vitamine D » : le nom d'un apport au milieu d'une
    /// phrase (seule l'initiale change, le « D » reste).
    static func nomEnPhrase(_ nom: String) -> String {
        nom.prefix(1).lowercased() + nom.dropFirst()
    }

    /// Le nombre d'apports à leur besoin.
    static func couverts(_ apports: [ProgresToileApport]) -> Int {
        apports.filter(\.estCouvert).count
    }

    /// La part du rayon « besoin » qu'occupe un score : proportionnelle, comme
    /// la maquette (100 % = cercle pointillé, plafond à 110 %).
    static func part(_ pct: Double) -> Double {
        min(depassement * 100, max(0, pct)) / 100
    }

    /// L'échelle du repère dans un bloc donné. `debord` = la marge de page que
    /// le bloc recouvre de chaque côté, pour laisser les libellés déborder.
    static func echelle(_ taille: CGSize, debord: CGFloat) -> CGFloat {
        let utile = max(1, taille.width - 2 * debord)
        return max(0.1, min(utile / largeurRepere, taille.height / hauteurRepere))
    }

    /// L'angle d'un axe : le premier pointe vers le haut, les suivants
    /// tournent dans le sens des aiguilles.
    static func angle(_ index: Int, sur total: Int) -> Double {
        Double(index) * 2 * Double.pi / Double(max(1, total))
    }

    static func point(centre: CGPoint, rayon: CGFloat, angle: Double) -> CGPoint {
        CGPoint(x: centre.x + rayon * CGFloat(sin(angle)), y: centre.y - rayon * CGFloat(cos(angle)))
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    static func cercle(_ centre: CGPoint, rayon: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - rayon, y: centre.y - rayon, width: rayon * 2, height: rayon * 2))
    }

    /// La valeur d'un axe pendant l'entrée : chaque axe part 2 % plus tard que
    /// le précédent et monte en décélérant (`radar(true)` de la maquette).
    static func valeurAnimee(_ pct: Int, index: Int, avancement: Double) -> Double {
        let local = min(1, max(0, (avancement - Double(index) * 0.02) / 0.75))
        return Double(pct) * (1 - pow(1 - local, 3))
    }

    /// La surface : droite d'un sommet au suivant.
    static func polygone(_ sommets: [CGPoint]) -> Path {
        var chemin = Path()
        guard sommets.count >= 3 else { return chemin }
        chemin.addLines(sommets)
        chemin.closeSubpath()
        return chemin
    }

    /// Les sommets de la surface pour des valeurs données.
    static func sommets(_ valeurs: [Double], centre: CGPoint, echelle: CGFloat) -> [CGPoint] {
        let total = valeurs.count
        return valeurs.enumerated().map { index, valeur in
            let rayon = max(2 * echelle, rayonBesoin * echelle * CGFloat(part(valeur)))
            return point(centre: centre, rayon: rayon, angle: angle(index, sur: total))
        }
    }

    // MARK: Dessin

    /// La grande toile : cercles, axes, surface, points, libellés.
    static func dessiner(_ contexte: inout GraphicsContext,
                         taille: CGSize,
                         apports: [ProgresToileApport],
                         selection: String?,
                         debord: CGFloat,
                         avancement: Double) {
        let total = apports.count
        guard total >= axesMinimum, taille.width > 0, taille.height > 0 else { return }
        let e = echelle(taille, debord: debord)
        let centre = CGPoint(x: taille.width / 2, y: taille.height / 2)
        let besoin = rayonBesoin * e

        // Le besoin, en pointillé ; sa moitié, en trait plein ; les axes.
        contexte.stroke(cercle(centre, rayon: besoin),
                        with: .color(encrePointille),
                        style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [2, 6]))
        contexte.stroke(cercle(centre, rayon: besoin / 2), with: .color(encreCercle), lineWidth: 1)
        for index in 0..<total {
            let a = angle(index, sur: total)
            var axe = Path()
            axe.move(to: centre)
            axe.addLine(to: point(centre: centre, rayon: besoin, angle: a))
            contexte.stroke(axe, with: .color(encreAxe), lineWidth: 1)
        }

        // La surface orange, cernée d'un trait.
        let valeurs = apports.enumerated().map { index, apport in
            valeurAnimee(apport.pct, index: index, avancement: avancement)
        }
        let points = sommets(valeurs, centre: centre, echelle: e)
        let surface = polygone(points)
        contexte.fill(surface, with: .color(Color.dsAccentVif.opacity(0.18)))
        contexte.stroke(surface, with: .color(Color.dsAccentVif), style: StrokeStyle(lineWidth: 3, lineJoin: .round))

        // Un point et un libellé par apport. Un apport choisi fait pâlir les
        // autres.
        for (index, apport) in apports.enumerated() {
            let choisi = selection == apport.id
            var calque = contexte
            calque.opacity = selection != nil && !choisi ? 0.45 : 1
            dessinerPoint(&calque, apport: apport, lieu: points[index], rayon: (choisi ? 9 : 7) * e)

            let a = angle(index, sur: total)
            let sinus = sin(a)
            let ancre: UnitPoint = sinus > 0.3 ? .leading : (sinus < -0.3 ? .trailing : .center)
            let nom = Text(apport.court)
                .font(.system(size: 13 * e, weight: choisi ? Font.Weight.bold : Font.Weight.semibold))
                .foregroundColor(choisi ? Color.dsAccent : encreLibelle)
            calque.draw(nom, at: point(centre: centre, rayon: rayonLibelles * e, angle: a), anchor: ancre)
        }
    }

    /// Plein et vert : au besoin. Plein et orange : à renforcer. Creux : on ne
    /// sait pas encore, l'estimation reste à affiner.
    private static func dessinerPoint(_ calque: inout GraphicsContext, apport: ProgresToileApport,
                                      lieu: CGPoint, rayon: CGFloat) {
        let disque = cercle(lieu, rayon: rayon)
        guard !apport.estAAffiner else {
            calque.fill(disque, with: .color(Color.dsFeuilleOpaque))
            calque.stroke(cercle(lieu, rayon: rayon - 1.25), with: .color(Color.dsAccent), lineWidth: 2.5)
            return
        }
        calque.fill(disque, with: .color(apport.estCouvert ? Color.dsCouvert : Color.dsAccentVif))
        calque.stroke(disque, with: .color(Color.white), lineWidth: 2.5)
    }

    // MARK: Toucher

    /// L'apport touché : son point (à 22 pt près) ou son libellé (à 32 pt
    /// près). `nil` si le doigt est tombé ailleurs.
    static func apportTouche(_ lieu: CGPoint,
                             taille: CGSize,
                             apports: [ProgresToileApport],
                             debord: CGFloat) -> Int? {
        let total = apports.count
        guard total >= axesMinimum else { return nil }
        let e = echelle(taille, debord: debord)
        let centre = CGPoint(x: taille.width / 2, y: taille.height / 2)
        let points = sommets(apports.map { Double($0.pct) }, centre: centre, echelle: e)
        var proche: Int? = nil
        var marge = CGFloat.greatestFiniteMagnitude
        for index in 0..<total {
            let a = angle(index, sur: total)
            let sinus = sin(a)
            // Le libellé part de son ancre, vers la droite ou vers la gauche :
            // on vise son milieu.
            let decalage: CGFloat = sinus > 0.3 ? 26 * e : (sinus < -0.3 ? -26 * e : 0)
            let ancre = point(centre: centre, rayon: rayonLibelles * e, angle: a)
            let libelle = CGPoint(x: ancre.x + decalage, y: ancre.y)
            let ecart = min(distance(lieu, points[index]) - 22, distance(lieu, libelle) - 32)
            if ecart <= 0, ecart < marge {
                marge = ecart
                proche = index
            }
        }
        return proche
    }
}

/// Le dessin de la toile. `avancement` (0 → 1) est interpolé image par image :
/// les valeurs montent et les pourcentages comptent avec elles.
struct ProgresToileDessin: View, Animatable {
    let apports: [ProgresToileApport]
    let selection: String?
    let debord: CGFloat
    var avancement: Double

    var animatableData: Double {
        get { avancement }
        set { avancement = newValue }
    }

    private var resume: String {
        let couverts = ProgresToile.couverts(apports)
        return "Toile de tes apports : \(couverts) sur \(apports.count) à ton besoin"
    }

    private static func valeurVocale(_ apport: ProgresToileApport) -> String {
        let statut = apport.mot
        return "\(apport.pct) pour cent de ton besoin, \(statut)"
    }

    var body: some View {
        Canvas { contexte, taille in
            ProgresToile.dessiner(&contexte,
                                  taille: taille,
                                  apports: apports,
                                  selection: selection,
                                  debord: debord,
                                  avancement: avancement)
        }
        .accessibilityLabel(resume)
        // Le dessin n'a pas d'éléments : VoiceOver lit un apport par axe.
        .accessibilityChildren {
            HStack {
                ForEach(apports) { apport in
                    Rectangle()
                        .accessibilityLabel(apport.nom)
                        .accessibilityValue(Self.valeurVocale(apport))
                }
            }
        }
    }
}

/// La toile. Toucher un point ou un libellé choisit l'apport (les autres
/// pâlissent) ; le toucher à nouveau, ou toucher à côté, le relâche. Ce qui est
/// choisi s'écrit SOUS la toile (`ProgresToileLecture`).
struct ProgresToileView: View {
    let apports: [ProgresToileApport]
    /// Avancement de l'entrée (0 → 1), piloté par l'écran.
    let avancement: Double
    @Binding var selection: String?
    /// Marge de page que la toile recouvre de chaque côté.
    var debord: CGFloat = DS.marge

    var body: some View {
        GeometryReader { geo in
            ProgresToileDessin(apports: apports, selection: selection, debord: debord, avancement: avancement)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { lieu in
                    toucher(lieu, dans: geo.size)
                }
        }
        .frame(height: ProgresToile.hauteur)
    }

    private func toucher(_ lieu: CGPoint, dans taille: CGSize) {
        guard let index = ProgresToile.apportTouche(lieu, taille: taille, apports: apports, debord: debord) else {
            if selection != nil { selection = nil }
            return
        }
        HapticService.shared.selection()
        let id = apports[index].id
        selection = selection == id ? nil : id
    }
}

// MARK: - Sous la toile

/// Une ligne de hauteur constante : l'apport touché et sa part, qui ouvre sa
/// fiche ; sinon ce que disent les couleurs. L'écran ne saute jamais.
struct ProgresToileLecture: View {
    let apports: [ProgresToileApport]
    let selection: String?
    /// « D'après ton questionnaire et tes repas notés. »
    let origine: String
    let ouvrir: (ProgresToileApport) -> Void

    private var choisi: ProgresToileApport? {
        guard let selection else { return nil }
        return apports.first { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let choisi {
                    ligne(choisi)
                } else {
                    ProgresToileLegende(apports: apports)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            Text(origine)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ligne(_ apport: ProgresToileApport) -> some View {
        Button {
            HapticService.shared.tap()
            ouvrir(apport)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(apport.nom)
                        .font(.dsHeadline)
                        .foregroundStyle(Color.dsTexte)
                    Text(ProgresVerdict.majuscule(apport.mot))
                        .font(.dsSousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DSGrandChiffre(valeur: DS.pourcent(apport.pct), taille: 28)
                DSChevron(couleur: .dsAccent)
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .dsCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre la fiche de cet apport")
        .transition(.opacity)
    }
}

/// Qui est au besoin, qui est à renforcer, qui reste à affiner.
struct ProgresToileLegende: View {
    let apports: [ProgresToileApport]

    var body: some View {
        let couverts = ProgresToile.couverts(apports)
        let affiner = apports.filter(\.estAAffiner).count
        let renforcer = apports.count - couverts - affiner
        VStack(spacing: 4) {
            DSLigneOuColonne(espacement: 16) {
                if couverts > 0 { repere("À ton besoin", couverts, couleur: .dsCouvert, creux: false) }
                if renforcer > 0 { repere("À renforcer", renforcer, couleur: .dsAccentVif, creux: false) }
                if affiner > 0 { repere("À affiner", affiner, couleur: .dsAccent, creux: true) }
            }
            Text("Le cercle vert, c'est ton besoin. Touche un apport.")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func repere(_ titre: String, _ nombre: Int, couleur: Color, creux: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .strokeBorder(couleur, lineWidth: creux ? 2.5 : 6)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text("\(titre) \(nombre)")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsTexte)
        }
    }
}

/// La toile et sa lecture. Le choix du doigt vit ici : toucher un apport ne
/// recalcule pas la page.
struct ProgresToileSection: View {
    let apports: [ProgresToileApport]
    let origine: String
    let avancement: Double
    let ouvrir: (ProgresToileApport) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            // La toile recouvre les marges de la page : ses libellés débordent
            // du cercle.
            ProgresToileView(apports: apports, avancement: avancement, selection: $selection)
                .padding(.horizontal, -DS.marge)
            ProgresToileLecture(apports: apports, selection: selection, origine: origine, ouvrir: ouvrir)
        }
        .animation(reduceMotion ? nil : .kiwiVif, value: selection)
    }
}

// MARK: - Le détail des dix apports

/// « Détail » : les dix apports en clair, du plus bas au plus haut. Ce que la
/// toile montre d'un coup d'œil, avec les chiffres.
struct ProgresToileDetail: View {
    let apports: [ProgresToileApport]
    let origine: String
    let ouvrir: (ProgresToileApport) -> Void

    @Environment(\.dismiss) private var fermer

    private let ordonnes: [ProgresToileApport]

    init(apports: [ProgresToileApport], origine: String, ouvrir: @escaping (ProgresToileApport) -> Void) {
        self.apports = apports
        self.origine = origine
        self.ouvrir = ouvrir
        ordonnes = apports.sorted { $0.pct == $1.pct ? $0.nom < $1.nom : $0.pct < $1.pct }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.interCarte) {
                HStack {
                    Text("Tes apports")
                        .font(.dsSection)
                        .tracking(DSTracking.section)
                        .foregroundStyle(Color.dsTexte)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    DSCloseButton { fermer() }
                }
                Text(origine + " Part de ton besoin, en moyenne par jour.")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    ForEach(ordonnes) { apport in
                        rangee(apport)
                        if apport.id != ordonnes.last?.id { DSSeparator() }
                    }
                }
                .dsCard()
            }
            .padding(DS.marge)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDragIndicator(.visible)
        .verreFeuille()
    }

    private func couleur(_ apport: ProgresToileApport) -> Color {
        if apport.estCouvert { return .dsCouvert }
        return apport.estAAffiner ? .dsTertiaire : .dsAccentVif
    }

    private func rangee(_ apport: ProgresToileApport) -> some View {
        Button {
            HapticService.shared.tap()
            ouvrir(apport)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                DSLigneOuColonne(alignementLigne: .firstTextBaseline, espacement: 8) {
                    Text(apport.nom)
                        .font(.dsHeadline)
                        .foregroundStyle(Color.dsTexte)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(ProgresVerdict.majuscule(apport.mot))
                        .font(.dsSousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                    Text(DS.pourcent(apport.pct))
                        .font(.dsValeurLigneForte)
                        .foregroundStyle(Color.dsTexte)
                }
                DSGauge(fraction: Double(apport.pct) / 100, couleur: couleur(apport), hauteur: 6)
            }
            .padding(DS.paddingCarte)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre la fiche de cet apport")
    }
}
