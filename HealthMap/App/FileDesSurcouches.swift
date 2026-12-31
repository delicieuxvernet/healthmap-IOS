import SwiftUI

// MARK: - La file des surcouches (2.2.0)
//
// Tout ce qui peut se poser par-dessus l'app sans que la personne vienne de le
// toucher passe par ici : récap du bilan, invitation aux notifications, brief,
// tutoriel, gratification, offres, bandeaux. Une seule à la fois.
//
// Avant, chacun décidait seul de son moment, avec des attentes écrites à la
// main (0,45 s, 0,9 s, 1,2 s) et une liste de conditions recopiée. Deux bugs en
// sont sortis chez de vraies personnes : un écran flou qu'on ne pouvait plus
// quitter, et le voile du tutoriel posé sur une photo en cours.
//
// Les règles, tenues par `OrdreDesSurcouches` (pur, testé) :
//   1. ce qui est à l'écran peut TOUJOURS y être : si le contexte change (une
//      photo commence, un autre onglet), la surcouche se retire et reprend sa
//      place dans la file ; elle n'est ni perdue, ni bloquée derrière ;
//   2. une surcouche n'en couvre jamais une autre ;
//   3. un bandeau (une simple proposition) cède sa place à tout le reste ;
//   4. à écran libre, la plus prioritaire passe.
// Aucune attente : la file n'avance que sur des événements (une feuille s'est
// refermée, l'onglet a changé, une saisie est finie).

/// De la plus prioritaire à la moins prioritaire.
enum Surcouche: Int, CaseIterable, Hashable {
    /// La séquence animée du bilan, juste après le questionnaire.
    case recapBilan
    /// « Active les rappels », après le récap.
    case invitationNotifs
    /// Le brief du matin, que la personne vient de demander.
    case brief
    case tutoriel
    case gratification
    case offreLancement
    case offreAnnuelle
    /// Bandeau « Ton bilan est prêt » (il est arrivé pendant qu'elle explorait).
    case propositionBilan
    /// Bandeau « Ton brief du matin ».
    case propositionBrief
    case decouverteWidgets

    enum Nature {
        /// Plein écran ou feuille d'iOS : sa place n'est rendue qu'une fois
        /// l'écran vraiment sorti.
        case modale
        /// Carte sur un voile, dans l'arbre de la racine.
        case voile
        /// Bandeau au-dessus de la barre d'onglets : il ne couvre rien.
        case bandeau
    }

    var nature: Nature {
        switch self {
        case .recapBilan, .invitationNotifs, .brief, .decouverteWidgets: return .modale
        case .tutoriel, .gratification, .offreLancement, .offreAnnuelle: return .voile
        case .propositionBilan, .propositionBrief: return .bandeau
        }
    }
}

/// Ce que la personne a sous les yeux, vu de la racine.
struct EcranCourant: Equatable {
    var surLeJournal = true
    /// Photo, dictée ou feuille du Journal (`ActiviteJournal.saisieEnCours`).
    var saisieEnCours = false
    /// Une feuille de la racine : questionnaire, attente du bilan, offre.
    var feuilleOuverte = false
    var auPremierPlan = true
    /// L'étape du tutoriel a quelque chose à montrer sur le Journal.
    var tutorielAMontrer = false
    /// Captures d'écran automatiques : rien ne se pose sur les écrans.
    var captures = false

    var estLibre: Bool { !saisieEnCours && !feuilleOuverte }

    /// La surcouche a-t-elle sa place sur cet écran ?
    func accepte(_ surcouche: Surcouche) -> Bool {
        guard estLibre else { return false }
        switch surcouche {
        case .recapBilan, .brief:
            return true
        case .invitationNotifs:
            return !captures
        case .decouverteWidgets:
            return surLeJournal && !captures && !tutorielAMontrer
        case .tutoriel:
            return surLeJournal && tutorielAMontrer
        case .gratification, .offreLancement, .offreAnnuelle, .propositionBilan, .propositionBrief:
            return surLeJournal && !captures
        }
    }
}

/// L'ordre de passage. Une valeur pure : mêmes événements, même écran.
struct OrdreDesSurcouches: Equatable {
    /// Celle qui est à l'écran.
    private(set) var active: Surcouche?
    /// La modale active est en train de sortir : sa place n'est pas libre.
    private(set) var enSortie = false
    /// La modale active s'est réellement affichée.
    private(set) var apparue = false
    private(set) var attente: Set<Surcouche> = []

    func contient(_ surcouche: Surcouche) -> Bool {
        active == surcouche || attente.contains(surcouche)
    }

    mutating func demander(_ surcouche: Surcouche, sur ecran: EcranCourant) {
        guard !contient(surcouche) else { return }
        attente.insert(surcouche)
        avancer(sur: ecran)
    }

    /// Plus rien à montrer, ou la surcouche vient de finir.
    mutating func retirer(_ surcouche: Surcouche, sur ecran: EcranCourant) {
        attente.remove(surcouche)
        if active == surcouche { liberer() }
        avancer(sur: ecran)
    }

    /// La modale active commence à sortir. Elle garde sa place jusqu'à
    /// `retirer`, appelé par son `onDismiss` : deux présentations qui se
    /// croisent, et iOS en avale une.
    mutating func refermer(_ surcouche: Surcouche) {
        guard active == surcouche, surcouche.nature == .modale else { return }
        enSortie = true
    }

    mutating func modaleApparue(_ surcouche: Surcouche) {
        if active == surcouche { apparue = true }
    }

    /// Une modale demandée mais jamais affichée (iOS l'a avalée) rend sa place
    /// et se remet dans la file. `true` : il faut avancer au tour suivant.
    mutating func rattraperUneModaleAvalee() -> Bool {
        guard let modale = active, modale.nature == .modale, !apparue else { return false }
        let sortait = enSortie
        liberer()
        if !sortait { attente.insert(modale) }
        return true
    }

    mutating func avancer(sur ecran: EcranCourant) {
        if let enCours = active {
            // Une modale couvre tout : rien dessous ne peut la gêner.
            if enCours.nature == .modale { return }
            let cede = enCours.nature == .bandeau
                && attente.contains { $0.nature != .bandeau && ecran.accepte($0) }
            if ecran.accepte(enCours), !cede { return }
            liberer()
            attente.insert(enCours)
        }
        // On n'ouvre rien derrière un centre de notifications déplié.
        guard ecran.auPremierPlan else { return }
        guard let suivante = Surcouche.allCases.first(where: { attente.contains($0) && ecran.accepte($0) }) else {
            return
        }
        attente.remove(suivante)
        active = suivante
    }

    private mutating func liberer() {
        active = nil
        enSortie = false
        apparue = false
    }
}

/// La file vivante de la racine. En `@StateObject` de `MainTabView` : elle
/// disparaît avec le compte, rien ne passe d'une personne à l'autre.
@MainActor
final class FileDesSurcouches: ObservableObject {
    @Published private(set) var ordre = OrdreDesSurcouches()
    private(set) var ecran = EcranCourant()
    /// Quand la surcouche active a reçu son tour.
    private var activeDepuis = Date()

    /// Le temps qu'iOS met à présenter un écran, très largement.
    static let delaiDApparition: TimeInterval = 2

    var active: Surcouche? { ordre.active }

    func contient(_ surcouche: Surcouche) -> Bool { ordre.contient(surcouche) }

    /// Rien à l'écran, et cette surcouche y aurait sa place.
    func estLibre(pour surcouche: Surcouche) -> Bool {
        (ordre.active == nil || ordre.active?.nature == .bandeau)
            && ecran.auPremierPlan && ecran.accepte(surcouche)
    }

    func demander(_ surcouche: Surcouche) { changer { $0.demander(surcouche, sur: ecran) } }

    func retirer(_ surcouche: Surcouche) { changer { $0.retirer(surcouche, sur: ecran) } }

    func actualiser(_ nouvel: EcranCourant) {
        guard nouvel != ecran else { return }
        ecran = nouvel
        changer { $0.avancer(sur: nouvel) }
    }

    /// Présence d'une modale, pour `sheet` et `fullScreenCover`.
    func presence(_ surcouche: Surcouche) -> Binding<Bool> {
        Binding(
            get: { self.ordre.active == surcouche && !self.ordre.enSortie },
            set: { ouverte in if !ouverte { self.refermer(surcouche) } }
        )
    }

    func refermer(_ surcouche: Surcouche) { changer { $0.refermer(surcouche) } }

    func modaleApparue(_ surcouche: Surcouche) { changer { $0.modaleApparue(surcouche) } }

    /// Appelé quand la personne reprend la main (autre onglet, retour dans
    /// l'app) : la preuve que rien ne couvre l'écran.
    func reveiller(maintenant: Date = Date()) {
        // Demandée à l'instant : elle est en train de s'ouvrir, pas avalée.
        guard maintenant.timeIntervalSince(activeDepuis) > Self.delaiDApparition else { return }
        var copie = ordre
        guard copie.rattraperUneModaleAvalee() else { return }
        ordre = copie
        // Au tour suivant : SwiftUI doit d'abord voir la présentation retombée,
        // sinon le « vrai puis faux puis vrai » passe inaperçu.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.changer { $0.avancer(sur: self.ecran) }
        }
    }

    /// Ne publie que si l'ordre change : cette file est observée par la racine
    /// des cinq onglets.
    private func changer(_ changement: (inout OrdreDesSurcouches) -> Void) {
        var copie = ordre
        changement(&copie)
        guard copie != ordre else { return }
        if copie.active != ordre.active { activeDepuis = Date() }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : Animation.kiwiSoft) { ordre = copie }
    }
}

/// Feuilles que la racine présente elle-même.
enum FeuilleRacine: Hashable {
    case questionnaire, analyse, offre
}

/// Regarde l'activité du Journal pour la file, sans abonner la racine des cinq
/// onglets : seul ce point invisible se redessine.
struct VeilleurDeSaisie: View {
    let activite: ActiviteJournal
    let onChange: () -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: activite.saisieEnCours) { _, _ in onChange() }
            .onChange(of: activite.feuillesDesOnglets) { _, _ in onChange() }
    }
}

extension View {
    /// À poser sur la page d'un onglet qui présente ses propres feuilles : la
    /// file sait alors que l'écran est pris, et garde ses fenêtres pour après.
    func signaleSesFeuilles(_ onglet: String, ouverte: Bool) -> some View {
        modifier(SignalDeFeuille(onglet: onglet, ouverte: ouverte))
    }
}

private struct SignalDeFeuille: ViewModifier {
    @Environment(ActiviteJournal.self) private var activite: ActiviteJournal?
    let onglet: String
    let ouverte: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: ouverte, initial: true) { _, ouverte in noter(ouverte) }
            .onDisappear { noter(false) }
    }

    private func noter(_ ouverte: Bool) {
        guard let activite, activite.feuillesDesOnglets.contains(onglet) != ouverte else { return }
        if ouverte {
            activite.feuillesDesOnglets.insert(onglet)
        } else {
            activite.feuillesDesOnglets.remove(onglet)
        }
    }
}

// MARK: - Le rappel du soir

extension Notification.Name {
    /// Le rappel « Comment tu te sens » vient d'être touché.
    static let kiwioOuvrirPointDuJour = Notification.Name("kiwio.ouvrirPointDuJour")
}

/// Toucher le rappel du soir ouvre la question du jour. Au lancement à froid,
/// les symptômes se lisent après l'arrivée sur l'onglet : la demande attend un
/// peu, puis s'oublie, pour ne jamais surgir plus tard.
@MainActor
enum DemandeDePoint {
    static let validite: TimeInterval = 30
    private static var posee: Date?

    static func poser(a maintenant: Date = Date()) { posee = maintenant }
    static func oublier() { posee = nil }
    static func attend(a maintenant: Date = Date()) -> Bool {
        guard let posee else { return false }
        return maintenant.timeIntervalSince(posee) < validite
    }
}
