import Foundation
import Supabase

/// Une session est-elle ouverte sur ce téléphone, même si son profil n'est pas
/// encore chargé ? C'est ce qui sépare « connecté, ça arrive » d'une fenêtre
/// Google refermée sans rien faire.
enum SessionConnexion {
    static var ouverte: Bool {
        SupabaseService.shared.safeClient?.auth.currentSession != nil
    }
}
