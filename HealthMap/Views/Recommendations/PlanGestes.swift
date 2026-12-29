import SwiftUI

// MARK: - Les gestes de « Ton plan » (2.2.0)
//
// Trois gestes au plus, choisis par le serveur pour ce qu'ils comblent
// ENSEMBLE, le plus utile en premier : il fait le héros de la page, les autres
// suivent en lignes. Tous comptent au départ ; en décocher un refait
// l'estimation (une simulation, rien n'est enregistré). Le calcul est dans
// `Core/LectureEtude.swift` ; sans estimation, aucun chiffre ne s'affiche.

// MARK: - Le héros

struct PlanHerosGeste: View {
    let geste: GesteEtude
    /// L'apport auquel il rend le plus. nil : trop peu d'aliments cochés pour
    /// l'estimer, la carte se passe alors de chiffre.
    let apport: LectureEtude.Ligne?
    let coche: Bool
    let basculer: () -> Void

    /// Un geste retiré du plan ne promet plus rien : la barre revient au départ.
    private var ligne: LectureEtude.Ligne? {
        guard !coche, let apport else { return self.apport }
        return LectureEtude.Ligne(id: apport.id, nom: apport.nom, avant: apport.avant, apres: apport.avant)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            visuel
            VStack(alignment: .leading, spacing: 16) {
                textes
                if let ligne {
                    PlanEffetLigne(ligne: ligne, heros: true)
                }
                PlanRaison(geste: geste)
            }
            .padding(.horizontal, DS.marge)
            .padding(.top, DS.paddingCarte)
            .padding(.bottom, DS.marge)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .verreCarte(rayon: Verre.rayonCarteFlottante)
    }

    /// L'aliment du geste, en grand, sur la lumière de la DA Aube.
    private var visuel: some View {
        ZStack {
            LinearGradient(colors: [Color.dsAccentPale, Color.dsGain],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Color.dsFeuilleOpaque.opacity(0.55))
                .frame(width: 180, height: 180)
                .blur(radius: 24)
            SafeFluent3DIcon(name: geste.icone, size: 104)
                .shadow(color: Verre.encreOmbre.opacity(0.28), radius: 14, y: 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 164)
        .clipped()
        .accessibilityHidden(true)
        .overlay(alignment: .topTrailing) { bouton.padding(12) }
    }

    private var bouton: some View {
        Button {
            HapticService.shared.selection()
            basculer()
        } label: {
            CocheEtude(coche: coche)
                .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                .verreClair(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel(geste.id)
        .accessibilityAddTraits(coche ? [.isSelected] : [])
        .accessibilityHint(coche ? "Retire ce geste de l'estimation" : "Ajoute ce geste à l'estimation")
    }

    private var textes: some View {
        let detail = LectureEtude.sousLigne(geste)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Le geste le plus utile")
                .font(.dsSousTitreFort)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsAccent)
            Text(geste.id)
                .dsPolice(24, .bold)
                .tracking(DSTracking.valeur24)
                .foregroundStyle(Color.dsTexte)
                .accessibilityAddTraits(.isHeader)
            if !detail.isEmpty {
                Text(detail)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Un apport, avant et après

/// « Oméga-3, 31 → 91 % » et sa barre : orange pour aujourd'hui, pêche pour ce
/// que les gestes ajoutent, vert une fois le repère atteint.
struct PlanEffetLigne: View {
    let ligne: LectureEtude.Ligne
    var heros = false

    @Environment(\.accessibilityReduceMotion) private var reduire

    private var atteint: Bool { LectureEtude.atteint(ligne.apres) }
    private var bouge: Bool { ligne.apres > ligne.avant }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DSLigneOuColonne(alignementLigne: .firstTextBaseline, espacement: 8) {
                Text(ligne.nom)
                    .font(heros ? Font.dsHeadline : Font.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .frame(maxWidth: .infinity, alignment: .leading)
                chiffres
            }
            barre
                .frame(height: heros ? 12 : 8)
        }
        .animation(reduire ? nil : Animation.kiwiGlisse, value: ligne)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ligne.nom)
        .accessibilityValue(bouge ? "de \(ligne.avant) à \(DS.pourcent(ligne.apres)) de ton repère" : "\(DS.pourcent(ligne.avant)) de ton repère")
    }

    private var chiffres: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if bouge {
                Text("\(DS.entier(ligne.avant)) →")
                    .foregroundStyle(Color.dsSecondaire)
            }
            Text(DS.pourcent(ligne.apres))
                .foregroundStyle(atteint ? Color.dsCouvertTexte : Color.dsAccent)
        }
        .dsPolice(heros ? 22 : 15, .bold, design: .rounded, chiffres: true)
        .contentTransition(reduire ? .identity : .numericText())
        .lineLimit(1)
    }

    private var barre: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.dsRemplissage)
                Capsule().fill(atteint ? Color.dsCouvert : Color.dsGain)
                    .frame(width: largeur(ligne.apres, dans: geo.size.width))
                Capsule().fill(LectureEtude.atteint(ligne.avant) ? Color.dsCouvert : Color.dsAccentVif)
                    .frame(width: largeur(ligne.avant, dans: geo.size.width))
            }
        }
    }

    private func largeur(_ valeur: Int, dans total: CGFloat) -> CGFloat {
        total * CGFloat(min(100, max(0, valeur))) / 100
    }
}

// MARK: - Pourquoi ce geste

/// La réponse du questionnaire à laquelle le geste répond, et le repère public
/// qui le porte. Rien quand le bilan n'envoie ni l'une ni l'autre.
struct PlanRaison: View {
    let geste: GesteEtude

    var body: some View {
        let raison = LectureEtude.raison(geste)
        let repere = geste.repere?.texte
        if raison != nil || repere != nil {
            HStack(alignment: .top, spacing: 12) {
                DSTuileIcone(icone: "text.bubble", taille: 32)
                VStack(alignment: .leading, spacing: 4) {
                    if let raison {
                        Text(raison)
                            .font(.dsSousTitre)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsTexte)
                    }
                    if let repere {
                        source(repere)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func source(_ repere: String) -> some View {
        if let lien = LectureEtude.lien(geste.repere?.url) {
            Link(destination: lien) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(repere)
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }
                .font(.dsLegende)
                .foregroundStyle(Color.dsAccent)
                .frame(minHeight: DS.cibleTactile, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Ouvre la source")
        } else {
            Text(repere)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
        }
    }
}

// MARK: - Les autres gestes

struct PlanGestesSuivants: View {
    struct Rangee: Identifiable, Equatable {
        let geste: GesteEtude
        let apport: LectureEtude.Ligne?
        let coche: Bool
        var id: String { geste.id }
    }

    let rangees: [Rangee]
    let basculer: (GesteEtude) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduire

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rangees) { rangee in
                if rangee.id != rangees.first?.id { DSSeparator(retrait: 56) }
                ligne(rangee)
            }
        }
        .padding(.vertical, 4)
        .dsCard()
        .animation(reduire ? nil : Animation.kiwiSoft, value: rangees)
    }

    private func ligne(_ rangee: Rangee) -> some View {
        Button {
            HapticService.shared.selection()
            basculer(rangee.geste)
        } label: {
            HStack(alignment: .top, spacing: 16) {
                CocheEtude(coche: rangee.coche)
                DSLigneOuColonne(alignementLigne: .top, espacement: 12) {
                    textes(rangee.geste)
                    if let apport = rangee.apport {
                        gain(apport, compte: rangee.coche)
                    }
                }
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 12)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(rangee.coche ? [.isButton, .isSelected] : [.isButton])
        .accessibilityHint(rangee.coche ? "Retire ce geste de l'estimation" : "Ajoute ce geste à l'estimation")
    }

    private func textes(_ geste: GesteEtude) -> some View {
        let detail = LectureEtude.sousLigne(geste)
        return VStack(alignment: .leading, spacing: 4) {
            Text(geste.id)
                .font(.dsHeadline)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
            if !detail.isEmpty {
                Text(detail)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gain(_ apport: LectureEtude.Ligne, compte: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text("+\(DS.pourcent(apport.apres - apport.avant))")
                .font(.dsSousTitreFort.monospacedDigit())
                .foregroundStyle(compte ? Color.dsAccent : Color.dsSecondaire)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(compte ? Color.dsAccentPale : Color.dsRemplissage, in: Capsule())
            Text(apport.nom)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Ce que le plan change

struct PlanEffetsCarte: View {
    let lignes: [LectureEtude.Ligne]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(lignes) { ligne in
                if ligne.id != lignes.first?.id { DSSeparator(retrait: 0) }
                PlanEffetLigne(ligne: ligne)
                    .padding(.horizontal, DS.paddingCarte)
                    .padding(.vertical, 12)
            }
        }
        .dsCard()
    }
}
