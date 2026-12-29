import SwiftUI

// MARK: - L'étude du profil à l'écran (maquette validée le 23 déc. 2026)
//
// Les briques partagées par la fiche d'un apport (`ApportV2DetailSheet`) et par
// « Ton plan » (`PlanSemaineView`) : l'anneau qui montre ce qu'un geste ajoute,
// les causes qui se déplient sur leur étude, les gestes à cocher. Le calcul est
// dans `Core/LectureEtude.swift`.
//
// Orange = aujourd'hui, pêche = ce que les gestes ajoutent, vert = atteint.

/// Le mouvement de l'anneau et des barres : 0,6 s, sans rebond (un chiffre de
/// santé ne dépasse pas sa valeur).
private extension Animation {
    static let etude = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6)
}

// MARK: - L'anneau

struct AnneauDeGain: View {
    let avant: Int
    let apres: Int
    /// Faux avant l'arrivée de la fiche : l'anneau se remplit ensuite.
    let rempli: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let taille: CGFloat = 104
    private static let trait: CGFloat = 12

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.dsRemplissage, lineWidth: Self.trait)
            arc(apres, LectureEtude.atteint(apres) ? .dsCouvert : .dsGain)
            arc(avant, LectureEtude.atteint(avant) ? .dsCouvert : .dsAccentVif)
            // Un chiffre logé dans une forme de taille fixe : taille fixe.
            ChiffreQuiCompte(valeur: Double(rempli ? apres : 0), format: DS.pourcent)
                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.dsTexte)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, Self.trait)
        }
        .padding(Self.trait / 2)
        .frame(width: Self.taille, height: Self.taille)
        .animation(reduceMotion ? nil : .etude, value: apres)
        .animation(reduceMotion ? nil : .etude, value: rempli)
        .accessibilityHidden(true)
    }

    private func arc(_ valeur: Int, _ couleur: Color) -> some View {
        Circle()
            .trim(from: 0, to: rempli ? CGFloat(min(100, max(0, valeur))) / 100 : 0)
            .stroke(couleur, style: StrokeStyle(lineWidth: Self.trait, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

// MARK: - Le verdict

struct VerdictEtudeCarte: View {
    let verdict: String
    let quantite: String?
    /// « Ton repère est multiplié par 2,6 à cause de… »
    let besoin: String?
    let avant: Int
    let apres: Int
    let rempli: Bool

    var body: some View {
        DSLigneOuColonne(espacement: 16) {
            AnneauDeGain(avant: avant, apres: apres, rempli: rempli)
            VStack(alignment: .leading, spacing: 4) {
                Text(verdict)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)
                if let quantite {
                    Text(quantite)
                        .font(.dsSousTitre.monospacedDigit())
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let besoin {
                    Text(besoin)
                        .font(.dsLegende)
                        .tracking(DSTracking.legende)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(DS.paddingCarte)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(DS.pourcent(apres))
    }
}

// MARK: - Ce qui joue chez toi

/// Une ligne par cause ; la toucher déplie l'étude qui la porte.
struct CausesEtudeCarte: View {
    let facteurs: [FacteurEtude]
    let visible: Bool
    @State private var ouverts: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(facteurs.enumerated()), id: \.element.id) { rang, facteur in
                VStack(alignment: .leading, spacing: 0) {
                    if rang > 0 { DSSeparator(retrait: 0) }
                    ligne(facteur)
                }
                .verreCascade(visible, delai: 0.2 + Double(rang) * 0.07, decalage: 10)
            }
        }
        .dsCard()
    }

    @ViewBuilder
    private func ligne(_ facteur: FacteurEtude) -> some View {
        let ouvert = ouverts.contains(facteur.id)
        if LectureEtude.aLire(facteur) {
            Button {
                HapticService.shared.selection()
                withAnimation(reduceMotion ? nil : .kiwiFluide) {
                    if ouvert { ouverts.remove(facteur.id) } else { ouverts.insert(facteur.id) }
                }
            } label: {
                enTete(facteur, chevron: ouvert ? 180 : 0)
            }
            .buttonStyle(.dsPress)
            .accessibilityValue(ouvert ? "déplié" : "replié")
            .accessibilityHint("Montre l'étude")
            if ouvert {
                encart(facteur.constat ?? "", portee: facteur.portee, source: facteur.source)
                    .transition(.opacity)
            }
        } else {
            enTete(facteur, chevron: nil)
        }
    }

    private func enTete(_ facteur: FacteurEtude, chevron: Double?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            icone(facteur.icone)
                .accessibilityHidden(true)
            Text(NomNutriment.majusculeInitiale(facteur.dit ?? ""))
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsTexte)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.dsTertiaire)
                    .rotationEffect(.degrees(chevron))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 12)
        .frame(minHeight: DS.cibleTactile)
        .contentShape(Rectangle())
    }

    /// L'image de la réponse ; sans elle, une bulle : c'est toi qui l'as dit.
    @ViewBuilder
    private func icone(_ nom: String?) -> some View {
        if let nom, !nom.isEmpty {
            SafeFluent3DIcon(name: nom, size: 32)
        } else {
            DSTuileIcone(icone: "text.bubble", taille: 32)
        }
    }

    /// Ce que dit l'étude, jusqu'où elle va, et le lien pour la lire.
    private func encart(_ constat: String, portee: String?, source: SourceEtude?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !constat.isEmpty {
                Text(constat)
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let portee, !portee.isEmpty {
                texteSource(portee)
                    .foregroundStyle(Color.dsSecondaire)
                    .padding(.top, 8)
            }
            if let source, let citation = LectureEtude.citation(source) {
                if let lien = LectureEtude.lien(source) {
                    Link(destination: lien) {
                        HStack(spacing: 6) {
                            texteSource(citation)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Color.dsAccent)
                        .frame(minHeight: DS.cibleTactile, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint("Ouvre la source")
                } else {
                    texteSource(citation)
                        .foregroundStyle(Color.dsSecondaire)
                        .padding(.vertical, 8)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsEncart, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.leading, 44)
        .padding(.horizontal, DS.paddingCarte)
        .padding(.bottom, 14)
    }

    private func texteSource(_ citation: String) -> some View {
        Text(citation)
            .font(.dsLegende)
            .tracking(DSTracking.legende)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Les gestes

/// Des gestes à cocher : chacun dit ce qu'il ajoute à l'apport de la fiche.
struct GestesEtudeCarte: View {
    let gestes: [GesteEtude]
    @Binding var coches: Set<String>
    var apport: String? = nil
    let visible: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(gestes.enumerated()), id: \.element.id) { rang, geste in
                VStack(spacing: 0) {
                    if rang > 0 { DSSeparator(retrait: 0) }
                    ligne(geste)
                }
                .verreCascade(visible, delai: 0.3 + Double(rang) * 0.08, decalage: 10)
            }
        }
        .dsCard()
    }

    private func ligne(_ geste: GesteEtude) -> some View {
        let coche = coches.contains(geste.id)
        let detail = LectureEtude.sousLigne(geste)
        return Button {
            HapticService.shared.selection()
            if coche { coches.remove(geste.id) } else { coches.insert(geste.id) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                SafeFluent3DIcon(name: geste.icone, size: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(geste.id)
                        .font(.dsSousTitreFort)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsTexte)
                        .fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.dsLegende)
                            .tracking(DSTracking.legende)
                            .foregroundStyle(Color.dsSecondaire)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let apport, let effet = LectureEtude.effet(geste, pour: apport) {
                        Text(effet)
                            .font(.dsSousTitreFort.monospacedDigit())
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsAccent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                CocheEtude(coche: coche)
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 14)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityAddTraits(coche ? [.isSelected] : [])
        .accessibilityHint(coche ? "Retire ce geste de l'estimation" : "Ajoute ce geste à l'estimation")
    }
}

// MARK: - La coche

/// Un geste compté, ou non. Partagée par la fiche d'un apport et le Plan.
struct CocheEtude: View {
    let coche: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.dsTertiaire, lineWidth: 1.5)
                .opacity(coche ? 0 : 1)
            Circle()
                .fill(LinearGradient(stops: VerreMatiere.principal.arrets, startPoint: .top, endPoint: .bottom))
                .opacity(coche ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .scaleEffect(coche ? 1 : 0.5)
                .opacity(coche ? 1 : 0)
        }
        .frame(width: 24, height: 24)
        .animation(reduceMotion ? nil : .kiwiVif, value: coche)
        .accessibilityHidden(true)
    }
}
