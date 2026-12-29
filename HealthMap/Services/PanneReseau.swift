import Foundation

/// Dit si une erreur vient de la connexion, même emballée par une autre
/// erreur. Sert à ne jamais accuser le produit, la photo ou la personne quand
/// c'est le réseau qui manque.
enum PanneReseau {
    static func code(_ erreur: Error) -> URLError.Code? {
        var courante: NSError? = erreur as NSError
        // Quelques couches au plus : une erreur qui se contient elle-même ne
        // doit pas tourner sans fin.
        for _ in 0..<5 {
            guard let vue = courante else { return nil }
            if vue.domain == NSURLErrorDomain { return URLError.Code(rawValue: vue.code) }
            courante = vue.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    /// Rien n'est parti : pas de réseau, ou serveur introuvable.
    static func estHorsLigne(_ erreur: Error) -> Bool {
        guard let code = code(erreur) else { return false }
        let horsLigne: [URLError.Code] = [
            .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
            .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
        ]
        return horsLigne.contains(code)
    }

    /// La demande est partie, la réponse n'est pas revenue.
    static func aPerduLaReponse(_ erreur: Error) -> Bool {
        guard let code = code(erreur) else { return false }
        return code == .timedOut || code == .networkConnectionLost
    }

    /// Toute erreur de connexion, sauf un appel qu'on a annulé nous-mêmes.
    static func estReseau(_ erreur: Error) -> Bool {
        guard let code = code(erreur) else { return false }
        return code != .cancelled
    }
}
