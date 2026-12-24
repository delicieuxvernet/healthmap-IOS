import UIKit
import XCTest
@testable import HealthMap

/// La photo d'un repas, du choix jusqu'au bouton « Analyser » : aucun appel
/// réseau, aucune analyse.
@MainActor
final class PhotoRepasTests: XCTestCase {

    private func jpeg(_ largeur: CGFloat, _ hauteur: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let taille = CGSize(width: largeur, height: hauteur)
        return UIGraphicsImageRenderer(size: taille, format: format).jpegData(withCompressionQuality: 0.8) { contexte in
            UIColor.orange.setFill()
            contexte.fill(CGRect(origin: .zero, size: taille))
        }
    }

    private func attendreLaFin(_ viewModel: MealScanViewModel) async throws {
        for _ in 0..<200 where viewModel.photoEnPreparation {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(viewModel.photoEnPreparation, "L'attente ne doit jamais rester à l'écran")
    }

    func testUnePhotoArriveAvecSonApercuReduit() async throws {
        let viewModel = MealScanViewModel()
        viewModel.recevoirPhoto(jpeg(2400, 3200))
        XCTAssertTrue(viewModel.photoEnPreparation, "La page doit réagir tout de suite")
        try await attendreLaFin(viewModel)

        XCTAssertNotNil(viewModel.selectedImage)
        let apercu = try XCTUnwrap(viewModel.apercuPhoto)
        XCTAssertLessThanOrEqual(max(apercu.size.width, apercu.size.height) * apercu.scale, 1201)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testUnePhotoIllisibleLeDit() async throws {
        let viewModel = MealScanViewModel()
        viewModel.recevoirPhoto(Data([0, 1, 2, 3]))
        try await attendreLaFin(viewModel)

        XCTAssertNil(viewModel.selectedImage)
        XCTAssertNotNil(viewModel.errorMessage, "Un échec ne doit plus passer en silence")
    }

    func testLaMemePhotoPeutEtreRechoisie() async throws {
        let viewModel = MealScanViewModel()
        let photo = jpeg(800, 600)
        viewModel.recevoirPhoto(photo)
        try await attendreLaFin(viewModel)
        viewModel.reset()
        XCTAssertNil(viewModel.selectedImage)
        XCTAssertNil(viewModel.apercuPhoto)

        viewModel.recevoirPhoto(photo)
        try await attendreLaFin(viewModel)
        XCTAssertEqual(viewModel.selectedImage, photo)
    }

    func testRetirerPendantLAttenteNeLaissePasLaPhotoRevenir() async throws {
        let viewModel = MealScanViewModel()
        viewModel.recevoirPhoto(jpeg(2400, 3200))
        viewModel.reset()
        XCTAssertFalse(viewModel.photoEnPreparation)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(viewModel.selectedImage)
        XCTAssertNil(viewModel.apercuPhoto)
    }
}
