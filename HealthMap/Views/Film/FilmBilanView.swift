import SwiftUI
import UIKit

// MARK: - Le film de fin de questionnaire (23 déc. 2026)
//
// Trente secondes, plein écran, juste après la dernière réponse : ce qu'on a
// compris de ses apports, pourquoi, et quoi manger. Le texte et les chiffres
// viennent du serveur (`film-bilan`), les images de l'app : chacun a le sien.
//
// Se manie comme une story : toucher à droite avance, à gauche recule, garder
// le doigt met en pause, « Passer » en sort.
struct FilmBilanView: View {
    /// Ce que dit le bouton de la fin (celui du serveur suppose un écran que
    /// l'app n'ouvre pas toujours).
    let bouton: String
    /// `true` : la personne est allée au bout.
    let onFin: (Bool) -> Void

    @StateObject private var lecture: FilmLecture
    @Environment(\.accessibilityReduceMotion) private var calme
    @Environment(\.accessibilityVoiceOverEnabled) private var voix
    @Environment(\.scenePhase) private var phase

    /// Le temps déjà joué, puis l'instant où l'horloge est repartie.
    @State private var acquis = 0.0
    @State private var depart: Date?
    @State private var visible = false
    @State private var doigtPose: Date?
    @State private var scene = 0
    @State private var sorti = false

    init(film: FilmBilan, bouton: String, onFin: @escaping (Bool) -> Void) {
        self.bouton = bouton
        self.onFin = onFin
        _lecture = StateObject(wrappedValue: FilmLecture(film))
    }

    /// Quand l'horloge s'arrête : l'image est posée et le bouton est là, même
    /// si la dernière scène est très courte.
    private var terme: Double { max(lecture.moteur.duree, lecture.textes.boutonEntree) + 1 }

    private func temps(_ date: Date) -> Double {
        acquis + (depart.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    var body: some View {
        GeometryReader { geo in
            let marges = geo.safeAreaInsets
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: depart == nil)) { contexte in
                let t = temps(contexte.date)
                ecran(t: t, toile: FilmToile(ecran: CGSize(width: geo.size.width, height: geo.size.height + marges.top + marges.bottom)), haut: marges.top)
                    .onChange(of: contexte.date) { _, date in battement(temps(date)) }
            }
            .ignoresSafeArea()
        }
        .background(FilmTeintes.nuit.ignoresSafeArea())
        .opacity(visible ? 1 : 0)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear(perform: ouvre)
        .onDisappear(perform: ferme)
        .onChange(of: phase) { _, nouvelle in
            // Un appel ou un passage en arrière-plan coupe le geste en cours
            // sans le finir : le doigt est oublié, sinon le film resterait figé.
            doigtPose = nil
            nouvelle == .active ? reprends() : suspends()
        }
        .accessibilityAction(.escape) { sors(auBout: false) }
    }

    private func ecran(t: Double, toile: FilmToile, haut: Double) -> some View {
        let etat = lecture.moteur.etat(a: t)
        return ZStack {
            FilmImage(moteur: lecture.moteur, textes: lecture.textes, mesures: lecture.mesures, etat: calme ? etat.pose : etat, t: t, toile: toile, calme: calme) { clip in
                FilmClipVue(player: lecture.clips.player(clip))
            } ciel: { cadre in
                FilmCielCouche(etat: calme ? etat.pose : etat, cadre: cadre, instant: t)
            }
            .accessibilityHidden(true)
            zones(largeur: toile.ecran.width)
            FilmControles(scenes: lecture.moteur.scenes, fin: lecture.textes.boutonEntree, bouton: bouton, t: t, toile: toile, haut: haut, calme: calme) {
                sors(auBout: $0)
            }
        }
        .frame(width: toile.ecran.width, height: toile.ecran.height)
        .clipped()
    }

    // MARK: - Les gestes

    private func zones(largeur: Double) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard doigtPose == nil else { return }
                        doigtPose = Date()
                        suspends()
                    }
                    .onEnded { geste in
                        let bref = doigtPose.map { Date().timeIntervalSince($0) < 0.3 } ?? false
                        doigtPose = nil
                        let immobile = abs(geste.translation.width) < 16 && abs(geste.translation.height) < 16
                        if bref, immobile {
                            HapticService.shared.lightTap()
                            geste.location.x < largeur * 0.32 ? recule() : avance()
                        }
                        reprends()
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(lecture.moteur.scenes[scene].scene.enClair)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(scene < lecture.moteur.scenes.count - 1 ? "Touche deux fois pour la suite." : "")
            .accessibilityAction { avance(); reprends() }
            .accessibilityAdjustableAction { sens in
                sens == .increment ? avance() : recule()
                reprends()
            }
    }

    // MARK: - L'horloge

    private func ouvre() {
        UIApplication.shared.isIdleTimerDisabled = true
        AnalyticsService.shared.track(.filmStarted, properties: ["scenes": lecture.moteur.scenes.count])
        withAnimation(.easeOut(duration: 0.45)) { visible = true }
        lecture.clips.suis(0, enPause: true)
        reprends()
        if voix { annonce(0) }
    }

    private func ferme() {
        UIApplication.shared.isIdleTimerDisabled = false
        lecture.clips.arrete()
    }

    private func suspends() {
        guard depart != nil else { return }
        acquis = temps(Date())
        depart = nil
        lecture.clips.suis(acquis, enPause: true)
    }

    private func reprends() {
        guard depart == nil, doigtPose == nil, phase != .background, !sorti, acquis < terme else { return }
        lecture.clips.recale()
        depart = Date()
    }

    private func battement(_ t: Double) {
        guard depart != nil else { return }
        lecture.clips.suis(t, enPause: false)
        let S = lecture.moteur.scenes
        let courante = S.lastIndex { t >= $0.t } ?? 0
        if courante != scene {
            scene = courante
            if voix { annonce(courante) }
        }
        // Avec VoiceOver, une scène attend qu'on ait fini de l'écouter.
        if voix, courante < S.count - 1, t >= S[courante].fin - 0.4 { suspends() }
        // Au bout, l'image est posée : l'horloge s'arrête.
        if t >= terme { suspends() }
    }

    private func va(a i: Int) {
        acquis = lecture.moteur.scenes[i].t
        if depart != nil { depart = Date() }
        lecture.clips.recale()
        scene = i
        if voix { annonce(i) }
    }

    private func avance() {
        guard scene < lecture.moteur.scenes.count - 1 else { return }
        va(a: scene + 1)
    }

    private func recule() {
        // Un premier toucher rejoue la scène, un second remonte d'une.
        let dejaVue = acquis - lecture.moteur.scenes[scene].t > 1.2
        va(a: dejaVue ? scene : max(0, scene - 1))
    }

    private func annonce(_ i: Int) {
        AccessibilityNotification.Announcement(lecture.moteur.scenes[i].scene.enClair).post()
    }

    private func sors(auBout: Bool) {
        guard !sorti else { return }
        suspends()
        sorti = true
        AnalyticsService.shared.track(auBout ? .filmCompleted : .filmSkipped, properties: ["scene": scene + 1, "scenes": lecture.moteur.scenes.count])
        onFin(auBout)
    }
}

// MARK: - Par-dessus l'image : où on en est, « Passer », le bouton de la fin

struct FilmControles: View {
    let scenes: [FilmSceneMontee]
    /// Quand le bouton de la fin arrive.
    let fin: Double
    let bouton: String
    let t: Double
    let toile: FilmToile
    let haut: Double
    let calme: Bool
    let sors: (Bool) -> Void

    var body: some View {
        let k = fDs(t, fin - 0.3, fin)
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                segments
                HStack {
                    Spacer()
                    Button("Passer") { sors(false) }
                        .font(FilmRessources.police(15, moyenne: true))
                        .foregroundStyle(FilmTeintes.texte.opacity(0.78))
                        .frame(minWidth: 64, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, max(haut, 16) + 4)
            .opacity(1 - k)
            .allowsHitTesting(k < 0.5)
            .accessibilityHidden(k >= 0.5)

            if t >= fin - 0.02 {
                Button {
                    HapticService.shared.primary()
                    sors(true)
                } label: {
                    Text(bouton)
                        .font(FilmRessources.police(17, moyenne: true))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(LinearGradient(colors: [FilmTeintes.accentVif, FilmTeintes.boutonBas], startPoint: .top, endPoint: .bottom)))
                }
                .buttonStyle(.dsPress)
                .padding(.horizontal, 32)
                .opacity(fBorne((t - fin) / 0.2))
                .offset(y: hauteurDuBouton)
            }
        }
        .frame(width: toile.ecran.width, height: toile.ecran.height, alignment: .top)
    }

    private var hauteurDuBouton: Double {
        let monte = calme ? 0 : (1 - fOut((t - fin) / 0.7)) * 80
        return (1930 - toile.manque + monte) * toile.e
    }

    /// Un trait par idée.
    private var segments: some View {
        HStack(spacing: 4) {
            ForEach(scenes, id: \.i) { s in
                Capsule().fill(FilmTeintes.texte.opacity(0.24))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Capsule().fill(FilmTeintes.texte.opacity(0.92))
                                .frame(width: g.size.width * fSeg(t, s.t, s.fin))
                        }
                    }
                    .clipShape(Capsule())
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Ce qu'un film garde pendant qu'il se joue

@MainActor
final class FilmLecture: ObservableObject {
    let moteur: FilmMoteur
    let textes: FilmTextes
    let mesures: [Double]
    let clips: FilmClipsLecteurs

    init(_ film: FilmBilan) {
        _ = FilmRessources.policeChargee
        let moteur = FilmMoteur(film, reperes: FilmRessources.reperes, clips: FilmRessources.clips)
        let textes = FilmTextes(moteur)
        self.moteur = moteur
        self.textes = textes
        mesures = FilmMesure.ajustements(textes)
        clips = FilmClipsLecteurs(moteur)
    }
}

extension FilmEtat {
    /// « Réduire les animations » : ni caméra, ni cercle qui s'ouvre.
    var pose: FilmEtat {
        var e = self
        e.vue = FilmVue()
        e.clips = clips.map { FilmClip(plan: $0.plan, nom: $0.nom, u: $0.u, op: $0.op, iris: nil) }
        return e
    }
}
