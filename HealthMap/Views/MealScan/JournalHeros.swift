import SwiftUI

// MARK: - Le haut du Journal (2.2.0) : où j'en suis, l'eau, le poids, la série
//
// Une seule carte héros, à la place du « Bilan du jour », de la carte Énergie et
// du total de calories qui se répétaient sur la même page. Habillage pur : les
// chiffres viennent de `JournalView`, qui les lit dans le journal et le profil.
// Aucun objectif n'est inventé : sans cible connue, il n'y a ni anneau ni reste.

struct JournalHeros: View {

    enum Etat: Equatable {
        /// La première lecture n'a encore rien rendu.
        case chargement
        /// La lecture a échoué et rien n'est gardé sur le téléphone.
        case echec
        case vide
        case chiffres
    }

    enum Jour: Equatable { case passe, aujourdhui, futur }

    let etat: Etat
    let jour: Jour
    let creneau: MealJournalService.MealSlot
    let kcal: Int
    /// Objectif du jour, activité comprise. nil : pas encore calculable.
    let budget: Int?
    let macros: [JournalMacrosCard.Ligne]
    /// Énergie active du jour (Apple Santé). nil : rien de partagé.
    let depense: Int?
    let santeLiee: Bool
    /// « Dîner ajouté · 3 aliments », juste après un ajout.
    let ajout: String?
    /// La lecture a échoué, mais les derniers repas connus sont affichés.
    let horsConnexion: Bool
    let impulsion: Int
    @Binding var ouvert: Bool
    let onNoter: () -> Void
    let onActivite: () -> Void
    let onReessayer: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduire

    private var principales: [JournalMacrosCard.Ligne] { macros.filter { $0.id != "fibres" } }
    private var fibres: JournalMacrosCard.Ligne? { macros.first { $0.id == "fibres" } }
    private var restantes: Int? { budget.map { $0 - kcal } }

    var body: some View {
        contenu
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.paddingCarte)
            .verreCarte(rayon: Verre.rayonCarteFlottante)
            .kiwiImpulsion(impulsion)
            .animation(reduire ? nil : Animation.kiwiFondu, value: etat)
    }

    @ViewBuilder
    private var contenu: some View {
        switch etat {
        case .chargement:
            resume.dsSquelette(true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Ton journal se charge")
        case .echec:
            echec
        case .vide:
            invitation
        case .chiffres:
            VStack(alignment: .leading, spacing: DS.interCarte) {
                Button {
                    HapticService.shared.selection()
                    withAnimation(reduire ? nil : Animation.kiwiVif) { ouvert.toggle() }
                } label: {
                    resume.contentShape(Rectangle())
                }
                .buttonStyle(.dsPress)
                .accessibilityLabel(libelleVocal)
                .accessibilityHint(ouvert ? "Replier le détail" : "Voir les objectifs, les fibres et l'activité")
                .accessibilityIdentifier("journal.bilanDuJour")

                if ouvert {
                    detail.transition(.opacity)
                }
            }
        }
    }

    // MARK: Les chiffres

    private var resume: some View {
        VStack(alignment: .leading, spacing: DS.interCarte) {
            DSLigneOuColonne(alignementLigne: .center, espacement: 16) {
                compteur
                VStack(spacing: 12) {
                    ForEach(principales) { ligne in
                        JournalLigneMacro(ligne: ligne, avecCible: ouvert)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            pied
        }
    }

    /// L'anneau et le grand chiffre ; sans objectif, le chiffre seul.
    @ViewBuilder
    private var compteur: some View {
        if let budget {
            ZStack {
                JournalAnneau(
                    fraction: budget > 0 ? Double(kcal) / Double(budget) : 0,
                    couleur: kcal > budget ? Color.dsACombler : Color.dicteeFondProfond,
                    fin: kcal > budget ? nil : Color.dicteeFondClair,
                    taille: 142,
                    epaisseur: 14
                )
                VStack(spacing: 0) {
                    DSGrandChiffre(valeur: DS.entier(kcal), taille: 36)
                    Text("sur \(DS.entier(budget)) kcal")
                        .font(.dsLegende)
                        .foregroundStyle(Color.dsSecondaire)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(width: 104)
            }
            .frame(width: 142, height: 142)
        } else {
            DSGrandChiffre(valeur: DS.entier(kcal), unite: "kcal", taille: 36)
        }
    }

    /// Une seule ligne : ce qui vient d'entrer, ou ce qu'il reste.
    private var pied: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(phraseDuPied)
                .font(.dsSousTitreMoyen)
                .tracking(DSTracking.sousTitre)
                .foregroundStyle(Color.dsTexte)
                .contentTransition(.opacity)
                .animation(reduire ? nil : Animation.kiwiSoft, value: phraseDuPied)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Text(ouvert ? "Réduire" : "Détail")
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(ouvert ? 180 : 0))
            }
            .font(.dsLegendeMoyenne)
            .foregroundStyle(Color.dsAccent)
        }
    }

    private var phraseDuPied: String {
        if horsConnexion { return "Hors connexion, derniers repas connus" }
        if let ajout { return ajout }
        guard let restantes else { return "Complète ton profil pour connaître ton objectif" }
        if restantes < 0 { return "\(DS.entier(-restantes)) kcal au-dessus de l'objectif" }
        if jour == .aujourdhui { return "Il te reste \(DS.entier(restantes)) kcal" }
        return "\(DS.entier(restantes)) kcal sous l'objectif"
    }

    // MARK: Le détail

    private var detail: some View {
        VStack(alignment: .leading, spacing: DS.interCarte) {
            DSSeparator(retrait: 0)
            if let fibres {
                JournalLigneMacro(ligne: fibres, avecCible: true)
            }
            if jour == .aujourdhui {
                ligneActivite
            }
            Text("Les protéines participent au renouvellement des muscles. Les fibres aident au bon fonctionnement du transit intestinal.")
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var ligneActivite: some View {
        Button(action: onActivite) {
            HStack(spacing: 12) {
                DSTuileIcone(icone: "figure.walk")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Activité")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.dsTexte)
                    Text(phraseActivite)
                        .font(.dsLegende)
                        .foregroundStyle(Color.dsSecondaire)
                        .contentTransition(.numericText())
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                DSChevron()
            }
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("Apple Santé. \(phraseActivite)")
        .accessibilityHint("Ouvre l'activité du jour")
    }

    private var phraseActivite: String {
        if let depense, depense > 0 { return "\(DS.entier(depense)) kcal dépensées, ajoutées à ton objectif" }
        return santeLiee ? "Rien de dépensé pour l'instant" : "Relie Apple Santé pour compter tes dépenses"
    }

    // MARK: Jour vide

    private var titreVide: String {
        guard jour == .aujourdhui else {
            return jour == .passe ? "Rien de noté ce jour-là" : "Rien de prévu ce jour-là"
        }
        switch creneau {
        case .breakfast: return "Note ton petit-déjeuner"
        case .lunch: return "Note ton déjeuner"
        case .dinner: return "Note ton dîner"
        case .snack: return "Note ta collation"
        }
    }

    private var texteVide: String {
        guard jour == .aujourdhui else {
            return "Dicte ou cherche un repas : il sera daté du jour affiché."
        }
        return "Dicte-le en une phrase : tes calories et tes apports s'affichent ici."
    }

    private var invitation: some View {
        Button {
            HapticService.shared.selection()
            onNoter()
        } label: {
            DSLigneOuColonne(alignementLigne: .center, espacement: 16) {
                Fluent3DIcon(name: Fluent3D.asset(pour: creneau), size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(titreVide)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    if jour == .aujourdhui, let budget {
                        DSGrandChiffre(valeur: DS.entier(budget), unite: "kcal pour la journée", taille: 36)
                    }
                    Text(texteVide)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityIdentifier("journal.bilanDuJour")
    }

    // MARK: Lecture impossible

    private var echec: some View {
        DSLigneOuColonne(alignementLigne: .top, espacement: 12) {
            DSTuileIcone(icone: "wifi.exclamationmark")
            VStack(alignment: .leading, spacing: 4) {
                Text("Ton journal n'a pas pu s'afficher")
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text("Vérifie ta connexion. Tes repas déjà notés sont bien gardés.")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                Button("Réessayer", action: onReessayer)
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    .frame(minHeight: DS.cibleTactile)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var libelleVocal: String {
        var phrases = [budget.map { "\(kcal) kilocalories sur \($0)." } ?? "\(kcal) kilocalories."]
        phrases += principales.map(\.libelleVocal)
        phrases.append(phraseDuPied + ".")
        return phrases.joined(separator: " ")
    }
}

// MARK: - Un repas que le serveur n'a pas pris

/// Le repas est ressorti de la journée ; il n'est pas perdu : un toucher le
/// renvoie.
struct JournalNonEnregistres: View {
    let repas: [MealJournalService.MealRecord]
    let onRenvoyer: () -> Void
    let onOublier: () -> Void

    private var titre: String {
        guard repas.count == 1, let seul = repas.first else {
            return "\(repas.count) repas n'ont pas été enregistrés"
        }
        let nom = FicheRepas.resume(seul.foods)
        return nom.isEmpty ? "Ton repas n'a pas été enregistré" : "Pas enregistré : \(nom)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DSTuileIcone(icone: "wifi.exclamationmark")
            VStack(alignment: .leading, spacing: 4) {
                Text(titre)
                    .font(.dsHeadline)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                Text("Gardé sur ton téléphone, il partira au retour du réseau.")
                    .font(.dsSousTitre)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                HStack(spacing: 20) {
                    Button("Réessayer") {
                        HapticService.shared.tap()
                        onRenvoyer()
                    }
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    Button("Ne pas l'ajouter") {
                        HapticService.shared.tap()
                        onOublier()
                    }
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsSecondaire)
                }
                .frame(minHeight: DS.cibleTactile)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DS.paddingCarte)
        .dsCard()
    }
}

// MARK: - Une macro : nom, grammes, barre

struct JournalLigneMacro: View {
    let ligne: JournalMacrosCard.Ligne
    /// Le détail est ouvert : l'objectif s'écrit à côté de la valeur.
    var avecCible: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduire

    private var ratio: Double {
        guard let cible = ligne.cible, cible > 0 else { return 0 }
        return ligne.grammes / cible
    }

    private var valeur: String {
        let grammes = DS.entier(Int(ligne.grammes.rounded()))
        guard avecCible, let cible = ligne.cible else { return "\(grammes)\(DS.fine)g" }
        return "\(grammes) / \(DS.entier(Int(cible.rounded())))\(DS.fine)g"
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(ligne.nom)
                    .font(.dsSousTitreMoyen)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsTexte)
                Spacer(minLength: 4)
                Text(valeur)
                    .font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.dsTexte)
                    .contentTransition(reduire ? .identity : .numericText())
                    .animation(reduire ? nil : Animation.kiwiFluide, value: valeur)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if ligne.cible != nil {
                BarreMacro(
                    fraction: min(1, ratio),
                    surplus: min(1, max(0, ratio - 1)),
                    teintes: ligne.teintes,
                    surplusFavorable: ligne.surplusFavorable,
                    hauteur: 8
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ligne.libelleVocal)
    }
}

extension JournalMacrosCard.Ligne {
    /// La valeur et l'objectif, dits d'une traite.
    var libelleVocal: String {
        let valeur = Int(grammes.rounded())
        guard let cible, cible > 0 else { return "\(nom) : \(valeur) grammes." }
        let base = "\(nom) : \(valeur) grammes sur \(Int(cible.rounded()))."
        guard grammes > cible else { return base }
        return base + (surplusFavorable ? " Au-dessus de l'objectif, dans le bon sens." : " Au-dessus de l'objectif.")
    }
}

// MARK: - Eau, poids, série

/// Trois pastilles de même largeur sous la saisie. L'eau se note d'ici, d'un
/// toucher sur le plus ; son libellé et le poids mènent à leur carte.
struct JournalPastilles: View {
    let gobelets: Int
    let poids: String
    /// nil : pas de série en cours, ou mode Zen.
    let serie: Int?
    let onBoire: () -> Void
    let onEau: () -> Void
    let onPoids: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduire

    private var objectifAtteint: Bool { gobelets >= SuiviEau.gobeletsParJour }

    var body: some View {
        DSLigneOuColonne(espacement: 8) {
            eau
            Button(action: onPoids) {
                etiquette("\(poids)\(DS.fine)kg") {
                    Image(systemName: "scalemass")
                        .font(.dsSousTitreMoyen)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.dsPress)
            .verreClair()
            .accessibilityLabel("Poids : \(poids) kilos")
            .accessibilityHint("Va à la carte du poids")
            if let serie {
                etiquette("\(serie) jour\(serie > 1 ? "s" : "")") {
                    Fluent3DIcon(name: Fluent3D.fire, size: 20)
                }
                .verreClair()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Série : \(serie) jour\(serie > 1 ? "s" : "")")
            }
        }
    }

    private var eau: some View {
        HStack(spacing: 0) {
            Button(action: onEau) {
                etiquette("\(JournalEauCard.litres(gobelets))\(DS.fine)L") {
                    Fluent3DIcon(name: Fluent3D.droplet, size: 20)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .accessibilityLabel("Eau : \(JournalEauCard.litres(gobelets)) litre")
            .accessibilityHint("Va à la carte de l'eau")

            Button(action: objectifAtteint ? onEau : onBoire) {
                Image(systemName: objectifAtteint ? "checkmark" : "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(objectifAtteint ? Color.dsCouvertTexte : Color.dsAccent)
                    .frame(width: 28, height: 28)
                    .background(objectifAtteint ? Color.dsCouvert.opacity(0.18) : Color.dsAccentPale, in: Circle())
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.trailing, 8)
                    .frame(minHeight: DS.cibleTactile)
                    // Le rond fait 28 pt ; la cible, elle, en fait 44.
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.dsPress)
            .accessibilityLabel(objectifAtteint ? "Objectif d'eau atteint" : "Ajouter un gobelet d'eau")
        }
        .verreClair()
        .animation(reduire ? nil : Animation.kiwiSnap, value: gobelets)
    }

    private func etiquette<Icone: View>(_ valeur: String, @ViewBuilder icone: () -> Icone) -> some View {
        HStack(spacing: 4) {
            icone().accessibilityHidden(true)
            Text(valeur)
                .font(.dsValeurLigneForte)
                .foregroundStyle(Color.dsTexte)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(reduire ? .identity : .numericText())
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
    }
}

// MARK: - Tes repas

/// Les repas du jour en une seule carte, une ligne par moment noté. Le moment
/// en cours est toujours là, même vide ; les autres moments vides se montrent
/// avec « Tout voir ».
struct JournalRepasDuJour: View {
    let repas: [RepasDuCreneau]
    /// Le moment en cours ; nil quand le jour affiché n'est pas aujourd'hui.
    let enCours: MealJournalService.MealSlot?
    let chargement: Bool
    /// L'entrée de la page est jouée : les lignes montent une à une.
    var entree: Bool = true
    /// Les repas épinglés, par leur identifiant de favori.
    let favoris: Set<String>
    /// Ce qui était noté hier au moment en cours.
    let hier: RepasDuCreneau?
    let onOuvrir: (MealJournalService.MealSlot) -> Void
    let onEtoile: (RepasFavori) -> Void
    let onHier: (RepasFavori) -> Void

    @State private var toutVoir = false
    @Environment(\.accessibilityReduceMotion) private var reduire

    private struct Ligne: Identifiable {
        let slot: MealJournalService.MealSlot
        let repas: RepasDuCreneau?
        var id: MealJournalService.MealSlot { slot }
    }

    private var toutes: [Ligne] {
        MealJournalService.MealSlot.ordreJournal.map { slot in
            Ligne(slot: slot, repas: repas.first { $0.slot == slot })
        }
    }

    private var visibles: [Ligne] {
        // Un autre jour sans rien de noté : les quatre moments s'offrent.
        if chargement || toutVoir || (enCours == nil && repas.isEmpty) { return toutes }
        return toutes.filter { $0.repas != nil || $0.slot == enCours }
    }

    private var lien: String? {
        if toutVoir { return "Réduire" }
        return visibles.count < toutes.count ? "Tout voir" : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            DSSectionHeader(titre: "Tes repas", lien: chargement ? nil : lien) {
                HapticService.shared.tap()
                withAnimation(reduire ? nil : Animation.kiwiVif) { toutVoir.toggle() }
            }
            VStack(spacing: 0) {
                ForEach(Array(visibles.enumerated()), id: \.element.id) { index, ligne in
                    if index > 0 { DSSeparator(retrait: 76) }
                    rangee(ligne)
                        .verreCascade(entree, delai: 0.06 + Double(index) * 0.05, decalage: 10)
                }
            }
            .padding(.vertical, 4)
            .dsCard()
            .dsSquelette(chargement)
        }
    }

    @ViewBuilder
    private func rangee(_ ligne: Ligne) -> some View {
        if let note = ligne.repas {
            HStack(spacing: 0) {
                JournalRangeeRepas(repas: note, enCours: ligne.slot == enCours) { onOuvrir(ligne.slot) }
                if let favori = RepasFavori(repas: note.saisies) {
                    JournalEtoile(epingle: favoris.contains(favori.id), nom: note.nom) { onEtoile(favori) }
                        .padding(.trailing, 8)
                }
            }
        } else {
            JournalRangeeVide(slot: ligne.slot, enCours: ligne.slot == enCours) { onOuvrir(ligne.slot) }
            if ligne.slot == enCours, let hier, let favori = RepasFavori(repas: hier.saisies) {
                JournalCommeHier(hier: hier) { onHier(favori) }
            }
        }
    }
}

/// « Comme hier » : le repas de la veille au même moment, repris d'un toucher.
struct JournalCommeHier: View {
    let hier: RepasDuCreneau
    let onReprendre: () -> Void

    var body: some View {
        Button {
            HapticService.shared.selection()
            onReprendre()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(Color.dsAccent)
                    .frame(width: 48)
                    .accessibilityHidden(true)
                Text("Comme hier : \(hier.nom)")
                    .font(.dsSousTitreMoyen)
                    .tracking(DSTracking.sousTitre)
                    .foregroundStyle(Color.dsAccent)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(DS.entier(hier.kcal)) kcal")
                    .font(.dsLegende.monospacedDigit())
                    .foregroundStyle(Color.dsSecondaire)
                    .fixedSize()
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.bottom, 8)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("Reprendre le repas d'hier : \(hier.nom), \(hier.kcal) kilocalories")
        .accessibilityHint("L'ajoute à ta journée, tu peux annuler ensuite")
        .accessibilityIdentifier("journal.commeHier")
    }
}

/// Un repas noté : sa photo quand il en a une, sinon l'icône de son moment.
struct JournalRangeeRepas: View {
    let repas: RepasDuCreneau
    let enCours: Bool
    let onOuvrir: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduire

    /// La photo prise par la personne, gardée sur le téléphone. Jamais une
    /// photo d'illustration à la place.
    private var photo: UIImage? {
        for saisie in repas.saisies {
            if let image = MealThumbnailStore.image(mealId: saisie.id, consumedAt: saisie.consumedAt) { return image }
        }
        return nil
    }

    var body: some View {
        Button {
            HapticService.shared.tap()
            onOuvrir()
        } label: {
            HStack(spacing: 12) {
                vignette
                VStack(alignment: .leading, spacing: 4) {
                    Text(repas.nom)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                        .lineLimit(2)
                    Text(repas.slot.label)
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(enCours ? Color.dsAccent : Color.dsSecondaire)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                calories
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 8)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("\(repas.slot.label) : \(repas.nom), \(repas.kcal) kilocalories")
        .accessibilityHint("Ouvre ce repas")
    }

    private var calories: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(DS.entier(repas.kcal))
                .font(.system(.headline, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(Color.dsTexte)
                .contentTransition(reduire ? .identity : .numericText())
                .animation(reduire ? nil : Animation.kiwiFluide, value: repas.kcal)
            Text("kcal")
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var vignette: some View {
        if let photo {
            Image(uiImage: photo)
                .resizable()
                .scaledToFill()
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Fluent3DIcon(name: Fluent3D.asset(pour: repas.slot), size: 32)
                .frame(width: 48, height: 48)
                .background(Color.dsAccentPale.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// Un moment sans repas : un carré en pointillés, et la suite à lui donner.
struct JournalRangeeVide: View {
    let slot: MealJournalService.MealSlot
    let enCours: Bool
    let onOuvrir: () -> Void

    private var titre: String {
        switch slot {
        case .breakfast: return "Ton petit-déjeuner"
        case .lunch: return "Ton déjeuner"
        case .dinner: return "Ton dîner"
        case .snack: return "Ta collation"
        }
    }

    var body: some View {
        Button {
            HapticService.shared.tap()
            onOuvrir()
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(enCours ? Color.dsAccentVif.opacity(0.6) : Color.dsTertiaire.opacity(0.5),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: "plus")
                            .font(.dsHeadline)
                            .foregroundStyle(enCours ? Color.dsAccent : Color.dsSecondaire)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(titre)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(enCours ? Color.dsAccent : Color.dsTexte)
                    Text(enCours ? "C'est le moment de le noter" : "Rien de noté")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 8)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityHint("Ouvre ce moment pour y ajouter un repas")
    }
}
