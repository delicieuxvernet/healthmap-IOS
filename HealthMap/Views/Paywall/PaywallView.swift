import SwiftUI
import StoreKit
import RevenueCat

// MARK: - Paywall View (natif, maquette validée le 3 juillet 2026)
// Remplace le template RevenueCatUI par défaut : deux cartes de formule
// (annuelle mise en avant, hebdomadaire) pilotées par l'offering courante
// RevenueCat. Les prix et l'essai gratuit sont lus depuis StoreKit —
// jamais codés en dur, ils suivent App Store Connect.
//
// Verre liquide (2 octobre 2026) : la feuille Premium de la maquette « Motion
// v3 ». Feuille de verre presque blanche (coins de 38), la mascotte de 84 pt
// qui éclot sur son halo tournant, « Kiwio Premium » en vert foncé, les
// bénéfices en cascade (pastilles teintées), l'action principale en verre vert
// de 54 pt avec son reflet, la mention de prix, « Plus tard » en vert. Seule
// la présentation change : formules, prix, essai, mentions d'abonnement,
// code promo, restauration et liens sont ceux d'avant, lus aux mêmes endroits.
/// Une formule affichable par le paywall : soit un package de l'offering
/// RevenueCat, soit un produit lu DIRECTEMENT depuis StoreKit (repli quand
/// l'offering est vide ou incomplète). Le paywall ne manipule que ce type, ce
/// qui rend l'affichage indépendant de la configuration du tableau de bord.
struct PlanOption: Identifiable, Equatable {
    let product: StoreProduct
    /// nil quand la formule vient du repli StoreKit.
    let package: Package?

    var id: String { product.productIdentifier }
    var localizedPriceString: String { product.localizedPriceString }
    var price: Decimal { product.price }
    var introductoryDiscount: StoreProductDiscount? { product.introductoryDiscount }
    // `RevenueCat.` : StoreKit (importé pour `offerCodeRedemption`) déclare
    // aussi un `SubscriptionPeriod`.
    var periodUnit: RevenueCat.SubscriptionPeriod.Unit? { product.subscriptionPeriod?.unit }

    static func == (lhs: PlanOption, rhs: PlanOption) -> Bool { lhs.id == rhs.id }
}

/// Le bouton d'achat et la mention de prix du paywall. Sans essai (pas de
/// droit chez Apple, réseau en échec, formule sans essai) : « Continuer » et
/// le prix réel, jamais le mot « gratuit ».
enum TexteAchat {
    static func titre(essai: String?) -> String {
        guard let essai else { return "Continuer" }
        return "Essayer \(gratuit(essai))"
    }

    /// « 7 jours gratuits », « 1 mois gratuit » : un seul endroit accorde.
    static func gratuit(_ essai: String) -> String {
        "\(essai) \(essai.hasPrefix("1 ") ? "gratuit" : "gratuits")"
    }

    /// Le prix annoncé dès le comparatif : ce que l'App Store demande, l'essai
    /// d'abord s'il existe. `nil` tant qu'aucune formule n'est arrivée.
    static func apercu(annuel: String?, semaine: String?, essai: String?) -> String? {
        guard let annuel else { return semaine.map { "\($0) par semaine, sans engagement." } }
        let debut = essai.map { "\(gratuit($0)), puis \(annuel) par an." } ?? "\(annuel) par an."
        return debut + (semaine.map { " Ou \($0) par semaine." } ?? "")
    }

    static func prix(_ prix: String, periode: String, essai: String?) -> String {
        guard let essai else { return "\(prix) / \(periode)." }
        return "Gratuit \(essai), puis \(prix) / \(periode)."
    }
}

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Aux tailles d'accessibilité, le badge d'une formule passe sous son nom
    /// (« 7 jours gratuits · -51 % » se tassait et se coupait en AX3).
    @Environment(\.dynamicTypeSize) private var tailleTexte
    @ObservedObject private var subscriptionService = SubscriptionService.shared

    let source: String
    /// Ouverte parce qu'une limite du jour vient d'être atteinte : la feuille
    /// commence par « Oups ! » et montre les captures de Premium
    /// (`LimiteDuJour.swift`). `nil` : la feuille Premium habituelle.
    let limite: LimiteDuJour?

    @State private var selectedPlan: PlanOption?
    @State private var isPurchasing = false
    @State private var isRestoring = false
    @State private var alertMessage: String?
    @State private var showAlert = false
    @State private var showPurchaseSuccess = false

    /// Saisie d'un code promo en cours (feuille Apple ouverte, puis attente de
    /// l'activation) : le bouton dit ce qu'il fait au lieu de rester inerte.
    @State private var isRedeemingPromo = false

    /// Feuille Apple de saisie d'un code (`offerCodeRedemption`) ouverte.
    @State private var feuilleCodePromo = false

    /// L'attente après la feuille n'a ouvert aucun accès : on le dit, et on
    /// propose la page de l'App Store où le même code se saisit aussi. Jamais
    /// « code invalide » : la feuille système ne dit pas ce qui y a été fait.
    @State private var codeSansEffet = false

    @Environment(\.openURL) private var openURL

    /// Ce qui vient d'ouvrir l'accès — le texte de confirmation n'est pas le
    /// même après un paiement et après un code promo.
    @State private var successKind: PremiumSuccessKind = .achat

    /// Le chargement des offerings a échoué (ou dépassé le timeout) : on montre
    /// un message + bouton Réessayer au lieu d'un spinner infini. Sans cet état,
    /// un échec RevenueCat laissait le paywall bloqué sur « Chargement des
    /// offres… » sans issue (symptôme du refus App Review 2.1(b) du 20 juillet).
    @State private var offeringsFailed = false

    /// Durée max d'attente des offerings avant de basculer en état d'échec.
    private static let offeringsTimeout: Duration = .seconds(10)

    /// La feuille est installée : la mascotte éclot, le contenu suit en
    /// cascade (délais de la maquette : 0,05 · 0,12 · 0,22 + 0,06 par ligne ·
    /// 0,42).
    @State private var revele = false

    /// Marge latérale de la feuille (maquette : 24).
    private static let marge: CGFloat = 24

    /// Le comparatif « Standard ou Premium ? » passe avant les formules à
    /// chaque ouverture, tant qu'on n'est pas abonné (décision d'Arthur,
    /// 9 octobre 2026). Le plafond d'une fois par semaine ajouté par la
    /// conformité l'avait fait disparaître : retiré le 10 octobre à sa demande.
    /// Décidé une fois, à l'ouverture. À la limite du jour, « Oups ! » est
    /// lui-même l'écran d'ouverture : la feuille commence par lui.
    @State private var montreComparatif: Bool

    init(source: String = "generic", limite: LimiteDuJour? = nil) {
        self.source = limite?.source ?? source
        self.limite = limite
        _montreComparatif = State(initialValue: limite == nil && !SubscriptionService.shared.isPremium)
    }

    /// Formules disponibles : celles de l'offering RevenueCat, COMPLÉTÉES par
    /// les produits lus directement depuis StoreKit (repli). La durée provient
    /// du produit lui-même, jamais du type de package — une formule reste donc
    /// affichable même absente de l'offering.
    private var planOptions: [PlanOption] {
        var options = (subscriptionService.offerings?.current?.availablePackages ?? [])
            .map { PlanOption(product: $0.storeProduct, package: $0) }
        let known = Set(options.map(\.id))
        options += subscriptionService.directProducts
            .filter { !known.contains($0.productIdentifier) }
            .map { PlanOption(product: $0, package: nil) }
        return options
    }

    private var annualPlan: PlanOption? { planOptions.first { $0.periodUnit == .year } }
    private var weeklyPlan: PlanOption? { planOptions.first { $0.periodUnit == .week } }

    /// Formule courte mise en avant à côté de l'annuel : l'hebdo, et rien
    /// d'autre. Depuis le 18 août 2026 seules deux formules sont vendues
    /// (hebdo + annuel) ; si l'hebdo manque, mieux vaut n'afficher aucune
    /// formule courte qu'un produit que personne ne peut acheter.
    private var shortPlan: PlanOption? { weeklyPlan }

    /// La formule choisie, relue parmi les formules à jour : gardée telle
    /// quelle, elle montrait l'ancien prix après une relecture chez Apple.
    private var planChoisi: PlanOption? {
        planOptions.first { $0.id == selectedPlan?.id } ?? selectedPlan
    }

    /// Un achat, une restauration ou un code est en route : la feuille ne se
    /// ferme pas et rien d'autre ne démarre avant la réponse d'Apple.
    private var occupe: Bool { isPurchasing || isRestoring }

    var body: some View {
        Group {
            if montreComparatif {
                ComparatifPremiumView(
                    onContinuer: { passerAuxFormules() },
                    onPlusTard: { fermer() },
                    prix: TexteAchat.apercu(annuel: annualPlan?.localizedPriceString,
                                            semaine: weeklyPlan?.localizedPriceString,
                                            essai: trialLabel(for: annualPlan)),
                    codePromoEnCours: isRedeemingPromo,
                    onCodePromo: { ouvrirCodePromo() }
                )
                .transition(.opacity)
            } else {
                formules
                    .transition(.opacity)
            }
        }
        // Une seule feuille, une seule matière, du comparatif à l'achat.
        .presentationBackground { VerreFeuilleFond() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Verre.rayonFeuille)
        .interactiveDismissDisabled(occupe)
        .task {
            await loadOfferingsWithTimeout()
        }
        .onAppear {
            AnalyticsService.shared.track(.paywallShown, properties: [
                "source": source,
                "comparatif": montreComparatif,
            ])
        }
        // L'offering peut arriver après l'apparition (cold start, réseau lent) :
        // on sélectionne alors la formule annuelle par défaut dès qu'elle existe,
        // et on efface un éventuel état d'échec affiché entre-temps.
        .onChange(of: subscriptionService.offerings) { _, _ in syncSelection() }
        // Le repli StoreKit peut arriver après l'offering : même resynchronisation.
        .onChange(of: subscriptionService.directProducts.count) { _, _ in syncSelection() }
        // Code promo : la feuille système Apple se referme sans rien dire à
        // l'app. Sans cette observation, un code VALIDE laissait le paywall
        // identique — mêmes formules, même CTA d'achat encore actif — et le
        // testeur concluait que son code n'avait pas marché (ou repayait).
        .onChange(of: subscriptionService.isPremium) { _, actif in
            if actif { showPurchaseSuccess = true }
        }
        // Feuille Apple native de saisie d'un code d'offre : présentée depuis
        // la feuille Premium elle-même, elle prévient l'app à sa fermeture.
        .offerCodeRedemption(isPresented: $feuilleCodePromo) { _ in
            Task { await apresFeuilleCodePromo() }
        }
        .alert("Code promo", isPresented: $codeSansEffet) {
            Button("Saisir sur l'App Store") { openURL(ReglagesLiens.codePromoAppStore) }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Aucun code n'a été appliqué. Si tu viens d'en saisir un, laisse-lui quelques secondes puis touche « Restaurer mes achats ». Tu peux aussi saisir ton code directement sur l'App Store.")
        }
        .alert("Kiwio Premium", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
        .sheet(isPresented: $showPurchaseSuccess) {
            PremiumPurchaseSuccessView(
                kind: successKind,
                echeance: echeanceLabel,
                onExplore: {
                    completeSuccess()
                },
                onBilan: {
                    completeSuccess(destination: .bilan)
                }
            )
            .healthMapActionSheet()
            .interactiveDismissDisabled()
        }
    }

    /// La feuille des formules : la mascotte, la promesse, les bénéfices,
    /// puis l'achat. Ton calme, sans capitales ni compte à rebours. La cascade
    /// se joue quand ces formules arrivent à l'écran.
    private var formules: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let limite {
                    // Limite du jour atteinte : « Oups ! » d'abord, en très
                    // grand, puis les captures de ce que Premium montre.
                    OupsEnTete(limite: limite)
                        .padding(.top, 60)
                        .verreCascade(revele, delai: 0.05, decalage: 10)

                    ApercuCapturesPremium()
                        .padding(.top, 24)
                        .verreCascade(revele, delai: 0.14, decalage: 14)

                    Text("Avec Kiwio Premium")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.teinteKiwiTexte)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 26)
                } else {
                    embleme
                        .padding(.top, 60)

                    header
                        .padding(.top, 16)
                        .verreCascade(revele, delai: 0.12, decalage: 10)
                }

                featureList
                    .padding(.top, limite == nil ? 20 : 12)

                achat
                    .verreCascade(revele, delai: 0.42)
            }
            .padding(.horizontal, Self.marge)
            // Maquette : 18 pt sous le dernier élément.
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
        }
        // Épinglée : le code promo et la croix ne défilent pas. Un code reçu
        // se saisit dès l'ouverture, sans chercher en bas de la feuille
        // (demande d'Arthur, 13 oct. 2026).
        .overlay(alignment: .top) { barreDuHaut }
        .onAppear { revele = true }
    }

    /// « Passer à Premium » sur le tableau : place aux formules.
    private func passerAuxFormules() {
        withAnimation(reduceMotion ? nil : .kiwiSnap) {
            montreComparatif = false
        }
    }

    // MARK: - Header

    /// Ferme la feuille sans achat (croix ou « Plus tard »).
    private func fermer() {
        AnalyticsService.shared.track(.paywallDismissed, properties: [
            "source": source,
            "outcome": "closed",
            "etape": montreComparatif ? "comparatif" : "formules",
        ])
        dismiss()
    }

    /// Le haut de la feuille, épinglé : « J'ai un code promo » à gauche, la
    /// croix à droite, chacun dans son verre (lisibles quand le contenu passe
    /// dessous).
    private var barreDuHaut: some View {
        HStack(alignment: .center, spacing: 8) {
            boutonCodePromo
            Spacer(minLength: 0)
            DSCloseButton { fermer() }
        }
        .disabled(occupe)
        .padding(.top, 12)
        .padding(.horizontal, DS.paddingCarte)
    }

    /// Le même bouton que sur le comparatif (`BoutonCodePromo`).
    private var boutonCodePromo: some View {
        BoutonCodePromo(enCours: isRedeemingPromo) { ouvrirCodePromo() }
    }

    /// Ouvre la feuille Apple de saisie d'un code d'offre (codes créés dans
    /// App Store Connect : codes uniques et codes personnalisés comme
    /// NAIA08), depuis l'une ou l'autre étape de la feuille.
    private func ouvrirCodePromo() {
        isRedeemingPromo = true
        successKind = .codePromo
        feuilleCodePromo = true
    }

    /// La mascotte de 84 pt sur son halo tournant (il déborde de 14) : elle
    /// éclot de 0,4 à 1 en 0,7 s sur un ressort qui dépasse franchement
    /// (maquette : `.7s cubic-bezier(.3,1.6,.5,1) .05s`), pendant le fondu
    /// de 0,3 s du contenu. Sous « Réduire les animations » : fondu seul.
    private var embleme: some View {
        ZStack {
            KiwiMascotteHalo()
            KiwiMascotte(animee: true)
        }
        .frame(width: 84, height: 84)
        .scaleEffect((revele || reduceMotion) ? 1 : 0.4)
        .animation((revele && !reduceMotion) ? Animation.spring(duration: 0.7, bounce: 0.4).delay(0.05) : nil,
                   value: revele)
        .opacity(revele ? 1 : 0)
        .animation(revele ? Animation.kiwiSnap : nil, value: revele)
        .accessibilityHidden(true)
    }

    /// « Kiwio Premium » en vert foncé (13 / 700), puis la promesse en titre
    /// (24 / 700). Les mots sont ceux d'avant ; seule la coupe des lignes suit
    /// les virgules, pour qu'un titre de 24 ne laisse pas un mot seul.
    private var header: some View {
        VStack(spacing: 4) {
            Text("Kiwio Premium")
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.teinteKiwiTexte)

            // « chaque jour » et non « sans limite » : le serveur plafonne les
            // scans photo à 30 par jour en Premium (`analyze-meal-photo`).
            Text("Ton bilan complet,\ntes solutions et tes scans,\nchaque jour.")
                .dsPolice(24, .bold)
                .tracking(-0.6)
                .foregroundStyle(Color.dsTexte)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
    }

    /// Ce que Premium change, avec le contraste gratuit là où il existe :
    /// « 30 photos par jour » ne dit rien tant qu'on ignore qu'on en a 3. Un
    /// seul accent : une couleur par ligne ne voulait rien dire.
    private var featureList: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Les plafonds réels du serveur, lus au même endroit que le
            // tableau comparatif : on ne dit jamais « illimité ».
            if limite != nil {
                // Arrivé au bout d'une limite : TOUT ce que Premium débloque,
                // à commencer par ce qui vient de manquer.
                featureRow(0, "camera", photos, photosGratuites)
                featureRow(1, "mic", "\(ComparatifPremium.dicteesPremiumParJour) repas dictés ou écrits par jour",
                           "\(VoiceMealService.QuotaStore.dictéesGratuitesParJour) par jour en gratuit")
                featureRow(2, "chart.bar.xaxis", "Tes \(LimiteDuJour.nombreDeMicros) micronutriments chiffrés", "vitamines, minéraux, acides gras")
                featureRow(3, "chart.xyaxis.line", "Tes tendances détaillées", "semaine après semaine")
                featureRow(4, "testtube.2", "Le pourquoi de chaque apport", "et le geste qui le comble")
                featureRow(5, "map", "Ton plan complet, pas à pas", "compléments et solutions")
            } else {
                featureRow(0, "camera", photos, photosGratuites)
                featureRow(1, "chart.xyaxis.line", "Tes tendances détaillées", "semaine après semaine")
                featureRow(2, "testtube.2", "Le pourquoi de chaque apport", "et le geste qui le comble")
                featureRow(3, "map", "Ton plan complet, pas à pas", "compléments et solutions")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var photos: String { "\(ComparatifPremium.photosPremiumParJour) photos de repas par jour" }
    private var photosGratuites: String { "\(ComparatifPremium.photosStandardParJour) par jour en gratuit" }

    /// Une seule icône par ligne : la coche à gauche ET le symbole à droite
    /// faisaient doublon, pour deux fois plus de bruit visuel.
    private func featureRow(_ rang: Int, _ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            VerrePastilleIcone(symbole: icon, teinte: .dsAccentVif, taille: 36, tailleIcone: 19)

            VStack(alignment: .leading, spacing: 1) {
                // 15 / 500 sans interlettrage, comme la maquette.
                Text(title)
                    .font(.dsSousTitreMoyen)
                    .foregroundStyle(Color.dsTexte)
                Text(detail)
                    .font(.dsLegende)
                    .tracking(DSTracking.legende)
                    .foregroundStyle(Color.dsSecondaire)
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .verreCascade(revele, delai: 0.22 + Double(rang) * 0.06)
    }

    /// Le bas de la feuille : les formules et l'achat (ou l'attente, ou
    /// l'échec), « Plus tard », puis la restauration et les liens. Un seul
    /// bloc : il arrive d'un trait, en dernier.
    private var achat: some View {
        VStack(spacing: 0) {
            if subscriptionService.isPremium {
                // Un code, une restauration ou un achat vient d'ouvrir l'accès :
                // plus rien à vendre ici, et surtout pas une seconde fois.
                dejaPremium
            } else if annualPlan == nil && shortPlan == nil {
                if offeringsFailed {
                    offeringsErrorState
                } else {
                    loadingState
                }
            } else {
                planCards
                    .disabled(occupe)
                ctaButton
            }

            Button {
                fermer()
            } label: {
                // 15 pt sans interlettrage, comme la maquette.
                Text(subscriptionService.isPremium ? "Fermer" : "Plus tard")
                    .font(.dsSousTitre)
                    .foregroundStyle(Color.dsAccent)
                    .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)
            .disabled(occupe)
            .padding(.top, 4)

            footerLinks
                .padding(.top, 8)
        }
    }

    private var dejaPremium: some View {
        VStack(spacing: 4) {
            Text("Tu es Premium")
                .font(.dsHeadline)
                .foregroundStyle(Color.dsTexte)
            Text(echeanceLabel ?? "Tout est débloqué.")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(DS.marge)
        .dsCard()
        .accessibilityElement(children: .combine)
        .padding(.top, 24)
    }

    // MARK: - Plans

    /// Sélectionne une formule par défaut dès qu'une devient disponible, et
    /// efface l'état d'échec affiché entre-temps.
    private func syncSelection() {
        if annualPlan != nil || shortPlan != nil {
            offeringsFailed = false
        }
        if selectedPlan == nil {
            selectedPlan = annualPlan ?? shortPlan
        }
    }

    private var planCards: some View {
        VStack(spacing: DS.interCarte) {
            if let annual = annualPlan {
                // Offre de lancement (13 → 31 octobre 2026) : la carte montre le
                // prix qu'Apple fera VRAIMENT payer cette première année.
                if let lancement = offreLancement {
                    planCard(
                        plan: annual,
                        title: "Annuel",
                        detail: lancement.detailCarte,
                        badge: lancement.badgeCarte,
                        prix: lancement.prixCarte
                    )
                } else {
                    planCard(
                        plan: annual,
                        title: "Annuel",
                        detail: perMonthLabel(for: annual).map { "soit \($0) par mois" },
                        badge: annualBadge(annual)
                    )
                }
            }
            // Aucun repli si l'hebdo manque : la carte reste vide plutôt que de
            // proposer une formule qui n'est pas en vente (le cas « plus aucune
            // formule » est déjà couvert par l'état d'échec du paywall).
            if let weekly = weeklyPlan {
                planCard(
                    plan: weekly,
                    title: "Hebdomadaire",
                    detail: shortDetail(weekly),
                    badge: trialLabel(for: weekly).map(TexteAchat.gratuit)
                )
            }
        }
        .padding(.top, 24)
    }

    /// Une carte de formule. Le PRIX est l'information principale : la durée
    /// seule ne se compare pas, et c'est le prix qu'on vient chercher ici.
    /// Le badge est posé à GAUCHE — à droite il chevauchait la coche de
    /// sélection. Carte de verre ; la formule choisie porte un liseré d'accent.
    private func planCard(plan: PlanOption, title: String, detail: String?, badge: String?,
                          prix: String? = nil) -> some View {
        let isSelected = selectedPlan?.id == plan.id
        let prix = prix ?? priceLabel(for: plan)
        let forme = RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)

        return Button {
            selectedPlan = plan
        } label: {
            HStack(spacing: Theme.spacingSM) {
                VStack(alignment: .leading, spacing: 2) {
                    DSLigneOuColonne(alignementLigne: .center, espacement: 8) {
                        Text(title)
                            .font(.dsSousTitre)
                            .tracking(DSTracking.sousTitre)
                            .foregroundStyle(Color.dsSecondaire)
                        if let badge {
                            Text(badge)
                                .font(.dsLegendeMoyenne)
                                .foregroundStyle(isSelected ? Color.white : Color.dsSecondaire)
                                .fixedSize(horizontal: false, vertical: tailleTexte.isAccessibilitySize)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background {
                                    let teinte = isSelected ? Color.dsAccent : Color.dsRemplissage
                                    if tailleTexte.isAccessibilitySize {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(teinte)
                                    } else {
                                        Capsule().fill(teinte)
                                    }
                                }
                        }
                    }
                    Text(prix)
                        .font(.dsHeadline)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    if let detail {
                        Text(detail)
                            .font(.dsLegende)
                            .tracking(DSTracking.legende)
                            .foregroundStyle(Color.dsSecondaire)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Color.dsAccent : Color.dsTertiaire, lineWidth: 2)
                        .background(Circle().fill(isSelected ? Color.dsAccent : Color.clear))
                        .frame(width: 22, height: 22)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(DS.paddingCarte)
            .dsCard()
            .overlay(
                forme.strokeBorder(isSelected ? Color.dsAccent : Color.clear, lineWidth: 1.5)
            )
            // Le verre ne capte pas les touches : toute la carte reste la cible.
            .contentShape(forme)
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel([title, prix, detail, badge].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - CTA

    /// L'action principale en verre vert (54 pt, reflet qui passe), puis le
    /// prix et les conditions de l'abonnement.
    private var ctaButton: some View {
        VStack(spacing: 8) {
            PremiumAction(titre: ctaTitle, chargement: isPurchasing) {
                Task { await purchaseSelected() }
            }
            .disabled(occupe || planChoisi == nil)

            // Ce qu'on paie, et quand : lisible d'un coup d'œil. Les conditions
            // du renouvellement suivent, en plus petit.
            Text(prixAchat)
                .font(.dsSousTitreFort)
                .foregroundStyle(Color.dsTexte)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            Text(Self.renouvellement)
                .font(.dsLegende)
                .tracking(DSTracking.legende)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
    }

    private var loadingState: some View {
        // Squelette : deux formules et le bouton à leur place, jamais de
        // spinner. Les formes ne sont pas lues (VoiceOver : un seul libellé).
        VStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: DS.rayonCarte, style: .continuous)
                    .fill(Color.dsTrait)
                    .frame(height: 72)
            }
            Capsule()
                .fill(Color.dsTrait)
                .frame(height: 54)
                .padding(.top, 12)
        }
        .padding(.top, 24)
        .dsSquelette(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chargement des offres")
    }

    /// Échec (ou timeout) du chargement des offres StoreKit : message clair +
    /// Réessayer. Jamais de spinner sans issue.
    private var offeringsErrorState: some View {
        VStack(spacing: Theme.spacingSM) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 28, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.dsSecondaire)
                .accessibilityHidden(true)

            Text("Impossible de charger les offres.\nVérifie ta connexion et réessaie.")
                .font(.dsSousTitre)
                .foregroundStyle(Color.dsSecondaire)
                .multilineTextAlignment(.center)

            Button {
                Task { await loadOfferingsWithTimeout() }
            } label: {
                Text("Réessayer")
                    .font(.dsSousTitreFort)
                    .foregroundStyle(.white)
                    .frame(minWidth: 140)
                    .frame(minHeight: 44)
                    .verrePrincipal()
                    .contentShape(Capsule())
            }
            .buttonStyle(.dsPress)
        }
        .padding(.vertical, Theme.spacingXL)
    }

    private var footerLinks: some View {
        VStack(spacing: 0) {
            // Le code promo est en haut de la feuille, épinglé (`barreDuHaut`).
            Button {
                Task { await restore() }
            } label: {
                // La hauteur de 44 pt est DANS le libellé : posée sur le
                // bouton, elle réservait la place sans agrandir la cible.
                Group {
                    if isRestoring {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Text("Restaurer mes achats")
                            .font(.dsLegende)
                            .underline()
                            .foregroundStyle(Color.dsSecondaire)
                    }
                }
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
            }
            .disabled(occupe)
            .accessibilityHint("Restaure un abonnement Premium acheté précédemment avec ce même identifiant Apple.")

            DSLigneOuColonne(alignementLigne: .center, alignementColonne: .center, espacement: 16) {
                lienLegal("Conditions d'utilisation", ReglagesLiens.eulaApple)
                lienLegal("Politique de confidentialité", ReglagesLiens.confidentialite)
            }
        }
    }

    /// 44 pt de haut : un lien légal se touche aussi facilement qu'un bouton.
    private func lienLegal(_ titre: String, _ adresse: URL) -> some View {
        Link(destination: adresse) {
            Text(titre)
                .font(.dsLegende)
                .foregroundStyle(Color.dsSecondaire)
                .frame(minHeight: DS.cibleTactile)
                .contentShape(Rectangle())
        }
        .accessibilityHint("Ouvre la page dans Safari.")
    }

    // MARK: - Textes dérivés des produits StoreKit

    /// « Renouvellement le 28 août » / « Premium actif jusqu'au 28 août », lu
    /// depuis l'entitlement RevenueCat. Nil tant que la date n'est pas connue :
    /// on n'invente jamais une échéance, et l'écran de confirmation s'en passe.
    private var echeanceLabel: String? {
        guard let entitlement = subscriptionService.customerInfo?
            .entitlements[SubscriptionService.entitlementId],
              let expiration = entitlement.expirationDate else { return nil }
        let date = expiration.formatted(date: .abbreviated, time: .omitted)
        return entitlement.willRenew
            ? "Renouvellement le \(date)"
            : "Premium actif jusqu'au \(date)"
    }

    /// « Essayer 7 jours gratuits » (maquette), la durée lue chez Apple ;
    /// « Continuer » quand la formule choisie n'a pas d'essai.
    private var ctaTitle: String {
        if lancementChoisi != nil { return "Profiter de l'offre" }
        return TexteAchat.titre(essai: trialLabel(for: planChoisi))
    }

    /// L'offre de lancement de l'annuel, si Apple la propose à cette personne.
    private var offreLancement: OffreLancement? {
        OffreLancement.lire(annuel: annualPlan?.product)
    }

    /// L'offre de lancement, quand c'est l'annuel qui est choisi.
    private var lancementChoisi: OffreLancement? {
        guard let annual = annualPlan, selectedPlan?.id == annual.id else { return nil }
        return offreLancement
    }

    /// « Gratuit 7 jours, puis 30,00 € / an. » : le prix exact de l'App Store.
    private var prixAchat: String {
        guard let plan = planChoisi else { return "" }
        let price = plan.localizedPriceString
        let period: String
        switch plan.periodUnit {
        case .year: period = "an"
        case .week: period = "semaine"
        case .day: period = "jour"
        default: period = "mois"
        }
        return lancementChoisi?.noteAchat
            ?? TexteAchat.prix(price, periode: period, essai: trialLabel(for: plan))
    }

    /// Divulgation d'auto-renouvellement exigée par App Store 3.1.2 : durée,
    /// renouvellement automatique, et où/quand résilier. Affichée au point
    /// d'achat, en plus du titre, de la durée et du prix des cartes.
    private static let renouvellement = "Abonnement à renouvellement automatique : reconduit pour la même durée sauf résiliation au moins 24 h avant la fin de la période en cours, dans les Réglages de ton compte Apple."

    /// « 30,00 € / an », « 0,99 € / semaine » — le prix ET sa durée, dans
    /// la même ligne : c'est l'information qu'on vient chercher.
    private func priceLabel(for plan: PlanOption) -> String {
        let periode: String
        switch plan.periodUnit {
        case .year: periode = "an"
        case .week: periode = "semaine"
        case .day: periode = "jour"
        default: periode = "mois"
        }
        return "\(plan.localizedPriceString) / \(periode)"
    }

    /// Détail de la formule courte : équivalent mensuel (pour se comparer à
    /// l'annuel sans calcul mental) et absence d'engagement, son vrai argument.
    private func shortDetail(_ plan: PlanOption) -> String {
        guard let parMois = perMonthLabel(for: plan) else { return "sans engagement" }
        return "soit \(parMois) par mois, sans engagement"
    }

    /// Badge de la carte annuelle : essai + économie vs 1 an de la formule courte
    /// (hebdo ×52), calculée depuis les prix StoreKit (rien codé en dur).
    private func annualBadge(_ annual: PlanOption) -> String? {
        var parts: [String] = []
        if let trial = trialLabel(for: annual) {
            parts.append(TexteAchat.gratuit(trial))
        }
        if let short = shortPlan {
            // `shortPlan` est l'hebdo par construction : 52 périodes par an.
            let periodsPerYear: Decimal = short.periodUnit == .week ? 52 : 12
            // Même calcul que la carte de l'offre annuelle : un seul chiffre.
            if let percent = OffrePremium.economie(
                annuel: annual.price, court: short.price, periodesParAn: periodsPerYear
            ) {
                parts.append("−\(percent) %")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// « 7 jours » / « 1 mois »… lu depuis l'offre d'introduction StoreKit.
    /// Nil si le produit n'a pas d'essai gratuit, OU si Apple dit que cette
    /// personne l'a déjà eu (App Store 3.1.2) : on ne promet jamais un essai
    /// qu'Apple ne donnera pas. Le bouton dit alors « Continuer », et le prix.
    private func trialLabel(for plan: PlanOption?) -> String? {
        OffrePremium.essaiGratuit(SubscriptionService.essaiGratuit(de: plan?.product))
    }

    /// Équivalent mensuel d'une formule, quelle que soit sa durée : c'est la
    /// seule façon de comparer 0,99 €/semaine à 30 €/an sans calcul mental.
    private func perMonthLabel(for plan: PlanOption) -> String? {
        let parMois: Decimal
        switch plan.periodUnit {
        case .year: parMois = plan.price / 12
        case .week: parMois = plan.price * 52 / 12
        case .month: parMois = plan.price
        default: return nil
        }
        let formatter = plan.product.priceFormatter ?? {
            let f = NumberFormatter()
            f.numberStyle = .currency
            return f
        }()
        return formatter.string(from: parMois as NSDecimalNumber)
    }

    // MARK: - Actions

    /// Charge les offerings avec un timeout : au-delà de `offeringsTimeout`
    /// sans paquet exploitable, on bascule sur l'état d'échec (Réessayer).
    ///
    /// Relu à CHAQUE ouverture, pas seulement quand rien n'est en mémoire
    /// (9 octobre 2026) : les formules chargées au lancement restaient
    /// affichées toute la session, et un prix lu chez Apple dans la mauvaise
    /// boutique (« 24,99 $US / an ») restait à l'écran alors que la feuille de
    /// paiement Apple, elle, demandait 30 €. Les formules déjà en mémoire
    /// restent visibles le temps de la relecture.
    private func loadOfferingsWithTimeout() async {
        offeringsFailed = false

        // Chien de garde : si loadOfferings (réseau RevenueCat) traîne,
        // on affiche l'échec sans attendre son retour. La tâche de chargement
        // continue en arrière-plan — si elle aboutit finalement, onChange
        // des offerings resélectionne un paquet et l'UI se rétablit seule.
        let watchdog = Task {
            try? await Task.sleep(for: Self.offeringsTimeout)
            if !Task.isCancelled && annualPlan == nil && shortPlan == nil {
                offeringsFailed = true
            }
        }
        await subscriptionService.loadOfferings()
        watchdog.cancel()

        if selectedPlan == nil {
            selectedPlan = annualPlan ?? shortPlan
        }
        // loadOfferings a rendu la main mais rien d'affichable : ni offering
        // RevenueCat, ni produit StoreKit (abonnements inactifs côté ASC).
        if annualPlan == nil && shortPlan == nil {
            offeringsFailed = true
        }
    }

    /// Code promo : ouvre la feuille Apple, puis attend VRAIMENT que l'accès
    /// s'ouvre avant de conclure. Sans cette attente, la feuille se refermait
    /// et le paywall restait identique — l'utilisateur ne savait pas si son
    /// code avait marché.
    private func apresFeuilleCodePromo() async {
        defer { isRedeemingPromo = false }

        switch await subscriptionService.attendreActivation() {
        case .active:
            AnalyticsService.shared.track(.paywallConverted, properties: [
                "source": source,
                "package": "code_promo",
            ])
            AnalyticsService.shared.track(.subscriptionStarted, properties: [
                "package": "code_promo",
            ])
            showPurchaseSuccess = true
        case .aucuneActivation:
            successKind = .achat
            codeSansEffet = true
        }
    }

    private func purchaseSelected() async {
        guard let plan = planChoisi, !occupe else { return }
        successKind = .achat
        isPurchasing = true
        defer { isPurchasing = false }

        do {
            // Package de l'offering quand il existe, sinon achat direct du
            // produit StoreKit (repli) — l'entitlement passe par RevenueCat
            // dans les deux cas.
            let outcome: PurchaseOutcome
            if let package = plan.package {
                outcome = try await subscriptionService.purchase(package: package)
            } else {
                outcome = try await subscriptionService.purchase(product: plan.product)
            }
            switch outcome {
            case .activated:
                AnalyticsService.shared.track(.paywallConverted, properties: [
                    "source": source,
                    "package": plan.id,
                ])
                AnalyticsService.shared.track(.subscriptionStarted, properties: [
                    "package": plan.id,
                ])
                showPurchaseSuccess = true
            case .activatedSyncPending:
                // Achat ABOUTI, confirmation RevenueCat pas encore lisible
                // (réseau) : l'accès est déjà accordé par le service. Jamais
                // présenté comme un échec, jamais de détour par « Restaurer »
                // (promesse V10 #3).
                AnalyticsService.shared.track(.paywallConverted, properties: [
                    "source": source,
                    "package": plan.id,
                ])
                AnalyticsService.shared.track(.subscriptionStarted, properties: [
                    "package": plan.id,
                ])
                // La même confirmation qu'un achat lu tout de suite : l'accès
                // est ouvert. Une alerte posée ici se heurtait à cette feuille,
                // que l'ouverture de l'accès présente déjà (`onChange`).
                showPurchaseSuccess = true
            case .cancelled:
                AnalyticsService.shared.track(.paywallDismissed, properties: [
                    "source": source,
                    "outcome": "purchase_cancelled",
                ])
            case .deferred:
                // Ask to Buy (approbation parentale) ou validation bancaire :
                // l'achat attend une approbation EXTERNE. Ni un échec, ni un
                // détour par « Restaurer » — l'accès s'activera tout seul à
                // l'approbation (push delegate RevenueCat), promesse V10 #5.
                AnalyticsService.shared.track(.paywallDismissed, properties: [
                    "source": source,
                    "outcome": "purchase_deferred",
                ])
                alertMessage = "Achat en attente d’approbation. L’accès s’activera automatiquement."
                showAlert = true
            case .entitlementPending:
                // Le service résout toujours cet état intermédiaire en
                // .activated / .activatedSyncPending ; ce cas reste défensif.
                alertMessage = "Ton achat est en cours d’activation. Réessaie dans un instant."
                showAlert = true
            }
        } catch {
            // Seul un échec AVANT transaction arrive ici (paiement refusé,
            // StoreKit indisponible…) : aucun achat n'a eu lieu, le message
            // d'échec est honnête. Un achat abouti ne throw jamais (V10 #3).
            AppLogger.subscription.report(error, context: "paywall/purchase")
            alertMessage = "L’achat n’a pas abouti. Réessaie dans un instant."
            showAlert = true
        }
    }

    private func restore() async {
        guard !occupe else { return }
        successKind = .achat
        isRestoring = true
        defer { isRestoring = false }

        do {
            try await subscriptionService.restorePurchases()
            if subscriptionService.isPremium {
                AnalyticsService.shared.track(.subscriptionRestored, properties: [
                    "outcome": "success",
                    "source": source,
                ])
                showPurchaseSuccess = true
            } else {
                alertMessage = "Aucun abonnement actif trouvé pour cet identifiant Apple."
                showAlert = true
            }
        } catch {
            AppLogger.subscription.report(error, context: "paywall/restore")
            alertMessage = "La restauration n'a pas abouti. Réessaie dans un instant."
            showAlert = true
        }
    }

    private func completeSuccess(destination: NavCardDestination? = nil) {
        showPurchaseSuccess = false
        if let destination {
            NotificationCenter.default.post(
                name: .healthmapNavigateToTab,
                object: destination.rawValue
            )
        }
        dismiss()
    }
}

// MARK: - Confirmation d'activation Premium
/// Ce qui vient d'ouvrir l'accès Premium. Un code promo n'est pas un achat :
/// remercier « pour ta confiance » quelqu'un qui n'a rien payé sonne faux, et
/// surtout il a besoin de savoir JUSQU'À QUAND son accès est ouvert.
enum PremiumSuccessKind {
    case achat
    case codePromo
}

private struct PremiumPurchaseSuccessView: View {
    let kind: PremiumSuccessKind
    /// « Renouvellement le 28 août » / « Premium actif jusqu'au 28 août ».
    /// Nil quand RevenueCat ne connaît pas encore la date.
    let echeance: String?
    let onExplore: () -> Void
    let onBilan: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    private var titre: String {
        switch kind {
        case .achat: return "Bienvenue dans Kiwio Premium"
        case .codePromo: return "Ton code est accepté"
        }
    }

    private var sousTitre: String {
        switch kind {
        case .achat:
            return "Merci pour ta confiance. Ton abonnement est actif et tes avantages sont disponibles maintenant."
        case .codePromo:
            return "Ton accès Premium est ouvert. Tout est débloqué dès maintenant."
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacingMD) {
                // La confirmation de la maquette : le signe 44 pt dans son rond.
                KiwiConfirmation()
                .scaleEffect(revealed ? 1 : 0.82)
                .opacity(revealed ? 1 : 0)
                .accessibilityHidden(true)

                VStack(spacing: Theme.spacingXS) {
                    Text(titre)
                        .font(.dsSection)
                        .tracking(DSTracking.section)
                        .foregroundStyle(Color.dsTexte)
                        .multilineTextAlignment(.center)

                    Text(sousTitre)
                        .font(.dsSousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    // Échéance : la seule information que l'utilisateur ne peut
                    // pas deviner, et celle qui évite le prélèvement surprise.
                    if let echeance {
                        Text(echeance)
                            .font(.dsLegendeMoyenne)
                            .foregroundStyle(Color.dsTexte)
                            .padding(.horizontal, Theme.spacingSM)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Verre.remplissage))
                            .padding(.top, Theme.spacingXS)
                    }
                }

                VStack(spacing: 0) {
                    benefitRow(icon: "camera.fill", title: "Jusqu'à \(ComparatifPremium.photosPremiumParJour) photos de repas par jour")
                    DSSeparator(retrait: 36)
                    benefitRow(icon: "chart.xyaxis.line", title: "Tendances détaillées de tes apports")
                    DSSeparator(retrait: 36)
                    benefitRow(icon: "list.bullet.clipboard.fill", title: "Rituels et solutions détaillés")
                }
                .padding(.horizontal, Theme.spacingMD)
                .dsCard()

                // Verre liquide : l'action principale en verre vert de 54 pt,
                // la sortie secondaire en verre clair.
                PremiumAction(titre: "Découvrir mes avantages", action: onExplore)

                Button(action: onBilan) {
                    Text("Continuer sur mon bilan")
                        .font(.dsSousTitreFort)
                        .foregroundStyle(Color.dsTexte)
                        .frame(maxWidth: .infinity, minHeight: DS.cibleTactile)
                        .verreClair()
                        .contentShape(Capsule())
                }
                .buttonStyle(.dsPress)
            }
            .padding(.horizontal, Theme.spacingLG)
            .padding(.top, Theme.spacingLG)
            .padding(.bottom, Theme.spacingMD)
            .containerRelativeFrame(.horizontal)
        }
        .verreFeuille()
        .onAppear {
            HapticService.shared.success()
            if reduceMotion {
                revealed = true
            } else {
                withAnimation(.kiwiFluide) {
                    revealed = true
                }
            }
        }
        // Plancher `.large` comme partout dans l'app, sans plafond : la
        // feuille défile, elle peut grandir jusqu'à AX5.
        .dynamicTypeSize(DynamicTypeSize.large...)
    }

    private func benefitRow(icon: String, title: String) -> some View {
        HStack(spacing: Theme.spacingSM) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.dsAccent)
                .frame(width: 28, height: 44)
                .accessibilityHidden(true)
            Text(title)
                .font(.dsSousTitreMoyen)
                .foregroundStyle(Color.dsTexte)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    PaywallView()
}
