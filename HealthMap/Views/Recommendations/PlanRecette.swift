import SwiftUI

// MARK: - La photo d'un plat, pleine largeur

/// Le cadre décide, jamais l'image : une photo carrée ne pousse pas la carte.
struct PlanPhotoRepas: View {
    let idee: IdeeJournal
    let hauteur: CGFloat

    var body: some View {
        Color.dsAccentPale
            .frame(height: hauteur)
            .overlay { Image(idee.imagePlan).resizable().scaledToFill() }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - L'idée de repas du Plan

/// La photo, le plat, et le détail qui compte. Toucher ouvre la recette.
struct PlanCarteRepas: View {
    let idee: IdeeJournal
    let prevu: Bool
    let hauteur: CGFloat
    let ouvrir: () -> Void

    private var texte: String { prevu ? "Prévu pour ton prochain repas." : idee.explicationPlan }

    var body: some View {
        Button {
            HapticService.shared.selection()
            ouvrir()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                PlanPhotoRepas(idee: idee, hauteur: hauteur)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(idee.occasionPlan)
                            .font(.dsSousTitreFort)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsAccent)
                        Text(idee.titrePlan)
                            .dsPolice(24, .bold)
                            .tracking(DSTracking.valeur24)
                            .foregroundStyle(Color.dsTexte)
                        Text(texte)
                            .font(.dsSousTitre)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsSecondaire)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    DSChevron()
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, DS.paddingCarte)
            }
            .verreCarte(rayon: Verre.rayonCarteFlottante)
            .contentShape(RoundedRectangle(cornerRadius: Verre.rayonCarteFlottante, style: .continuous))
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("\(idee.occasionPlan). \(idee.titrePlan). \(texte) Voir la recette")
        .accessibilityIdentifier("plan.recette.\(idee.id)")
    }
}

// MARK: - L'assiette ronde (Progrès)

struct PlanCarteRecette: View {
    let idee: IdeeJournal
    let rubrique: String
    let texte: String
    /// Gardé pour Progrès, qui le passe encore : la carte est toujours aux
    /// teintes de la DA Aube.
    var aube = true
    var ouvrir: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var taille
    @Environment(\.accessibilityReduceMotion) private var reduire
    @State private var visible = false

    var body: some View {
        Group {
            if let ouvrir {
                Button {
                    HapticService.shared.selection()
                    ouvrir()
                } label: { carte }
                    .buttonStyle(.dsPress)
                    .accessibilityLabel("\(rubrique). \(idee.titrePlan). \(texte) Voir la recette")
                    .accessibilityIdentifier("plan.recette.\(idee.id)")
            } else {
                carte
            }
        }
        .onAppear {
            withAnimation(reduire ? nil : .kiwiFluide) { visible = true }
        }
    }

    private var carte: some View {
        Group {
            if taille.isAccessibilitySize {
                VStack(spacing: DS.interCarte) {
                    photo(154)
                    contenu
                }
                .padding(DS.paddingCarte)
            } else {
                HStack(spacing: 0) {
                    contenu
                        .padding(.leading, DS.paddingCarte)
                        .padding(.vertical, DS.paddingCarte)
                    Color.clear.containerRelativeFrame(.horizontal) { largeur, _ in
                        min(186, (largeur - 2 * DS.marge) * 0.455)
                    }.frame(height: 1)
                }
                .frame(minHeight: ouvrir == nil ? 158 : 184)
                .overlay {
                    GeometryReader { cadre in
                        let d = min(185, cadre.size.width * 0.48)
                        photo(d).position(x: cadre.size.width - d / 2 + 8, y: d / 2 - 16)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)
                .fill(LinearGradient(colors: [.dsCarte, .dsCarte, Color.dsAccentPale.opacity(0.7)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Color.dsTexte.opacity(0.07), radius: 11, y: 7)
        }
        .contentShape(Rectangle())
    }

    private var contenu: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(rubrique, systemImage: "leaf")
                .font(.dsLegendeMoyenne).foregroundStyle(Color.dsAccent)
            Text(idee.titrePlan).dsPolice(25, .bold)
                .tracking(DSTracking.valeur24).foregroundStyle(Color.dsTexte)
            Text(texte).font(.dsLegendeMoyenne).foregroundStyle(Color.dsSecondaire)
            if ouvrir != nil {
                HStack(spacing: 6) {
                    Text("Voir la recette")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsAccent)
                .frame(minHeight: DS.cibleTactile)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func photo(_ diametre: CGFloat) -> some View {
        Image(idee.imagePlan)
            .resizable().scaledToFill()
            .frame(width: diametre, height: diametre)
            .clipShape(Circle())
            .shadow(color: Color.dsTexte.opacity(0.15), radius: 2, y: 2)
            .shadow(color: Color.dsTexte.opacity(0.19), radius: 10, x: -3, y: 11)
            .rotationEffect(.degrees(reduire || visible ? 0 : -10))
            .scaleEffect(reduire || visible ? 1 : 0.93)
            .accessibilityHidden(true)
    }
}

struct PlanFicheRecette: View {
    let idee: IdeeJournal
    private let compte: String
    @AppStorage private var choix: String
    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.dismiss) private var fermer

    init(idee: IdeeJournal) {
        self.idee = idee
        let identifiant = AuthService.shared.cachedCurrentUserIdString ?? ""
        compte = identifiant
        _choix = AppStorage(wrappedValue: "", PlanRepas.cle(compte: identifiant))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.interCarte) {
                enTete
                if disponible {
                    plat
                    detail("En cuisine", idee.recettePlan)
                    detail("Le détail qui compte", idee.detailPlan)
                } else {
                    DSEtatVide(icone: "leaf", titre: "Cette idée ne correspond plus à ton profil",
                               texte: "Retrouve celles qui te vont dans ton plan.")
                }
                Button {
                    fermer()
                    NotificationCenter.default.post(name: .healthmapNavigateToTab,
                                                    object: NavCardDestination.plan.rawValue)
                } label: {
                    Text("Voir mon plan")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.dsAccent)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
            }
            .padding(.horizontal, DS.marge)
            .padding(.top, DS.paddingCarte)
            .padding(.bottom, DS.paddingCarte)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) {
            if disponible {
                PlanBoutonRepas(idee: idee, compte: compte, choix: $choix, dansFiche: true)
                    .padding(.horizontal, DS.marge)
                    .padding(.vertical, DS.interCarte)
                    .background { VerreFeuilleFond() }
            }
        }
        .verreFeuille()
    }

    private var enTete: some View {
        HStack {
            Text("Idée de repas")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            DSCloseButton { fermer() }
        }
    }

    private var plat: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlanPhotoRepas(idee: idee, hauteur: 224)
            VStack(alignment: .leading, spacing: 4) {
                Text(idee.titrePlan)
                    .dsPolice(24, .bold)
                    .tracking(DSTracking.valeur24)
                    .foregroundStyle(Color.dsTexte)
                Text(idee.compositionPlan)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.marge)
            .padding(.vertical, DS.paddingCarte)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarte(rayon: Verre.rayonCarteFlottante)
        .kiwiEntrance()
    }

    private var disponible: Bool {
        let profil = PlanRepas.profil(dashboardVM.profile)
        return !compte.isEmpty && compte == AuthService.shared.cachedCurrentUserIdString
            && dashboardVM.bilanComplete && IdeeJournal.suggestionsAutorisees(profil)
            && GardeFousAliments.compatible(idee.compositionPlan, profil: profil)
    }

    private func detail(_ titre: String, _ corps: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titre).font(.dsHeadline).foregroundStyle(Color.dsTexte)
            Text(corps).font(.dsSousTitre).foregroundStyle(Color.dsSecondaire)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.paddingCarte)
        .dsCard()
    }
}

struct PlanBoutonRepas: View {
    let idee: IdeeJournal
    let compte: String
    @Binding var choix: String
    let dansFiche: Bool
    @Environment(\.accessibilityReduceMotion) private var reduire

    private var prevu: Bool { choix == idee.id }
    private var titre: String {
        if prevu { return dansFiche ? "Prévu dans mon plan" : "Repas prévu" }
        if !choix.isEmpty { return "Remplacer le repas prévu" }
        return dansFiche ? "Garder dans mon plan" : "Prévoir ce repas"
    }

    /// L'action d'un onglet est à l'encre, celle d'une feuille en verre orange ;
    /// vert : c'est prévu.
    @ViewBuilder
    private var fond: some View {
        if prevu {
            Capsule(style: .continuous).fill(Color.dsCouvertTexte)
        } else if dansFiche {
            Color.clear.verrePrincipal()
        } else {
            Capsule(style: .continuous).fill(Color.dsEncre)
        }
    }

    var body: some View {
        Button {
            guard !compte.isEmpty, compte == AuthService.shared.cachedCurrentUserIdString else { return }
            if prevu { HapticService.shared.selection() } else { HapticService.shared.success() }
            withAnimation(reduire ? nil : .kiwiVif) { choix = prevu ? "" : idee.id }
        } label: {
            DSLigneOuColonne(espacement: 8) {
                Label(titre, systemImage: prevu ? "checkmark" : "plus")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if prevu {
                    Text("Retirer").font(.dsLegendeMoyenne)
                } else {
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                }
            }
            .font(.dsSousTitreFort)
            .foregroundStyle(Color.dsCarte)
            .padding(.vertical, 10)
            .padding(.horizontal, DS.paddingCarte)
            .frame(maxWidth: .infinity, minHeight: DS.hauteurBouton)
            .background { fond }
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("plan.prevoir")
        .accessibilityLabel(prevu ? "Retirer \(idee.titrePlan) de mon plan" : "\(titre). \(idee.titrePlan)")
        .accessibilityHint("Ce choix ne modifie pas les repas notés dans le journal.")
    }
}
