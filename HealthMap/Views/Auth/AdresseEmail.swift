import Foundation

// MARK: - L'adresse e-mail tapée à la connexion

/// Une adresse mal écrite se voit AVANT l'envoi : le serveur, lui, répond la
/// même phrase que pour un mot de passe faux, et la personne cherche au
/// mauvais endroit.
enum AdresseEmail {

    /// Sans les espaces d'un copier-coller ni la majuscule du clavier.
    static func nettoyee(_ texte: String) -> String {
        texte.filter { !$0.isWhitespace }.lowercased()
    }

    /// « quelqu'un@quelque-part.fr ». Volontairement large : seul un vrai oubli
    /// est refusé, jamais une adresse rare.
    static func estValide(_ texte: String) -> Bool {
        let parties = nettoyee(texte).split(separator: "@", omittingEmptySubsequences: false)
        guard parties.count == 2, !parties[0].isEmpty else { return false }
        let domaine = parties[1].split(separator: ".", omittingEmptySubsequences: false)
        return domaine.count >= 2 && domaine.allSatisfy { !$0.isEmpty } && (domaine.last?.count ?? 0) >= 2
    }

    /// L'adresse corrigée quand le domaine est une faute de frappe connue.
    /// Proposée, jamais imposée.
    static func proposition(_ texte: String) -> String? {
        let adresse = nettoyee(texte)
        guard let arobase = adresse.lastIndex(of: "@") else { return nil }
        let domaine = String(adresse[adresse.index(after: arobase)...])
        guard let juste = fautes[domaine] else { return nil }
        return String(adresse[...arobase]) + juste
    }

    private static let fautes: [String: String] = [
        "gmial.com": "gmail.com", "gmai.com": "gmail.com", "gmal.com": "gmail.com",
        "gnail.com": "gmail.com", "gamil.com": "gmail.com", "gmail.con": "gmail.com",
        "gmail.co": "gmail.com", "gmail.fr": "gmail.com", "gmail.cm": "gmail.com",
        "hotmial.com": "hotmail.com", "hotmail.con": "hotmail.com", "hotmal.com": "hotmail.com",
        "hotmial.fr": "hotmail.fr", "outlok.com": "outlook.com", "outlook.con": "outlook.com",
        "outlok.fr": "outlook.fr", "yaho.fr": "yahoo.fr", "yahou.fr": "yahoo.fr",
        "yahoo.con": "yahoo.com", "icloud.con": "icloud.com", "iclod.com": "icloud.com",
        "orage.fr": "orange.fr", "orang.fr": "orange.fr", "wanado.fr": "wanadoo.fr",
        "wanadoo.com": "wanadoo.fr", "laposte.fr": "laposte.net", "lapost.net": "laposte.net",
    ]
}

// MARK: - Ce qu'on propose après un refus

/// Un refus ne laisse pas la personne seule devant une phrase : quand la suite
/// est évidente, elle est à un toucher.
enum SuiteDuRefus: Equatable {
    case seConnecter
    case motDePasseOublie
    case aucune

    init(apres message: String) {
        if message.contains("existe déjà") || message.contains("déjà utilisé")
            || message.contains("mail de confirmation") {
            self = .seConnecter
        } else if message.contains("mot de passe incorrect") {
            self = .motDePasseOublie
        } else {
            self = .aucune
        }
    }

    var libelle: String {
        switch self {
        case .seConnecter: return "Me connecter avec cet email"
        case .motDePasseOublie: return "Choisir un nouveau mot de passe"
        case .aucune: return ""
        }
    }
}
