import AVFoundation
import Speech
import UIKit

/// Capture vocale façon mémo vocal (Snapchat, Instagram, WhatsApp) :
/// **on enregistre d'abord, on transcrit ensuite**.
///
/// ⚠️ POURQUOI CETTE ARCHITECTURE — à lire avant de « simplifier ».
///
/// La version précédente faisait de la reconnaissance EN DIRECT
/// (`SFSpeechAudioBufferRecognitionRequest` sur le flux du micro). C'est
/// séduisant — le texte s'affiche pendant qu'on parle — mais iOS impose deux
/// contraintes qui rendent ce mode inutilisable pour dicter un repas :
///
///   1. la reconnaissance se termine d'elle-même après un silence ;
///   2. une session est plafonnée à ~1 minute.
///
/// Il faut donc relancer une session et recoller les morceaux. Ce recollage a
/// été tenté (accumulateur `finalizedText` + relance automatique, PR #153) : il
/// a réduit le problème sans l'éliminer, et l'utilisateur perdait toujours une
/// partie de son repas après une pause — signalé deux fois sur appareil.
/// **Chaque couture est une occasion de perdre de l'audio** : celui qui arrive
/// pendant qu'on redémarre la session n'est capté par personne.
///
/// Les vocaux des réseaux sociaux ne procèdent pas ainsi : ils écrivent l'audio
/// dans un fichier, en continu, sans rien interpréter. Aucune session, aucun
/// timeout, aucune couture — donc rien à perdre. La transcription se fait à la
/// fin, sur le fichier complet (`SFSpeechURLRecognitionRequest`), qui n'a ni
/// limite de durée ni coupure sur silence.
///
/// Le prix assumé : le texte ne défile plus pendant qu'on parle, et il faut 1 à
/// 3 s à la fin. Sans commune mesure avec le coût de perdre la moitié d'un repas.
@MainActor
final class SpeechCaptureService: ObservableObject {

    enum State: Equatable {
        case idle
        case listening
        /// Le fichier est complet, la reconnaissance tourne dessus.
        case transcribing
        case stopped
    }

    enum CaptureError: Equatable {
        case permissionDenied
        case recognizerUnavailable
        case failed(String)
        case silence

        var message: String {
            switch self {
            case .permissionDenied:
                return "Kiwio a besoin du micro et de la reconnaissance vocale. Autorise-les dans Réglages pour dicter tes repas."
            case .recognizerUnavailable:
                return "La dictée en français n'est pas disponible sur cet appareil."
            case .failed:
                return "La dictée s'est interrompue. Réessaie."
            case .silence:
                return "Je n'ai rien entendu. Réessaie en parlant un peu plus fort."
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// Texte final. Écrit UNE SEULE FOIS, à la fin — donc rien ne peut plus
    /// l'écraser en cours de route, ce qui était la cause exacte de la perte.
    @Published private(set) var transcript: String = ""
    /// Éphémère, réservé à la carte d'attente. Ni envoyé ni modifiable.
    @Published private(set) var apercu = ""
    private var lecteur: SFSpeechRecognizer?
    /// Niveau sonore 0…1 pour la courbe, issu du metering du recorder.
    @Published private(set) var level: Float = 0
    @Published private(set) var error: CaptureError?
    /// Durée écoulée, pour le minuteur de la bulle.
    @Published private(set) var duree: TimeInterval = 0

    private var recorder: AVAudioRecorder?
    private var horloge: Timer?
    private var fichier: URL?
    /// Gardé en vie le temps de la transcription : la tâche de reconnaissance
    /// ne retient pas forcément son délégué.
    private var relaisReconnaissance: SuiviReconnaissance?
    /// La transcription en cours, pour pouvoir l'arrêter.
    private var tacheReconnaissance: SFSpeechRecognitionTask?
    /// Avance à chaque arrêt ou remise à zéro. Un démarrage ou une
    /// transcription qui se réveille après un `await` avec un vieux numéro ne
    /// touche plus à rien : sans lui, une dictée abandonnée rouvrait le micro
    /// une fois l'alerte d'autorisation fermée, ou effaçait l'enregistrement
    /// de la dictée suivante.
    private var generation = 0

    /// Prendre et rendre le micro bloque quelques dixièmes de seconde : ces
    /// deux gestes passent sur leur propre file, dans l'ordre où on les
    /// demande, et la bulle s'ouvre sans à-coup.
    private static let fileSession = DispatchQueue(label: "kiwio.dictee.session", qos: .userInitiated)

    private static func prendreLeMicro() async throws {
        try await withCheckedThrowingContinuation { (suite: CheckedContinuation<Void, Error>) in
            fileSession.async {
                do {
                    let session = AVAudioSession.sharedInstance()
                    // ⚠️ Catégorie .record SANS option : `.duckOthers` (et les
                    // autres options de mixage) ne s'appliquent qu'aux
                    // catégories de LECTURE. Les passer avec .record fait
                    // échouer setCategory (OSStatus -50) → « La dictée s'est
                    // interrompue » dès l'appui (bug build 319). iOS met de
                    // toute façon la musique des autres apps en pause en
                    // .record. Mode .default : .spokenAudio est lui aussi un
                    // mode de lecture, pas d'enregistrement.
                    try session.setCategory(.record, mode: .default)
                    try session.setActive(true, options: [])
                    suite.resume()
                } catch {
                    suite.resume(throwing: error)
                }
            }
        }
    }

    private static func rendreLeMicro() {
        fileSession.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }
    /// Appel téléphonique, Siri, alarme : le système met l'enregistrement en
    /// pause. On le relance quand c'est fini.
    private var observateursInterruption: [NSObjectProtocol] = []

    // MARK: - Autorisations

    /// Micro ET reconnaissance vocale déjà accordés ?
    ///
    /// ⚠️ À interroger AVANT de démarrer une dictée sous un doigt maintenu :
    /// les deux alertes système présentées par `requestPermissions()` ANNULENT
    /// le toucher en cours. Le `DragGesture` ne rend alors jamais son
    /// `onEnded`, et l'écran reste figé sur « Je t'écoute… » jusqu'au garde-fou
    /// de 60 s. La demande doit donc précéder le geste, jamais l'interrompre.
    static var autorisationsAccordees: Bool {
        AVAudioApplication.shared.recordPermission == .granted
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// L'une des deux a été refusée : seule l'app Réglages peut la rendre.
    static var autorisationsRefusees: Bool {
        AVAudioApplication.shared.recordPermission == .denied
            || SFSpeechRecognizer.authorizationStatus() == .denied
            || SFSpeechRecognizer.authorizationStatus() == .restricted
    }

    func requestPermissions() async -> Bool {
        let micro = await withCheckedContinuation { suite in
            AVAudioApplication.requestRecordPermission { suite.resume(returning: $0) }
        }
        let parole = await withCheckedContinuation { suite in
            SFSpeechRecognizer.requestAuthorization { suite.resume(returning: $0) }
        }
        return micro && parole == .authorized
    }

    // MARK: - Enregistrement

    func start() async {
        guard state != .listening else { return }
        reset()
        let jeton = generation

        let autorise = await requestPermissions()
        // Annulée pendant l'alerte d'autorisation : le micro reste fermé.
        guard jeton == generation else { return }
        guard autorise else {
            echouer(.permissionDenied)
            return
        }

        do {
            try await Self.prendreLeMicro()
            // Annulée pendant l'ouverture : l'arrêt a déjà rendu le micro.
            guard jeton == generation else { return }

            // AAC 22 kHz mono : largement suffisant pour de la parole, et le
            // fichier reste petit (~20 ko / 10 s). Il ne quitte jamais l'appareil
            // et il est supprimé dès la transcription faite.
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("kiwio-dictee-\(UUID().uuidString).m4a")
            let reglages: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]

            let rec = try AVAudioRecorder(url: url, settings: reglages)
            rec.isMeteringEnabled = true
            guard rec.record() else {
                echouer(.failed("record() a refusé de démarrer"))
                return
            }

            recorder = rec
            fichier = url
            state = .listening
            demarrerHorloge()
            surveillerLesInterruptions()
            // Préparer le lecteur pendant la prise, sans démarrer de requête
            // ni couper l'enregistrement aux silences.
            lecteur = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
        } catch {
            guard jeton == generation else { return }
            echouer(.failed(error.localizedDescription))
        }
    }

    /// `averagePower` est en dB (-160 muet → 0 saturé). On le ramène en 0…1 sur
    /// une échelle qui rend la parole normale bien visible plutôt que collée au
    /// plancher, avec un lissage : sans lui la courbe scintille au lieu d'onduler.
    private func demarrerHorloge() {
        horloge?.invalidate()
        horloge = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] minuteur in
            guard self != nil else {
                minuteur.invalidate()
                return
            }
            Task { @MainActor [weak self] in
                guard let self, let rec = self.recorder, rec.isRecording else { return }
                rec.updateMeters()
                let db = rec.averagePower(forChannel: 0)
                let normalise = max(0, min(1, (db + 50) / 50))
                self.level = self.level * 0.6 + normalise * 0.4
                self.duree = rec.currentTime
            }
        }
    }

    // MARK: - Interruptions (appel, Siri, alarme)

    private func surveillerLesInterruptions() {
        oublierLesInterruptions()
        let centre = NotificationCenter.default
        observateursInterruption = [
            centre.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let brut = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard brut == AVAudioSession.InterruptionType.ended.rawValue else { return }
                Task { @MainActor [weak self] in self?.reprendreApresInterruption() }
            },
            // L'app était en arrière-plan pendant l'appel : iOS n'annonce pas
            // toujours la fin de l'interruption.
            centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.reprendreApresInterruption() }
            },
        ]
    }

    private func oublierLesInterruptions() {
        observateursInterruption.forEach(NotificationCenter.default.removeObserver)
        observateursInterruption = []
    }

    /// La dictée reprend à la suite, dans le même fichier. Si iOS refuse, ce
    /// qui a été dit avant l'interruption reste : terminer le transcrit.
    private func reprendreApresInterruption() {
        guard state == .listening, let enPause = recorder, !enPause.isRecording else { return }
        let jeton = generation
        Task { @MainActor in
            try? await Self.prendreLeMicro()
            // Terminée ou annulée entre-temps : plus rien à reprendre.
            guard jeton == generation, state == .listening,
                  let rec = recorder, !rec.isRecording else { return }
            if !rec.record() {
                AppLogger.analysis.notice("Dictée : reprise refusée après interruption")
            }
        }
    }

    // MARK: - Fin : transcription du fichier complet

    /// Termine l'enregistrement et transcrit l'enregistrement ENTIER.
    /// Renvoie le texte, ou une chaîne vide si rien n'a été compris.
    @discardableResult
    func finishAndTranscribe() async -> String {
        guard state == .listening, let rec = recorder, let url = fichier else { return transcript }
        let jeton = generation

        oublierLesInterruptions()
        rec.stop()
        horloge?.invalidate(); horloge = nil
        level = 0
        state = .transcribing
        Self.rendreLeMicro()

        guard let recognizer = lecteur ?? SFSpeechRecognizer(locale: Locale(identifier: "fr-FR")),
              recognizer.isAvailable else {
            echouer(.recognizerUnavailable)
            return ""
        }

        let requete = SFSpeechURLRecognitionRequest(url: url)
        // ⚠️ Partiels OBLIGATOIRES — c'est le correctif du 24 août : en
        // reconnaissance SUR APPAREIL, le recognizer repart de zéro à chaque
        // silence, et son résultat « final » ne couvre que la DERNIÈRE phrase.
        // Une longue dictée avec des pauses perdait tout sauf la fin (signalé
        // sur appareil). On suit donc les partiels, on archive chaque segment
        // quand la transcription redémarre, et on recolle le tout à la fin
        // (`TranscriptionCumul`, testé unitairement).
        requete.shouldReportPartialResults = true
        // Les mots de l'assiette que la dictée rate (« ski » pour skyr,
        // « quéfir » pour kéfir, marques déformées), donnés d'avance.
        requete.contextualStrings = VocabulaireDictee.termes
        // Virgules et points : le serveur découpe mieux « un café, deux
        // tartines et un yaourt » qu'une seule phrase sans ponctuation.
        requete.addsPunctuation = true
        // Sur appareil quand c'est possible : ce qu'on mange reste privé, et ça
        // marche sans réseau. iOS retombe sur le service Apple si le modèle
        // français n'est pas installé localement.
        if recognizer.supportsOnDeviceRecognition {
            requete.requiresOnDeviceRecognition = true
        }

        let dureeAudio = max(10, duree)
        defer {
            if jeton == generation {
                lecteur = nil
                apercu = ""
                relaisReconnaissance = nil
                tacheReconnaissance = nil
            }
        }
        let texte: String = await withCheckedContinuation { suite in
            let cumul = TranscriptionCumul()
            let file = DispatchQueue(label: "kiwio.dictee.cumul")
            var minuterie: DispatchWorkItem?
            var repris = false
            var apercus = ApercusDictee()

            // Même file série que le cumul. Un texte en retard ne peut
            // jamais remplacer une autre prise ou la phrase à corriger.
            func montrerLeCumul() {
                guard apercus.actualiser(a: .now) else { return }
                let texte = cumul.texteFinal()
                Task { @MainActor [weak self] in
                    guard let self, self.generation == jeton, self.state == .transcribing,
                          !texte.isEmpty, self.apercu != texte else { return }
                    self.apercu = texte
                }
            }

            func conclure() {
                file.async {
                    guard !repris else { return }
                    repris = true
                    minuterie?.cancel()
                    suite.resume(returning: cumul.texteFinal())
                }
            }
            func armerFenetre(_ delai: TimeInterval) {
                file.async {
                    guard !repris else { return }
                    minuterie?.cancel()
                    let travail = DispatchWorkItem { conclure() }
                    minuterie = travail
                    file.asyncAfter(deadline: .now() + delai, execute: travail)
                }
            }

            // Garde-fou global : quoi qu'il arrive, on rend la main.
            armerFenetre(min(90, dureeAudio * 2))

            let relais = SuiviReconnaissance(
                partiel: { texte in
                    file.async {
                        guard !repris else { return }
                        cumul.integrer(texte, final: false)
                        montrerLeCumul()
                        // Un partiel : tant que ça avance, on attend.
                        armerFenetre(4.0)
                    }
                },
                segment: { texte in
                    file.async {
                        guard !repris else { return }
                        cumul.integrer(texte, final: true)
                        montrerLeCumul()
                        // Fin d'une phrase. La fin du FICHIER est signalée à
                        // part (`fin`) : cette fenêtre n'est qu'un garde-fou.
                        armerFenetre(1.2)
                    }
                },
                fin: {
                    // Tout le fichier est lu (ou la tâche s'arrête) : ce qu'on
                    // a cumulé EST la transcription, sans attente fixe.
                    conclure()
                }
            )
            relaisReconnaissance = relais
            tacheReconnaissance = recognizer.recognitionTask(with: requete, delegate: relais)
        }

        // Abandonnée pendant le calcul : le micro sert peut-être déjà à une
        // autre dictée. On n'efface que notre fichier, et rien n'est publié.
        guard jeton == generation else {
            try? FileManager.default.removeItem(at: url)
            return ""
        }
        nettoyerFichier()

        guard !texte.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            echouer(.silence)
            return ""
        }

        transcript = texte
        state = .stopped
        return texte
    }

    /// Annulation : on jette l'audio sans le transcrire, et on arrête la
    /// transcription si elle tournait déjà.
    func stop() {
        generation += 1
        apercu = ""
        lecteur = nil
        tacheReconnaissance?.cancel()
        tacheReconnaissance = nil
        oublierLesInterruptions()
        recorder?.stop()
        horloge?.invalidate(); horloge = nil
        level = 0
        nettoyerFichier()
        Self.rendreLeMicro()
        if state == .listening || state == .transcribing { state = .stopped }
    }

    func reset() {
        stop()
        transcript = ""
        error = nil
        duree = 0
        state = .idle
    }

    // MARK: - Interne

    private func echouer(_ e: CaptureError) {
        error = e
        state = .stopped
        oublierLesInterruptions()
        horloge?.invalidate(); horloge = nil
        level = 0
        nettoyerFichier()
        // Un échec rend aussi le micro : la musique d'une autre app reprenait
        // seulement à la dictée suivante.
        Self.rendreLeMicro()
    }

    /// L'audio ne sert qu'à produire le texte : une fois transcrit, il n'a plus
    /// aucune raison de rester sur l'appareil.
    private func nettoyerFichier() {
        if let url = fichier { try? FileManager.default.removeItem(at: url) }
        fichier = nil
        recorder = nil
    }
}


// MARK: - Fin de la reconnaissance

/// Relais des événements de la reconnaissance d'un fichier.
///
/// La version à fermeture (`recognitionTask(with:resultHandler:)`) ne dit pas
/// quand TOUT le fichier est lu : après chaque phrase, on attendait 1,2 s (4 s
/// après un partiel) « au cas où » une autre suivrait — autant de temps perdu
/// à chaque dictée (audit du 19 oct. 2026). `didFinishSuccessfully` le dit :
/// on conclut aussitôt, les fenêtres restent comme garde-fou.
final class SuiviReconnaissance: NSObject, SFSpeechRecognitionTaskDelegate {
    private let partiel: (String) -> Void
    private let segment: (String) -> Void
    private let fin: () -> Void

    init(partiel: @escaping (String) -> Void,
         segment: @escaping (String) -> Void,
         fin: @escaping () -> Void) {
        self.partiel = partiel
        self.segment = segment
        self.fin = fin
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask,
                               didHypothesizeTranscription transcription: SFTranscription) {
        partiel(transcription.formattedString)
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask,
                               didFinishRecognition recognitionResult: SFSpeechRecognitionResult) {
        segment(recognitionResult.bestTranscription.formattedString)
    }

    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {
        fin()
    }

    func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask) {
        fin()
    }
}

/// La première hypothèse passe immédiatement. Ensuite on ne redessine
/// que la carte, au plus huit fois par seconde, sans filtrer le texte final.
struct ApercusDictee {
    private var dernier: ContinuousClock.Instant?

    mutating func actualiser(a instant: ContinuousClock.Instant) -> Bool {
        if let dernier, dernier.duration(to: instant) < .milliseconds(125) { return false }
        dernier = instant
        return true
    }
}

// MARK: - Recollage des segments de transcription

/// Recolle les segments d'une transcription de fichier.
///
/// Le recognizer SUR APPAREIL redémarre sa transcription après chaque silence :
/// les partiels grandissent, puis repartent presque de zéro sur la phrase
/// suivante, et le « final » ne couvre que la dernière. Cette classe archive le
/// segment courant dès que le texte cesse d'être une révision du précédent
/// (il devient nettement plus court : nouveau départ), puis recolle le tout.
/// Le chemin SERVEUR (partiels cumulés sur tout le fichier, un seul final)
/// traverse sans doublon : chaque nouveau texte y prolonge le précédent.
final class TranscriptionCumul: @unchecked Sendable {
    private var segments: [String] = []
    private var courant: String = ""

    /// Un nouveau texte du recognizer (partiel ou final).
    func integrer(_ texte: String, final: Bool) {
        let propre = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !propre.isEmpty else {
            if final { archiverCourant() }
            return
        }
        // Redémarrage : le texte retombe à moins de la moitié du courant —
        // une révision garde une longueur comparable, un nouveau départ non.
        if courant.count > 12, propre.count * 2 < courant.count {
            archiverCourant()
        }
        courant = propre
        if final { archiverCourant() }
    }

    /// Le texte recollé. Un final cumulatif (serveur) qui répète le segment
    /// précédent en préfixe le remplace au lieu de le dupliquer.
    func texteFinal() -> String {
        var tous = segments
        if !courant.isEmpty { tous.append(courant) }
        var sortie: [String] = []
        for segment in tous {
            if let dernier = sortie.last, segment.hasPrefix(dernier) {
                sortie[sortie.count - 1] = segment
            } else if let dernier = sortie.last, dernier == segment || dernier.hasSuffix(segment) {
                continue
            } else {
                sortie.append(segment)
            }
        }
        return sortie.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func archiverCourant() {
        guard !courant.isEmpty else { return }
        segments.append(courant)
        courant = ""
    }
}
