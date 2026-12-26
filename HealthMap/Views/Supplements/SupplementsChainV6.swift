import SwiftUI

// MARK: - Compléments : les pièces de l'onglet (hors rituel, anneau et fiche)
//
// La chaîne bilan → recommandation, les lignes « Côté assiette » et la carte
// d'exemple avant le bilan. Le rituel est dans `RituelDuJour.swift` et
// `MonRituelView.swift`, l'anneau et les tuiles dans `AnneauDeCause.swift`, la
// fiche dans `FicheApport.swift`.

extension String {
    /// Première lettre en capitale, le reste intact (`capitalized` casserait
    /// les sigles et les noms de molécules).
    var capitalizedFirstLetter: String {
        guard let first else { return self }
        return String(first).uppercased() + dropFirst()
    }
}

// MARK: - Une chaîne = un apport du bilan + sa recommandation
/// Générée DEPUIS les apports du bilan — jamais une liste de produits figée.
/// Si un apport disparaît du bilan, sa chaîne disparaît.
///
/// La chaîne ne porte ni score ni statut : l'onglet affiche le score
/// déterministe du registre (`HealthCalculator.registreApports`), le seul dont
/// les parts ferment à 100 et dont on sait montrer le calcul.
struct ComplementChain: Identifiable {
    let id: String
    let nom: String
    let symbol: String
    let tint: Color
    /// `nil` → aucun complément pertinent : cas « plutôt par l'assiette ».
    let rec: SupplementRecommendation?
    let apport: ApportV2?

    /// « le fer », « la vitamine D » : l'apport dans une phrase.
    var avecArticle: String { NomApport.avecArticle(id: id, repli: nom) }
}

// MARK: - Voie « Par l'assiette » (une carte, une ligne par apport)

/// Une ligne de la voie assiette : l'aliment qui couvre l'apport, ce qui peut
/// le remplacer, et l'apport qu'il sert.
struct LigneAssiette: Identifiable {
    /// Identifiant de l'apport servi (c'est sa fiche que la ligne ouvre).
    let id: String
    /// Repli quand l'aliment n'a pas d'illustration : le symbole de l'apport.
    let symbole: String
    /// L'illustration de l'aliment en titre (asset `fluent_…` présent dans le
    /// bundle), la même que dans « Où le trouver ». `nil` → `symbole`.
    var iconeAliment: String? = nil
    /// Teinte de l'apport : pastille et icône.
    let teinte: Color
    /// Sa version foncée, pour le nom de l'apport posé sur le verre.
    let teinteTexte: Color
    let titre: String
    let sousTitre: String
    let apport: String
}

/// Les aliments, en une seule carte de verre : pastille de 40 à la teinte de
/// l'apport, aliment, précision, et le nom de l'apport à droite. Les lignes
/// arrivent l'une après l'autre. Aucune quantité chiffrée : la donnée
/// n'existe pas par aliment.
struct ComplementsAssietteCarte: View {
    let lignes: [LigneAssiette]
    let action: (String) -> Void

    @State private var visible = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(lignes.enumerated()), id: \.element.id) { rang, ligne in
                if rang > 0 { DSSeparator(retrait: 0) }
                Button {
                    action(ligne.id)
                } label: {
                    ligneVue(ligne)
                }
                .buttonStyle(.dsPress)
                .verreCascade(visible, delai: 0.08 + Double(rang) * 0.06, decalage: 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(ligne.titre), \(ligne.sousTitre), \(ligne.apport)")
                .accessibilityHint("Ouvre le détail de cet apport")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .onAppear {
            guard !visible else { return }
            visible = true
        }
    }

    private func ligneVue(_ ligne: LigneAssiette) -> some View {
        HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ligne.teinte.opacity(0.12))
                .frame(width: 40, height: 40)
                .overlay { iconeVue(ligne) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ligne.titre)
                    .font(.dsSousTitreFort)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ligne.sousTitre)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ligne.apport)
                .font(.system(.caption, design: .default).weight(.semibold))
                .foregroundStyle(ligne.teinteTexte)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Chaque ligne porte l'icône de SON aliment ; sans illustration connue,
    /// celle de l'apport qu'il sert, à sa teinte.
    @ViewBuilder
    private func iconeVue(_ ligne: LigneAssiette) -> some View {
        if let icone = ligne.iconeAliment {
            Fluent3DIcon(name: icone, size: 24)
        } else {
            Image(systemName: ligne.symbole)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(ligne.teinte)
        }
    }
}

// MARK: - Mode découverte (V12c) — la chaîne d'exemple avant le bilan

/// À l'emplacement des chaînes d'apports quand le bilan n'est pas fait : UNE
/// carte de verre au design des lignes de la voie assiette (même pastille
/// d'icône, mêmes fontes), avec 3 exemples représentatifs au
/// libellé générique — AUCUN dosage chiffré, la donnée n'existe pas encore —
/// puis la porte vers le bilan (`BilanDoorButton`, la même que sur le Bilan,
/// le Plan et le Suivi).
struct ComplementsTeaserCard: View {
    /// Ids d'exemple — catalogue canonique uniquement (testés hors UI).
    static let exempleIds = ["iron", "vitB12", "magnesium"]
    /// Sous-titre générique de chaque exemple : la promesse, jamais un chiffre.
    static let sousTitreExemple = "Quoi prendre et à quel moment, après ton bilan"

    /// Lance (ou reprend) le bilan — `DashboardViewModel.demarrerBilan()`.
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.exempleIds, id: \.self) { id in
                if let def = NutrientData.definition(for: id) {
                    row(id: id, label: def.label)
                }
            }

            BilanDoorButton(
                title: BilanDoorButton.Libelle.complements,
                accessibilityText: "Voir mes compléments, faire le bilan en 3 minutes",
                zone: .complements,
                action: onStart
            )
            .padding(.top, 12)
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    /// Une ligne d'exemple, aux données absentes près : pastille d'icône à
    /// la teinte de l'apport + nom (mêmes cotes que les lignes de la page) et
    /// le libellé générique en sous-titre. Ni score, ni prix, ni chevron : ces
    /// emplacements portent des données qu'on n'a pas encore.
    private func row(id: String, label: String) -> some View {
        let tint = Color.nutrientColor(for: id)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.12))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: Fluent3D.symbol(for: id))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(tint)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.dsSousTitreFort)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .lineLimit(1)
                // Pas de donnée-héros ici : la réponse n'existe pas encore.
                // La promesse reste donc une donnée secondaire, à sa place.
                Text(Self.sousTitreExemple)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), exemple. \(Self.sousTitreExemple).")
    }
}
