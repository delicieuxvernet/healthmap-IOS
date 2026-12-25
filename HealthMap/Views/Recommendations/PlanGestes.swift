import SwiftUI

// MARK: - « Ton plan » : les gestes, et ce qu'ils changent
//
// Maquette validée le 23 déc. 2026. Trois gestes au plus, choisis par le
// serveur pour ce qu'ils comblent ENSEMBLE, cochés au départ ; dessous, l'effet
// estimé sur les apports qui y gagnent. Décocher un geste refait l'estimation :
// c'est une simulation, rien n'est enregistré. Le graphe de liens reste à un
// toucher (« Comprendre mon plan »).
struct PlanGestesView: View {
    let etude: EtudeProfil
    /// Pousse le graphe de liens.
    let comprendre: () -> Void

    @EnvironmentObject private var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Les gestes retirés de l'estimation : tous sont cochés au départ, y
    /// compris ceux d'un bilan qui vient d'être refait.
    @State private var decoches: Set<String> = []
    @State private var visible = false

    var body: some View {
        let gestes = LectureEtude.gestesDuPlan(etude)
        let coches = Set(gestes.map(\.id)).subtracting(decoches)
        let lignes = LectureEtude.lignes(etude, scores: dashboardVM.nutrientScores, coches: coches)

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DSLargeTitle(titre: "Ton plan")
                    .padding(.top, DS.hautTitreOnglet)
                Text(LectureEtude.promesse(gestes: gestes.count))
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .padding(.bottom, 16)

                GestesEtudeCarte(
                    gestes: gestes,
                    coches: Binding(get: { coches }, set: { decoches = Set(gestes.map(\.id)).subtracting($0) }),
                    visible: visible
                )

                if lignes.isEmpty {
                    note("Coche plus d'aliments dans tes courses pour voir ce que ces gestes changent.")
                } else {
                    FicheBloc(titre: "Ce que ça change", rang: 2) {
                        effetsCarte(lignes)
                    }
                    note(LectureEtude.pied(etude, scores: dashboardVM.nutrientScores,
                                           statuts: dashboardVM.statuts, coches: coches))
                }

                boutonComprendre
            }
            .padding(.horizontal, DS.marge)
            .padding(.bottom, 24)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .onAppear { visible = true }
    }

    // MARK: Ce que ça change

    private func effetsCarte(_ lignes: [LectureEtude.Ligne]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lignes.enumerated()), id: \.element.id) { rang, ligne in
                VStack(spacing: 0) {
                    if rang > 0 { DSSeparator(retrait: 0) }
                    effet(ligne)
                }
                .verreCascade(visible, delai: 0.4 + Double(rang) * 0.06, decalage: 10)
            }
        }
        .dsCard()
    }

    private func effet(_ ligne: LectureEtude.Ligne) -> some View {
        let atteint = LectureEtude.atteint(ligne.apres)
        let bouge = ligne.apres > ligne.avant
        return VStack(alignment: .leading, spacing: 6) {
            DSLigneOuColonne(alignementLigne: .firstTextBaseline, espacement: 8) {
                Text(ligne.nom)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(bouge ? "\(ligne.avant) → \(DS.pourcent(ligne.apres))" : DS.pourcent(ligne.avant))
                    .font(.dsSousTitreFort.monospacedDigit())
                    .foregroundStyle(atteint ? Color.dsCouvertTexte : Color.dsAccent)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsRemplissage)
                    Capsule().fill(atteint ? Color.dsCouvert : Color.dsGain)
                        .frame(width: largeur(ligne.apres, dans: geo.size.width))
                    Capsule().fill(LectureEtude.atteint(ligne.avant) ? Color.dsCouvert : Color.dsAccentVif)
                        .frame(width: largeur(ligne.avant, dans: geo.size.width))
                }
            }
            .frame(height: 8)
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 12)
        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6), value: ligne)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ligne.nom)
        .accessibilityValue(bouge ? "de \(ligne.avant) à \(DS.pourcent(ligne.apres))" : DS.pourcent(ligne.avant))
    }

    private func largeur(_ valeur: Int, dans total: CGFloat) -> CGFloat {
        total * CGFloat(min(100, max(0, valeur))) / 100
    }

    // MARK: Le bas de page

    private func note(_ texte: String) -> some View {
        Text(texte)
            .font(.dsLegende)
            .tracking(DSTracking.legende)
            .foregroundStyle(Color.dsSecondaire)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.top, 12)
    }

    private var boutonComprendre: some View {
        Button {
            HapticService.shared.selection()
            comprendre()
        } label: {
            HStack(spacing: 12) {
                Text("Comprendre mon plan")
                    .font(.dsSousTitreFort)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                Spacer(minLength: 8)
                DSChevron()
            }
            .padding(.horizontal, DS.paddingCarte)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .dsCard()
        .padding(.top, 22)
        .accessibilityHint("Montre ce qui relie tes apports, tes habitudes et ton objectif")
    }
}
