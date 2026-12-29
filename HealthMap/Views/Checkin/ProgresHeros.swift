import SwiftUI

// MARK: - Le héros de Progrès : « est-ce que ça avance ? »
//
// Une carte, une réponse : combien d'apports sont au besoin (ou combien restent
// à affiner : une estimation peu précise n'est pas un zéro), le chemin du score
// sur sept jours, et les jours réellement notés. Le reste de l'écran détaille.
// Toute la carte ouvre l'évolution complète.

struct ProgresHeros: View {
    /// `nil` tant que les scores ne sont pas arrivés : la carte garde sa forme.
    let lecture: ProgresHerosLecture?
    /// Les sept derniers jours du score ; vide en gratuit (la trajectoire est
    /// la part Premium, zone `historique_score`).
    let serie: [ScoreJour]
    /// Le score du jour, celui de toute l'app.
    let score: Int?
    let jours: [Date]
    let joursNotes: Set<Date>
    /// Les repas ne sont pas encore lus : on ne dit pas « aucun ».
    let lectureDesRepas: Bool
    /// La lecture a échoué : on ne sait pas, et on le dit.
    let repasIllisibles: Bool
    let trace: Bool
    let ouvrir: () -> Void

    private var tendance: ScoreTendance? { ScoreCourbeCalcul.tendance(serie) }
    /// Une courbe a au moins deux relevés ; avant, la phrase suffit.
    private var aUneCourbe: Bool { tendance != nil }

    var body: some View {
        Button {
            HapticService.shared.tap()
            ouvrir()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                entete
                if let phrase {
                    Text(phrase)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                if aUneCourbe {
                    ScoreCourbe(serie: serie, trace: trace)
                        .padding(.top, 12)
                        .accessibilityHidden(true)
                }
                ProgresSemaineNotee(jours: jours, notes: joursNotes)
                    .padding(.top, aUneCourbe ? 4 : 16)
                    .dsSquelette(lectureDesRepas)
                pied
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(rayon: Verre.rayonCarteFlottante)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .dsSquelette(lecture == nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(vocal)
        .accessibilityHint("Ouvre l'évolution de ton score")
        .accessibilityIdentifier("progres.heros")
    }

    private var entete: some View {
        DSLigneOuColonne(alignementLigne: .bottom, espacement: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(lecture?.legende ?? "Apports à ton besoin")
                    .font(.dsSousTitreMoyen)
                    .foregroundStyle(Color.dsSecondaire)
                // « 10 sur 10 à affiner » se lisait comme une note parfaite :
                // tant que rien n'est précis, des mots, pas un chiffre.
                if lecture?.estAAffiner == true {
                    Text("À préciser")
                        .font(.dsGrandTitre)
                        .tracking(DSTracking.grandTitre)
                        .foregroundStyle(Color.dsTexte)
                } else {
                    DSGrandChiffre(valeur: "\(lecture?.valeur ?? 0)",
                                   unite: "sur \(lecture?.total ?? 10)",
                                   taille: 56)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let tendance {
                pastille(tendance.pastille)
            } else if lecture?.estAAffiner == true {
                pastille("Estimation")
            }
        }
    }

    private func pastille(_ texte: String) -> some View {
        Text(texte)
            .font(.dsLegendeMoyenne.weight(.semibold))
            .foregroundStyle(Color.dsAccent)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.dsAccentPale, in: Capsule())
            .padding(.bottom, 8)
    }

    /// Une phrase : la réponse quand on l'a, sinon ce qui manque au chiffre.
    private var phrase: String? {
        if let tendance, let score {
            return tendance.reponse + " Ton score est à \(score) sur 100."
        }
        return lecture?.precision
    }

    private var phraseDesRepas: String {
        repasIllisibles ? "Tes repas n'ont pas pu être lus" : ProgresLecture.phraseJoursNotes(joursNotes.count)
    }

    private var pied: some View {
        HStack(spacing: 8) {
            Text(phraseDesRepas)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .dsSquelette(lectureDesRepas)
            Spacer(minLength: 8)
            Text("Évolution")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsAccent)
            DSChevron(couleur: .dsAccent)
        }
        .padding(.top, 12)
    }

    private var vocal: String {
        guard let lecture else { return "Tes apports se calculent." }
        var phrases = [lecture.estAAffiner ? "\(lecture.legende), à préciser."
                                           : "\(lecture.legende), \(lecture.valeur) sur \(lecture.total)."]
        if let phrase { phrases.append(phrase) }
        if let tendance { phrases.append(tendance.pastille + ".") }
        if !lectureDesRepas { phrases.append(phraseDesRepas + ".") }
        return phrases.joined(separator: " ")
    }
}

// MARK: - Les sept jours

/// L'axe de la courbe, qui sert aussi de carnet : l'initiale du jour, et un
/// disque plein quand un repas y a été noté. Sept colonnes égales, calées sur
/// les cases de `ScoreCourbe`.
struct ProgresSemaineNotee: View {
    let jours: [Date]
    let notes: Set<Date>

    var body: some View {
        HStack(spacing: 0) {
            ForEach(jours, id: \.self) { jour in
                colonne(jour, note: notes.contains(jour), aujourdHui: jour == jours.last)
            }
        }
        .accessibilityHidden(true)
    }

    private func colonne(_ jour: Date, note: Bool, aujourdHui: Bool) -> some View {
        VStack(spacing: 4) {
            Text(ProgresLecture.initiale(jour))
                .dsPolice(13, aujourdHui ? .bold : .medium)
                .foregroundStyle(aujourdHui ? Color.dsTexte : Color.dsSecondaire)
            Circle()
                .fill(note ? Color.dsAccentVif : Color.dsRemplissage)
                .frame(width: 8, height: 8)
        }
        .frame(maxWidth: .infinity)
    }
}
