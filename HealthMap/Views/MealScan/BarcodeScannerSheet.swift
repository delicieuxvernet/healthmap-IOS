import SwiftUI
import UIKit
import AVFoundation

// MARK: - Scanner de code-barres (EAN-13 / EAN-8 / UPC-E)
//
// Rétabli le 29 juil. 2026 : l'entrée code-barres avait disparu de l'app avec
// l'ancien écran Scan (qui, lui, ne scannait rien — c'était une saisie manuelle
// du code). Ici la caméra lit le code, et le produit est résolu par le MÊME
// chemin que la recherche texte : `off:<code>` → `foodDetail(id:)` → portion.
// Aucun second moteur produit à maintenir.
//
// - Caméra refusée : on l'explique et on propose les Réglages, on ne bloque pas.
// - Un seul code est renvoyé : dès la première lecture la session s'arrête, pour
//   éviter dix callbacks pendant que le doigt cherche le bouton.
//
// Verre liquide (2 octobre 2026) : la feuille est en verre. Tant que la caméra
// n'est pas autorisée, l'explication tient dans une carte de verre (icône dans
// sa pastille, action en verre vert). Caméra ouverte, l'image occupe tout et
// seule la consigne flotte, dans une capsule de verre sombre.
struct BarcodeScannerSheet: View {
    /// Appelé une seule fois, avec le code lu.
    let onCode: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var autorisation: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    /// L'accès est donné, mais aucune caméra ne répond : l'image restait noire.
    @State private var cameraEnPanne = false

    var body: some View {
        NavigationStack {
            ZStack {
                switch autorisation {
                case .authorized where cameraEnPanne:
                    panne
                case .authorized:
                    // Le noir ne sert que sous l'image, le temps que la
                    // session démarre : les deux autres états sont en verre.
                    Color.black.ignoresSafeArea()
                    BarcodeCameraView(onCode: { code in
                        onCode(code)
                        dismiss()
                    }, onPanne: { cameraEnPanne = true })
                    .ignoresSafeArea()
                    viseur
                case .notDetermined:
                    demande
                default:
                    refus
                }
            }
            .navigationTitle("Scanner un code-barres")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .verreFeuille()
        // iOS pose sa question tout de suite : « Autoriser la caméra » était un
        // toucher de plus, pour arriver à la même question.
        .task {
            guard autorisation == .notDetermined else { return }
            await demanderLAcces()
        }
        // De retour des Réglages.
        .onChange(of: phase) { _, nouvelle in
            if nouvelle == .active { autorisation = AVCaptureDevice.authorizationStatus(for: .video) }
        }
    }

    private func demanderLAcces() async {
        _ = await AVCaptureDevice.requestAccess(for: .video)
        autorisation = AVCaptureDevice.authorizationStatus(for: .video)
    }

    /// Cadre de visée + consigne. Purement décoratif : la lecture se fait sur
    /// toute l'image, le cadre sert à viser.
    private var viseur: some View {
        VStack(spacing: 14) {
            Spacer()
            RoundedRectangle(cornerRadius: Verre.rayonCarte, style: .continuous)
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 3)
                .frame(width: 260, height: 150)
            // Verre sombre : la consigne doit rester lisible quel que soit ce
            // que la caméra voit (un emballage blanc comme une table noire).
            Text("Vise le code-barres du produit")
                .font(.dsSousTitreFort)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.4), lineWidth: 0.5)
                )
                .environment(\.colorScheme, .dark)
            Spacer()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var demande: some View {
        etat(symbole: "barcode.viewfinder",
             titre: "La caméra lit le code",
             texte: "Autorise-la : l'image reste sur ton téléphone.") {
            DSCapsuleButton(titre: "Autoriser la caméra", hauteur: Verre.hauteurAction) {
                Task { await demanderLAcces() }
            }
        }
    }

    private var refus: some View {
        etat(symbole: "video.slash.fill",
             titre: "La caméra est bloquée",
             texte: "Autorise-la dans les réglages de l'iPhone. Tu peux aussi chercher le produit par son nom.") {
            DSCapsuleButton(titre: "Ouvrir les réglages", hauteur: Verre.hauteurAction) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        }
    }

    private var panne: some View {
        etat(symbole: "video.slash.fill",
             titre: "La caméra ne répond pas",
             texte: "Une autre app l'utilise peut-être. Ferme cet écran et réessaie, ou cherche le produit par son nom.") {
            DSCapsuleButton(titre: "Fermer", hauteur: Verre.hauteurAction) { dismiss() }
        }
    }

    /// Un état sans caméra : l'icône dans sa pastille, l'explication, puis
    /// l'action.
    private func etat<Action: View>(symbole: String, titre: String, texte: String,
                                    @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: 12) {
            DSTuileIcone(icone: symbole, taille: 64)
            Text(titre)
                .font(.dsSection)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            Text(texte)
                .font(.dsCorps)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
            action()
                .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.marge)
    }
}

// MARK: - Couche caméra

/// `AVCaptureMetadataOutput` plutôt que `DataScannerViewController` : le premier
/// marche sur tous les appareils supportés par l'app, le second exige le Neural
/// Engine et se serait tu sur les iPhone les plus anciens encore sous iOS 17.
private struct BarcodeCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onPanne: () -> Void

    func makeUIViewController(context: Context) -> BarcodeCameraController {
        let controller = BarcodeCameraController()
        controller.onCode = onCode
        controller.onPanne = onPanne
        return controller
    }

    func updateUIViewController(_ controller: BarcodeCameraController, context: Context) {}
}

final class BarcodeCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onPanne: (() -> Void)?

    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    /// La session démarre et s'arrête hors du thread principal (exigence
    /// AVFoundation : `startRunning` bloque).
    private let queue = DispatchQueue(label: "fr.healthmap.barcode.session")
    private var aDéjàRenvoyé = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // Au tour suivant : la vue est en train de se poser.
        if !configurer() {
            DispatchQueue.main.async { [weak self] in self?.onPanne?() }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        queue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    /// `false` : aucune caméra utilisable.
    private func configurer() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return false }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        // Types posés APRÈS l'ajout à la session : avant, la liste des types
        // disponibles est vide et l'affectation lève une exception.
        output.metadataObjectTypes = [.ean13, .ean8, .upce]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        return true
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !aDéjàRenvoyé,
              let objet = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = objet.stringValue?.trimmingCharacters(in: .whitespaces),
              !code.isEmpty else { return }
        aDéjàRenvoyé = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        onCode?(code)
    }
}
