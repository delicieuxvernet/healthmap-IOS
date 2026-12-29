import SwiftUI

// MARK: - Textes légaux, lisibles sans réseau (26 décembre 2026)
//
// Conditions d'utilisation, mentions légales et politique de confidentialité :
// le texte est DANS l'app (`Resources/textes-legaux.json`), recopié tel quel des
// pages publiées. Il ne vit pas dans une source Swift. Le lien vers la page en
// ligne reste en bas : c'est elle qui fait foi si les deux diffèrent.
//
// `{contact}` y est remplacé par `ReglagesLiens.contact` : l'adresse n'existe
// qu'à un seul endroit.

enum DocumentLegal: String, CaseIterable, Identifiable, Hashable {
    case cgu, mentions, confidentialite

    var id: String { rawValue }

    /// La page publiée.
    var enLigne: URL {
        switch self {
        case .cgu: return ReglagesLiens.cgu
        case .mentions: return ReglagesLiens.mentionsLegales
        case .confidentialite: return ReglagesLiens.confidentialite
        }
    }

    /// Le document qu'ouvre un lien d'une page à l'autre ; `nil` : un vrai
    /// lien, à laisser au navigateur.
    static func depuis(_ url: URL) -> DocumentLegal? {
        allCases.first { $0.enLigne == url }
    }
}

/// Un texte prêt à afficher : le gras et les liens sont déjà composés.
struct TexteLegal {
    enum Genre: String, Decodable {
        case titre = "h2"
        case sousTitre = "h3"
        case paragraphe = "p"
        case puce = "li"
        case note
    }

    struct Bloc: Identifiable {
        let id: Int
        let genre: Genre
        let texte: AttributedString
    }

    let titre: String
    let miseAJour: String
    let blocs: [Bloc]

    // MARK: Lecture du fichier embarqué

    private struct Fichier: Decodable {
        struct Document: Decodable {
            struct Bloc: Decodable {
                let genre: Genre
                let texte: String
            }
            let id: String
            let titre: String
            let maj: String
            let blocs: [Bloc]
        }
        let documents: [Document]
    }

    /// Lu une seule fois, à la première ouverture.
    static let tous: [DocumentLegal: TexteLegal] = {
        guard let url = Bundle.main.url(forResource: "textes-legaux", withExtension: "json"),
              let donnees = try? Data(contentsOf: url) else { return [:] }
        return lire(donnees)
    }()

    static func lire(_ donnees: Data) -> [DocumentLegal: TexteLegal] {
        guard let fichier = try? JSONDecoder().decode(Fichier.self, from: donnees) else { return [:] }
        var resultat: [DocumentLegal: TexteLegal] = [:]
        for document in fichier.documents {
            guard let cle = DocumentLegal(rawValue: document.id) else { continue }
            resultat[cle] = TexteLegal(
                titre: document.titre,
                miseAJour: document.maj,
                blocs: document.blocs.enumerated().map { rang, bloc in
                    Bloc(id: rang, genre: bloc.genre, texte: composer(bloc.texte))
                }
            )
        }
        return resultat
    }

    private static func composer(_ brut: String) -> AttributedString {
        let texte = brut.replacingOccurrences(of: "{contact}", with: ReglagesLiens.contact)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: texte, options: options)) ?? AttributedString(texte)
    }
}

/// Un texte légal, en pleine page : une carte de lecture, la page en ligne en bas.
struct TexteLegalView: View {
    let document: DocumentLegal

    /// Un lien vers un autre de nos textes l'ouvre ici, sans réseau.
    @State private var suivant: DocumentLegal?

    private var texte: TexteLegal? { TexteLegal.tous[document] }

    var body: some View {
        ZStack {
            VerrePageFond()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let texte {
                        lecture(texte)
                    } else {
                        // Ne devrait pas arriver : le texte est livré avec l'app.
                        DSEtatVide(icone: "doc.text",
                                   titre: "Texte indisponible",
                                   texte: "Ouvre la page en ligne juste en dessous.")
                    }
                    lienEnLigne
                        .padding(.top, DS.interCarte)
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, DS.marge)
                .containerRelativeFrame(.horizontal)
            }
        }
        .kiwiTabBarBottomInset()
        .navigationTitle(texte?.titre ?? "Texte légal")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        .navigationDestination(item: $suivant) { TexteLegalView(document: $0) }
        .environment(\.openURL, OpenURLAction { url in
            guard let autre = DocumentLegal.depuis(url) else { return .systemAction }
            if autre != document { suivant = autre }
            return .handled
        })
    }

    private func lecture(_ texte: TexteLegal) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !texte.miseAJour.isEmpty {
                Text(texte.miseAJour)
                    .font(.dsLegende)
                    .foregroundStyle(Color.dsSecondaire)
                    .padding(.bottom, 4)
            }
            ForEach(texte.blocs) { bloc in
                BlocLegal(bloc: bloc)
            }
        }
        .padding(DS.marge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .tint(Color.dsAccent)
        .textSelection(.enabled)
    }

    /// `Link` lirait l'`openURL` d'au-dessus et se renverrait ici : ce lien-là
    /// doit ouvrir le navigateur.
    private var lienEnLigne: some View {
        Button {
            UIApplication.shared.open(document.enLigne)
        } label: {
            ReglageLigne(symbole: "safari", titre: "Voir la page en ligne") {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.dsTertiaire)
                    .accessibilityHidden(true)
            }
            .dsCard()
        }
        .buttonStyle(.dsPress)
        .accessibilityHint("Ouvre la page dans Safari.")
    }
}

private struct BlocLegal: View {
    let bloc: TexteLegal.Bloc

    var body: some View {
        switch bloc.genre {
        case .titre:
            Text(bloc.texte)
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
                .accessibilityAddTraits(.isHeader)
        case .sousTitre:
            Text(bloc.texte)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
        case .paragraphe:
            Text(bloc.texte)
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        case .note:
            Text(bloc.texte)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        case .puce:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .foregroundStyle(Color.dsAccent)
                    .accessibilityHidden(true)
                Text(bloc.texte)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.dsSousTitre)
            .padding(.top, 8)
        }
    }
}
