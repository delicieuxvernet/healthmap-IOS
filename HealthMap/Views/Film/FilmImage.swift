import SwiftUI
import UIKit

// MARK: - Une image du film : les clips, le ciel, les chiffres, les mots
//
// Tout se place dans le repère de la maquette (1080 × 2340), mis à l'échelle
// de l'écran. Rien n'est animé par SwiftUI : chaque valeur vient de l'horloge,
// ce qui garde l'image, la lumière et le texte exactement ensemble.

/// L'écran, vu du repère de la maquette.
struct FilmToile: Equatable {
    static let large = 1080.0, haut = 2340.0

    let ecran: CGSize
    /// Points par unité de maquette : l'image remplit toujours l'écran.
    let e: Double
    /// Unités de hauteur hors écran sur un iPhone plus trapu (SE).
    let manque: Double

    init(ecran: CGSize) {
        self.ecran = ecran
        let e = max(0.1, max(ecran.width / Self.large, ecran.height / Self.haut))
        self.e = e
        manque = max(0, Self.haut - ecran.height / e)
    }

    var largeur: Double { Self.large * e }
    var hauteur: Double { Self.haut * e }
    /// Le texte du haut reste près du haut, celui du bas près du bas.
    var descendLeHaut: Double { 0.3 * manque }
    var remonteLeBas: Double { 0.5 * manque }

    /// De combien l'image descend sur un écran trapu pour ne pas toucher le
    /// texte, en unités de maquette pour un iPhone SE (`decale`, moteur.js).
    private static let descend = ["saisons": 110.0, "complement": 110, "geste": 110, "cadence": 110, "goutte": 110, "coureuse": 30, "egg": 20]

    /// Le cadre de cette image sur cet écran. Sur un iPhone plus trapu, elle
    /// glisse plan par plan : vers le bas pour laisser la place au texte, vers
    /// le haut pour que le pourcentage sous la jauge se lise. Elle glisse
    /// pendant les raccords, avec la caméra ; les clips dépassent de l'écran
    /// de plus que cela, rien ne se découvre.
    func cadre(_ etat: FilmEtat, _ moteur: FilmMoteur, _ t: Double) -> FilmCadre {
        guard manque > 0 else { return FilmCadre(etat) }
        var decale = 0.0
        for p in moteur.plans {
            let arrive = p.n == 0 ? 1 : fDs(t, p.t0 - 0.3, p.t0 + 0.7)
            let part = p.n == moteur.plans.count - 1 ? 1 : 1 - fDs(t, p.t1 - 0.3, p.t1 + 0.7)
            guard arrive * part > 0 else { continue }
            let descente = (Self.descend[p.v] ?? 0) * manque / 420
            decale += arrive * part * (monte(p, moteur) ?? -descente) / Self.large
        }
        return FilmCadre(etat, decale: decale)
    }

    /// Ce qu'il faut monter pour lire le pourcentage de ce plan, s'il en a un.
    private func monte(_ p: FilmPlan, _ moteur: FilmMoteur) -> Double? {
        // La caméra avance pendant le plan : on retient son point le plus bas.
        let bas = [0.5, 0.75, 1].compactMap { part -> Double? in
            let e = moteur.etat(a: p.t0 + (p.t1 - 0.4 - p.t0) * part)
            return e.jauge.map { Self.basDuChiffre($0, FilmCadre(e)) }
        }.max()
        return bas.map { fBorne($0 - (Self.haut - manque / 2 - 40), 0, manque / 2) }
    }

    /// Le bas du pourcentage à l'écran, en unités de maquette : son centre est
    /// à 82 sous la jauge, sa ligne fait 120 de haut.
    static func basDuChiffre(_ j: FilmJauge, _ cadre: FilmCadre) -> Double {
        haut / 2 - (cadre.echelle * j.y + cadre.vue.y) * large + 142 * cadre.echelle
    }
}

struct FilmImage<Clip: View, Ciel: View>: View {
    let moteur: FilmMoteur
    let textes: FilmTextes
    let mesures: [Double]
    let etat: FilmEtat
    let t: Double
    let toile: FilmToile
    /// « Réduire les animations » : des fondus à la place des mouvements.
    let calme: Bool
    @ViewBuilder let clip: (FilmClip) -> Clip
    @ViewBuilder let ciel: (FilmCadre) -> Ciel

    private var e: Double { toile.e }

    var body: some View {
        let cadre = toile.cadre(etat, moteur, t)
        ZStack {
            FilmTeintes.nuit
            ZStack {
                clips(cadre)
                ciel(cadre)
                voile
                surimpressions
                    .projectionEffect(Self.projection(cadre, toile))
            }
            .opacity(calme ? moteur.presenceCalme(t) : 1)
            mots
                .offset(x: -0.35 * cadre.vue.x * toile.largeur)
        }
        .frame(width: toile.largeur, height: toile.hauteur)
    }

    // MARK: Les clips

    private func clips(_ cadre: FilmCadre) -> some View {
        ZStack {
            ForEach(etat.clips, id: \.cle) { c in
                clip(c)
                    .frame(width: toile.largeur, height: toile.hauteur)
                    .clipShape(FilmCercle(iris: c.iris))
                    .opacity(c.op)
            }
        }
        .scaleEffect(cadre.echelle)
        .rotationEffect(.degrees(cadre.vue.rz))
        .offset(x: cadre.vue.x * toile.largeur, y: -cadre.vue.y * toile.largeur)
    }

    /// Le voile sous les mots : le texte se lit sur n'importe quelle image.
    private var voile: some View {
        let v = etat.voile, b = etat.bas
        func c(_ o: Double) -> Color { FilmTeintes.voile.opacity(min(1, o)) }
        return LinearGradient(stops: [
            .init(color: c(v * 2.1), location: 0), .init(color: c(v * 1.9), location: 0.27), .init(color: c(v * 0.5), location: 0.41),
            .init(color: c(0), location: 0.52), .init(color: c(0), location: 0.74),
            .init(color: c(b + 0.25 * v), location: 0.90), .init(color: c(b * 1.7 + 0.5 * v), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    // MARK: Ce qui suit les anneaux : chiffres, jauge, course du soleil

    private var surimpressions: some View {
        ZStack {
            ForEach(etat.colonnes, id: \.i) { colonne($0) }
            if let c = etat.centre { centre(c) }
            if let j = etat.jauge {
                chiffre(j.pct, j.vert > 0.5 ? FilmTeintes.atteint : FilmTeintes.jauge)
                    .opacity(j.op)
                    .position(x: (j.x + 0.5) * toile.largeur, y: toile.hauteur / 2 - j.y * toile.largeur + 82 * e)
            }
            if let mois = etat.mois { saisons(mois) }
        }
        .frame(width: toile.largeur, height: toile.hauteur)
    }

    private func chiffre(_ pct: Int, _ teinte: Color) -> some View {
        Text("\(pct)\u{00A0}%")
            .font(FilmRessources.police(112 * e).monospacedDigit())
            .tracking(-0.035 * 112 * e)
            .foregroundStyle(teinte)
            .fixedSize()
            .frame(height: 120 * e)
    }

    private func legende(_ texte: String) -> some View {
        Text(texte)
            .font(FilmRessources.police(44 * e))
            .foregroundStyle(FilmTeintes.texte)
            .fixedSize()
            .frame(height: 56 * e)
    }

    /// Un apport sous les anneaux ; celui qu'on regarde monte au centre.
    @ViewBuilder
    private func colonne(_ c: FilmColonne) -> some View {
        if let a = anneau(c.i) {
            VStack(spacing: 0) {
                chiffre(c.pct, FilmTeintes.anneau(c.i))
                ZStack {
                    legende(a.nom).opacity(1 - fDs(c.z, 0, 0.4))
                    legende(sous).opacity(fDs(c.z, 0.6, 1))
                }
            }
            .scaleEffect(1 + 0.45 * c.z)
            .opacity(c.op)
            .position(x: fMel(placeDeColonne(c.i), 540, c.z) * e, y: (1818 + (calme ? 0 : c.monte * 40) - 628 * c.z) * e)
        }
    }

    /// Une, deux ou trois colonnes, toujours centrées.
    private func placeDeColonne(_ i: Int) -> Double {
        let n = moteur.scenes[1].scene.anneaux?.count ?? 3
        return 540 + 320 * (Double(i) - Double(n - 1) / 2)
    }

    @ViewBuilder
    private func centre(_ c: FilmCentre) -> some View {
        if anneau(c.rang) != nil {
            VStack(spacing: 0) {
                chiffre(c.pct, c.vert > 0.5 ? FilmTeintes.atteint : FilmTeintes.anneau(c.rang))
                if !c.petit { legende(sous) }
            }
            .scaleEffect(c.petit ? 1 : 1.45)
            .opacity(c.op)
            .position(x: 540 * e, y: (c.petit ? 1213 : 1190) * e)
        }
    }

    private func anneau(_ i: Int) -> FilmScene.Anneau? {
        let L = moteur.scenes[1].scene.anneaux ?? []
        return i < L.count ? L[i] : nil
    }

    private var sous: String { moteur.scenes.lazy.compactMap(\.scene.sous).first ?? "" }

    private func saisons(_ presences: [Double]) -> some View {
        ForEach(Array(FilmArc.tous.enumerated()), id: \.offset) { i, arc in
            ZStack {
                FilmArcForme(points: arc.points).stroke(FilmTeintes.arcHalo.opacity(0.16), lineWidth: 12 * e)
                FilmArcForme(points: arc.points).stroke(FilmTeintes.arc.opacity(0.85), lineWidth: 2.5 * e)
                Text(arc.nom)
                    .font(FilmRessources.police(36 * e))
                    .foregroundStyle(FilmTeintes.texte.opacity(0.85))
                    .fixedSize()
                    .position(x: toile.largeur / 2, y: toile.hauteur / 2 - arc.sommet * toile.largeur - 34 * e)
            }
            .opacity(i < presences.count ? presences[i] : 0)
        }
    }

    // MARK: Les mots

    private var mots: some View {
        ZStack(alignment: .top) {
            ForEach(Array(textes.chapitres.enumerated()), id: \.offset) { _, c in
                if t > c.entree - 0.02, t < c.sortie + 0.02 { chapitre(c) }
            }
            ForEach(Array(textes.blocs.enumerated()), id: \.offset) { i, b in
                if t > b.entree - 0.02, t < b.sortie + 0.02 {
                    FilmBlocVue(bloc: b, t: t, e: e, ajuste: i < mesures.count ? mesures[i] : 1, calme: calme)
                        .offset(y: hautDuBloc(b, i) * e)
                }
            }
        }
        .frame(width: toile.largeur, height: toile.hauteur, alignment: .top)
    }

    private func hautDuBloc(_ b: FilmBloc, _ i: Int) -> Double {
        guard b.taille == .petit else { return b.y + toile.descendLeHaut }
        // Les précisions se posent sur la zone de l'indicateur d'accueil.
        return 2250 - Double(b.lignes.count) * b.taille.interligne * (i < mesures.count ? mesures[i] : 1) - toile.remonteLeBas
    }

    private func chapitre(_ c: FilmChapitre) -> some View {
        let L = moteur.scenes[1].scene.anneaux ?? []
        let teinte = FilmTeintes.anneau(L.firstIndex { $0.id == c.apport } ?? 0)
        return HStack(spacing: 20 * e) {
            Circle().fill(teinte)
                .frame(width: 20 * e, height: 20 * e)
                .shadow(color: teinte, radius: 12 * e)
            Text(c.nom)
                .font(FilmRessources.police(44 * e, moyenne: true))
                .foregroundStyle(FilmTeintes.texte)
                .fixedSize()
        }
        .frame(height: 56 * e)
        .opacity(fBorne((t - c.entree) / 0.2) * (1 - fDs(t, c.sortie - 0.3, c.sortie)))
        .offset(y: (236 + toile.descendLeHaut + (calme ? 0 : (1 - fOut((t - c.entree) / 0.7)) * 24)) * e)
    }

    /// L'homographie de la caméra, en points d'écran, y vers le bas.
    static func projection(_ cadre: FilmCadre, _ toile: FilmToile) -> ProjectionTransform {
        let m = cadre.m, U = toile.largeur, cx = toile.largeur / 2, cy = toile.hauteur / 2
        func ligne(_ a: Double, _ b: Double, _ c: Double) -> (Double, Double, Double) { (a / U, -b / U, c - a * cx / U + b * cy / U) }
        let X = ligne(m[0], m[1], m[2]), Y = ligne(m[3], m[4], m[5]), w = ligne(m[6], m[7], m[8])
        var p = ProjectionTransform()
        p.m11 = cx * w.0 + U * X.0; p.m21 = cx * w.1 + U * X.1; p.m31 = cx * w.2 + U * X.2
        p.m12 = cy * w.0 - U * Y.0; p.m22 = cy * w.1 - U * Y.1; p.m32 = cy * w.2 - U * Y.2
        p.m13 = w.0; p.m23 = w.1; p.m33 = w.2
        return p
    }
}

// MARK: - Un bloc de texte : les mots montent un à un

extension FilmBloc.Taille {
    var corps: Double {
        switch self {
        case .grand: return 112
        case .moyen: return 68
        case .petit: return 31
        }
    }

    var interligne: Double {
        switch self {
        case .grand: return 120
        case .moyen: return 84
        case .petit: return 43
        }
    }

    var approche: Double {
        switch self {
        case .grand: return -0.035
        case .moyen: return -0.02
        case .petit: return 0
        }
    }
}

struct FilmBlocVue: View {
    let bloc: FilmBloc
    let t: Double
    let e: Double
    /// Un prénom long ne coupe jamais la ligne : le bloc rétrécit un peu.
    let ajuste: Double
    let calme: Bool

    private var corps: Double { bloc.taille.corps * e * ajuste }

    var body: some View {
        let q = pow(fSeg(t, bloc.sortie - 0.30, bloc.sortie), 2)
        let k = (t - bloc.entree) / max(1, bloc.sortie - bloc.entree)
        let recul = bloc.question ? fMel(1, 0.74, fDs(t, bloc.entree + 0.6, bloc.entree + 1)) : 1
        VStack(spacing: 0) {
            ForEach(Array(bloc.lignes.enumerated()), id: \.offset) { n, ligne in
                HStack(spacing: FilmMesure.espace(bloc.taille) * corps) {
                    ForEach(Array(ligne.enumerated()), id: \.offset) { i, mot in
                        motVue(mot, rang: premier(n) + i)
                    }
                }
                .frame(height: bloc.taille.interligne * e * ajuste)
            }
        }
        .scaleEffect(calme ? 1 : 1 + 0.035 * k + 0.05 * q)
        .offset(y: calme ? 0 : (-10 * k - 60 * q) * e)
        .blur(radius: calme ? 0 : q * 18 * e)
        .opacity((1 - q) * recul)
    }

    private func premier(_ ligne: Int) -> Int { bloc.lignes.prefix(ligne).reduce(0) { $0 + $1.count } }

    private func motVue(_ mot: FilmMot, rang: Int) -> some View {
        let petit = bloc.taille == .petit
        let u = t - bloc.entree - Double(rang) * bloc.pas, o = fOut(u / 0.62)
        let ressort = u < 0 ? 0.84 : (mot.accent ? 1 - 0.16 * exp(-u * 7) * cos(u * 11) : 1)
        return Text(mot.texte)
            .font(FilmRessources.police(corps))
            .tracking(bloc.taille.approche * corps)
            .foregroundStyle(mot.accent ? AnyShapeStyle(Self.lueur(fDs(u, 0, 1.1))) : AnyShapeStyle(FilmTeintes.texte.opacity(petit ? 0.72 : 1)))
            .fixedSize()
            .blur(radius: calme || o >= 0.985 ? 0 : (1 - o) * (petit ? 6 : 14) * e)
            .scaleEffect(calme ? 1 : ressort)
            .offset(y: calme ? 0 : (1 - o) * (petit ? 14 : 58) * e)
            .opacity(fBorne(u / 0.62 * 4))
    }

    /// La lumière traverse le mot qui compte, du foncé vers le clair.
    private static func lueur(_ k: Double) -> LinearGradient {
        let x = -1.6 * (1 - k)
        return LinearGradient(stops: [
            .init(color: FilmTeintes.accentClair, location: 0),
            .init(color: FilmTeintes.accentVif, location: 0.45),
            .init(color: FilmTeintes.accentFonce, location: 1),
        ], startPoint: UnitPoint(x: x, y: 0.35), endPoint: UnitPoint(x: x + 2.6, y: 0.65))
    }
}

/// La largeur des lignes, mesurée une fois avant de jouer.
enum FilmMesure {
    /// L'espace entre deux mots, en corps.
    static func espace(_ taille: FilmBloc.Taille) -> Double { largeur(" ", taille) }

    private static let police = FilmRessources.policeUIKit(100)

    private static func largeur(_ texte: String, _ taille: FilmBloc.Taille) -> Double {
        (texte as NSString).size(withAttributes: [.font: police, .kern: taille.approche * 100]).width / 100
    }

    /// Pour chaque bloc : 1, ou de quoi tenir dans 936 unités.
    static func ajustements(_ textes: FilmTextes) -> [Double] {
        textes.blocs.map { b in
            let large = b.lignes.map { largeur($0.map(\.texte).joined(separator: " "), b.taille) }.max() ?? 0
            return min(1, 936 / max(1, large * b.taille.corps))
        }
    }
}

// MARK: - Formes

struct FilmCercle: Shape {
    let iris: FilmIris?

    func path(in rect: CGRect) -> Path {
        guard let iris else { return Path(rect) }
        let L = rect.width, r = iris.rayon * L
        let c = CGPoint(x: rect.minX + (iris.x + 0.5) * L, y: rect.midY - iris.y * L)
        return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }
}

/// La course du soleil d'un mois, au-dessus de Paris.
struct FilmArc {
    let nom: String
    let points: [CGPoint]
    let sommet: Double

    static let tous: [FilmArc] = FilmMoteur.mois.map { mois -> FilmArc in
        let points = stride(from: -122.0, through: 122, by: 1).compactMap { angle -> CGPoint? in
            let p = FilmMoteur.ciel(declinaison: mois.declinaison, angleHoraire: angle)
            // Sous l'horizon, l'arc ne se dessine pas.
            guard p.y >= -0.19 * p.x * p.x else { return nil }
            return CGPoint(x: p.x, y: FilmMoteur.saisonsY + p.y)
        }
        let midi = FilmMoteur.ciel(declinaison: mois.declinaison, angleHoraire: 0).y
        return FilmArc(nom: mois.nom, points: points, sommet: FilmMoteur.saisonsY + midi)
    }
}

struct FilmArcForme: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var trace = Path()
        trace.addLines(points.map { CGPoint(x: rect.midX + $0.x * rect.width, y: rect.midY - $0.y * rect.width) })
        return trace
    }
}
