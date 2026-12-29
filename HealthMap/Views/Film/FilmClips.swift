import AVFoundation
import SwiftUI
import UIKit

// MARK: - Les clips du film
//
// Un lecteur par plan filmé, préparé avant son tour pour partir sans délai.
// L'horloge du film commande : chaque lecteur est calé sur elle, et recalé s'il
// s'en écarte. Le clip fini garde sa dernière image.

@MainActor
final class FilmClipsLecteurs {
    @MainActor
    private final class Lecteur {
        let player: AVPlayer
        /// L'instant du film où le clip commence.
        let debut: Double
        var parti = false
        var pret = false

        init(url: URL, debut: Double) {
            let element = AVPlayerItem(url: url)
            element.preferredForwardBufferDuration = 1
            player = AVPlayer(playerItem: element)
            player.isMuted = true
            player.actionAtItemEnd = .pause
            player.automaticallyWaitsToMinimizeStalling = false
            player.allowsExternalPlayback = false
            self.debut = debut
        }
    }

    private let moteur: FilmMoteur
    private var lecteurs: [String: Lecteur] = [:]

    init(_ moteur: FilmMoteur) { self.moteur = moteur }

    private static func cle(_ plan: Int, _ nom: String) -> String { "\(plan)-\(nom)" }

    func player(_ clip: FilmClip) -> AVPlayer? { lecteurs[clip.cle]?.player }

    /// À chaque image : prépare ce qui vient, lance ce qui commence, recale ce
    /// qui dérive, libère ce qui est passé.
    func suis(_ t: Double, enPause: Bool) {
        var utiles = Set<String>()
        for (n, plan) in moteur.plans.enumerated() where t > plan.t0 - 3.5 && t < plan.t1 + 1.4 {
            for (nom, debut) in moteur.clipsDuPlan(n) {
                let cle = Self.cle(n, nom)
                utiles.insert(cle)
                if lecteurs[cle] == nil, let url = FilmRessources.url(duClip: nom) {
                    lecteurs[cle] = Lecteur(url: url, debut: debut)
                }
                if let lecteur = lecteurs[cle] { cale(lecteur, t, enPause) }
            }
        }
        for (cle, lecteur) in lecteurs where !utiles.contains(cle) {
            lecteur.player.replaceCurrentItem(with: nil)
            lecteurs[cle] = nil
        }
    }

    private func cale(_ lecteur: Lecteur, _ t: Double, _ enPause: Bool) {
        let player = lecteur.player
        guard let element = player.currentItem, element.status == .readyToPlay else { return }
        let u = t - lecteur.debut
        if enPause || u < 0 {
            if player.rate != 0 { player.rate = 0 }
            lecteur.parti = false
            if u < 0, !lecteur.pret, player.status == .readyToPlay {
                // La première image est décodée d'avance.
                lecteur.pret = true
                player.preroll(atRate: 1) { _ in }
            }
            return
        }
        let duree = element.duration.seconds
        guard duree.isFinite, u < duree - 0.03 else { return finis(lecteur, duree) }
        let ecart = abs(player.currentTime().seconds - u)
        guard !lecteur.parti || ecart > 0.12 else { return }
        lecteur.parti = true
        player.setRate(1, time: CMTime(seconds: u, preferredTimescale: 6000), atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    /// Le clip est plus court que son plan, ou on arrive après sa fin : sa
    /// dernière image reste.
    private func finis(_ lecteur: Lecteur, _ duree: Double) {
        guard duree.isFinite, !lecteur.parti else { return }
        lecteur.parti = true
        lecteur.player.rate = 0
        lecteur.player.seek(to: CMTime(seconds: max(0, duree - 0.05), preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Après un saut dans le film, tout se recale.
    func recale() { lecteurs.values.forEach { $0.parti = false } }

    func arrete() {
        lecteurs.values.forEach { $0.player.replaceCurrentItem(with: nil) }
        lecteurs = [:]
    }
}

/// L'image d'un lecteur, sans aucun contrôle.
struct FilmClipVue: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> Vue { Vue() }

    func updateUIView(_ vue: Vue, context: Context) {
        guard let couche = vue.layer as? AVPlayerLayer, couche.player !== player else { return }
        couche.player = player
    }

    final class Vue: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }
    }
}
