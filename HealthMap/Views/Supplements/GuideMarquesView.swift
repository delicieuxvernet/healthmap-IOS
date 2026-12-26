import SwiftUI

struct BoutonRituel: View {
    let titre: String
    let symbole: String
    var fin = "chevron.right"
    var valide = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbole).accessibilityHidden(true)
            Text(titre).dsPolice(16, .semibold)
            Spacer(minLength: 4)
            Image(systemName: fin).accessibilityHidden(true)
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: DS.hauteurBouton + 4)
        .foregroundStyle(valide ? Color.white : Color.dsCarte)
        .background(valide ? Color.dsCouvertTexte : Color.dsEncre,
                    in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .shadow(color: Color.dsEncre.opacity(0.10), radius: 8, y: 5)
    }
}

struct FavorisMarquesView: View {
    var body: some View {
        ZStack {
            DSPageBackground()
            ScrollView {
                GuideMarquesView(favorisSeulement: true)
                    .padding(DS.marge)
                    .containerRelativeFrame(.horizontal)
            }
            .kiwiTabBarBottomInset()
        }
        .navigationTitle("Mes produits gardés")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// Tout le catalogue : comparateur, recherche, méthode.
struct ToutesLesMarquesView: View {
    var body: some View {
        ZStack {
            DSPageBackground()
            ScrollView {
                GuideMarquesView()
                    .padding(DS.marge)
                    .containerRelativeFrame(.horizontal)
            }
            .scrollDismissesKeyboard(.interactively)
            .kiwiTabBarBottomInset()
        }
        .navigationTitle("Guide des marques")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

/// Trois repères sur l'étagère. En colonne quand le texte est très grand.
struct RayonMarques: View {
    @Environment(\.dynamicTypeSize) private var taille

    var body: some View {
        let disposition = taille >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return disposition {
            ForEach(GuideMarques.reperes) { produit in
                NavigationLink { FicheMarque(produit: produit) } label: {
                    flacon(produit)
                }
                .buttonStyle(.dsPress)
            }
        }
    }

    private func flacon(_ produit: SupplementProduct) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(GuideMarques.image(produit.nutrientID))
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 92)
                .shadow(color: Color.dsEncre.opacity(0.14), radius: 5, y: 7)
                .accessibilityHidden(true)
            Text(GuideMarques.titre(produit))
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsTexte)
            Text(produit.brand)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
        }
        .multilineTextAlignment(.leading)
        .padding(8)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarte(teinte: Color.nutrientColor(for: produit.nutrientID.rawValue).opacity(0.18), rayon: 20)
        .accessibilityElement(children: .combine)
    }
}

struct LigneRituel: View {
    let titre: String
    let precision: String
    var symbole: String? = nil
    var image: String? = nil
    var fin = "chevron.right"

    var body: some View {
        HStack(spacing: 12) {
            if let image {
                Image(image).resizable().scaledToFit().frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
            } else if let symbole {
                Image(systemName: symbole).font(.body.weight(.medium))
                    .foregroundStyle(Color.dsAccent)
                    .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                    .background(Color.dsAccentPale, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(titre).dsPolice(15, .semibold).foregroundStyle(Color.dsTexte)
                Text(precision).dsPolice(13).foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: fin).font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.dsAccent).accessibilityHidden(true)
        }
        .padding(.vertical, 10).padding(.horizontal, DS.paddingCarte)
        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct TitreRituel: View {
    let titre: String
    let lien: String
    let action: () -> Void
    var body: some View {
        DSLigneOuColonne(espacement: 6) {
            Text(titre).dsPolice(19, .bold).foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(lien)
                    Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                }
                .dsPolice(14, .semibold).foregroundStyle(Color.dsAccent)
                .frame(minHeight: DS.cibleTactile)
            }
            .buttonStyle(.dsPress)
        }
    }
}

struct RituelIllustration: View {
    let nom: String
    var cote: CGFloat = 142
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var visible = false

    var body: some View {
        Image(nom).resizable().scaledToFit()
            .frame(width: cote, height: cote)
            .shadow(color: Color.dsEncre.opacity(0.15), radius: 11, x: 1, y: 13)
            .scaleEffect(visible || reduire ? 1 : 0.9)
            .offset(y: visible || reduire ? 0 : 9)
            .onAppear { withAnimation(reduire ? nil : .kiwiCascade) { visible = true } }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct GuideMarquesView: View {
    var favorisSeulement = false
    @ObservedObject private var choix = ChoixRituel.partage
    @State private var recherche = ""
    @State private var methode = false
    @Environment(\.dynamicTypeSize) private var taille

    private var produits: [SupplementProduct] {
        let q = recherche.trimmingCharacters(in: .whitespacesAndNewlines)
        let vedettes = GuideMarques.reperes
        let suite = SupplementEngine.catalog.filter { p in !vedettes.contains(where: { $0.id == p.id }) }
        return (vedettes + suite).filter { p in
            (!favorisSeulement || choix.gardes.contains(p.id))
                && (q.isEmpty || [GuideMarques.titre(p), GuideMarques.forme(p), p.brand]
                    .contains(where: { $0.localizedStandardContains(q) }))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.interCarte) {
            if !favorisSeulement, recherche.isEmpty,
               let produit = GuideMarques.reperes.first(where: { $0.id == GuideMarques.magnesium }) {
                NavigationLink { FicheMarque(produit: produit) } label: {
                    DSLigneOuColonne(espacement: 0) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Dynveo", systemImage: "scalemass")
                                .dsPolice(13, .semibold).foregroundStyle(Color.dsAccent)
                            Text("60 ou 180 gélules ?").dsPolice(25, .bold)
                            Text("Que coûte la même quantité selon le format ?").dsPolice(14)
                            Label("Comparer les prix", systemImage: "arrow.right.circle")
                                .dsPolice(14, .semibold).foregroundStyle(Color.dsAccent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        RituelIllustration(nom: "RituelPot", cote: taille.isAccessibilitySize ? 94 : 132)
                            .offset(x: 8, y: -18)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(DS.paddingCarte)
                    .foregroundStyle(Color.dsTexte)
                    .verreCarte(teinte: .dsAccentPale)
                }
                .buttonStyle(.dsPress).padding(.top, 7)
            }
            TitreRituel(titre: favorisSeulement ? "Produits gardés" : "Le catalogue", lien: "Notre méthode") {
                methode = true
            }
            if !favorisSeulement {
                HStack {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField("Marque ou complément", text: $recherche)
                        .autocorrectionDisabled().submitLabel(.search)
                    if !recherche.isEmpty {
                        Button { recherche = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                        }.accessibilityLabel("Effacer la recherche")
                    }
                }
                .padding(.horizontal, DS.paddingCarte).frame(minHeight: DS.hauteurBouton)
                .foregroundStyle(Color.dsSecondaire).dsCard(rayon: 16)
            }
            let liste = produits
            if liste.isEmpty {
                ContentUnavailableView(favorisSeulement ? "Ta sélection est vide" : "Aucune référence",
                    systemImage: favorisSeulement ? "heart" : "magnifyingglass",
                    description: Text(favorisSeulement ? "Touche le cœur d’une fiche pour la garder ici." : "Essaie le nom du nutriment ou de la marque."))
            } else {
                DSGroupedList {
                    ForEach(liste) { p in
                        NavigationLink { FicheMarque(produit: p) } label: {
                            LigneRituel(titre: GuideMarques.titre(p),
                                precision: "\(p.brand) · \(GuideMarques.forme(p))",
                                image: GuideMarques.image(p.nutrientID),
                                fin: choix.gardes.contains(p.id) ? "heart.fill" : "chevron.right")
                        }
                        .buttonStyle(.dsPress)
                        if p.id != liste.last?.id { DSSeparator(retrait: 74) }
                    }
                }
            }
            Text("Emballages illustratifs. Liens directs sans commission. Vérifie la composition et les précautions sur la fiche du fabricant.")
                .dsPolice(12).foregroundStyle(Color.dsSecondaire)
        }
        .signaleSesFeuilles("complements.marques", ouverte: methode)
        .sheet(isPresented: $methode) { MethodeMarques() }
        .onAppear { choix.actualiser() }
    }
}

struct FicheMarque: View {
    let produit: SupplementProduct
    @ObservedObject private var choix = ChoixRituel.partage
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var grand = false
    @State private var methode = false

    private var garde: Bool { choix.gardes.contains(produit.id) }

    var body: some View {
        ZStack {
            DSPageBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: DS.interCarte) {
                    VStack(alignment: .leading, spacing: DS.interCarte) {
                        DSLigneOuColonne(espacement: 12) {
                            RituelIllustration(nom: GuideMarques.image(produit.nutrientID), cote: 76)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(produit.brand).dsPolice(14, .semibold).foregroundStyle(Color.dsAccent)
                                Text(GuideMarques.titre(produit)).dsPolice(22, .bold)
                                Text(GuideMarques.forme(produit)).dsPolice(14)
                            }.fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button {
                                withAnimation(reduire ? nil : .kiwiVif) { choix.garder(produit) }
                                HapticService.shared.selection()
                            } label: {
                                Image(systemName: garde ? "heart.fill" : "heart")
                                    .foregroundStyle(garde ? Color.dsCarte : Color.dsTexte)
                                    .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                                    .background(garde ? Color.dsEncre : Color.dsRemplissage, in: Circle())
                            }
                            .buttonStyle(.dsPress)
                            .accessibilityLabel(garde ? "Retirer des favoris" : "Garder ce produit")
                        }
                        comparateur
                    }
                    .padding(DS.paddingCarte).dsCard()
                    explication("À lire sur l’étiquette", "book", GuideMarques.etiquette(produit))
                    explication("Lien direct · Sans commission", "lock", "Kiwio n’ajoute ni ton profil ni tes repas au lien. Vérifie le format et le tarif sur le site de la marque.")
                    if let url = GuideMarques.lien(produit) {
                        Link(destination: url) {
                            BoutonRituel(titre: "Voir chez \(produit.brand)", symbole: "bag", fin: "arrow.up.right")
                        }.buttonStyle(.dsPress)
                    }
                    Button("Comment fonctionne la sélection ?") { methode = true }
                        .dsPolice(14, .semibold).foregroundStyle(Color.dsAccent)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    Text("Illustration générique. Demande conseil à un professionnel de santé avant toute prise, en particulier en cas de traitement, de grossesse ou d’allaitement.")
                        .dsPolice(13).foregroundStyle(Color.dsSecondaire)
                }
                .foregroundStyle(Color.dsTexte).padding(DS.marge)
                .containerRelativeFrame(.horizontal)
            }
            .kiwiTabBarBottomInset()
        }
        .navigationTitle("Fiche produit").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .signaleSesFeuilles("complements.fiche", ouverte: methode)
        .sheet(isPresented: $methode) { MethodeMarques() }
        .onAppear { choix.actualiser() }
    }

    @ViewBuilder private var comparateur: some View {
        let formats = GuideMarques.formats(produit)
        if let petit = formats.first, let grandFormat = formats.last, formats.count == 2 {
            DSLigneOuColonne(espacement: 8) {
                ForEach(formats) { f in
                    let actif = grand == (f.id == grandFormat.id)
                    Button {
                        withAnimation(reduire ? nil : .kiwiVif) { grand = f.id == grandFormat.id }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(f.libelle).dsPolice(13)
                                if actif { Image(systemName: "checkmark").imageScale(.small) }
                            }
                            Text(GuideMarques.prix(f.centimes)).dsPolice(21, .bold, chiffres: true)
                            Text("\(GuideMarques.prix(f.pourCent)) pour 100").dsPolice(12)
                        }
                        .foregroundStyle(Color.dsTexte).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(actif ? Color.dsAccentPale : Color.dsCarte, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(actif ? Color.dsAccent : Color.dsTrait))
                    }
                    .buttonStyle(.dsPress)
                    .accessibilityAddTraits(actif ? .isSelected : [])
                }
            }
            let lot = petit.centimes * (grandFormat.nombre / petit.nombre)
            Text(grand
                 ? "\(GuideMarques.prix(lot - grandFormat.centimes)) de moins que trois petits flacons, à quantité égale."
                 : "Trois petits flacons reviennent à \(GuideMarques.prix(lot)). Le petit format coûte moins cher à l’achat.")
                .dsPolice(14).foregroundStyle(Color.dsSecondaire)
            Text("Prix indicatifs du 23 décembre 2026, hors livraison. Les deux formats partagent la même fiche.")
                .dsPolice(12).foregroundStyle(Color.dsSecondaire)
        } else if produit.id == GuideMarques.gouttes {
            Text("19,90 € · Prix indicatif du 23 décembre 2026, hors livraison.")
                .dsPolice(14).foregroundStyle(Color.dsSecondaire)
        }
    }

    private func explication(_ titre: String, _ icone: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(titre, systemImage: icone).dsPolice(15, .semibold)
            Text(detail).dsPolice(15).foregroundStyle(Color.dsSecondaire)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.paddingCarte).dsCard()
    }
}

struct MethodeMarques: View {
    @Environment(\.dismiss) private var fermer
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Le même guide pour tous", systemImage: "book.closed").font(.dsHeadline)
                    Text("Le catalogue présente des références par marque et par forme. Cet espace ne détermine pas ce que tu devrais prendre. Ton bilan et tes repas ne changent pas le classement.")
                    Label("Liens directs uniquement", systemImage: "link").font(.dsHeadline)
                    Text("Kiwio ne touche aucune commission. Les photos sont des illustrations génériques. La marque indique le tarif et la composition à jour.")
                    Label("Tes données", systemImage: "lock").font(.dsHeadline)
                    Text("Les favoris restent sur cet appareil. Quand tu ouvres une fiche externe, le site reçoit la requête de ton navigateur et sa politique de confidentialité s’applique. Kiwio ne joint ni tes scores, ni tes repas, ni ton identifiant au lien.")
                }
                .foregroundStyle(Color.dsTexte).padding(DS.marge)
                .containerRelativeFrame(.horizontal)
            }
            .navigationTitle("Notre méthode").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { fermer() } } }
        }
        .verreFeuille()
    }
}
