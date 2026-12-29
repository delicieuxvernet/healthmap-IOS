import AVFoundation
import SwiftUI
import UIKit

// MARK: - Caméra système (UIImagePickerController)
/// Prise de photo directe pour le scan repas — complète la galerie
/// (PhotosPicker) qui était jusqu'ici le seul chemin (retour build 319).
/// PhotosPicker ne propose PAS l'appareil photo : il faut passer par
/// UIImagePickerController avec sourceType .camera.
///
/// Accès refusé : iOS montrait un écran noir, sans un mot. On le dit, avec les
/// deux façons d'avancer.
struct CameraPicker: View {
    private let onPhoto: (UIImage) -> Void
    /// « Choisir une photo » à la place : l'écran se ferme, puis l'appelant
    /// ouvre la galerie. `nil` : l'écran n'offre pas cette sortie.
    private let onGalerie: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var acces = AVCaptureDevice.authorizationStatus(for: .video)

    /// L'image telle que l'appareil la rend : à l'appelant de l'encoder.
    init(onPhoto: @escaping (UIImage) -> Void, onGalerie: (() -> Void)? = nil) {
        self.onPhoto = onPhoto
        self.onGalerie = onGalerie
    }

    /// Le JPEG de la photo.
    init(onCapture: @escaping (Data) -> Void) {
        // q0.95 : ce JPEG n'est qu'un transport, la lecture ré-encode derrière.
        // Compresser fort ici cumulait deux pertes successives.
        self.init(onPhoto: { image in
            if let data = image.jpegData(compressionQuality: 0.95) { onCapture(data) }
        })
    }

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Group {
            switch acces {
            case .authorized:
                AppareilPhoto(onPhoto: onPhoto, fermer: { dismiss() })
                    .ignoresSafeArea()
            case .notDetermined:
                Color.black
                    .ignoresSafeArea()
                    .task {
                        let accorde = await AVCaptureDevice.requestAccess(for: .video)
                        acces = accorde ? .authorized : .denied
                    }
            default:
                refus
            }
        }
        // De retour des Réglages : l'accès vient peut-être d'être donné.
        .onChange(of: phase) { _, nouvelle in
            if nouvelle == .active { acces = AVCaptureDevice.authorizationStatus(for: .video) }
        }
    }

    // Tout au centre : les appelants posent la caméra bord à bord, un bouton en
    // haut passerait sous l'heure.
    private var refus: some View {
        ZStack {
            Color.dsFond.ignoresSafeArea()
            VStack(spacing: 12) {
                DSTuileIcone(icone: "camera.fill", taille: 64)
                Text("L'appareil photo est bloqué")
                    .font(.dsSection)
                    .foregroundStyle(Color.dsTexte)
                    .accessibilityAddTraits(.isHeader)
                Text("Autorise-le dans les réglages de l'iPhone pour photographier ton repas.")
                    .font(.dsCorps)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                DSCapsuleButton(titre: "Ouvrir les réglages") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .padding(.top, 12)
                if let onGalerie {
                    lien("Choisir une photo") {
                        onGalerie()
                        dismiss()
                    }
                }
                lien("Fermer") { dismiss() }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, DS.marge)
        }
    }

    private func lien(_ titre: String, action: @escaping () -> Void) -> some View {
        Button(titre, action: action)
            .font(.dsSousTitreFort)
            .foregroundStyle(Color.dsAccent)
            .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
    }
}

/// L'appareil photo d'iOS, une fois l'accès donné.
private struct AppareilPhoto: UIViewControllerRepresentable {
    let onPhoto: (UIImage) -> Void
    let fermer: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: AppareilPhoto

        init(_ parent: AppareilPhoto) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage { parent.onPhoto(image) }
            parent.fermer()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.fermer()
        }
    }
}
