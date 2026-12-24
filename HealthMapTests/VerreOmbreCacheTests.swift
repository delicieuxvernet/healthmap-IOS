import SwiftUI
import XCTest
@testable import HealthMap

/// L'ombre des plaques de verre, dessinée une fois puis étirée.
@MainActor
final class VerreOmbreCacheTests: XCTestCase {
    private let ombre = VerreOmbre(couleur: Color.black.opacity(0.5), rayon: 8, y: 6)

    private func alpha(_ image: UIImage, x: CGFloat, y: CGFloat) throws -> CGFloat {
        let source = try XCTUnwrap(image.cgImage)
        var pixel: [UInt8] = [0, 0, 0, 0]
        let contexte = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let px = (x * image.scale).rounded(.down)
        let py = (y * image.scale).rounded(.down)
        // Repère de Core Graphics : l'axe vertical monte.
        contexte.draw(source, in: CGRect(x: -px, y: py - CGFloat(source.height) + 1,
                                         width: CGFloat(source.width), height: CGFloat(source.height)))
        return CGFloat(pixel[3]) / 255
    }

    func testRienSousLaPlaqueEtLOmbreTombeVersLeBas() throws {
        let forme = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let dessin = try XCTUnwrap(VerreOmbreCache.dessin(
            forme: forme, ombre: ombre, taille: CGSize(width: 361, height: 180), echelle: 2))
        let marge = VerreOmbreCache.marge(ombre)
        let image = dessin.image
        let centre = image.size.width / 2
        XCTAssertEqual(try alpha(image, x: centre, y: image.size.height / 2), 0, accuracy: 0.01,
                       "le verre est translucide : rien ne doit se voir dessous")
        let bas = try alpha(image, x: centre, y: image.size.height - marge + 2)
        let haut = try alpha(image, x: centre, y: marge - 3)
        XCTAssertGreaterThan(bas, 0.2)
        XCTAssertGreaterThan(bas, haut + 0.1)
        XCTAssertEqual(try alpha(image, x: 1, y: 1), 0, accuracy: 0.01, "l'ombre s'éteint avant le bord")
    }

    func testLesCartesDeTaillesDifferentesPartagentLeMemeDessin() throws {
        let forme = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let a = try XCTUnwrap(VerreOmbreCache.dessin(forme: forme, ombre: ombre, taille: CGSize(width: 361, height: 180), echelle: 3))
        let b = try XCTUnwrap(VerreOmbreCache.dessin(forme: forme, ombre: ombre, taille: CGSize(width: 170, height: 420), echelle: 3))
        XCTAssertTrue(a.image === b.image)
        // La partie étirable existe, et les bords tiennent dans l'image.
        XCTAssertLessThan(a.bords.leading + a.bords.trailing, a.image.size.width)
        XCTAssertLessThan(a.bords.top + a.bords.bottom, a.image.size.height)
    }

    func testUneCapsuleGardeSaHauteurEtNEtireQueSaLargeur() throws {
        let forme = Capsule(style: .continuous)
        let a = try XCTUnwrap(VerreOmbreCache.dessin(forme: forme, ombre: ombre, taille: CGSize(width: 130, height: 44), echelle: 3))
        let b = try XCTUnwrap(VerreOmbreCache.dessin(forme: forme, ombre: ombre, taille: CGSize(width: 220, height: 44), echelle: 3))
        let c = try XCTUnwrap(VerreOmbreCache.dessin(forme: forme, ombre: ombre, taille: CGSize(width: 220, height: 56), echelle: 3))
        XCTAssertTrue(a.image === b.image)
        XCTAssertFalse(b.image === c.image)
        XCTAssertEqual(a.image.size.height, 44 + 2 * VerreOmbreCache.marge(ombre), accuracy: 0.5)
    }

    func testUneTailleNulleNeDessineRien() {
        XCTAssertNil(VerreOmbreCache.dessin(forme: Circle(), ombre: ombre, taille: .zero, echelle: 3))
    }
}
