import SwiftUI

// MARK: - Deux semaines de repas, avant la toile et les suivis du bilan

private extension ProgresDuJournal {
    var titre: String { mesure == .calories ? "Énergie" : mesure.label }

    func quantite(_ valeur: Double) -> String {
        DS.decimal(valeur, decimales: mesure == .calories ? 0 : 1) + DS.fine + mesure.unit
    }

    func variationLisible(_ valeur: Double) -> String {
        guard quantite(abs(valeur)) != quantite(0) else { return "Stable" }
        return (valeur > 0 ? "+" : "−") + quantite(abs(valeur)) + " / jour"
    }

    var observation: (titre: String, detail: String) {
        guard let ecart else {
            return ("Journal en cours", "La comparaison commence à 3 jours notés dans chaque période.")
        }
        guard let part = variationPrincipale, quantite(abs(ecart)) != quantite(0) else {
            return ("Moyenne stable", "Les deux moyennes sont proches sur les jours notés.")
        }
        guard quantite(abs(part.valeur)) != quantite(0) else {
            return ("Plusieurs petits écarts", "Le détail par repas indique comment ils s’additionnent.")
        }
        let avant = (precedente.parCreneau[part.creneau] ?? 0) / Double(precedente.nombreJours)
        let apres = (recente.parCreneau[part.creneau] ?? 0) / Double(recente.nombreJours)
        return ("\(part.creneau.titreJournal) · \(variationLisible(part.valeur))",
                "De \(quantite(avant)) à \(quantite(apres)) en moyenne par jour noté.")
    }
}

private extension ProgresDuJournal.Semaine {
    var couverture: String {
        "\(nombreJours) jour\(nombreJours > 1 ? "s" : "") sur 7"
    }

    var periode: String {
        guard let debut = jours.first, let fin = jours.last else { return "" }
        return "\(ProgresDates.jourCourt(debut.date)) – \(ProgresDates.jourCourt(fin.date))"
    }
}

struct ProgresJournal: View {
    let repas: [MealJournalService.MealRecord]
    let chargement: Bool
    let calcul: (ProgresDuJournal) -> Void

    @State private var mesure: ProgresDuJournal.Mesure = .fiber
    @State private var precedente = false
    @Environment(\.accessibilityReduceMotion) private var reduire
    @Environment(\.colorScheme) private var apparence
    @Namespace private var curseur

    private var accent: Color { apparence == .dark ? .dsAccentPale : .dsAccent }

    var body: some View {
        let bilan = ProgresDuJournal(repas: repas, mesure: mesure)
        let semaine = precedente ? bilan.precedente : bilan.recente
        let vide = bilan.recente.nombreJours + bilan.precedente.nombreJours == 0
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DSLargeTitle(titre: "Progrès")
                Spacer()
                Button { calcul(bilan) } label: {
                    Image(systemName: "info.circle")
                        .font(.dsHeadline)
                        .frame(width: DS.cibleTactile, height: DS.cibleTactile)
                        .verreClair(Circle())
                }
                .buttonStyle(.dsPress)
                .accessibilityLabel("Comprendre le calcul des moyennes")
            }
            .padding(.top, DS.hautTitreOnglet)

            if vide && chargement {
                ProgressView("Lecture de ton journal")
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else if vide {
                sansRepas
            } else {
                selection
                if let moyenne = semaine.moyenne {
                    graphique(bilan, semaine, moyenne: moyenne)
                } else {
                    sansRepas
                }
                comparaison(bilan)
            }
        }
        .foregroundStyle(Color.dsTexte)
    }

    private var selection: some View {
        VStack(spacing: 2) {
            DSLigneOuColonne(espacement: 0) {
                segment(.fiber)
                segment(.proteins)
                segment(.calories)
            }
            .padding(4)
            .verre(.piste, forme: RoundedRectangle(cornerRadius: 19, style: .continuous))
            DSLigneOuColonne(espacement: 0) {
                periode(false)
                periode(true)
            }
        }
        .padding(.top, DS.interCarte)
        .padding(.bottom, 6)
    }

    private func segment(_ option: ProgresDuJournal.Mesure) -> some View {
        let actif = option == mesure
        return Button {
            guard !actif else { return }
            HapticService.shared.selection()
            withAnimation(reduire ? nil : .kiwiPastille) { mesure = option }
        } label: {
            Text(option == .calories ? "Énergie" : option.label)
                .dsPolice(14, actif ? .bold : .medium)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                .background {
                    if actif {
                        Color.clear
                            .verre(.curseur, forme: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .matchedGeometryEffect(id: "mesure", in: curseur)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityAddTraits(actif ? .isSelected : [])
        .accessibilityIdentifier("progres.mesure." + option.rawValue)
    }

    private func periode(_ avant: Bool) -> some View {
        let actif = precedente == avant
        return Button {
            guard !actif else { return }
            HapticService.shared.selection()
            withAnimation(reduire ? nil : .kiwiVif) { precedente = avant }
        } label: {
            Text(avant ? "7 jours précédents" : "7 derniers jours")
                .font(actif ? Font.dsLegendeMoyenne.bold() : Font.dsLegendeMoyenne)
                .foregroundStyle(actif ? accent : Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .bottom) {
                    if actif {
                        Capsule().fill(accent).frame(height: 2)
                            .matchedGeometryEffect(id: "semaine", in: curseur)
                            .offset(y: 5)
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityAddTraits(actif ? .isSelected : [])
    }

    private func graphique(_ bilan: ProgresDuJournal, _ semaine: ProgresDuJournal.Semaine,
                           moyenne: Double) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("\(bilan.titre) · \(semaine.periode)", systemImage: "chart.xyaxis.line")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(accent)
            DSLigneOuColonne(espacement: 6) {
                Text(bilan.quantite(moyenne) + " / jour")
                    .dsPolice(24, .bold)
                    .tracking(DSTracking.valeur24)
                    .monospacedDigit()
                    .contentTransition(reduire ? .identity : .numericText())
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !precedente, let ecart = bilan.ecart {
                    Text(bilan.variationLisible(ecart))
                        .font(.dsLegendeMoyenne)
                        .accessibilityLabel("Écart avec les 7 jours précédents. \(bilan.variationLisible(ecart))")
                } else {
                    Text(semaine.couverture).font(.dsLegendeMoyenne)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            ProgresBarresJournal(bilan: bilan, semaine: semaine)
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }

    private var sansRepas: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Aucun repas sur ces 7 jours", systemImage: "fork.knife")
                .font(.dsHeadline)
            Text("Chaque repas que tu notes dans le Journal complète ton graphique.")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
            Button {
                HapticService.shared.tap()
                NotificationCenter.default.post(name: .healthmapNavigateToTab,
                                                object: NavCardDestination.scanner.rawValue)
            } label: {
                Label("Ouvrir mon journal", systemImage: "book")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(accent)
                    .frame(minHeight: DS.cibleTactile)
            }
            .buttonStyle(.dsPress)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.paddingCarte)
        .dsCard()
        .padding(.top, DS.interCarte)
    }

    private func comparaison(_ bilan: ProgresDuJournal) -> some View {
        let observation = bilan.observation
        return VStack(spacing: 2) {
            DSLigneOuColonne(espacement: 4) {
                Text("Les deux semaines")
                    .dsPolice(19, .bold)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { calcul(bilan) } label: {
                    HStack(spacing: 4) {
                        Text("Le calcul")
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .font(.dsLegendeMoyenne)
                    .foregroundStyle(accent)
                    .frame(minHeight: DS.cibleTactile)
                }
                .buttonStyle(.dsPress)
            }
            Button { calcul(bilan) } label: {
                HStack(spacing: 12) {
                    VerrePastilleIcone(symbole: "chart.xyaxis.line", teinte: accent, taille: 42, tailleIcone: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(observation.titre).font(.dsSousTitreFort)
                        Text(observation.detail).font(.dsLegende).foregroundStyle(Color.dsSecondaire)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    DSChevron()
                }
                .padding(.horizontal, DS.paddingCarte)
                .padding(.vertical, 12)
                .dsCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityHint("Voir le détail de chaque semaine")
        }
        .padding(.top, 8)
    }
}

// Le graphique entier est un seul sélecteur, y compris sur petit écran.
// Toucher une colonne change la date. VoiceOver parcourt les mêmes sept jours.
private struct ProgresBarresJournal: View {
    let bilan: ProgresDuJournal
    let semaine: ProgresDuJournal.Semaine
    @State private var choix: Date?
    @Environment(\.accessibilityReduceMotion) private var reduire
    @Environment(\.dynamicTypeSize) private var taille
    @Environment(\.colorScheme) private var apparence

    private var index: Int {
        semaine.jours.firstIndex { $0.date == choix } ?? semaine.jours.lastIndex { $0.value != nil } ?? 0
    }

    var body: some View {
        if semaine.jours.indices.contains(index) {
            let jour = semaine.jours[index]
            let valeur = jour.value.map { bilan.quantite($0) } ?? "Aucun repas"
            let date = ProgresDates.jourCourt(jour.date)
            let aliments = semaine.aliments(le: jour.date)
            VStack(spacing: 8) {
                GeometryReader { cadre in
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(semaine.jours.indices, id: \.self) { i in
                            barre(semaine.jours[i], active: i == index)
                        }
                    }
                    .frame(width: cadre.size.width, height: cadre.size.height, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onTapGesture { point in
                        let fraction = point.x / max(cadre.size.width, 1)
                        selectionner(Int(fraction * CGFloat(semaine.jours.count)))
                    }
                }
                .frame(height: 140)
                DSLigneOuColonne(espacement: 8) {
                    Text(aliments ?? date)
                        .lineLimit(taille.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(jour.value == nil ? valeur : "\(valeur) ce jour")
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .font(.dsLegendeMoyenne)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Total du jour, \(bilan.titre.lowercased())")
            .accessibilityValue("\(date), \(valeur). \(aliments ?? "")")
            .accessibilityAdjustableAction { sens in
                selectionner(index + (sens == .increment ? 1 : -1))
            }
        }
    }

    private func selectionner(_ rang: Int) {
        guard semaine.jours.indices.contains(rang), rang != index else { return }
        HapticService.shared.selection()
        withAnimation(reduire ? nil : .kiwiVif) { choix = semaine.jours[rang].date }
    }

    private func barre(_ jour: SuiviEngineV4.DayPoint, active: Bool) -> some View {
        let nom = ["Dim", "Lun", "Mar", "Mer", "Jeu", "Ven", "Sam"][Calendar.current.component(.weekday, from: jour.date) - 1]
        let taux = bilan.maximum > 0 ? (jour.value ?? 0) / bilan.maximum : 0
        return VStack(spacing: 6) {
            if taux > 0 {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.dsAccentVif.opacity(active ? 1 : 0.23))
                    .frame(width: 26, height: max(3, 100 * CGFloat(taux)))
            } else {
                Text(jour.value == nil ? "–" : "0").font(.dsLegendeMoyenne).foregroundStyle(Color.dsSecondaire)
            }
            Text(taille >= .xxLarge ? String(nom.prefix(1)) : nom)
                .dsPolice(12, active ? .bold : .medium)
                .foregroundStyle(active ? (apparence == .dark ? Color.dsAccentPale : .dsAccent) : Color.dsSecondaire)
                .underline(active)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Détail du calcul

struct ProgresCalculJournal: View {
    let bilan: ProgresDuJournal
    @Environment(\.dismiss) private var fermer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.interCarte) {
                HStack {
                    Text("Tes deux semaines").font(.dsSection).accessibilityAddTraits(.isHeader)
                    Spacer()
                    DSCloseButton { fermer() }
                }
                Text("\(bilan.titre) · Repas notés")
                    .font(.dsHeadline)
                semaine(bilan.recente)
                semaine(bilan.precedente)
                Text("Un jour sans repas noté reste vide. La moyenne reprend seulement les jours renseignés, même si tu as oublié un repas.")
                if bilan.ecart != nil {
                    Text("Pour chaque moment, on divise ses apports par le nombre de jours renseignés de la période. Les écarts peuvent aussi venir d’une différence de saisie.")
                } else {
                    Text("Dès qu’il y aura au moins trois jours notés de chaque côté, tu verras l’écart entre les deux moyennes.")
                }
            }
            .font(.dsSousTitre)
            .foregroundStyle(Color.dsTexte)
            .padding(DS.marge)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize)
        .verreFeuille()
    }

    private func semaine(_ periode: ProgresDuJournal.Semaine) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(periode.periode).font(.dsHeadline)
            if let moyenne = periode.moyenne {
                Text("\(periode.couverture) · \(periode.nombreRepas) repas")
                Text("\(bilan.quantite(periode.total)) au total · \(bilan.quantite(moyenne)) / jour")
                    .font(.dsSousTitreFort)
                DSSeparator(retrait: 0)
                ForEach(MealJournalService.MealSlot.ordreJournal, id: \.rawValue) { creneau in
                    if let total = periode.parCreneau[creneau] {
                        DSLigneOuColonne(espacement: 4) {
                            Text(creneau.titreJournal)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(bilan.quantite(total / Double(periode.nombreJours)) + " / jour")
                                .monospacedDigit()
                        }
                    }
                }
            } else {
                Text("Aucun repas noté.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DS.paddingCarte)
        .dsCard()
    }
}
