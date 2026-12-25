import Metal
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Le ciel du film : les anneaux, l'horizon, le soleil
//
// Tout ce qui brille est calculé par la carte graphique, pixel par pixel : le
// même calcul que le film de référence, écrit en Metal. La sortie est
// prémultipliée (opacité = la composante la plus vive), donc la lumière
// s'ajoute aux clips posés dessous sans jamais les assombrir.
//
// Le programme est compilé au lancement du film (`makeLibrary(source:)`) et non
// à la compilation de l'app : la CI n'a pas à embarquer l'outil Metal de Xcode,
// que les Xcode récents livrent à part.

/// La carte graphique et le programme, préparés une fois.
final class FilmCielMoteur {
    static let partage = FilmCielMoteur()

    let device: MTLDevice
    private let file: MTLCommandQueue
    private let programme: MTLRenderPipelineState

    /// `nil` : pas de carte graphique utilisable, le film ne se joue pas.
    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let file = device.makeCommandQueue() else { return nil }
        do {
            let bibliotheque = try device.makeLibrary(source: Self.source, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = bibliotheque.makeFunction(name: "film_sommet")
            d.fragmentFunction = bibliotheque.makeFunction(name: "film_ciel")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            programme = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            AppLogger.analysis.report(error, context: "Ciel du film")
            return nil
        }
        self.device = device
        self.file = file
    }

    /// Les réglages d'une image, dans l'ordre où le programme les lit.
    /// `taille` : la zone dessinée en pixels ; `largeur` : une largeur d'écran
    /// du film, en pixels.
    static func reglages(_ e: FilmEtat, _ cadre: FilmCadre, taille: CGSize, largeur: CGFloat, instant: Double) -> [Float] {
        var r: [Float] = [Float(taille.width), Float(taille.height), Float(largeur), Float(instant.truncatingRemainder(dividingBy: 7))]
        let i = cadre.inverse
        // Trois lignes de l'homographie, chacune suivie d'une valeur seule.
        r += [Float(i[0]), Float(i[1]), Float(i[2]), Float(e.etendue)]
        r += [Float(i[3]), Float(i[4]), Float(i[5]), Float(e.nuit)]
        r += [Float(i[6]), Float(i[7]), Float(i[8]), 0]
        r += [Float(e.horizon.x), Float(e.horizon.y), Float(e.horizon.z), Float(e.horizon.w)]
        r += [Float(e.soleil.x), Float(e.soleil.y), Float(e.soleil.z), Float(e.soleil.w)]
        for n in 0..<5 {
            guard n < e.anneaux.count else { r += [0, 0, 1, 0.001, 0, 0, 0, 0, 1, 1, 1, 0]; continue }
            let a = e.anneaux[n]
            r += [Float(a.x), Float(a.y), Float(a.rayon), Float(a.epaisseur)]
            r += [Float(a.rotation), Float(a.part), Float(a.eclat), Float(a.piste)]
            r += [Float(a.teinte.x), Float(a.teinte.y), Float(a.teinte.z), 0]
        }
        return r
    }

    func dessine(_ reglages: [Float], sur texture: MTLTexture) -> MTLCommandBuffer? {
        let passe = MTLRenderPassDescriptor()
        passe.colorAttachments[0].texture = texture
        passe.colorAttachments[0].loadAction = .dontCare
        passe.colorAttachments[0].storeAction = .store
        guard let commande = file.makeCommandBuffer(), let crayon = commande.makeRenderCommandEncoder(descriptor: passe) else { return nil }
        crayon.setRenderPipelineState(programme)
        crayon.setFragmentBytes(reglages, length: reglages.count * MemoryLayout<Float>.stride, index: 0)
        crayon.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        crayon.endEncoding()
        return commande
    }

    /// Une image fixe, hors écran : les aperçus des tests.
    func image(_ reglages: [Float], taille: CGSize) -> CGImage? {
        let l = Int(taille.width), h = Int(taille.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: l, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d), let commande = dessine(reglages, sur: texture) else { return nil }
        commande.commit()
        commande.waitUntilCompleted()
        var octets = [UInt8](repeating: 0, count: l * h * 4)
        texture.getBytes(&octets, bytesPerRow: l * 4, from: MTLRegionMake2D(0, 0, l, h), mipmapLevel: 0)
        guard let source = CGDataProvider(data: Data(octets) as CFData), let espace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: l, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: l * 4, space: espace,
                       bitmapInfo: info, provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Anneau { float4 g; float4 v; float4 k; };
    struct Reglages { float4 taille; float4 m0; float4 m1; float4 m2; float4 hz; float4 so; Anneau an[5]; };

    vertex float4 film_sommet(uint i [[vertex_id]]) {
        return float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0.0, 1.0);
    }

    static float hasard(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }

    fragment float4 film_ciel(float4 pos [[position]], constant Reglages &R [[buffer(0)]]) {
        const float TAU = 6.2831853;
        float larg = R.taille.z;
        float2 e = float2(pos.x - 0.5 * R.taille.x, 0.5 * R.taille.y - pos.y) / larg;
        float3 q3 = float3(e, 1.0);
        float3 pc = float3(dot(R.m0.xyz, q3), dot(R.m1.xyz, q3), dot(R.m2.xyz, q3));
        float2 p = pc.xy / pc.z;
        float px = 1.2 / larg;
        float3 L = float3(0.0);

        // Les anneaux : le trait, trois halos, la piste.
        for (int i = 0; i < 5; i++) {
            float4 g = R.an[i].g, v = R.an[i].v;
            if (v.z + v.w < 0.002) continue;
            float2 q = p - g.xy;
            float ln = length(q);
            float a = atan2(q.x, q.y) + v.x;
            a -= TAU * floor(a / TAU);
            float f = v.y * TAU;
            float dc = min(length(q - g.z * float2(sin(-v.x), cos(-v.x))), length(q - g.z * float2(sin(f - v.x), cos(f - v.x))));
            float dr = abs(ln - g.z);
            float d = (a < f ? dr : dc) - g.w;
            float b = max(d, 0.0);
            // smoothstep à bornes inversées n'est pas défini en Metal : 1 - smoothstep.
            L += R.an[i].k.xyz * v.z * (1.5 * (1.0 - smoothstep(-px, px, d)) + 0.42 * exp(-b / 0.010) + 0.17 * exp(-b / 0.045) + 0.05 * exp(-b / 0.16));
            L += float3(0.9, 0.78, 0.66) * v.w * 0.075 * (1.0 - smoothstep(-px, px, dr - g.w));
        }

        // L'horizon : le même cercle, regardé de près (l'air dehors, la nuit dedans).
        float4 hz = R.hz, so = R.so;
        float etendue = R.m0.w, nuit = R.m1.w;
        float dh = length(p - hz.xy) - hz.z;
        float haut = step(0.0, dh), hd = max(dh, 0.0), bd = max(-dh, 0.0), ex = p.x - hz.x;
        float fx = exp(-ex * ex / (etendue * etendue)), I = 0.0;
        if (hz.w > 0.001) {
            I += haut * fx * (1.9 * exp(-hd / 0.006) + 0.95 * exp(-hd / 0.030) + 0.42 * exp(-hd / 0.11) + 0.20 * exp(-hd / 0.34));
            I += (1.0 - haut) * fx * (0.9 * exp(-bd / 0.0035) + 0.16 * exp(-bd / 0.05) + 0.05 * exp(-bd / 0.22));
            I *= hz.w;
        }

        // Le soleil, caché par l'horizon quand il est dessous.
        if (so.w > 0.001) {
            float dS = length(p - so.xy), sr = so.z, z = sr / 0.0235, la = min(1.0, hz.w);
            float cache = hz.w > 0.001 ? mix(1.0, mix(0.30, 1.0, haut), la) : 1.0;
            float disque = hz.w > 0.001 ? mix(1.0, smoothstep(-0.0008, 0.0006, dh), la) : 1.0;
            float hs = max(dS - sr, 0.0);
            I += so.w * (cache * 1.5 * (0.55 * exp(-hs / (0.030 * sqrt(z))) + 0.26 * exp(-hs / (0.10 * sqrt(z))) + 0.12 * exp(-dS / 0.34)) * mix(1.0, 0.6, smoothstep(2.0, 10.0, z))
                + mix(9.0, 1.55, smoothstep(1.6, 10.0, z)) * (1.0 - smoothstep(sr * 0.94 - 0.001, sr * 1.12 + 0.001, dS)) * disque);
        }

        L += I * float3(3.0, 1.12, 0.34);
        float3 col = pow(1.0 - exp(-L), float3(1.06));
        col += nuit * float3(0.020, 0.009, 0.005) * (1.0 - col);
        // Un grain imperceptible : sans lui, les dégradés sombres font des marches.
        if (nuit > 0.001) col += (hasard(pos.xy + R.taille.w) - 0.5) / 170.0;
        col = clamp(col, 0.0, 1.0);
        return float4(col, max(col.r, max(col.g, col.b)));
    }
    """
}

/// Le ciel à l'écran. Il se présente dans la même transaction que SwiftUI :
/// l'anneau reste collé au bord du cercle qui découvre un clip.
struct FilmCielCouche: UIViewRepresentable {
    let etat: FilmEtat
    let cadre: FilmCadre
    let instant: Double

    func makeUIView(context: Context) -> FilmCielVue { FilmCielVue() }

    func updateUIView(_ vue: FilmCielVue, context: Context) {
        vue.montre(etat, cadre, instant)
    }
}

final class FilmCielVue: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer? { layer as? CAMetalLayer }
    private var derniere: (FilmEtat, FilmCadre, Double)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        guard let metal else { return }
        metal.device = FilmCielMoteur.partage?.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.framebufferOnly = true
        metal.presentsWithTransaction = true
        // Deux pixels par point suffisent à une lumière douce : moitié moins
        // de travail qu'à trois, sans différence visible.
        metal.contentsScale = 2
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let taille = CGSize(width: bounds.width * 2, height: bounds.height * 2)
        guard let metal, taille.width > 0, metal.drawableSize != taille else { return }
        metal.drawableSize = taille
        if let derniere { montre(derniere.0, derniere.1, derniere.2) }
    }

    func montre(_ etat: FilmEtat, _ cadre: FilmCadre, _ instant: Double) {
        derniere = (etat, cadre, instant)
        guard let metal, metal.drawableSize.width > 1, let moteur = FilmCielMoteur.partage, let toile = metal.nextDrawable() else { return }
        let taille = metal.drawableSize
        let reglages = FilmCielMoteur.reglages(etat, cadre, taille: taille, largeur: taille.width, instant: instant)
        guard let commande = moteur.dessine(reglages, sur: toile.texture) else { return }
        commande.commit()
        commande.waitUntilScheduled()
        toile.present()
    }
}
