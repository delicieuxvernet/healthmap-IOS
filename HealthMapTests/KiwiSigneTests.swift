import ImageIO
import UIKit
import XCTest
@testable import HealthMap

final class KiwiSigneTests: XCTestCase {
    private var catalogue: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("HealthMap/Resources/Assets.xcassets")
    }

    /// Lit le fichier tel quel. `UIImage(contentsOfFile:)` irait chercher la
    /// variante @3x voisine sur un simulateur 3x : on passe par ImageIO.
    private func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Lit un pixel (RVB) d'une image.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int)? {
        var octets = [UInt8](repeating: 0, count: 4)
        guard let contexte = CGContext(data: &octets, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        contexte.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (Int(octets[0]), Int(octets[1]), Int(octets[2]))
    }

    private func proche(_ a: (Int, Int, Int)?, _ hex: String, tolerance: Int = 6) -> Bool {
        guard let a else { return false }
        let v = Int(hex, radix: 16) ?? 0
        return abs(a.0 - (v >> 16 & 0xFF)) <= tolerance && abs(a.1 - (v >> 8 & 0xFF)) <= tolerance
            && abs(a.2 - (v & 0xFF)) <= tolerance
    }

    private var identite: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Partage/Identite.xcassets")
    }

    /// Des points à l'intérieur des aplats, à distance des contours lissés.
    private func verifierOiseau(_ dessin: CGImage, cote: Int, fichier: String) {
        XCTAssertEqual(dessin.width, cote, fichier)
        XCTAssertEqual(dessin.height, cote, fichier)
        func couleur(_ x: Int, _ y: Int) -> (Int, Int, Int)? {
            pixel(dessin, x: x * cote / 100, y: y * cote / 100)
        }
        XCTAssertTrue(proche(couleur(50, 50), "083E34"), "plumage · \(fichier)")
        XCTAssertTrue(proche(couleur(76, 49), "FF7A20"), "bec · \(fichier)")
        XCTAssertTrue(proche(couleur(15, 22), "FFF5D9"), "fond · \(fichier)")
        XCTAssertTrue(proche(couleur(31, 82), "FFF5D9"), "sans pattes · \(fichier)")
    }

    func testIconeAppleOpaqueAvecFruitAuSol() throws {
        let fichier = "AppIcon.appiconset/AppIcon.png"
        let icone = try XCTUnwrap(image(catalogue.appendingPathComponent(fichier)))
        verifierOiseau(icone, cote: 1024, fichier: fichier)
        XCTAssertTrue([.none, .noneSkipLast, .noneSkipFirst].contains(icone.alphaInfo))
        XCTAssertTrue(proche(pixel(icone, x: 8, y: 8), "FFF5D9"))
        XCTAssertTrue(proche(pixel(icone, x: 646, y: 392), "FFF5D9"), "œil")
        XCTAssertTrue(proche(pixel(icone, x: 891, y: 661), "B1E849"), "fruit")
        XCTAssertTrue(proche(pixel(icone, x: 819, y: 737), "547735"), "peau")
    }

    func testLancementAppEtWidgetsAuxTroisEchelles() throws {
        for (suffixe, echelle) in [("", 1), ("@2x", 2), ("@3x", 3)] {
            for (base, nom, taille) in [(catalogue, "LaunchSigne", 72), (identite, "OiseauKiwio", 120)] {
                let fichier = "\(nom).imageset/\(nom)\(suffixe).png"
                let dessin = try XCTUnwrap(image(base.appendingPathComponent(fichier)), fichier)
                verifierOiseau(dessin, cote: taille * echelle, fichier: fichier)
            }
            let masque = "OiseauKiwioMono.imageset/OiseauKiwioMono\(suffixe).png"
            let mono = try XCTUnwrap(image(identite.appendingPathComponent(masque)), masque)
            XCTAssertEqual(mono.width, 32 * echelle)
            XCTAssertEqual(mono.height, mono.width)
            XCTAssertTrue(proche(pixel(mono, x: 1, y: 1), "000000"), "fond transparent")
            XCTAssertTrue(proche(pixel(mono, x: mono.width / 2, y: mono.height / 2), "083E34"))
        }
    }

    @MainActor
    func testLeCatalogueCompileContientLesTroisRessources() throws {
        XCTAssertNotNil(UIImage(named: "OiseauKiwio"))
        XCTAssertNotNil(UIImage(named: "OiseauKiwioMono"))
        XCTAssertEqual(try XCTUnwrap(UIImage(named: "LaunchSigne")).size, CGSize(width: 72, height: 72))
    }
}
