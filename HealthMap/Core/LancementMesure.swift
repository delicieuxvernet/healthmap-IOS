import Foundation
import Darwin

/// Chiffre le lancement : du démarrage du processus au premier écran utile
/// (le Journal si la personne est connectée, la connexion sinon). La dernière valeur est gardée
/// pour le badge de build du Profil, afin qu'on puisse la citer.
enum LancementMesure {
    private static let cle = "kiwio_derniere_duree_lancement"
    private static var termine = false

    /// Heure de démarrage du processus (noyau), ou `nil` si indisponible.
    private static var demarrageProcessus: Date? {
        var info = kinfo_proc()
        var taille = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &taille, nil, 0) == 0 else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }

    /// À appeler une seule fois, quand le premier écran utile est affiché.
    @MainActor
    static func terminer() {
        guard !termine, let debut = demarrageProcessus else { return }
        termine = true
        let duree = Date().timeIntervalSince(debut)
        // Une valeur aberrante (processus resté en veille avant l'affichage) ne
        // dit rien du lancement : on ne la garde pas.
        guard duree > 0, duree < 30 else { return }
        UserDefaults.standard.set(duree, forKey: cle)
    }

    /// « lancement 1,2 s », ou `nil` tant qu'aucun lancement n'a été mesuré.
    static var libelle: String? {
        let d = UserDefaults.standard.double(forKey: cle)
        guard d > 0 else { return nil }
        let format = d.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))
        return "lancement\u{00A0}\(format)\u{00A0}s"
    }
}
