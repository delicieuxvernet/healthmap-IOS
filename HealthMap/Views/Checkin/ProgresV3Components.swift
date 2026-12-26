import SwiftUI

// MARK: - Progrès : les tracés d'un symptôme et les mouvements d'apports
//
// La fiche d'un symptôme (`ProgresSymptomeDetail`) se dessine en courbe
// (énergie : le symptôme et l'apport qui lui est relié) ou en barres par
// semaine (ongles : les jours qui vont mieux). Les calculs vivent dans
// `ProgresReponses` et `SuiviEngineV4` : ici, on ne fait que dessiner.

// MARK: - Outils

enum ProgresDates {
    /// « 17 sept. » — le formatter est coûteux, les cartes se redessinent souvent.
    private static let formatJour: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        // Suit le téléphone en voyage, même si l'app reste ouverte.
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "d MMM"
        return f
    }()

    static func jourCourt(_ date: Date) -> String {
        formatJour.string(from: date)
    }
}

/// Les teintes d'un sujet suivi : le trait (icône, puce), la courbe (ligne,
/// point du jour, barres du check-in, tiret de « Cette semaine ») et la
/// version foncée pour le texte posé sur le verre.
enum ProgresTeintes {
    struct Paire {
        let trait: Color
        let courbe: Color
        let texte: Color
    }

    /// L'énergie garde le jaune de la maquette — l'icône en #D7A10C, la courbe
    /// et ses barres en #E6B731 ; tout autre symptôme, le rose.
    static func symptome(_ trend: SymptomTrend) -> Paire {
        if trend.noun == "ton énergie" {
            return Paire(trait: Color.teinteGlucidesTrait, courbe: Color.teinteGlucides,
                         texte: Color.teinteGlucidesTexte)
        }
        return Paire(trait: Color.teinteSymptomes, courbe: Color.teinteSymptomes,
                     texte: Color.teinteSymptomesTexte)
    }
}

// MARK: - La courbe d'un symptôme, et celle de l'apport qui lui est relié

/// La seconde courbe d'une carte « courbe » : l'apport que le bilan relie au
/// symptôme (`SymptomeV2.causes`), tel que les repas notés l'ont apporté jour
/// après jour (`SuiviEngineV4.microDailySeries`).
struct ProgresCourbeApport {
    /// Une valeur par jour de l'axe, du plus ancien à aujourd'hui : la part du
    /// besoin couverte par les repas notés ce jour-là (0-100). `nil` = aucun
    /// repas noté ce jour-là, ou un jour hors de la quinzaine chargée.
    let valeurs: [Double?]
    let teinte: Color
    /// « ton fer », « tes fibres » : ce que VoiceOver annonce.
    let nom: String
}

/// Le haut du graphe est TOUJOURS le mieux, quel que soit le sens du symptôme :
/// une courbe qui monte est une bonne nouvelle, on n'a pas à réfléchir. Le
/// niveau est un cumul de ressentis, pas une mesure : aucun axe chiffré.
///
/// La courbe partage son axe avec les barres du check-in posées dessous : un
/// cran par jour, aujourd'hui tout à droite. Un suivi plus jeune que l'axe
/// commence donc en cours de route, là où il a vraiment commencé.
///
/// Derrière elle, comme sur la maquette, la courbe de l'apport relié : un
/// trait plus fin, le voile coloré dessous, qui part 0,15 s après. Elle dit
/// le SENS, pas un niveau : comme la courbe du symptôme, elle part du milieu
/// et monte quand les repas en apportent plus qu'au début de l'axe. Une
/// hauteur proportionnelle à la couverture des repas poserait, à côté du
/// « 58 % » du registre, un second chiffre pour le même apport (« 55 → 11 % »,
/// retour d'Arthur du 1er octobre 2026).
struct ProgresCourbeSymptome: View {
    /// L'axe le plus long : quatre semaines.
    static let fenetre = 28
    /// L'axe le plus court : une semaine, même au premier jour.
    static let axeMinimum = 7
    static let hauteur: CGFloat = 104

    /// Ordonnées de la maquette : ligne de base, palier bas, palier haut.
    private static let base: CGFloat = 100
    private static let bas: CGFloat = 96
    private static let haut: CGFloat = 12
    /// Les barres du check-in font 6 pt : la courbe se cale sur leur milieu.
    private static let retrait: CGFloat = 3
    /// Écart au départ (en points de niveau) qui touche le bord du graphe : en
    /// dessous, quatre réponses « mieux » suffisent à atteindre le palier haut.
    private static let amplitudeMinimale: Double = 12
    /// Même idée pour l'apport, en points de besoin couvert (moyenne sur sept
    /// jours) : il faut 25 points de mieux pour toucher le haut.
    private static let amplitudeMinimaleApport: Double = 25

    let jours: [SuiviEngineV4.PointJour]
    /// Nombre de jours de l'axe (au moins `jours.count`).
    let axe: Int
    /// Vrai quand « mieux » fait MONTER le niveau du moteur (énergie…) ; faux
    /// quand il le fait descendre (un problème qui recule) : on retourne l'axe.
    let mieuxVersLeHaut: Bool
    let libelleHaut: String
    let libelleBas: String
    let teinte: Color
    /// L'apport relié ; `nil` = pas de seconde courbe.
    let apport: ProgresCourbeApport?
    /// Les lignes se dessinent quand `trace` passe à vrai.
    let trace: Bool
    /// Gratuit : les lignes sont floutées, seules les positions du jour
    /// restent nettes.
    let gatee: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animer: Bool { trace && !reduceMotion }

    /// La courbe de l'apport, lissée comme sur la maquette : chaque jour, la
    /// moyenne des jours NOTÉS parmi les sept derniers. `nil` tant qu'aucun
    /// jour n'est noté dans la fenêtre : la courbe s'interrompt, elle ne
    /// devine rien.
    static func moyenneGlissante(_ valeurs: [Double?], fenetre: Int = 7) -> [Double?] {
        valeurs.indices.map { index -> Double? in
            let debut = max(0, index - (fenetre - 1))
            let notees = valeurs[debut...index].compactMap { $0 }
            guard !notees.isEmpty else { return nil }
            return notees.reduce(0, +) / Double(notees.count)
        }
    }

    /// 0 = palier bas, 1 = palier haut, 0,5 = « pareil ».
    private var hauteurs: [Double] {
        guard let depart = jours.first?.niveau else { return [] }
        let ecarts = jours.map { Double($0.niveau - depart) * (mieuxVersLeHaut ? 1 : -1) }
        let amplitude = max(Self.amplitudeMinimale, ecarts.map { abs($0) }.max() ?? 0)
        return ecarts.map { 0.5 + $0 / (2 * amplitude) }
    }

    /// Abscisse du rang `rang` sur un axe de `creneaux` jours.
    private static func abscisse(_ rang: Int, creneaux: Int, largeur: CGFloat) -> CGFloat {
        let pas = max(0, largeur - 2 * retrait) / CGFloat(max(1, creneaux - 1))
        return retrait + pas * CGFloat(rang)
    }

    private func points(largeur: CGFloat) -> [CGPoint] {
        let valeurs = hauteurs
        let creneaux = max(axe, valeurs.count, 2)
        let premier = creneaux - valeurs.count
        return valeurs.enumerated().map { index, hauteur in
            CGPoint(x: Self.abscisse(premier + index, creneaux: creneaux, largeur: largeur),
                    y: Self.bas - (Self.bas - Self.haut) * CGFloat(min(1, max(0, hauteur))))
        }
    }

    /// Les morceaux de la courbe de l'apport (sept jours sans repas la
    /// coupent), et son dernier point quand elle atteint aujourd'hui. Le
    /// premier jour noté se pose au milieu ; les suivants au-dessus ou
    /// au-dessous, selon ce que les repas ont apporté de plus ou de moins.
    private func traceApport(largeur: CGFloat) -> (segments: [[CGPoint]], fin: CGPoint?) {
        guard let relie = apport else { return ([], nil) }
        let valeurs = Self.moyenneGlissante(relie.valeurs)
        guard let depart = valeurs.compactMap({ $0 }).first else { return ([], nil) }
        let ecartMax = valeurs.compactMap { $0 }.map { abs($0 - depart) }.max() ?? 0
        let amplitude = max(Self.amplitudeMinimaleApport, ecartMax)
        let creneaux = max(axe, valeurs.count, 2)
        let premier = creneaux - valeurs.count
        var segments: [[CGPoint]] = []
        var courant: [CGPoint] = []
        for (index, valeur) in valeurs.enumerated() {
            guard let valeur else {
                if !courant.isEmpty { segments.append(courant) }
                courant = []
                continue
            }
            let hauteur = CGFloat(min(1, max(0, 0.5 + (valeur - depart) / (2 * amplitude))))
            courant.append(CGPoint(x: Self.abscisse(premier + index, creneaux: creneaux, largeur: largeur),
                                   y: Self.bas - (Self.bas - Self.haut) * hauteur))
        }
        // Le dernier morceau touche aujourd'hui : son bout porte la pastille.
        let fin: CGPoint? = courant.count >= 2 ? courant.last : nil
        if !courant.isEmpty { segments.append(courant) }
        return (segments.filter { $0.count >= 2 }, fin)
    }

    var body: some View {
        GeometryReader { geo in
            let sommets = points(largeur: geo.size.width)
            let apportTrace = traceApport(largeur: geo.size.width)
            ZStack {
                lignes(sommets, apport: apportTrace.segments, largeur: geo.size.width)
                    .blur(radius: gatee ? 8 : 0)
                    .opacity(gatee ? 0.5 : 1)

                // Aujourd'hui, pour l'apport : un point plus petit, cerné de
                // blanc, posé sous celui du symptôme.
                if let fin = apportTrace.fin, let couleur = apport?.teinte {
                    pastille(couleur, diametre: 9, lisere: 2, retard: 1.3)
                        .position(fin)
                }

                // Aujourd'hui, pour le symptôme : un point plein, cerné de blanc.
                if let dernier = sommets.last {
                    pastille(teinte, diametre: 12, lisere: 2.5, retard: sommets.count > 1 ? 1.3 : 0)
                        .position(dernier)
                }
            }
        }
        .frame(height: Self.hauteur)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(libelleVocal)
    }

    private var libelleVocal: String {
        if gatee { return "Courbe du symptôme, réservée à Kiwio Premium" }
        let symptome = "Courbe du symptôme, de \(libelleBas) en bas à \(libelleHaut) en haut"
        guard apportTraceable, let nom = apport?.nom else { return symptome }
        return symptome + ", avec celle de \(nom) d'après tes repas notés"
    }

    /// La courbe de l'apport a-t-elle au moins un morceau (deux jours de suite)
    /// à tracer ? Sans repas noté, VoiceOver ne l'annonce pas.
    private var apportTraceable: Bool {
        guard let relie = apport else { return false }
        let valeurs = Self.moyenneGlissante(relie.valeurs)
        return valeurs.indices.dropFirst().contains { valeurs[$0] != nil && valeurs[$0 - 1] != nil }
    }

    /// Un point du jour : il apparaît quand les lignes ont fini de se tracer
    /// (« opacity .4s ease 1.3s » de la maquette) ; tout de suite quand il n'y
    /// a pas de ligne.
    private func pastille(_ couleur: Color, diametre: CGFloat, lisere: CGFloat, retard: Double) -> some View {
        Circle()
            .fill(couleur)
            .frame(width: diametre, height: diametre)
            .overlay(Circle().stroke(Color.white, lineWidth: lisere))
            .opacity(trace ? 1 : 0)
            .animation(animer ? Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4).delay(retard) : nil,
                       value: trace)
    }

    @ViewBuilder
    private func lignes(_ sommets: [CGPoint], apport segments: [[CGPoint]], largeur: CGFloat) -> some View {
        ZStack {
            Path { chemin in
                chemin.move(to: CGPoint(x: 0, y: Self.base))
                chemin.addLine(to: CGPoint(x: largeur, y: Self.base))
            }
            .stroke(Color.dsSecondaire.opacity(0.15), lineWidth: 1)

            // L'apport d'abord : sa courbe passe sous celle du symptôme.
            if let couleur = apport?.teinte {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    morceauApport(segment, couleur: couleur)
                }
            }

            if sommets.count >= 2 {
                SuiviCurveMath.smoothPath(sommets)
                    .trim(from: 0, to: trace ? 1 : 0)
                    .stroke(teinte, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .animation(animer ? Animation.timingCurve(0.4, 0, 0.2, 1, duration: 1.4) : nil, value: trace)
            }
        }
    }

    /// Un morceau de la courbe de l'apport : le voile à 9 % dessous, puis le
    /// trait de 2 à 75 %, qui part 0,15 s après celui du symptôme.
    private func morceauApport(_ segment: [CGPoint], couleur: Color) -> some View {
        let ligne = SuiviCurveMath.smoothPath(segment)
        return ZStack {
            Path { chemin in
                chemin.addPath(ligne)
                chemin.addLine(to: CGPoint(x: segment[segment.count - 1].x, y: Self.base))
                chemin.addLine(to: CGPoint(x: segment[0].x, y: Self.base))
                chemin.closeSubpath()
            }
            .fill(couleur.opacity(0.09))
            .opacity(trace ? 1 : 0)
            // « ease » CSS de la maquette : opacity .8s ease .5s.
            .animation(animer ? Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.8).delay(0.5) : nil,
                       value: trace)

            ligne
                .trim(from: 0, to: trace ? 1 : 0)
                .stroke(couleur.opacity(0.75), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .animation(animer ? Animation.timingCurve(0.4, 0, 0.2, 1, duration: 1.4).delay(0.15) : nil,
                           value: trace)
        }
    }
}

// MARK: - Les semaines d'un symptôme : quatre barres, une par semaine

/// Une semaine GLISSANTE de réponses au check-in (sept jours ; la dernière
/// finit aujourd'hui).
struct ProgresSemaineReponses: Identifiable, Equatable {
    /// 0 = la plus ancienne.
    let id: Int
    /// Premier jour de la semaine.
    let debut: Date
    /// Jours où le symptôme a reçu une réponse.
    let repondus: Int
    /// Jours répondus « mieux ».
    let mieux: Int
}

/// Une barre par semaine : sa hauteur compte les jours répondus « mieux »
/// (11 pt par jour, comme la maquette), les semaines passées s'éclaircissent
/// vers la gauche, la semaine en cours est pleine et porte un point. Une
/// semaine sans réponse n'est qu'un trait gris : jamais un zéro qu'on n'a pas
/// mesuré.
///
/// Le haut reste le mieux, comme sur la courbe : des barres qui montent sont
/// une bonne nouvelle. (Le « jours cassants » de la maquette est une mesure
/// absolue ; le check-in demande « mieux qu'avant ? » : on compte donc ce
/// qu'il mesure.)
struct ProgresBarresSemaines: View {
    let semaines: [ProgresSemaineReponses]
    let teinte: Color
    /// Les barres montent quand `trace` passe à vrai.
    let trace: Bool
    /// Gratuit : les semaines passées sont floutées, la semaine en cours reste
    /// nette.
    let gatee: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// La zone des barres : 80 pt, sept jours × 11 y tiennent.
    private static let hauteurBarres: CGFloat = 80
    private static let parJour: CGFloat = 11
    /// Hauteur d'une barre avant le tracé, ou sans jour « mieux ».
    private static let plancher: CGFloat = 4

    private func derniere(_ semaine: ProgresSemaineReponses) -> Bool {
        semaine.id == semaines.last?.id
    }

    private func hauteur(_ semaine: ProgresSemaineReponses) -> CGFloat {
        guard trace, semaine.repondus > 0 else { return Self.plancher }
        return max(Self.plancher, CGFloat(semaine.mieux) * Self.parJour)
    }

    /// Opacité 0,22 + 0,12 par semaine, la dernière pleine.
    private func couleur(_ semaine: ProgresSemaineReponses) -> Color {
        guard semaine.repondus > 0 else { return Color.dsTrait }
        if derniere(semaine) { return teinte }
        return teinte.opacity(0.22 + Double(semaine.id) * 0.12)
    }

    private func montee(_ semaine: ProgresSemaineReponses) -> Animation? {
        guard trace, !reduceMotion else { return nil }
        return Animation.timingCurve(0.3, 1.25, 0.5, 1, duration: 0.9).delay(0.2 + Double(semaine.id) * 0.1)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(semaines) { semaine in
                    barre(semaine)
                }
            }
            .frame(height: Self.hauteurBarres, alignment: .bottom)

            HStack(alignment: .firstTextBaseline) {
                Text(semaines.first.map { "Sem. du " + ProgresDates.jourCourt($0.debut) } ?? "")
                Spacer(minLength: 8)
                Text("Cette sem.")
            }
            .font(.system(.caption, design: .default))
            .foregroundStyle(Color.dsSecondaire)
            .padding(.top, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(libelleVocal)
    }

    private func barre(_ semaine: ProgresSemaineReponses) -> some View {
        let voilee = gatee && !derniere(semaine)
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(couleur(semaine))
            .frame(maxWidth: .infinity)
            .frame(height: hauteur(semaine))
            .overlay(alignment: .top) {
                // Cette semaine : un point blanc cerné de la teinte, 5 pt
                // au-dessus de la barre, qui monte avec elle.
                if derniere(semaine) && semaine.repondus > 0 {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(teinte, lineWidth: 2.5))
                        .offset(y: -16)
                }
            }
            .animation(montee(semaine), value: trace)
            .blur(radius: voilee ? 9 : 0)
            .opacity(voilee ? 0.5 : 1)
    }

    private var libelleVocal: String {
        if gatee { return "Tes réponses semaine par semaine, réservées à Kiwio Premium" }
        let detail = semaines.map { semaine -> String in
            guard semaine.repondus > 0 else { return "pas de réponse" }
            return "\(semaine.mieux) jour\(semaine.mieux > 1 ? "s" : "") mieux"
        }
        return "Tes réponses semaine par semaine, de la plus ancienne à cette semaine : "
            + detail.joined(separator: ", ")
    }
}

// MARK: - Les réponses au check-in, jour par jour

/// Un jour de l'axe. `ressenti` : 0 = mieux, 1 = pareil, 2 = moins bien ;
/// `nil` = pas de réponse ce jour-là.
struct ProgresJourCheckin: Identifiable, Equatable {
    let id: Int
    let ressenti: Int?
}

/// Une barre par jour : haute = mieux, moyenne = pareil, courte = moins bien,
/// un trait gris = pas de réponse. Aujourd'hui est cerné.
struct ProgresBarresCheckin: View {
    let jours: [ProgresJourCheckin]
    let teinte: Color
    /// Les barres montent quand `trace` passe à vrai.
    let trace: Bool
    /// Gratuit : les jours passés sont floutés, aujourd'hui reste net.
    let gatee: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let hauteurRangee: CGFloat = 22

    private func hauteur(_ jour: ProgresJourCheckin) -> CGFloat {
        guard let ressenti = jour.ressenti, trace else { return 3 }
        switch ressenti {
        case 0: return 20
        case 1: return 12
        default: return 5
        }
    }

    private func montee(_ jour: ProgresJourCheckin) -> Animation? {
        guard trace, !reduceMotion else { return nil }
        return Animation.timingCurve(0.3, 1.3, 0.5, 1, duration: 0.5).delay(0.3 + Double(jour.id) * 0.015)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            rangee(aujourdHui: false)
                .blur(radius: gatee ? 3 : 0)
                .opacity(gatee ? 0.5 : 1)
            rangee(aujourdHui: true)
        }
        .frame(height: Self.hauteurRangee, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(libelleVocal)
    }

    /// Deux couches superposées, pour que le flou des jours passés ne touche
    /// pas aujourd'hui : l'une ne montre que le dernier jour, l'autre que les
    /// précédents.
    private func rangee(aujourdHui: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(jours) { jour in
                let dernier = jour.id == jours.last?.id
                Capsule()
                    .fill(jour.ressenti == nil ? Color.dsTrait : teinte)
                    .frame(width: 6, height: hauteur(jour))
                    .background(Capsule().fill(Color.white).padding(-2).opacity(dernier ? 1 : 0))
                    .background(Capsule().fill(teinte).padding(-3.5).opacity(dernier ? 1 : 0))
                    .animation(montee(jour), value: trace)
                    .opacity(dernier == aujourdHui ? 1 : 0)
                if !dernier {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: Self.hauteurRangee, alignment: .bottom)
    }

    private var libelleVocal: String {
        let repondus = jours.filter { $0.ressenti != nil }.count
        return "Tes réponses au check-in : \(repondus) sur \(jours.count) jours"
    }
}

// MARK: - Encart : une précision sous un graphique

struct ProgresEncart: View {
    let symbole: String
    let texte: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbole)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.teinteKiwiTexte)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(texte)
                .font(.system(.footnote, design: .default).weight(.medium))
                .foregroundStyle(Color.teinteKiwiTexte)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous).fill(Color.teinteKiwi.opacity(0.10)))
    }
}

// MARK: - Depuis le premier bilan

/// Les apports qui ont vraiment bougé depuis le départ : le score figé au
/// premier bilan, celui d'aujourd'hui, et l'écart. La même mesure des deux
/// côtés. Premium seulement : en gratuit la carte n'apparaît pas.
struct ProgresDepuisLeDepart: View {
    struct Ligne: Identifiable, Equatable {
        let id: String
        let nom: String
        let avant: Int
        let apres: Int
        var ecart: Int { apres - avant }
    }

    let lignes: [Ligne]
    let onLigne: (Ligne) -> Void

    /// Les plus gros mouvements d'abord, quatre au plus ; sous l'écart
    /// minimum, c'est du bruit : on n'en parle pas.
    static func lignes(apports: [ProgresToileApport], depart: [String: Int]?) -> [Ligne] {
        guard let depart else { return [] }
        let toutes = apports.compactMap { apport -> Ligne? in
            guard let avant = depart[apport.id].map({ max(0, min(100, $0)) }),
                  abs(apport.pct - avant) >= ProgresVerdict.ecartMinimum else { return nil }
            return Ligne(id: apport.id, nom: apport.nom, avant: avant, apres: apport.pct)
        }
        let tries = toutes.sorted {
            abs($0.ecart) == abs($1.ecart) ? $0.nom < $1.nom : abs($0.ecart) > abs($1.ecart)
        }
        return Array(tries.prefix(4))
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(lignes) { ligne in
                Button {
                    HapticService.shared.tap()
                    onLigne(ligne)
                } label: {
                    rangee(ligne)
                }
                .buttonStyle(.dsPress)
                if ligne.id != lignes.last?.id { DSSeparator() }
            }
        }
        .dsCard()
    }

    private func rangee(_ ligne: Ligne) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ligne.nom)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text("De \(ligne.avant) à \(DS.pourcent(ligne.apres)) de ton besoin")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text((ligne.ecart > 0 ? "+" : "\u{2212}") + "\(abs(ligne.ecart))")
                .font(.dsValeurLigneForte)
                .foregroundStyle(ligne.ecart > 0 ? Color.dsAccent : Color.dsSecondaire)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ligne.ecart > 0 ? Color.dsAccentPale : Color.dsRemplissage, in: Capsule())
        }
        .padding(DS.paddingCarte)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ligne.nom), de \(ligne.avant) à \(ligne.apres) pour cent de ton besoin")
        .accessibilityHint("Ouvre la fiche de cet apport")
    }
}
