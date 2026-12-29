import Foundation

// MARK: - Le moteur du film : une suite de scènes → l'image à l'instant t
//
// Fonctions pures, sans écran. Porté ligne à ligne depuis le moteur de
// référence (`kiwio-motion-3d/aube/moteur.js`), comparé à lui valeur par valeur
// dans `FilmMoteurTests` : on ne règle rien ici, on règle là-bas puis on porte.
//
// N'importe quel enchaînement marche : chaque plan se dessine seul, les
// raccords se choisissent d'après le plan d'avant et le plan d'après.
//
// Un clip peut manquer dans l'app (leur calcul prend des heures) : la scène se
// joue alors sur un plan dessiné, `geste`, `cadence` ou `horizon`, avec le même
// texte et les mêmes chiffres (`remplacant`). Le clip ajouté plus tard dans
// `Resources/Film` reprend sa place sans toucher au code. Avec tous les clips,
// aucune valeur ne s'écarte de la référence.
//
// Repère : l'origine au centre de l'écran, x et y en largeurs d'écran, y vers
// le haut. Les angles des anneaux partent de midi, dans le sens des aiguilles.

func fBorne(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { max(a, min(b, x)) }
func fMel(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
/// Part vite, se pose.
func fOut(_ x: Double) -> Double { x >= 1 ? 1 : (x <= 0 ? 0 : 1 - pow(2, -10 * x)) }
/// Part et arrive en douceur.
func fDou(_ x: Double) -> Double { let u = fBorne(x); return u * u * u * (u * (u * 6 - 15) + 10) }
func fSeg(_ t: Double, _ a: Double, _ b: Double) -> Double { fBorne((t - a) / (b - a)) }
func fDs(_ t: Double, _ a: Double, _ b: Double) -> Double { fDou(fSeg(t, a, b)) }
/// D'une taille à l'autre à vitesse perçue constante.
func fLogm(_ a: Double, _ b: Double, _ k: Double) -> Double { exp(fMel(log(a), log(b), k)) }

typealias FilmTeinte = SIMD3<Double>

struct FilmAnneau: Equatable {
    var x, y, rayon, epaisseur, rotation, part, eclat, piste: Double
    var teinte: FilmTeinte
}

struct FilmIris: Equatable { var x, y, rayon: Double }

struct FilmClip: Equatable {
    /// Le plan qui le joue : deux plans peuvent montrer le même clip.
    let plan: Int
    let nom: String
    let u: Double
    let op: Double
    let iris: FilmIris?

    var cle: String { "\(plan)-\(nom)" }
}

struct FilmColonne: Equatable { let i: Int; let pct: Int; let op, monte, z: Double }
struct FilmCentre: Equatable {
    let rang: Int
    let pct: Int
    let op: Double
    var petit = false
    /// 1 : le besoin est atteint, le chiffre passe au vert.
    var vert = 0.0
}
struct FilmJauge: Equatable { let x, y: Double; let pct: Int; let op, vert: Double }

/// Échelle, x, y, puis les trois rotations en degrés.
struct FilmVue: Equatable {
    var s = 1.0, x = 0.0, y = 0.0, rx = 0.0, ry = 0.0, rz = 0.0
}

struct FilmEtat {
    var anneaux: [FilmAnneau] = []
    /// L'horizon : x, y, rayon, présence. Le même cercle, regardé de près.
    var horizon = SIMD4<Double>(0, 0, 1, 0)
    /// Le soleil : x, y, rayon, présence.
    var soleil = SIMD4<Double>(0, 0, 0.02, 0)
    var etendue = 0.6
    var nuit = 1.0
    var clips: [FilmClip] = []
    var voile = 0.0
    var bas = 0.0
    var jauge: FilmJauge?
    var colonnes: [FilmColonne] = []
    var centre: FilmCentre?
    var mois: [Double]?
    var vue = FilmVue()
}

/// Les réglages d'un plan filmé.
struct FilmReglage {
    /// Le clip part après le début du plan.
    var dec = 0.0
    var voile = 0.0
    var bas = 0.0
    var repere: String?
    var rayon: Double?
    /// Quand la jauge se remplit ; `jj` quand deux aliments partagent un clip.
    var j: (Double, Double)?
    var jj: (Double, Double, Double, Double)?
}

struct FilmSceneMontee { let scene: FilmScene; let t: Double; let i: Int; var fin: Double { t + scene.d } }

struct FilmPlan {
    let v: String
    /// Le clip demandé n'est pas dans l'app : ce plan le remplace.
    let secours: Bool
    let estFin: Bool
    var s: [FilmSceneMontee]
    let t0: Double
    var t1: Double
    let rang: Int
    let n: Int
    let film: FilmReglage?
}

struct FilmMoteur {
    static let hautSurLarge = 2340.0 / 1080.0
    static let rayons = [0.345, 0.262, 0.179]
    static let rayonHorizon = 2.6, centreY = -0.04, horizonY = -0.30, saisonsY = -0.40, solY = -0.59, rayonJauge = 0.35
    static let tour = 2 * Double.pi
    static let orange = FilmTeinte(3.0, 1.12, 0.34), ambre = FilmTeinte(2.5, 0.50, 0.06), miel = FilmTeinte(2.4, 1.0, 0.22)
    static let corail = FilmTeinte(3.1, 0.72, 0.48), vert = FilmTeinte(0.62, 2.1, 0.50), plein = FilmTeinte(1.9, 1.35, 0.78)
    static let teintes = [ambre, miel, corail]

    static let filmes: [String: FilmReglage] = [
        "goutte": FilmReglage(dec: 0.6),
        "assiettes": FilmReglage(voile: 0.34),
        "coureuse": FilmReglage(dec: -0.65),
        "vaisseau": FilmReglage(voile: 0.43, bas: 0.38),
        "transit": FilmReglage(voile: 0.43, bas: 0.38),
        "telephone": FilmReglage(voile: 0.46),
        "egg": FilmReglage(dec: 0.1, voile: 0.34, repere: "jaune", j: (1.7, 3.1)),
        "droplet": FilmReglage(dec: 0.1, voile: 0.34, repere: "cuillere", rayon: rayonJauge, j: (2.09, 4.67), jj: (2.09, 3.52, 3.46, 4.67)),
        "peanuts": FilmReglage(voile: 0.34, rayon: rayonJauge, j: (1.4, 3.6)),
        "leafygreen": FilmReglage(voile: 0.40, rayon: rayonJauge, j: (1.4, 3.6)),
        "kiwi": FilmReglage(voile: 0.30, rayon: rayonJauge, j: (1.4, 3.6)),
        "fish": FilmReglage(voile: 0.34, rayon: rayonJauge, j: (1.4, 3.6)),
        "spaghetti": FilmReglage(voile: 0.30, rayon: rayonJauge, j: (1.4, 3.6)),
        "milk": FilmReglage(voile: 0.40, rayon: rayonJauge, j: (1.4, 3.6)),
    ]
    static let tunnels: Set<String> = ["vaisseau", "transit"]
    /// 0 : les anneaux de face ; 1 : l'anneau est devenu l'horizon.
    static let plongee: [String: Double] = ["aube": 1, "anneaux": 0, "zoom": 0, "horizon": 1, "saisons": 1, "soleil": 1, "complement": 0, "cadence": 0, "geste": 0]
    /// L'anneau d'un seul apport, de face, à sa taille.
    static let deFace: Set<String> = ["complement", "cadence", "geste"]

    /// L'animation qui joue une scène avec les clips présents. Un geste garde
    /// toujours sa jauge : le clip de son second aliment s'il est là, sinon
    /// l'anneau qui se remplit. « Pourquoi c'est important » se lit sur
    /// l'anneau qui tourne au même pas ; le reste, sur l'horizon.
    static func remplacant(_ scene: FilmScene, _ clips: Set<String>) -> String {
        if plongee[scene.visuel] != nil || clips.contains(scene.visuel) { return scene.visuel }
        if scene.de != nil, scene.a != nil { return scene.familles?.first(where: { clips.contains($0) && filmes[$0]?.j != nil }) ?? "geste" }
        return tunnels.contains(scene.visuel) ? "cadence" : "horizon"
    }

    let scenes: [FilmSceneMontee]
    let plans: [FilmPlan]
    let duree: Double
    /// Le centre et le rayon de ce qu'on suit dans un clip, 15 fois par seconde.
    let reperes: [String: [[Double]]]
    let pct: [Double]
    let nombreAnneaux: Int
    /// Rien de chiffré à dire : les anneaux cherchent, sans valeur.
    let flou: Bool
    let reste: Bool
    let buts: [(t: Double, vue: FilmVue)]

    /// Les clips que l'app embarque.
    private let clips: Set<String>

    init(_ film: FilmBilan, reperes: [String: [[Double]]], clips: Set<String> = Set(FilmMoteur.filmes.keys)) {
        self.clips = clips
        let S = film.scenes.map { scene -> (FilmScene, String) in (scene, Self.remplacant(scene, clips)) }
        let anneaux = film.scenes[1].anneaux ?? []
        var t = 0.0
        var plans: [FilmPlan] = []
        for (i, (scene, visuel)) in S.enumerated() {
            let montee = FilmSceneMontee(scene: scene, t: t, i: i)
            t += scene.d
            let fin = i == S.count - 1
            if let dernier = plans.last, dernier.v == visuel, visuel != "geste", !fin, dernier.s[0].scene.apport == scene.apport {
                plans[plans.count - 1].s.append(montee)
                plans[plans.count - 1].t1 = t
            } else {
                let rang = scene.apport.flatMap { id in anneaux.firstIndex { $0.id == id } } ?? 0
                plans.append(FilmPlan(v: visuel, secours: visuel != scene.visuel, estFin: fin, s: [montee], t0: montee.t, t1: t, rang: rang, n: plans.count, film: Self.filmes[visuel]))
            }
        }
        let finPhrase = film.scenes[film.scenes.count - 1].phrase[0]
        let reste = finPhrase.hasPrefix("Il reste") || finPhrase.hasPrefix("Il lui reste")
        self.plans = plans
        self.scenes = plans.flatMap(\.s)
        self.duree = t
        self.reperes = reperes
        self.pct = anneaux.map { $0.pct / 100 }
        self.nombreAnneaux = anneaux.count
        self.flou = !film.scenes[1].phrase.joined(separator: " ").contains(where: \.isNumber)
        self.reste = reste
        self.buts = Self.camera(plans, reste: reste)
    }

    private func avant(_ p: FilmPlan) -> FilmPlan? { p.n > 0 ? plans[p.n - 1] : nil }
    private func apres(_ p: FilmPlan) -> FilmPlan? { p.n + 1 < plans.count ? plans[p.n + 1] : nil }
    private func part(_ i: Int) -> Double { i < pct.count ? pct[i] : 0 }

    /// Les clips qu'un plan joue, et l'instant du film où chacun commence.
    func clipsDuPlan(_ n: Int) -> [(nom: String, debut: Double)] {
        let p = plans[n]
        guard let film = p.film else { return [] }
        var sortie = [(nom: p.v, debut: p.t0 + film.dec)]
        if let second = second(p) { sortie.append((nom: second, debut: p.t0 + (p.t1 - p.t0) * 0.5 - 0.35)) }
        return sortie
    }

    /// Le second aliment d'un geste, quand il a son propre clip.
    private func second(_ p: FilmPlan) -> String? {
        let L = p.s[0].scene.familles ?? []
        guard L.count > 1, p.v != "droplet", L[1] != L[0], L[1] != p.v, clips.contains(L[1]) else { return nil }
        return L[1]
    }

    // MARK: Le ciel de Paris (48,85° N)

    static func ciel(declinaison: Double, angleHoraire: Double) -> (x: Double, y: Double) {
        let deg = Double.pi / 180
        let L = 48.85 * deg, d = declinaison * deg, a = angleHoraire * deg
        let hauteur = asin(sin(L) * sin(d) + cos(L) * cos(d) * cos(a))
        let azimut = atan2(sin(a), cos(a) * sin(L) - tan(d) * cos(L))
        return (azimut / deg / 95 * 0.56, hauteur / deg * 0.0112)
    }

    static let mois: [(nom: String, declinaison: Double)] = [("Juin", 23.4), ("Septembre", 0), ("Octobre", -11), ("Décembre", -23.4)]

    private static func declinaison(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = fSeg(t, a, b)
        return fMel(23.4, -23.4, fDou(u) * 0.85 + u * 0.15)
    }

    // MARK: Les repères suivis dans un clip

    private func lire(_ L: [[Double]], _ f: Double) -> [Double] {
        let borne = fBorne(f, 0, Double(L.count - 1))
        let i = Int(borne), j = min(i + 1, L.count - 1), k = borne - Double(i)
        return (0..<3).map { fMel(L[i][$0], L[j][$0], k) }
    }

    private func repere(_ p: FilmPlan, _ t: Double) -> [Double] {
        guard let film = p.film, let nom = film.repere, let L = reperes[nom], !L.isEmpty else {
            return [0, Self.centreY, p.film?.rayon ?? Self.rayonJauge]
        }
        return lire(L, (t - p.t0 - film.dec) * 15)
    }

    private func foyer(_ p: FilmPlan, _ t: Double) -> [Double] {
        let r = repere(p, t)
        return p.v == "egg" ? [r[0], r[1] - 0.012, r[2] * 1.80] : [r[0], r[1], Self.rayonJauge]
    }

    /// Le soleil haut, à la fin de son plan.
    private func midi(_ p: FilmPlan, _ t: Double) -> [Double] { [0, Self.horizonY + 0.20 + 0.012 * (t - p.t0), 0.046] }

    /// L'apport qu'on regarde avance toujours un peu.
    private func grandi(_ z: FilmPlan, _ t: Double) -> Double { 1.16 + 0.012 * max(0, t - z.t0 - 0.9) }

    // MARK: Une image

    func etat(a instant: Double) -> FilmEtat {
        let t = fBorne(instant, 0, duree - 1e-4)
        var E = FilmEtat()
        E.vue = vueCamera(t)
        let k = plans.firstIndex { t < $0.t1 } ?? plans.count - 1
        var vus: [Int] = []
        for n in [max(0, k - 1), k, k + 1] where n < plans.count && !vus.contains(n) {
            vus.append(n)
            let p = plans[n]
            if p.film != nil { filme(p, t, &E) } else { dessine(p, t, &E) }
        }
        E.anneaux = Array(E.anneaux.filter { $0.eclat + $0.piste > 0.002 }.prefix(5))
        return E
    }

    private func anneau(_ E: inout FilmEtat, _ x: Double, _ y: Double, _ R: Double, _ e: Double, _ rot: Double, _ pr: Double, _ I: Double, _ piste: Double, _ k: FilmTeinte) {
        E.anneaux.append(FilmAnneau(x: x, y: y, rayon: R, epaisseur: e, rotation: rot, part: max(0.0001, min(0.9999, pr)), eclat: I, piste: piste, teinte: k))
    }

    private func teinte(_ a: FilmTeinte, _ b: FilmTeinte, _ k: Double) -> FilmTeinte { a + (b - a) * k }

    /// La comète : une lueur qui court sur l'anneau pendant qu'on lit.
    private func comete(_ E: inout FilmEtat, _ x: Double, _ y: Double, _ R: Double, _ e: Double, _ p: Double, _ I: Double, _ k: FilmTeinte) {
        guard I > 0.002 else { return }
        anneau(&E, x, y, R, e, -p * Self.tour, 0.0002, I, 0, k)
        anneau(&E, x, y, R, e * 0.5, -(p - 0.07) * Self.tour, 0.07, I * 0.5, 0, k)
    }

    /// « Réduire les animations » : l'image s'efface pendant les raccords, là où
    /// tout bouge, et revient une fois posée. Les mots, eux, restent.
    func presenceCalme(_ t: Double) -> Double {
        guard let p = plans.first(where: { t < $0.t1 }) ?? plans.last else { return 1 }
        let arrive = p.n == 0 ? 1 : fDs(t, p.t0 + 0.7, p.t0 + 1.1)
        return arrive * (p.n == plans.count - 1 ? 1 : 1 - fDs(t, p.t1 - 0.65, p.t1 - 0.35))
    }

    // MARK: Les plans filmés

    private func filme(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        guard let f = p.film else { return }
        let av = avant(p), ap = apres(p)
        let T0 = p.t0, T1 = p.t1, u = t - T0 - f.dec
        if t < T0 - 0.66 || t > T1 + 1.3 { return }
        let tunnel = Self.tunnels.contains(p.v)
        var op = 1.0
        var iris: FilmIris?
        var dessous = false

        if p.v == "goutte" {
            op = fDs(t, T0 + 0.6, T0 + 1.05)
            goutte(p, t, &E)
        } else if p.v == "coureuse" {
            op = fDs(t, T0 - 0.65, T0 - 0.20)
        } else if p.v == "egg" {
            op = fDs(t, T0 + 0.08, T0 + 0.44)
            jaune(p, t, &E)
        } else if let av, Self.tunnels.contains(av.v), p.v != "telephone" {
            // Le tunnel se referme sur l'aliment (voir plus bas).
            op = fDs(t, T0, T0 + 0.5)
            dessous = true
        } else if let av {
            // Un cercle de lumière s'ouvre : depuis l'anneau, le soleil, ou
            // l'onde du plan d'avant.
            let g = fDs(t, T0 - 0.10, T0 + 0.75)
            let d = depart(av, t)
            op = fBorne((t - T0 + 0.10) / 0.12)
            let cercle = FilmIris(x: fMel(d.x, 0, g), y: fMel(d.y, 0, g), rayon: fLogm(d.rayon, 1.5, g))
            iris = cercle
            anneau(&E, cercle.x, cercle.y, cercle.rayon + 0.004, fMel(d.epaisseur, 0.0035, g), 0, 0.9999, 1.1 * op * (1 - fDs(g, 0.75, 1)), 0, d.teinte)
        }

        // Le clip de la coureuse éteint son soleil juste avant la fin : il passe la main.
        if av?.v == "coureuse", p.v != "egg" {
            E.soleil = SIMD4(0.055, Self.solY + 0.085, 0.0317, fDs(t, T0 - 0.56, T0 - 0.46) * (1 - fDs(t, T0 - 0.10, T0 + 0.30)))
        }

        // Sortie
        if let ap {
            if ap.film == nil {
                op *= 1 - fDs(t, T1 - 0.10, T1 + 0.60)
            } else if tunnel, ap.v != "telephone" {
                let g = fDs(t, T1 - 0.15, T1 + 0.72)
                let q = ap.film?.repere != nil ? foyer(ap, t) : [0, Self.centreY]
                if g > 0 {
                    let cercle = FilmIris(x: fMel(0, q[0], g), y: fMel(0, q[1], g), rayon: fLogm(1.5, 0.0006, g))
                    iris = cercle
                    anneau(&E, cercle.x, cercle.y, cercle.rayon + 0.004, 0.0030, 0, 0.9999, 1.1 * fDs(g, 0, 0.2) * (1 - fDs(t, T1 + 0.55, T1 + 0.72)), 0, Self.miel)
                    if g >= 0.9999 { op = 0 }
                }
            } else if t > T1 + 0.78 {
                op = 0
            }
        }

        if op > 0.001 {
            let clip = FilmClip(plan: p.n, nom: p.v, u: max(0, u), op: op, iris: iris)
            if let autre = second(p) {
                // Deux aliments : le second s'ouvre à mi-parcours.
                let m = T0 + (T1 - T0) * 0.5, g = fDs(t, m - 0.35, m + 0.50)
                if g < 0.9999 { E.clips.append(clip) }
                if g > 0 {
                    let R = fLogm(0.030, 1.5, g)
                    let ouvre = iris != nil && t < T0 + 1 ? iris : FilmIris(x: 0, y: fMel(Self.centreY, 0, g), rayon: R)
                    E.clips.append(FilmClip(plan: p.n, nom: autre, u: t - m + 0.35, op: op * fBorne(g * 60), iris: ouvre))
                    anneau(&E, 0, fMel(Self.centreY, 0, g), R + 0.004, 0.0035, 0, 0.9999, 1.1 * fBorne(g * 30) * (1 - fDs(g, 0.75, 1)), 0, Self.miel)
                }
            } else if dessous {
                E.clips.insert(clip, at: 0)
            } else {
                E.clips.append(clip)
            }
        }

        let ferme = iris != nil && tunnel && t > T1 - 0.2
        let ouverture = iris != nil && !tunnel ? op * fDs(t, T0 + 0.1, T0 + 0.7) : op
        let w = fBorne(ouverture) * (ferme ? 1 - fDs(t, T1, T1 + 0.6) : 1)
        let v = p.v == "goutte" ? fMel(0.10, 0.43, fDs(t, T0 + 2.8, T0 + 4.3)) : f.voile
        E.voile = max(E.voile, v * w)
        E.bas = max(E.bas, f.bas * w)
        var couvre = 1.0
        if let iris { couvre = ferme ? 0 : fDs(iris.rayon, 0.9, 1.4) }
        E.nuit = min(E.nuit, 1 - op * couvre)
        if f.j != nil, p.s[0].scene.a != nil { jauge(p, t, &E, foyer(p, t)) }
    }

    /// D'où part le cercle qui ouvre un plan filmé.
    private func depart(_ av: FilmPlan, _ t: Double) -> (x: Double, y: Double, rayon: Double, epaisseur: Double, teinte: FilmTeinte) {
        if av.film == nil {
            if av.v == "soleil" { let m = midi(av, t); return (m[0], m[1], m[2], 0.004, Self.orange) }
            let zoom = av.v == "zoom"
            return (0, Self.centreY, Self.rayons[av.rang] * (zoom ? grandi(av, t) : 1), 0.011, zoom ? Self.teintes[av.rang] : Self.plein)
        }
        return av.v == "coureuse" ? (0.055, Self.solY + 0.085, 0.032, 0.004, Self.orange) : (0, Self.centreY, 0.030, 0.0035, Self.miel)
    }

    /// L'anneau de l'apport devient la goutte qui tombe.
    private func goutte(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        let T = p.t0 + 0.6, r = p.rang
        if t < p.t0 - 0.1 || t > T + 1.2 { return }
        let k = fDs(t, T - 0.32, T + 0.30)
        var g = [0, 0.1, 0.05]
        if let L = reperes["goutte"], !L.isEmpty { g = lire(L, (t - T) * 15) }
        let depart = Self.rayons[r] * (avant(p).map { grandi($0, min(t, p.t0)) } ?? 1)
        let present = fDs(t, p.t0 - 0.1, p.t0 + 0.02)
        let rayon = fLogm(depart, g[2] * 1.55, k)
        let valeur = fMel(part(r), 0.9999, k)
        anneau(&E, fMel(0, g[0], k), fMel(Self.centreY, g[1], k), rayon, fMel(0.0110, 0.0016, k), 0, valeur,
               0.95 * (1 - fDs(t, T + 0.5, T + 1.1)) * present, (1 - fDs(t, T - 0.45, T - 0.1)) * present, Self.teintes[r])
    }

    /// Le soleil devient le jaune d'œuf.
    private func jaune(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        let T = p.t0 + 0.1
        guard t > T - 0.66, t < T + 0.6 else { return }
        let j = repere(p, max(t, T)), g = fDs(t, T - 0.55, T + 0.16), q = fDs(t, T - 0.30, T + 0.30)
        let av = avant(p), haut = av?.v == "soleil"
        var y0 = [0, Self.horizonY + 0.02, 0.0235]
        if let av, haut { y0 = midi(av, t) } else if av?.v == "coureuse" { y0 = [0.055, Self.solY + 0.085, 0.0317] }
        let presence = (haut ? 1 : fDs(t, T - 0.66, T - 0.56)) * (1 - fDs(t, T + 0.02, T + 0.55))
        E.soleil = SIMD4(fMel(y0[0], j[0], q), fMel(y0[1], j[1], q), fLogm(y0[2], max(0.03, j[2]), g), presence)
    }

    /// La jauge : ce que ce geste change, chiffré sur ses propres besoins.
    private func jauge(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, _ c: [Double]) {
        guard let film = p.film, let (j0, j1) = film.j else { return }
        let s = p.s[0].scene, ap = apres(p), u = t - p.t0 - film.dec
        let d0 = (s.de ?? 0) / 100, d1 = (s.a ?? 0) / 100
        var sortie = 1.0
        if let ap {
            if ap.estFin { sortie = 1 - fDs(t, p.t1 - 0.1, p.t1 + 0.45) } else if ap.film != nil { sortie = 1 - fDs(t, p.t1 - 0.12, p.t1 + 0.38) }
        }
        let a = fDs(u, j0 - 0.55, j0 + 0.05) * sortie
        if a <= 0.001 { return }
        if t >= p.t1, let ap, ap.film == nil, !ap.estFin { return }
        var v: Double
        let L = s.paliers ?? []
        if L.count > 1 {
            let m = min(d1, d0 + L[0] / 100), milieu = (p.t1 - p.t0) * 0.5
            let c1 = film.jj ?? (j0, j0 + 1.0, milieu + 0.35, milieu + 1.5)
            v = d0 + (m - d0) * fDs(u, c1.0, c1.1) + (d1 - m) * fDs(u, c1.2, c1.3)
        } else {
            v = fMel(d0, d1, fDs(u, j0, j1))
        }
        let vt = d1 >= 0.95 ? fBorne((v - 0.90) / 0.05) : 0, oeuf = p.v == "egg"
        anneau(&E, c[0], c[1], c[2], oeuf ? 0.0070 : 0.0080, 0, v, a * fBorne(v * 40), a * (oeuf ? 2.2 : 1), teinte(Self.teintes[p.rang], Self.vert, vt))
        if !oeuf {
            E.jauge = FilmJauge(x: c[0], y: c[1] - c[2], pct: arrondi(100 * v), op: a * (1 - fDs(t, p.t1 - 0.35, p.t1 - 0.05)), vert: vt)
        }
    }

    private func arrondi(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }

    // MARK: Les plans dessinés : anneaux, horizon, soleil

    private func dessine(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        let av = avant(p), ap = apres(p), T0 = p.t0, T1 = p.t1
        chiffres(p, t, &E)
        if p.v == "geste" { compte(p, t, &E) }
        if t < T0 - 0.62 || t > T1 + 1.3 { return }
        // Deux plans dessinés qui se suivent sont un seul mouvement : c'est
        // celui du moment qui s'en charge.
        if let av, av.film == nil, t < T0 - 0.5 { return }
        if let ap, ap.film == nil, t >= T1 - 0.5 { return }
        if p.estFin, reste, av != nil { resteEtFin(p, t, &E); return }
        let r = p.rang, hz = Self.plongee[p.v] ?? 1
        let court = av?.v == "coureuse", apresFilm = av?.film != nil

        // La plongée : z = 0, les anneaux de face ; z = 1, l'horizon.
        let zav = court ? 1 : (av != nil && !apresFilm ? (Self.plongee[av!.v] ?? 1) : hz)
        let fen: (Double, Double) = p.v == "anneaux" ? (-0.45, 0.75) : (court ? (0.05, 1.25) : (Self.deFace.contains(p.v) ? (-0.15, 1.0) : (-0.1, 1.05)))
        let z = fMel(zav, hz, fDs(t, T0 + fen.0, T0 + fen.1))
        let app = apresFilm ? fDs(t, T0 - 0.1, T0 + 0.55) : 1
        var dis = 1.0
        if let ap, ap.film != nil {
            switch ap.v {
            case "goutte": dis = 1 - fDs(t, T1 - 0.1, T1 + 0.02)
            case "coureuse": dis = 1 - fDs(t, T1 - 0.65, T1 - 0.20)
            default: dis = 1 - fDs(t, T1 - 0.10, T1 + 0.12)
            }
        }
        let I = app * dis
        E.nuit = max(E.nuit, apresFilm ? 0 : 1)
        let aube = p.v == "aube", deb = t - T0, e = aube ? fOut(deb / 1.6) : 1
        var yf = Self.horizonY
        if p.estFin {
            yf = fMel(Self.horizonY - (apresFilm && !court ? 0.16 : 0), Self.horizonY + 0.02, fOut((t - T0 + 0.1) / 1.6))
        } else if aube {
            yf = fMel(-0.34, Self.horizonY, e)
        } else if p.v == "saisons" {
            yf = fMel(Self.horizonY, Self.saisonsY, fDs(t, T0 - 0.2, T0 + 0.9))
        }
        let yh = court ? fMel(Self.solY, yf, fDs(t, T0 - 0.1, T0 + 1.3)) : yf
        let suite = p.estFin && av.map { Self.deFace.contains($0.v) } ?? false

        // L'anneau principal
        let chap = p.s[0].scene.apport != nil ? r : (suite ? av!.rang : 0)
        let prec = p.v == "zoom" && av != nil && (Self.deFace.contains(av!.v) || apresFilm)
        func recul(_ q: FilmPlan) -> Double { 1 + 0.026 * max(0, t - q.t0 - 0.4) }
        var avance = 1.0
        if p.v == "anneaux" {
            avance = recul(p)
        } else if p.v == "zoom" {
            let base = prec ? 1.02 : 1 + 0.026 * max(0, min(t, T0) - (av?.t0 ?? T0) - 0.4)
            avance = fMel(base, grandi(p, t), fDs(t, T0 - 0.05, T0 + 0.9))
        } else if p.v == "complement" || suite {
            avance = 1
        } else if Self.deFace.contains(p.v) {
            if let av, av.v == "zoom" { avance = fMel(grandi(av, t), 1, fDs(t, T0 - 0.5, T0 + 0.9)) }
        } else if let av, av.v == "zoom" {
            avance = grandi(av, t)
        } else if let av, av.v == "anneaux" {
            avance = recul(av)
        }
        let Rh = Self.rayons[chap] * avance, s = fLogm(1, Self.rayonHorizon / Rh, z), R = Rh * s
        let cy = fMel(Self.centreY + Rh, yh, z) - R, kh = fDs(z, 0.25, 0.95)
        let th = fMel(0.0110, 0.0009, fDou(z * 1.15)), pc = part(chap)

        if Self.deFace.contains(p.v) || suite {
            face(suite ? av! : p, t, &E, R: R, cy: cy, th: th, z: z, I: I)
        } else {
            anneaux(p, t, &E, chap: chap, prec: prec, avance: avance, s: s, R: R, cy: cy, th: th, z: z, kh: kh, pc: pc, I: I, dis: dis)
        }

        if kh > 0 {
            var presence = kh * I
            if aube { presence *= fMel(0.25, 1, e) }
            if p.v == "saisons" { presence *= fMel(1, 0.72, fDs(t, T0, T1)) }
            E.horizon = SIMD4(0, cy, R, presence)
            if aube {
                E.etendue = fMel(fMel(0.05, 0.55, e) + 0.05 * deb, 0.66, p.estFin ? fDs(t, T0, T1) : 0)
            } else {
                E.etendue = 0.62
            }
        }
        soleil(p, t, &E, yh: yh, deb: deb, I: I, court: court)
    }

    private func anneaux(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, chap: Int, prec: Bool, avance: Double, s: Double, R: Double,
                         cy: Double, th: Double, z: Double, kh: Double, pc: Double, I: Double, dis: Double) {
        let av = avant(p), ap = apres(p), T0 = p.t0, T1 = p.t1, zoom = p.v == "zoom", constat = p.v == "anneaux"
        var pr = flou ? 0.16 : pc
        if p.v == "aube", !p.estFin { pr = 1 } else if constat { pr = fMel(1, flou ? 0.16 : pc, fDs(t, T0 + 0.35, T0 + 1.55)) }
        let constatT0 = plans[1].t0
        // Sans chiffre à montrer, les anneaux cherchent : ils tournent, puis
        // rejoignent leur place quand on les quitte.
        func tour(_ i: Int) -> Double {
            guard flou, constat || zoom || av?.v == "anneaux" || av?.v == "zoom" else { return 0 }
            let depart = constatT0 + 0.5
            let q = -Self.tour * [2, -3, 4][i] * 0.9 * fDou(fSeg(t, depart, depart + 6))
            return constat || zoom ? q : fMel(q, (q / Self.tour + 0.5).rounded(.down) * Self.tour, z)
        }
        let ne = zoom && prec ? fDs(t, T0 - 0.1, T0 + 0.6) : 1
        let versOrange = max(kh, constat ? 1 - fDs(t, T0 + 0.4, T0 + 1.3) : 0)
        let valeur = pr * (zoom && prec ? fOut((t - T0 - 0.1) / 0.9) : 1)
        anneau(&E, 0, cy, R, th, pr * Double.pi * z + tour(chap), valeur, (1 - 0.75 * kh) * I * ne, (1 - kh) * I * ne, teinte(Self.teintes[chap], Self.orange, versOrange))

        if constat || (zoom && !prec) || av?.v == "anneaux" {
            for i in 0..<3 where i != chap && (i < nombreAnneaux || flou) {
                var q = 1.0
                if zoom { q = 1 - fDs(t, T0 - 0.05, T0 + 0.5) } else if !constat { q = 1 - fDs(t, T0 - 0.5, T0 + 0.1) }
                let k = fBorne((t - constatT0 - 0.6) / 0.5) * (1 - fDs(z, 0.05, 0.5)) * q * I
                let v = flou ? 0.16 : part(i) * fOut((t - constatT0 - 0.65 - Double(i) * 0.16) / 1.3)
                if k > 0.002 { anneau(&E, 0, cy, Self.rayons[i] * avance * s, th, tour(i), v, k * fBorne(v * 40), k, Self.teintes[i]) }
            }
        }
        if prec, let av, av.rang != p.rang, Self.deFace.contains(av.v) || (av.film?.j != nil && t >= T0) {
            // L'apport d'avant recule et s'efface.
            let cp = Self.deFace.contains(av.v), g = cp ? fDs(t, T0 - 0.1, T0 + 0.6) : fDs(t, T0, T0 + 0.7)
            let q = cp ? [0, Self.centreY] : foyer(av, t)
            var d = av.v == "cadence" ? part(av.rang) : 0
            if let niveau = av.v == "complement" ? av.s[0].scene.de : av.s[av.s.count - 1].scene.a { d = niveau / 100 }
            let atteint: Double = av.v == "geste" && d >= 0.95 ? 1 - g : 0
            let Rp = fMel(cp ? Self.rayons[av.rang] : Self.rayonJauge, Self.rayons[av.rang] * 1.16, g)
            let x = fMel(q[0], 0, g), y = fMel(q[1], Self.centreY, g), e = fMel(cp ? 0.0110 : 0.0080, 0.0110, g)
            let reprise: Double = ap != nil && ap?.film == nil ? 1 - fDs(t, T1 - 0.95, T1 - 0.5) : 1   // le plan suivant n'a pas cet anneau
            let o = (1 - 0.82 * g) * dis * reprise
            anneau(&E, x, y, Rp, e, 0, fMel(d, part(av.rang), g), o, o, teinte(Self.teintes[av.rang], Self.vert, atteint))
            if av.v == "complement" { anneau(&E, x, y, Rp, e, -d * Self.tour, 0.9999 - d, 0.62 * (1 - g) * dis, 0, Self.plein) }
        }
        if zoom, !flou {
            let k = fSeg(t, T0 + 0.55, T1 + (ap?.film != nil ? 0.1 : -0.5))
            let eclat = 0.85 * fDs(k, 0, 0.15) * (1 - fDs(k, 0.86, 1)) * I
            comete(&E, 0, cy, R, 0.009, fMel(pc + 0.08, 0.995, fMel(k, fDou(k), 0.6)), eclat, FilmTeinte(2.2, 1.35, 0.65))
        }
    }

    private func soleil(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, yh: Double, deb: Double, I: Double, court: Bool) {
        let av = avant(p), ap = apres(p), T0 = p.t0, T1 = p.t1
        if p.estFin {
            let lv = 0.72 * fOut((t - T0 - 0.1) / 1.8) + 0.28 * fSeg(t, T0, T1)
            E.soleil = SIMD4(0, yh + fMel(-0.05, 0.135, lv), 0.0235 + 0.014 * lv, I * fDs(t, T0 - 0.05, T0 + 0.5))
        } else if p.v == "aube" {
            let q = ap != nil ? 1 - fDs(t, T1 - 0.5, T1 - 0.1) : 1
            E.soleil = SIMD4(0, yh + fMel(-0.06, 0.010, fOut(deb / 1.5)) + 0.016 * deb, 0.0235, q)
        } else if p.v == "horizon" {
            E.soleil = seLeve(p, t, yh: yh, I: I)
        } else if p.v == "soleil" {
            let l = fDs(t, T0 - 0.1, T0 + 1.5)
            E.soleil = SIMD4(0, yh + fMel(-0.02, 0.20, l) + 0.012 * (t - T0), fMel(0.0235, 0.046, l), I * fDs(t, T0 - 0.1, T0 + 0.5))
        } else if p.v == "saisons" {
            saisons(p, t, &E, yh: yh, I: I)
        } else if let av, av.v == "aube", t < T0 {
            let q = t - av.t0
            E.soleil = SIMD4(0, Self.horizonY + fMel(-0.06, 0.010, fOut(q / 1.5)) + 0.016 * q, 0.0235, 1 - fDs(t, T0 - 0.5, T0 - 0.1))
        }

        // Le soleil d'avant rejoint le nouveau, ou s'efface.
        let cherche = flou && av?.v == "zoom" && p.v != "zoom"
        var vient: [Double]?
        var force: Double = cherche ? 0.8 : 1
        // L'horizon qui remplace un clip est suivi de plans qui n'ont pas de
        // soleil : le sien s'efface au lieu de disparaître d'un coup.
        var couche = false
        if let av, av.v == "soleil" {
            vient = midi(av, t)
        } else if court {
            vient = [0.055, Self.solY + 0.085, 0.0317]
        } else if cherche {
            vient = [0, Self.centreY, 0.034]
        } else if let av, av.v == "horizon", av.secours, p.v != "horizon", p.v != "saisons" {
            let s = seLeve(av, t, yh: Self.horizonY, I: 1)
            vient = [s.x, s.y, s.z]
            force = s.w
            couche = true
        }
        if let vient {
            let g = fDs(t, T0 - 0.5 + (court ? 0.4 : 0), T0 + 0.6)
            let reste = couche ? 1 - fDs(t, T0 - 0.45, T0 + 0.15) : 1 - g
            let w = force * reste * (court ? fDs(t, T0 - 0.56, T0 - 0.46) : I)
            let a = E.soleil
            if a.w > 0, (Self.plongee[p.v] ?? 0) > 0 {
                E.soleil = SIMD4(fMel(vient[0], a.x, g), fMel(vient[1], a.y, g), fMel(vient[2], a.z, g), max(a.w, w))
            } else {
                E.soleil = SIMD4(vient[0], vient[1], vient[2], w)
            }
        }
        if flou, p.v == "zoom" {
            E.soleil = SIMD4(0, Self.centreY, 0.034, 0.8 * fDs(t, T0 + 0.4, T0 + 1.1) * (ap?.film != nil ? 1 - fDs(t, T1 - 0.5, T1 - 0.1) : 1))
        }
    }

    /// Le soleil de l'horizon : il se lève, puis redescend à la seconde phrase.
    private func seLeve(_ p: FilmPlan, _ t: Double, yh: Double, I: Double) -> SIMD4<Double> {
        let T0 = p.t0, T2 = p.s.count > 1 ? p.s[1].t : p.t1
        let y = fMel(fMel(-0.05, 0.062, fDs(t, T0 + 0.95, T0 + 2.15)), -0.03, fDs(t, T2 + 0.1, T2 + 1.5))
        let presence = fDs(t, T0 + 0.8, T0 + 1.4) * fMel(1, 0.55, fDs(t, T2 + 0.4, T2 + 1.5)) * I
        return SIMD4<Double>(0, yh + y, 0.0235, presence)
    }

    /// La course du soleil au-dessus de Paris, de juin à décembre.
    private func saisons(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, yh: Double, I: Double) {
        let T0 = p.t0, T1 = p.t1, d = T1 - T0, a = T0 + 0.15, b = T0 + 0.74 * d
        let s = Self.ciel(declinaison: Self.declinaison(t, a, b), angleHoraire: fMel(-62, 26, fSeg(t, T0 - 0.15, T0 + 0.98 * d)))
        let av = avant(p), suit = av?.v == "horizon", k = fDs(t, T0 - 0.5, T0 + 0.35)
        // l'horizon n'a dit qu'une phrase : son soleil est resté haut
        let haut = suit && av?.s.count == 1
        let avantY: Double = suit ? yh + (haut ? 0.062 : -0.03) : yh + s.y
        let avantOp: Double = haut ? 1 : (suit ? 0.55 : 0)
        let present = fMel(avantOp, 1, k) * fMel(1, 0.8, fSeg(t, T0 + 0.2 * d, T0 + 0.8 * d)) * I
        E.soleil = SIMD4(fMel(suit ? 0 : s.x, s.x, k), fMel(avantY, yh + s.y, k), 0.0235, present)
        let arrivees = Self.mois.map { mois -> Double in
            if mois.declinaison == 23.4 { return T0 + 0.25 }
            var x = a, y = b
            for _ in 0..<24 {
                let m = (x + y) / 2
                if Self.declinaison(m, a, b) > mois.declinaison { x = m } else { y = m }
            }
            return x
        }
        E.mois = arrivees.enumerated().map { i, m in
            var o = fDs(t, m - 0.05, m + 0.35)
            if i + 1 < arrivees.count { o *= fMel(1, 0.38, fDs(t, arrivees[i + 1] - 0.1, arrivees[i + 1] + 0.4)) }
            return o * (1 - fDs(t, T1 - 0.55, T1 - 0.1))
        }
    }

    /// Les chiffres sous les anneaux, puis celui de l'apport regardé, au centre.
    private func chiffres(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        guard !flou, p.v == "anneaux" || p.v == "zoom" else { return }
        let T0 = p.t0, T1 = p.t1, av = avant(p), ap = apres(p), zoom = p.v == "zoom"
        let second = zoom && av?.v != "anneaux"
        if zoom ? (t < T0 - 0.1 || t > T1 + 0.3) : (t < T0 || (ap?.v == "zoom" && t >= (ap?.t0 ?? 0) - 0.1)) { return }
        let q = zoom || ap?.v != "zoom" ? 1 - fDs(t, T1 - 0.15, T1 + 0.2) : 1
        let z = zoom ? fDs(t, T0 - 0.05, T0 + 0.75) : 0
        if second {
            E.centre = FilmCentre(rang: p.rang, pct: arrondi(100 * part(p.rang) * fOut((t - T0 - 0.1) / 0.9)), op: fDs(t, T0 + 0.05, T0 + 0.45) * q)
            return
        }
        let constatT0 = plans[1].t0
        E.colonnes = pct.enumerated().map { i, valeur in
            let e0 = constatT0 + 0.95 + Double(i) * 0.16, choisi = i == p.rang || !zoom
            return FilmColonne(i: i, pct: arrondi((valeur * 100) * fOut((t - e0) / 1.1)), op: fBorne((t - e0) / 0.2) * q * (choisi ? 1 : 1 - z),
                               monte: 1 - fOut((t - e0) / 0.7), z: zoom && i == p.rang ? z : 0)
        }
    }

    // MARK: L'anneau d'un seul apport, de face

    private func face(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, R: Double, cy: Double, th: Double, z: Double, I: Double) {
        switch p.v {
        case "geste": geste(p, t, &E, R: R, cy: cy, th: th, z: z, I: I)
        case "cadence": cadence(p, t, &E, R: R, cy: cy, th: th, z: z, I: I)
        default: complement(p, t, &E, R: R, cy: cy, th: th, z: z, I: I)
        }
    }

    /// Un geste sans clip : l'anneau de l'apport se remplit de `de` à `a`, un
    /// palier par aliment. Rend la valeur, la part de vert (besoin atteint) et
    /// l'éclat de la comète qui mène le remplissage.
    private func valeurDuGeste(_ p: FilmPlan, _ t: Double) -> (v: Double, vert: Double, eclat: Double) {
        let s = p.s[0].scene, u = t - p.t0, D = p.t1 - p.t0
        let d0 = (s.de ?? 0) / 100, d1 = (s.a ?? 0) / 100, L = s.paliers ?? []
        let a = 1.1, b = max(a + 0.6, min(D - 1.1, L.count > 1 ? 9 : 3.4))
        var v = fMel(d0, d1, fDs(u, a, b))
        if L.count > 1 {
            let m = min(d1, d0 + L[0] / 100)
            v = d0 + (m - d0) * fDs(u, a, fMel(a, b, 0.42)) + (d1 - m) * fDs(u, fMel(a, b, 0.58), b)
        }
        let vert = d1 >= 0.95 ? fBorne((v - 0.90) / 0.05) : 0
        return (v, vert, fDs(u, a - 0.1, a + 0.3) * (1 - fDs(u, b - 0.3, b + 0.2)))
    }

    private func geste(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, R: Double, cy: Double, th: Double, z: Double, I: Double) {
        let q = valeurDuGeste(p, t)
        let couleur = teinte(teinte(Self.teintes[p.rang], Self.vert, q.vert), Self.orange, z)
        anneau(&E, 0, cy, R, th, q.v * Double.pi * z, q.v, I * (1 - 0.75 * z) * fBorne(q.v * 40), I * (1 - z), couleur)
        comete(&E, 0, cy, R, th * 1.05, q.v, 1.4 * q.eclat * I * (1 - z), FilmTeinte(2.6, 2.0, 1.3))
    }

    /// Le pourcentage d'un geste sans clip, au centre de son anneau.
    private func compte(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        guard t >= p.t0, t <= p.t1 + 0.1 else { return }
        let q = valeurDuGeste(p, t)
        let op = fDs(t, p.t0 + 0.55, p.t0 + 1) * (1 - fDs(t, p.t1 - 0.45, p.t1 - 0.1))
        E.centre = FilmCentre(rang: p.rang, pct: arrondi(100 * q.v), op: op, vert: q.vert)
    }

    /// « Pourquoi c'est important », sans clip : deux lueurs opposées tournent
    /// au même pas sur l'anneau de l'apport.
    private func cadence(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, R: Double, cy: Double, th: Double, z: Double, I: Double) {
        let v = flou ? 0.16 : part(p.rang), tour = (t - p.t0) / 2.4, film = apres(p)?.film != nil
        // Les lueurs s'éteignent avant que le cercle du plan suivant s'ouvre.
        let sortie = fDs(t, p.t1 - (film ? 0.65 : 1), p.t1 - (film ? 0.2 : 0.55))
        let eclat = 0.85 * fDs(t, p.t0 + 0.8, p.t0 + 1.5) * (1 - sortie) * I * (1 - z)
        anneau(&E, 0, cy, R, th, v * Double.pi * z, v, I * (1 - 0.75 * z), I * (1 - z), teinte(Self.teintes[p.rang], Self.orange, z))
        for depart in [0, 0.5] { comete(&E, 0, cy, R, th * 0.9, tour + depart, eclat, FilmTeinte(2.2, 1.35, 0.65)) }
    }

    /// « Et pour le reste ? » : la jauge du repas revient au centre, puis se ferme.
    private func complement(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat, R: Double, cy: Double, th: Double, z: Double, I: Double) {
        let av = avant(p), film = av?.film?.j != nil
        if film, t < p.t0 { return }
        let T0 = p.t0, r = p.rang, fp = min(3.0, p.t1 - T0 - 0.95)
        let d0 = p.s[0].scene.de.map { $0 / 100 } ?? (flou ? 0.16 : part(r))
        let plein = fDs(t, T0 + 0.75, T0 + fp), a = film ? fDs(t, T0, T0 + 0.9) : 1
        let q = film ? foyer(av!, t) : [0, cy, R]
        let x = fMel(q[0], 0, a), y = fMel(q[1], cy, a), rr = film ? fLogm(q[2], R, a) : R, e = film ? fMel(0.0080, 0.0110, a) : th
        let o = film || (av != nil && av!.film == nil) ? 1 : I
        let J = o * (apres(p)?.film != nil ? 1 - fDs(t, p.t1 - 0.1, p.t1 + 0.12) : 1)
        anneau(&E, x, y, rr, e, d0 * Double.pi * z, d0, J * (1 - 0.75 * z), J * (1 - z), teinte(Self.teintes[r], Self.orange, z))
        anneau(&E, x, y, rr, e, -d0 * Self.tour, (0.9999 - d0) * plein, 0.62 * fBorne(plein * 30) * J, 0, Self.plein)
        let eclat = 1.5 * fDs(plein, 0.01, 0.08) * (1 - fDs(t, T0 + fp - 0.2, T0 + fp + 0.35)) * J
        comete(&E, x, y, rr, e * 1.05, d0 + (0.999 - d0) * plein, eclat, FilmTeinte(2.6, 2.0, 1.3))
    }

    /// « Il reste tes fibres » : les anneaux reviennent, on plonge dans le
    /// troisième, le jour se lève.
    private func resteEtFin(_ p: FilmPlan, _ t: Double, _ E: inout FilmEtat) {
        let T0 = p.t0, a = fDs(t, T0 + 0.05, T0 + 0.75), z = fDs(t, T0 + 1.4, T0 + 2.55), Rf = T0 + 2.3
        let R3 = Self.rayons[2], s = fLogm(1, Self.rayonHorizon / R3, z), cy = fMel(Self.centreY + R3, Self.horizonY + 0.02, z) - R3 * s
        let kh = fDs(z, 0.25, 0.95), th = fMel(0.0110, 0.0009, fDou(z * 1.15)), g = 1 - fDs(z, 0.05, 0.5)
        let bat = 1 + 0.35 * sin(max(0, t - T0 - 0.85) * 6) * (1 - z)
        // après un complément ou un geste, son anneau passe la main
        let av = avant(p)
        if let av, Self.deFace.contains(av.v) {
            let n = E.anneaux.count
            face(av, t, &E, R: Self.rayons[av.rang], cy: Self.centreY, th: 0.0110, z: 0, I: 1)
            for i in n..<E.anneaux.count { E.anneaux[i].eclat *= 1 - a; E.anneaux[i].piste *= 1 - a }
        }
        E.nuit = max(E.nuit, a)
        for i in 0..<2 { anneau(&E, 0, cy, Self.rayons[i] * s, th, 0, part(i), a * g, a * g, Self.teintes[i]) }
        anneau(&E, 0, cy, R3 * s, th, part(2) * Double.pi * z, part(2), a * (1 - 0.75 * kh) * bat, a * (1 - kh), teinte(Self.corail, Self.orange, kh))
        E.horizon = SIMD4(0, cy, R3 * s, kh)
        E.etendue = fMel(0.4, 0.66, fDs(t, Rf, p.t1))
        let lv = 0.72 * fOut((t - Rf + 0.1) / 1.8) + 0.28 * fSeg(t, Rf, p.t1)
        E.soleil = SIMD4(0, Self.horizonY + 0.02 + fMel(-0.05, 0.135, lv), 0.0235 + 0.014 * lv, fDs(t, Rf - 0.1, Rf + 0.5))
        let op = fDs(t, T0 + 0.5, T0 + 0.85) * (1 - fDs(z, 0.02, 0.25))
        // le chiffre du geste finit de s'effacer avant que celui-ci arrive
        if av?.v != "geste" || op > 0 { E.centre = FilmCentre(rang: 2, pct: arrondi(100 * part(2)), op: op, petit: true) }
    }

    // MARK: La caméra : un but par plan ; elle y part vite, puis glisse jusqu'au suivant

    /// Décalage après le début du plan, échelle, x, y, rotations.
    private static let trajets: [String: [[Double]]] = [
        "aube": [[-1.2, 1.34], [-0.5, 1, 0, 0.012]],
        "anneaux": [[-0.45, 1, 0, 0, 38, 0, -16], [0.4, 0.98]],
        "zoom": [[-0.05, 1.04, 0, 0, -8, 16, 0], [1.0, 1.06]],
        "zoom2": [[-0.1, 1.05, 0, 0, -8, -16, 0], [0.75, 1.02]],
        "horizon": [[0.1, 1.03, -0.012, 0.012, 0, 0, -1.3]],
        "horizon2": [[-0.1, 1.10, 0.014, -0.006, 0, 0, 1.2]],
        "saisons": [[-0.15, 1], [1.5, 1.035]],
        "soleil": [[-0.1, 1.0, 0, 0, 0, 0, 1.2], [1.2, 1.08, 0, -0.006, 0, 0, -0.6]],
        "coureuse": [[-0.6, 1], [1.5, 1.001]],
        "egg": [[-0.15, 1, 0, 0, 0, 0, -1.4], [1.7, 1.10, 0, 0.012, 0, 0, 0.8]],
        "complement": [[0.35, 1, 0, 0, 24, 0, 14], [1.7, 1.07]],
        "cadence": [[0.35, 1, 0, 0, 22, 0, -12], [1.8, 1.06]],
        "geste": [[0.10, 1.02, 0, 0, 10, -12, 0], [1.3, 1.06]],
        "goutte": [[0.1, 1, 0, -0.09]],
        "goutte2": [[-0.1, 1.13, 0, -0.05, 0, 0, -1.2]],
        "assiettes": [[-0.1, 1.12, 0, 0, 0, 0, 1.4], [0.9, 1.0]],
        "assiettes2": [[-0.1, 1.10, 0, 0.008, 0, 0, -1.0]],
        "vaisseau": [[-0.1, 1, 0, 0, 0, 0, 1.6], [0.9, 1.14, 0, 0, 0, 0, -2.2]],
        "droplet": [[-0.15, 1.12], [1.4, 1.02, 0, 0.006, 0, 0, 0.8], [3.4, 1.09, 0, 0.02, 0, 0, -0.6]],
        "plat": [[-0.15, 1.14, 0, 0, 0, 0, 1.2], [1.2, 1.02, 0, 0.006, 0, 0, -0.5], [3.2, 1.08, 0, 0.014, 0, 0, 0.5]],
        "telephone": [[-0.1, 1], [1.4, 1.06, 0, 0.006]],
        "fin": [[-0.1, 1], [1.0, 1.12, 0, 0.02]],
        "reste": [[0.05, 1, 0, 0, 18, 0, -8], [1, 1.05], [2.1, 1], [3.2, 1.10, 0, 0.02]],
    ]

    private static func camera(_ plans: [FilmPlan], reste: Bool) -> [(t: Double, vue: FilmVue)] {
        var B: [(t: Double, vue: FilmVue)] = []
        func pose(_ T: Double, _ L: [[Double]]) {
            for but in L where B.isEmpty || T + but[0] > B[B.count - 1].t {
                func v(_ i: Int) -> Double { i < but.count ? but[i] : 0 }
                B.append((T + but[0], FilmVue(s: v(1), x: v(2), y: v(3), rx: v(4), ry: v(5), rz: v(6))))
            }
        }
        for p in plans {
            var n = trajets[p.v] != nil ? p.v : "plat"
            if p.estFin { n = reste ? "reste" : "fin" } else if p.v == "zoom", p.rang > 0 { n = "zoom2" } else if p.v == "transit" { n = "vaisseau" }
            pose(p.t0, trajets[n] ?? [])
            if p.s.count > 1, let suite = trajets[n + "2"] { pose(p.s[1].t, suite) }
        }
        return B
    }

    private static func elan(_ x: Double, _ d: Double) -> Double {
        if x <= 0 { return 0 }
        let f = fDou(pow(min(1, x / 1.15), 0.82)), e = 0.3 / d, u = fBorne(x / (d + 0.5))
        let g: Double
        if u < e { g = u * u / (2 * e) } else if u > 1 - e { g = 1 - e - (1 - u) * (1 - u) / (2 * e) } else { g = u - e / 2 }
        return 0.70 * f + 0.30 * g / (1 - e)
    }

    private func vueCamera(_ t: Double) -> FilmVue {
        var p = buts[0].vue
        for i in 1..<max(1, buts.count) {
            guard t > buts[i].t else { break }
            let suivant = i + 1 < buts.count ? buts[i + 1].t : duree + 1
            let g = Self.elan(t - buts[i].t, suivant - buts[i].t), a = buts[i - 1].vue, b = buts[i].vue
            p.s += (b.s - a.s) * g
            p.x += (b.x - a.x) * g
            p.y += (b.y - a.y) * g
            p.rx += (b.rx - a.rx) * g
            p.ry += (b.ry - a.ry) * g
            p.rz += (b.rz - a.rz) * g
        }
        return p
    }
}

// MARK: - Le cadre : ce que la caméra fait à l'image

/// L'échelle des clips et l'homographie du plan des anneaux (3 × 3, en lignes,
/// y vers le haut, en largeurs d'écran). `echelle` s'élargit quand un clip
/// remplit l'écran : la caméra ne découvre jamais un bord nu.
struct FilmCadre {
    let echelle: Double
    let m: [Double]
    let vue: FilmVue

    /// `decale` : de combien l'image monte en plus (en largeurs d'écran), sans
    /// que la caméra s'élargisse. Réservé aux écrans qui coupent le film.
    init(_ etat: FilmEtat, decale: Double = 0) {
        let deg = Double.pi / 180, v = etat.vue
        let plein = fBorne(4 * (etat.clips.map(\.op).max() ?? 0))
        let marge = 2 * abs(v.x) + 2 * abs(v.y) / FilmMoteur.hautSurLarge + FilmMoteur.hautSurLarge * abs(sin(v.rz * deg)) + 0.004
        let k = v.s * (1 + plein * marge), D = 2600.0 / 1080.0
        let cx = cos(v.rx * deg), sx = sin(v.rx * deg), cy = cos(v.ry * deg), sy = sin(v.ry * deg), cz = cos(v.rz * deg), sz = sin(v.rz * deg)
        let r21 = cx * sz + sx * sy * cz, r22 = cx * cz - sx * sy * sz
        let r31 = sx * sz - cx * sy * cz, r32 = sx * cz + cx * sy * sz
        echelle = k
        var vue = v
        vue.y += decale
        self.vue = vue
        m = [k * cy * cz, k * cy * sz, v.x, -k * r21, k * r22, vue.y, -k * r31 / D, k * r32 / D, 1]
    }

    /// L'inverse : de l'écran vers le plan des anneaux (ce que lit le shader).
    var inverse: [Double] {
        let a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5], g = m[6], h = m[7], i = m[8]
        let A = e * i - f * h, B = f * g - d * i, C = d * h - e * g, D = a * A + b * B + c * C
        return [A, c * h - b * i, b * f - c * e, B, a * i - c * g, c * d - a * f, C, b * g - a * h, a * e - b * d].map { $0 / D }
    }
}
