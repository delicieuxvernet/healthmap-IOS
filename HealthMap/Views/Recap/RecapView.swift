import SwiftUI
import UIKit

// MARK: - Récap animé de fin de questionnaire
//
// La séquence « stories » qui délivre le bilan. Elle ne remplace pas le Bilan :
// elle l'annonce, puis s'efface.
//
// Deux garde-fous non négociables :
//  · elle ne doit JAMAIS bloquer le parcours. Une analyse inexploitable donne
//    une séquence vide, et l'appelant enchaîne directement sur le Bilan.
//  · on en sort d'un toucher (la croix, toujours là, sans confirmation : le
//    récap se rejoue depuis les Réglages), et « Voir en liste » est toujours
//    accessible pour qui déteste les stories.
//
// Verre liquide (2 octobre 2026) : la chorégraphie ne bouge pas. Le fond est
// le fond de verre (teinte kiwi), la croix un rond de verre clair, les
// feuilles (liste, offre) portent le verre de feuille.

struct RecapView: View {
    let slides: [RecapSlide]
    let onTerminer: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Sous VoiceOver, plus d'avance automatique : la personne passe d'un
    /// slide à l'autre par « Continuer » ou les actions de la barre.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @StateObject private var progression = RecapProgress()

    @State private var afficheListe = false
    @State private var affichePaywall = false
    @State private var imageAPartager: RecapImagePartage?
    /// Se remet à faux d'elle-même au lever du doigt ou si le défilement prend
    /// la main : la lecture ne reste jamais suspendue pour rien.
    @GestureState private var doigtPose = false
    @State private var pauseDemandee = false
    @State private var debutSlide = Date()

    /// Part de l'écran, à GAUCHE, qui revient en arrière. Les 60 % restants
    /// avancent : le pouce tombe naturellement à droite, donc le geste par
    /// défaut doit être celui qui fait avancer.
    private static let partRetour: CGFloat = 0.4

    /// Tout ce qui suspend la lecture, lu d'un coup. Avant la 2.2.0 chaque
    /// source mettait en pause et relançait de son côté : la fenêtre d'achat
    /// d'Apple passait l'app en arrière-plan puis au premier plan, et le récap
    /// repartait derrière l'offre.
    private var enAttente: Bool {
        doigtPose || pauseDemandee || afficheListe || affichePaywall
            || imageAPartager != nil || scenePhase != .active
    }

    /// Le slide courant. Un abonnement pris en cours de route l'ouvre sur
    /// place : on ne laisse pas « Réservé à Premium » à qui vient de payer.
    private var slideAffiche: RecapSlide? {
        progression.slideCourant.map { subscriptionService.isPremium ? $0.deverrouille : $0 }
    }

    var body: some View {
        ZStack {
            WarmBackground().ignoresSafeArea()

            VStack(spacing: 8) {
                entete
                contenu
                piedDePage
            }
            .padding(.top, 8)
        }
        .onAppear {
            progression.demarrer(slides: slides, animationsReduites: reduceMotion, avanceAuto: !voiceOver)
            debutSlide = Date()
            AnalyticsService.shared.track(.recapStarted, properties: [
                "slides": slides.count,
            ])
        }
        .onDisappear { progression.arreter() }
        .onChange(of: voiceOver) { _, actif in
            progression.definirAvanceAuto(!actif)
        }
        .onChange(of: enAttente, initial: true) { _, attend in
            progression.definirPause(attend)
        }
        .onChange(of: progression.index) { ancien, _ in
            journaliserSlide(quitte: ancien)
            debutSlide = Date()
            HapticService.shared.tap()
        }
        .onChange(of: progression.terminee) { _, fini in
            guard fini else { return }
            AnalyticsService.shared.track(.recapCompleted, properties: [
                "slides": slides.count,
            ])
            terminer()
        }
        .sheet(isPresented: $afficheListe) {
            RecapListeView(slides: slides, onTerminer: terminer)
                .verreFeuille()
        }
        .sheet(isPresented: $affichePaywall) {
            PaywallView(source: "recap")
        }
        .sheet(item: $imageAPartager) { partage in
            RecapPartageSheet(image: partage.image)
        }
        // Plancher `.large` comme partout dans l'app, sans plafond : le slide
        // défile, il peut grandir.
        .dynamicTypeSize(DynamicTypeSize.large...)
    }

    // MARK: - Contenu

    /// Le slide courant, avec les gestes du modèle stories posés SUR LUI (pas
    /// en surcouche) : un bouton du slide reste ainsi prioritaire sur le tap
    /// « suivant », puisqu'il est plus profond dans la hiérarchie.
    private var contenu: some View {
        GeometryReader { geo in
            if let slide = slideAffiche {
                ScrollView {
                    RecapSlideView(
                        slide: slide,
                        onDeverrouiller: { ouvrirPaywall(depuis: slide) },
                        onPartager: partager,
                        onTerminer: terminer
                    )
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { point in
                        if point.x < geo.size.width * Self.partRetour {
                            progression.precedent()
                        } else {
                            progression.suivant()
                        }
                    }
                    // Garder le doigt posé suspend la lecture.
                    .gesture(
                        LongPressGesture(minimumDuration: 0.25)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .updating($doigtPose) { valeur, pose, _ in
                                if case .second(true, _) = valeur { pose = true }
                            }
                    )
                }
                .scrollBounceBehavior(.basedOnSize)
                // L'identité par slide remonte la vue à chaque transition :
                // les entrées rejouent, et un slide long lu jusqu'en bas ne
                // laisse pas le suivant commencer au milieu.
                .id(slide.id)
                .transition(transitionSlide)
            }
        }
        .animation(reduceMotion ? nil : Animation.kiwiSoft, value: progression.index)
    }

    // MARK: - Chrome

    private var entete: some View {
        VStack(spacing: 8) {
            RecapProgressBar(
                total: progression.nombreDeSlides,
                index: progression.index,
                avancee: progression.avancee
            )
            .padding(.horizontal, 16)
            // Les gestes du slide (toucher à gauche ou à droite, appui long)
            // n'existent pas sous VoiceOver : ils passent ici, en actions
            // nommées et en balayage haut / bas.
            .accessibilityAdjustableAction { sens in
                switch sens {
                case .increment: progression.suivant()
                case .decrement: progression.precedent()
                @unknown default: break
                }
            }
            .accessibilityActions {
                Button("Écran suivant") { progression.suivant() }
                Button("Écran précédent") { progression.precedent() }
                if !voiceOver {
                    Button(pauseDemandee ? "Reprendre" : "Mettre en pause") {
                        pauseDemandee.toggle()
                    }
                }
            }

            HStack(spacing: 4) {
                rond("xmark", "Fermer le bilan animé", action: terminer)
                rond("list.bullet", "Voir en liste") { afficheListe = true }

                Spacer(minLength: 0)

                // « Passer » mène à l'offre, jamais au tableau de bord : sauter
                // la lecture ne doit pas faire sauter la proposition. Il
                // disparaît sur le dernier écran, où il ne menait nulle part.
                if progression.index >= 1 && progression.index < progression.nombreDeSlides - 1 {
                    Button {
                        AnalyticsService.shared.track(.recapSkipped, properties: [
                            "index": progression.index,
                            "slide": progression.slideCourant?.typeName ?? "",
                        ])
                        progression.allerALOffre()
                    } label: {
                        Text("Passer")
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                            .frame(minWidth: DS.cibleTactile, minHeight: DS.cibleTactile)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                }
            }
            .padding(.horizontal, 8)
        }
        // Tirer le haut de l'écran vers le bas ferme aussi. Sur le slide lui-
        // même, ce geste se confondait avec le défilement d'un texte long.
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { valeur in
                    guard valeur.translation.height > 60,
                          abs(valeur.translation.width) < 60 else { return }
                    terminer()
                }
        )
    }

    /// Rond de verre clair de 36 pt, cible de 44 pt.
    private func rond(_ symbole: String, _ libelle: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.shared.tap()
            action()
        } label: {
            Image(systemName: symbole)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Verre.iconeNeutre)
                .frame(width: 36, height: 36)
                .verreClair(Circle())
                .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel(libelle)
    }

    /// Avancer se voit : toucher l'écran ne se devine pas, et certains écrans
    /// n'avancent pas seuls. Le bouton passe au second plan quand le slide
    /// porte déjà son action (« Voir cet apport »).
    private var piedDePage: some View {
        VStack(spacing: 8) {
            if let slide = slideAffiche, !slide.estLaFin {
                if slide.estVerrouille {
                    RecapBoutonClair(titre: "Continuer") { progression.suivant() }
                } else {
                    DSCapsuleButton(titre: "Continuer", hauteur: Verre.hauteurAction) { progression.suivant() }
                }
            }

            // Permanent : l'estimation vient d'un déclaratif, jamais d'un dosage.
            Text("Estimation basée sur tes réponses. Ne remplace pas un avis médical.")
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DS.marge)
        .padding(.bottom, 8)
    }

    private var transitionSlide: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.96)),
                removal: .opacity
            )
    }

    // MARK: - Actions

    private func ouvrirPaywall(depuis slide: RecapSlide) {
        AnalyticsService.shared.track(.recapLockedTapped, properties: [
            "slide": slide.typeName,
            "index": progression.index,
        ])
        affichePaywall = true
    }

    private func terminer() {
        progression.arreter()
        onTerminer()
    }

    private func journaliserSlide(quitte: Int) {
        guard slides.indices.contains(quitte) else { return }
        AnalyticsService.shared.track(.recapSlideViewed, properties: [
            "slide": slides[quitte].typeName,
            "index": quitte,
            "locked": slides[quitte].estVerrouille,
            "dwell_ms": Int(Date().timeIntervalSince(debutSlide) * 1000),
        ])
    }

    private func partager() {
        guard case .carte(let carte)? = progression.slideCourant else { return }
        imageAPartager = RecapImagePartage(carte: carte)
    }
}

// MARK: - Partage

/// Le fond de l'image partagée : le fond de verre de l'app, dessiné UNE fois
/// (pas d'horloge, pas d'environnement : `ImageRenderer` rend hors écran).
/// La base pâle est posée dessous en aplat : si le dessin des halos n'était
/// pas rendu hors écran, l'image garderait un fond clair et non un vide.
private struct RecapFondPartage: View {
    var body: some View {
        ZStack {
            VerreTeinte.kiwi.palette.base.couleur
            Canvas { contexte, taille in
                VerreFond.peindre(&contexte, taille: taille, palette: VerreTeinte.kiwi.palette, temps: 0)
            }
        }
    }
}

/// `UIImage` n'est pas `Identifiable` : on l'enveloppe pour `sheet(item:)`
/// plutôt que d'étendre un type du système.
private struct RecapImagePartage: Identifiable {
    let id = UUID()
    let image: UIImage

    /// Rend la carte en image, depuis la MÊME vue que celle affichée : ce qui
    /// part est exactement ce que la personne vient de voir. La carte est en
    /// verre, donc translucide : on lui pose dessous le fond de l'app, figé.
    @MainActor
    init?(carte: CarteRecap) {
        let rendu = ImageRenderer(content:
            RecapCartePartage(carte: carte, pourExport: true)
                .frame(width: 360)
                .padding(24)
                .background { RecapFondPartage() }
        )
        rendu.scale = 3
        guard let image = rendu.uiImage else { return nil }
        self.image = image
        AnalyticsService.shared.track(.recapShared, properties: ["score": carte.score])
    }
}

private struct RecapPartageSheet: UIViewControllerRepresentable {
    let image: UIImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Alternative « Voir en liste »

/// Le même contenu, en scroll statique. Accessible à tout moment : c'est
/// l'alternative pour qui déteste les stories, et le filet en cas de bug
/// d'animation. L'offre et le partage s'ouvrent d'ICI : demandés à la vue du
/// dessous, déjà couverte par cette feuille, ils ne s'ouvraient jamais.
struct RecapListeView: View {
    let slides: [RecapSlide]
    let onTerminer: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @State private var affichePaywall = false
    @State private var imageAPartager: RecapImagePartage?

    private var slidesAffiches: [RecapSlide] {
        subscriptionService.isPremium ? slides.map(\.deverrouille) : slides
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 40) {
                    ForEach(slidesAffiches) { slide in
                        RecapSlideView(
                            slide: slide,
                            onDeverrouiller: { affichePaywall = true },
                            onPartager: { partager(slide) },
                            onTerminer: onTerminer
                        )
                    }
                }
                .padding(.vertical, 24)
            }
            // Plus d'aplat : la feuille porte le verre (`.verreFeuille()`,
            // posé par `RecapView` qui la présente).
            .navigationTitle("Ton bilan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.dsAccent)
                }
            }
        }
        .sheet(isPresented: $affichePaywall) {
            PaywallView(source: "recap")
        }
        .sheet(item: $imageAPartager) { partage in
            RecapPartageSheet(image: partage.image)
        }
        .dynamicTypeSize(DynamicTypeSize.large...)
    }

    private func partager(_ slide: RecapSlide) {
        guard case .carte(let carte) = slide else { return }
        imageAPartager = RecapImagePartage(carte: carte)
    }
}
