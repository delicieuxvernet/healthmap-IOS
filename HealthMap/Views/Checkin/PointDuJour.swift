import SwiftUI

// MARK: - Le point du jour : un symptôme par écran, trois réponses, un toucher

/// La question est formulée DANS LE SENS DU MIEUX (« Plus solides qu'avant ? »),
/// jamais neutre. Toucher une réponse la choisit ET fait avancer : pas de
/// bouton « Suivant ». On peut revenir en arrière, et partir à tout moment.
/// Feuille fermée en cours de route : ce qui a été répondu est gardé.
struct CheckinSymptomesSheet: View {
    let symptomes: [(id: String, nom: String, trend: SymptomTrend)]
    /// Ressenti par symptôme : 0 = mieux, 1 = pareil, 2 = moins bien.
    let onTerminer: ([String: Int]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var enArriere = false
    @State private var reponses: [String: Int] = [:]
    @State private var rendu = false

    private var courant: (id: String, nom: String, trend: SymptomTrend)? {
        symptomes.indices.contains(index) ? symptomes[index] : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            barre
                .padding(.top, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let courant {
                        question(courant)
                            .id(courant.id)
                            .transition(glissement)
                    }
                    Text("Une réponse par jour suffit : c'est elle qui dessine ton évolution.")
                        .font(.dsLegende)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                }
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollClipDisabled()
            sortie
        }
        .padding(.horizontal, DS.marge)
        .presentationDetents([.fraction(0.74), .large])
        .presentationDragIndicator(.visible)
        .verreFeuille()
        .onDisappear { rendre(fermer: false) }
    }

    /// La question suivante arrive de droite, la précédente de gauche.
    private var glissement: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: enArriere ? .leading : .trailing).combined(with: .opacity),
            removal: .opacity
        )
    }

    // MARK: En haut : revenir, où on en est, fermer

    private var barre: some View {
        HStack(spacing: 12) {
            Button {
                revenir()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.dsTexte)
                    .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .opacity(index > 0 ? 1 : 0)
            .disabled(index == 0)
            .accessibilityHidden(index == 0)
            .accessibilityLabel("Revenir à la question précédente")

            HStack(spacing: 4) {
                ForEach(symptomes.indices, id: \.self) { position in
                    Capsule()
                        .fill(position <= index ? Color.dsAccentVif : Color.dsRemplissage)
                        .frame(height: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Question \(min(index + 1, symptomes.count)) sur \(symptomes.count)")

            DSCloseButton { rendre() }
        }
    }

    // MARK: La question

    private func question(_ symptome: (id: String, nom: String, trend: SymptomTrend)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                DSTuileIcone(icone: symptome.trend.symbole,
                             teinte: .teinteSymptomes, encre: .teinteSymptomesTexte)
                Text("\(ProgresVerdict.majuscule(symptome.trend.noun)), aujourd'hui")
                    .font(.dsSousTitreMoyen)
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(symptome.trend.questionVersLeMieux)
                .dsPolice(28, .bold)
                .tracking(-0.8)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)

            VStack(spacing: DS.interCarte) {
                reponse(0, symbole: "arrow.up.right", titre: "Oui, mieux",
                        detail: symptome.trend.betterLabel, pour: symptome.id)
                reponse(1, symbole: "equal", titre: "Pareil",
                        detail: "Pas de changement", pour: symptome.id)
                reponse(2, symbole: "arrow.down.right", titre: "Moins bien",
                        detail: symptome.trend.worseLabel, pour: symptome.id)
            }
            .padding(.top, 24)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reponse(_ valeur: Int, symbole: String, titre: String, detail: String, pour id: String) -> some View {
        let choisie = reponses[id] == valeur
        return Button {
            choisir(valeur, pour: id)
        } label: {
            HStack(spacing: 12) {
                DSTuileIcone(icone: symbole)
                VStack(alignment: .leading, spacing: 0) {
                    Text(titre)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    Text(detail)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark.circle.fill")
                    .font(.dsSection)
                    .foregroundStyle(Color.dsAccent)
                    .opacity(choisie ? 1 : 0)
                    .scaleEffect(choisie || reduceMotion ? 1 : 0.6)
                    .accessibilityHidden(true)
            }
            .padding(DS.paddingCarte)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            // Verre chaud au repos, pêche une fois choisie.
            .verre(choisie ? VerreMatiere.clairActif : VerreMatiere.clair,
                   forme: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("\(titre), \(detail.lowercased())")
        .accessibilityAddTraits(choisie ? .isSelected : [])
    }

    // MARK: En bas : la sortie, toujours là

    private var sortie: some View {
        Button {
            HapticService.shared.selection()
            rendre()
        } label: {
            Text(reponses.isEmpty ? "Passer pour aujourd'hui" : "Terminer")
                .font(.dsSousTitreMoyen)
                .foregroundStyle(Color.dsAccent)
                .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .padding(.bottom, 8)
    }

    // MARK: Le parcours

    /// La réponse se colore, PUIS l'écran avance : c'est la fin de l'animation
    /// qui enchaîne, pas une minuterie.
    private func choisir(_ valeur: Int, pour id: String) {
        HapticService.shared.selection()
        let position = index
        withAnimation(reduceMotion ? .kiwiFondu : .kiwiSnap) {
            reponses[id] = valeur
        } completion: {
            avancer(depuis: position)
        }
    }

    private func avancer(depuis position: Int) {
        // Un second toucher pendant l'animation ne fait pas sauter un écran.
        guard position == index, !rendu else { return }
        guard index + 1 < symptomes.count else { return rendre() }
        enArriere = false
        withAnimation(reduceMotion ? .kiwiFondu : .kiwiSnap) { index += 1 }
    }

    private func revenir() {
        guard index > 0 else { return }
        HapticService.shared.selection()
        enArriere = true
        withAnimation(reduceMotion ? .kiwiFondu : .kiwiSnap) { index -= 1 }
    }

    /// Rend les réponses UNE fois : fin du parcours, sortie, ou feuille
    /// balayée vers le bas. Rien de répondu, rien à rendre.
    private func rendre(fermer: Bool = true) {
        guard !rendu else { return }
        rendu = true
        if !reponses.isEmpty { onTerminer(reponses) }
        if fermer { dismiss() }
    }
}
