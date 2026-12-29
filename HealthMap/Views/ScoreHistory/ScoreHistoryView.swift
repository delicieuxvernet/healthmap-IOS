import SwiftUI
import Accessibility

// MARK: - Évolution du score
//
// Un relevé par jour, sur une échelle qui ne bouge pas (0 à 100). Un point, deux
// points ou trois mois : la courbe dit toujours ce qu'elle sait, et le dit en
// pointillé quand elle enjambe des jours sans relevé. Seuls les relevés du
// calcul actuel sont là (`ScoreHistoryService.loadHistory`) : ceux d'avant
// suivaient une autre échelle.

struct ScoreHistoryView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel

    /// Les relevés, du plus récent au plus ancien ; nil pendant la lecture.
    @State private var releves: [ScoreSnapshot]? = nil
    /// La période affichée, calculée quand elle change (le doigt sur la courbe
    /// ne la recalcule pas).
    @State private var serie: [ScoreJour] = []
    @State private var periode = 30
    @State private var choisi: Int? = nil
    @State private var trace = false
    @State private var montreOffre = false
    // Observé pour re-rendre l'écran quand `isPremium` bascule (achat depuis
    // la porte) : `premiumVisible` est alors réévalué immédiatement.
    @ObservedObject private var subscriptionService = SubscriptionService.shared

    /// Le présent (score du jour, écart) reste net ; la trajectoire (courbe et
    /// relevés) est la part Premium. Rien à réserver avec un seul relevé.
    private var verrouille: Bool { dashboardVM.premiumVisible && tendance != nil }
    private var tendance: ScoreTendance? { ScoreCourbeCalcul.tendance(serie) }

    var body: some View {
        ZStack {
            // Page poussée : le fond de verre de l'app, sous son voile.
            VerrePageFond()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if releves != nil && dashboardVM.healthScore <= 0 && serie.allSatisfy({ $0.score == nil }) {
                        sansScore
                    } else {
                        carte
                            .dsSquelette(releves == nil)
                        suite
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.vertical, 16)
                .containerRelativeFrame(.horizontal)
            }
        }
        .navigationTitle("Évolution du score")
        .navigationBarTitleDisplayMode(.inline)
        .task { await lire() }
        .onChange(of: periode) { _, _ in recalculer() }
        .onChange(of: dashboardVM.healthScore) { _, _ in recalculer() }
        .sheet(isPresented: $montreOffre) { PaywallView(source: "historique_score") }
    }

    // MARK: - La carte : le score, sa réponse, sa courbe

    private var carte: some View {
        VStack(alignment: .leading, spacing: 0) {
            DSLigneOuColonne(alignementLigne: .bottom, espacement: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ton score aujourd'hui")
                        .font(.dsSousTitreMoyen)
                        .foregroundStyle(Color.dsSecondaire)
                    DSGrandChiffre(valeur: "\(max(0, dashboardVM.healthScore))", unite: "sur 100", taille: 56)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let tendance {
                    Text(tendance.pastille)
                        .font(.dsLegendeMoyenne.weight(.semibold))
                        .foregroundStyle(Color.dsAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.dsAccentPale, in: Capsule())
                        .padding(.bottom, 8)
                }
            }
            .accessibilityElement(children: .combine)

            Text(phrase)
                .font(.dsSousTitre)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            if !verrouille {
                if options.count > 1 {
                    VerreBascule(selection: $periode, options: options)
                        .padding(.top, 16)
                }
                courbe
                    .padding(.top, 16)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(rayon: Verre.rayonCarteFlottante)
    }

    private var phrase: String {
        guard let tendance, let premier = serie.first(where: { $0.score != nil }) else {
            return "C'est ton premier relevé. Il y en a un par jour : la courbe se trace dès demain."
        }
        return tendance.reponse + " Premier relevé de la période : le \(ProgresDates.jourCourt(premier.jour))."
    }

    /// Une période ne se propose que si l'historique la remplit.
    private var options: [(valeur: Int, libelle: String)] {
        let jours = ScoreCourbeCalcul.joursUtiles(releves ?? [], periode: 90)
        var sortie: [(valeur: Int, libelle: String)] = [(valeur: 7, libelle: "7 jours")]
        if jours > 7 { sortie.append((valeur: 30, libelle: "30 jours")) }
        if jours > 30 { sortie.append((valeur: 90, libelle: "3 mois")) }
        return sortie
    }

    private var courbe: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ScoreCourbe(serie: serie, hauteur: Self.hauteur, repere: true, trace: trace, choisi: choisi)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { lieu in
                        choisir(lieu.x, largeur: geo.size.width)
                    }
                    // Le glissé ne prend la main que s'il va de côté : la page
                    // continue de défiler sous le doigt.
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { geste in
                                guard abs(geste.translation.width) > abs(geste.translation.height) else { return }
                                choisir(geste.location.x, largeur: geo.size.width)
                            }
                    )
            }
            .frame(height: Self.hauteur)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Courbe de ton score")
            .accessibilityValue(ScoreHistoriqueAudio.resume(serie))
            .accessibilityChartDescriptor(ScoreHistoriqueAudio(serie: serie))

            HStack {
                Text(serie.first.map { ProgresDates.jourCourt($0.jour) } ?? "")
                Spacer(minLength: 8)
                Text("Aujourd'hui")
            }
            .font(.dsLegende)
            .foregroundStyle(Color.dsSecondaire)
            .accessibilityHidden(true)

            Text(lecture)
                .font(choisi == nil ? Font.dsLegende : Font.dsLegendeMoyenne)
                .foregroundStyle(choisi == nil ? Color.dsSecondaire : Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static let hauteur: CGFloat = 200

    /// Le jour touché, sinon ce que dit le pointillé quand il y en a un.
    private var lecture: String {
        if let choisi, serie.indices.contains(choisi) {
            let jour = serie[choisi]
            let date = ProgresDates.jourCourt(jour.jour)
            return jour.score.map { "\(date) : \($0) sur 100" } ?? "\(date) : pas de relevé"
        }
        if ScoreCourbeCalcul.liaisons(serie).contains(where: { !$0.plein }) {
            return "En pointillé : des jours sans relevé."
        }
        return "Touche la courbe pour lire un jour."
    }

    private func choisir(_ x: CGFloat, largeur: CGFloat) {
        guard largeur > 0, !serie.isEmpty else { return }
        let rang = min(serie.count - 1, max(0, Int(x / largeur * CGFloat(serie.count))))
        guard rang != choisi else { return }
        HapticService.shared.selection()
        choisi = rang
    }

    // MARK: - Sous la carte : les relevés, ou la porte

    @ViewBuilder
    private var suite: some View {
        if verrouille {
            DSRappelPremium(titre: "Vois ta trajectoire complète",
                            texte: "Ta courbe et chaque relevé, jour après jour.") {
                montreOffre = true
            }
            .padding(.top, DS.interCarte)
        } else if !lignes.isEmpty {
            DSSectionHeader(titre: "Tes relevés")
            VStack(spacing: 0) {
                ForEach(lignes) { ligne in
                    rangee(ligne)
                    if ligne.id != lignes.last?.id { DSSeparator() }
                }
            }
            .dsCard()
        }
        Text("Le score est la moyenne de tes dix apports. Les relevés commencent le \(ProgresDates.jourCourt(ScoreGlobal.depuis)) : avant, il se calculait autrement.")
            .font(.dsLegende)
            .foregroundStyle(Color.dsSecondaire)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
    }

    private struct Ligne: Identifiable {
        let id: Date
        let score: Int
        /// L'écart avec le relevé d'avant ; nil pour le premier.
        let ecart: Int?
    }

    /// Les douze derniers relevés de la période, du plus récent au plus ancien.
    private var lignes: [Ligne] {
        let mesures = ScoreCourbeCalcul.releves(serie)
        guard mesures.count >= 2 else { return [] }
        let toutes = mesures.enumerated().compactMap { rang, index -> Ligne? in
            guard let score = serie[index].score else { return nil }
            let avant = rang > 0 ? serie[mesures[rang - 1]].score : nil
            return Ligne(id: serie[index].jour, score: score, ecart: avant.map { score - $0 })
        }
        return Array(toutes.suffix(12).reversed())
    }

    private func rangee(_ ligne: Ligne) -> some View {
        HStack(spacing: 12) {
            Text(ProgresDates.jourCourt(ligne.id))
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsTexte)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let ecart = ligne.ecart, ecart != 0 {
                Text((ecart > 0 ? "+" : "\u{2212}") + "\(abs(ecart))")
                    .font(.dsLegendeMoyenne)
                    .monospacedDigit()
                    .foregroundStyle(ecart > 0 ? Color.dsAccent : Color.dsSecondaire)
            }
            Text("\(ligne.score)")
                .font(.dsValeurLigneForte)
                .foregroundStyle(Color.dsTexte)
                .frame(minWidth: 32, alignment: .trailing)
        }
        .padding(.horizontal, DS.paddingCarte)
        .frame(minHeight: DS.cibleTactile)
        .accessibilityElement(children: .combine)
    }

    private var sansScore: some View {
        DSEtatVide(icone: "chart.line.uptrend.xyaxis",
                   titre: "Ton score arrive avec ton bilan",
                   texte: "Réponds au questionnaire : un relevé s'ajoute ensuite chaque jour.",
                   bouton: "Répondre au questionnaire") {
            dashboardVM.demarrerBilan()
        }
    }

    // MARK: - Lire

    private func lire() async {
        guard releves == nil else { return }
        let compte = AuthService.shared.sessionLocale?.user.id.uuidString
        let lus = await ScoreHistoryService.shared.loadHistory(userId: compte ?? "")
        guard AuthService.shared.sessionLocale?.user.id.uuidString == compte else { return }
        releves = lus
        // La plus longue période que l'historique remplit, un mois au plus.
        periode = ScoreCourbeCalcul.joursUtiles(lus, periode: 30) > 7 ? 30 : 7
        recalculer()
        trace = true
    }

    private func recalculer() {
        let lus = releves ?? []
        choisi = nil
        serie = ScoreCourbeCalcul.serie(
            lus,
            scoreDuJour: dashboardVM.healthScore,
            jours: ScoreCourbeCalcul.joursUtiles(lus, periode: periode)
        )
    }
}

// MARK: - Courbe lue par VoiceOver

/// La courbe du score pour VoiceOver : un résumé parlé, et la description
/// qui alimente le graphique audio d'iOS.
private struct ScoreHistoriqueAudio: AXChartDescriptorRepresentable {
    let serie: [ScoreJour]

    private var mesures: [(date: Date, score: Int)] {
        serie.compactMap { jour in jour.score.map { (date: jour.jour, score: $0) } }
    }

    private static func jour(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "fr_FR")))
    }

    /// « De 52 le 3 septembre à 68 le 9 octobre. Plus haut 70, plus bas 48,
    /// sur 12 relevés. »
    static func resume(_ serie: [ScoreJour]) -> String {
        let mesures = ScoreHistoriqueAudio(serie: serie).mesures
        guard let premier = mesures.first, let dernier = mesures.last else {
            return "Aucun relevé."
        }
        guard mesures.count > 1 else { return "Un relevé : \(premier.score) le \(jour(premier.date))." }
        let scores = mesures.map { $0.score }
        let haut = scores.max() ?? dernier.score
        let bas = scores.min() ?? dernier.score
        return "De \(premier.score) le \(jour(premier.date)) à \(dernier.score) le \(jour(dernier.date)). "
            + "Plus haut \(haut), plus bas \(bas), sur \(mesures.count) relevés."
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let points = mesures
        let debut = points.first?.date.timeIntervalSince1970 ?? 0
        // Un axe ne peut pas être réduit à un point : un jour de marge.
        let fin = max(points.last?.date.timeIntervalSince1970 ?? 0, debut + 86_400)

        let axeDates = AXNumericDataAxisDescriptor(
            title: "Date",
            range: debut...fin,
            gridlinePositions: []
        ) { valeur in
            Self.jour(Date(timeIntervalSince1970: valeur))
        }
        let axeScore = AXNumericDataAxisDescriptor(
            title: "Score",
            range: 0...100,
            gridlinePositions: [0, 50, 100]
        ) { valeur in
            "\(Int(valeur.rounded())) sur 100"
        }
        let donnees = AXDataSeriesDescriptor(
            name: "Score",
            // Des jours manquent : des notes séparées, pas une ligne continue.
            isContinuous: ScoreCourbeCalcul.liaisons(serie).allSatisfy { $0.plein },
            dataPoints: points.map {
                AXDataPoint(x: $0.date.timeIntervalSince1970, y: Double($0.score))
            }
        )
        return AXChartDescriptor(
            title: "Évolution de ton score",
            summary: Self.resume(serie),
            xAxis: axeDates,
            yAxis: axeScore,
            additionalAxes: [],
            series: [donnees]
        )
    }
}

#Preview {
    NavigationStack {
        ScoreHistoryView()
            .environmentObject(DashboardViewModel())
    }
}
