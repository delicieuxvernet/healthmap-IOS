import SwiftUI

// Ce que le Journal dit quand une saisie ne peut pas aboutir.

// MARK: - Un code-barres sans résultat

/// Deux causes, deux phrases, et la suite : chercher par le nom.
enum EchecCodeBarres: Equatable {
    case introuvable(String)
    case connexion

    var titre: String {
        switch self {
        case .introuvable: return "Produit introuvable"
        case .connexion: return "Connexion impossible"
        }
    }

    var message: String {
        switch self {
        case .introuvable(let code): return "Aucun produit ne correspond au code \(code). Cherche-le par son nom."
        case .connexion: return "Le produit n'a pas pu être lu. Vérifie ta connexion et réessaie."
        }
    }
}

struct AlerteCodeBarres: ViewModifier {
    @Binding var echec: EchecCodeBarres?
    let chercherParNom: () -> Void

    func body(content: Content) -> some View {
        content.alert(
            echec?.titre ?? "",
            isPresented: Binding(get: { echec != nil }, set: { if !$0 { echec = nil } })
        ) {
            Button("Chercher par nom") { chercherParNom() }
            Button("Fermer", role: .cancel) {}
        } message: {
            Text(echec?.message ?? "")
        }
    }
}

// MARK: - Aucun compte reconnu

/// La feuille de saisie s'ouvrait blanche quand le compte n'était plus reconnu
/// sur le téléphone.
struct JournalSansCompte: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DSEtatVide(
            icone: "person.crop.circle.badge.exclamationmark",
            titre: "Ton compte n'est plus reconnu",
            texte: "Déconnecte-toi depuis ton profil, puis reconnecte-toi : tes repas sont gardés.",
            bouton: "Fermer",
            action: { dismiss() }
        )
        .padding(DS.marge)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
