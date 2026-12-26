import SwiftUI

// MARK: - Mes informations du questionnaire (2.2.0)
/// Chaque réponse s'ouvre dans sa propre feuille et s'enregistre toute seule
/// (`EnregistrementProfil`) : plus de bouton « Sauvegarder » à trouver, plus de
/// modification laissée en route quand on quitte la page. Les champs, leurs
/// options et leurs valeurs viennent du questionnaire, rien n'est recopié.
struct EditProfileView: View {
    @EnvironmentObject var dashboardVM: DashboardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Le champ en cours d'édition ; `nil` : aucune feuille ouverte.
    @State private var editingField: EditableField?
    /// Le champ dont l'écriture est en route.
    @State private var champEnCours: String?
    /// Ce qui a empêché l'enregistrement ; `nil` = rien à dire.
    @State private var saveError: String?
    @State private var expandedSection: EditSection?

    // MARK: - Liaison Apple Santé (HealthKit, lecture seule)
    /// L'utilisateur a-t-il lié Apple Santé ? HealthKit ne révèle pas le statut
    /// d'autorisation de lecture, on porte donc l'intention nous-mêmes.
    @AppStorage("healthkit_linked") private var healthLinked = false
    @State private var healthSyncing = false
    @State private var healthSnapshot: HealthKitService.HealthSnapshot?
    @State private var showHealthManage = false
    /// Message contextuel sous la carte (ex. « aucune donnée trouvée »).
    @State private var healthNote: String?

    enum EditSection: String, CaseIterable, Identifiable {
        case profil = "Profil"
        case modeDeVie = "Mode de vie"
        case sante = "Santé"
        case nutrition = "Nutrition"
        case symptomes = "Symptômes"
        case medical = "Médical"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .profil: return "person.fill"
            case .modeDeVie: return "sun.max.fill"
            case .sante: return "heart.fill"
            case .nutrition: return "leaf.fill"
            case .symptomes: return "stethoscope"
            case .medical: return "cross.case.fill"
            }
        }

        /// Refonte 23 août 2026 : les icônes de section sont neutres, jamais
        /// colorées « pour décorer ». Verre liquide : l'encre neutre d'une
        /// pastille (`ReglagePastille`).
        var color: Color { Verre.iconeNeutre }
    }

    /// Retrait d'un filet sous une ligne à pastille : 16 + 30 + 12.
    private static let retraitPastille: CGFloat = 58

    private var profile: UserProfile { dashboardVM.profile }

    var body: some View {
        ZStack {
            VerrePageFond()

            ScrollView {
                VStack(alignment: .leading, spacing: DS.interCarte) {
                    Text("Touche une réponse pour la changer. Elle est enregistrée tout de suite.")
                        .font(.dsSousTitre)
                        .tracking(DSTracking.sousTitre)
                        .foregroundStyle(Color.dsSecondaire)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.marge + 4)

                    // Toujours visible (même sur iPad où HealthKit est indisponible) pour
                    // identifier clairement la fonctionnalité Apple Santé — App Review 2.5.1.
                    appleHealthCard
                    ForEach(EditSection.allCases) { section in
                        sectionCard(section)
                    }
                }
                .padding(.vertical, 16)
            }
            .task {
                // Si déjà lié, on rafraîchit silencieusement les valeurs à l'ouverture.
                if healthLinked, healthSnapshot == nil {
                    healthSnapshot = await HealthKitService.shared.importSnapshot()
                }
            }
        }
        // Page poussée dans la pile des Réglages : la barre d'onglets reste
        // au-dessus, le bas du contenu lui laisse la place.
        .kiwiTabBarBottomInset()
        .navigationTitle("Mon questionnaire")
        .navigationBarTitleDisplayMode(.inline)
        .kiwiNavigationBarBackground()
        .signaleSesFeuilles("reglages.profil", ouverte: editingField != nil)
        .sheet(item: $editingField) { field in
            // La feuille pose elle-même son fond de verre (`.verreFeuille()`).
            EditFieldSheet(
                field: field,
                currentValue: currentValueForField(field.id),
                onSave: { valeur in enregistrer(field.id, valeur) }
            )
        }
        .alert(
            "Pas enregistré",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: - Carte Apple Santé (liaison HealthKit)
    private var appleHealthCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Même règle que sur l'onglet : la pastille ne verdit que
                // quand Apple Santé est relié.
                ReglagePastille(symbole: "heart",
                                fond: healthLinked ? Color.teinteKiwi.opacity(0.14) : Verre.remplissage,
                                encre: healthLinked ? Color.teinteKiwiTexte : Verre.iconeNeutre)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple Santé")
                        .font(.dsCorps)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)
                    if healthLinked {
                        Text("Connecté")
                            .font(.dsLegende)
                            .foregroundStyle(Color.dsSecondaire)
                    } else {
                        Text("Importe ton activité, ton poids et ton sommeil.")
                            .font(.dsLegende)
                            .foregroundStyle(Color.dsSecondaire)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer()

                if healthLinked {
                    Button {
                        showHealthManage = true
                    } label: {
                        Text("Gérer")
                            .font(.dsSousTitreFort)
                            .foregroundStyle(Color.dsAccent)
                            // Un mot seul : la cible tactile fait 44 pt.
                            .frame(minWidth: DS.cibleTactile, minHeight: DS.cibleTactile)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.dsPress)
                }
            }
            .padding(DS.paddingCarte)

            if healthLinked {
                DSSeparator(retrait: Self.retraitPastille)
                VStack(spacing: 0) {
                    healthRow(icon: "figure.walk", label: "Activité", value: stepsDisplay(healthSnapshot))
                    DSSeparator(retrait: Self.retraitPastille)
                    healthRow(icon: "scalemass", label: "Poids", value: weightDisplay(healthSnapshot))
                    DSSeparator(retrait: Self.retraitPastille)
                    healthRow(icon: "moon.fill", label: "Sommeil", value: sleepDisplay(healthSnapshot))
                }
            } else if HealthKitService.shared.isAvailable {
                Button { connectHealth() } label: {
                    HStack(spacing: 8) {
                        if healthSyncing {
                            ProgressView().tint(.white).controlSize(.small)
                        } else {
                            Image(systemName: "link").font(.system(size: 15))
                        }
                        Text(healthSyncing ? "Connexion…" : "Connecter Apple Santé")
                    }
                    .font(.dsHeadline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: DS.hauteurBouton)
                    .verrePrincipal()
                    .contentShape(Capsule())
                }
                .buttonStyle(.dsPress)
                .disabled(healthSyncing)
                .padding(.horizontal, DS.paddingCarte)
                // Un peu plus d'air dessous : l'ombre verte du bouton tient
                // dans la carte, qui rogne son contenu.
                .padding(.bottom, DS.marge)
            } else {
                // HealthKit indisponible (ex. iPad) : l'encart reste affiché avec sa
                // description, on indique juste que la connexion se fait sur iPhone.
                HStack(spacing: 8) {
                    Image(systemName: "iphone").font(.system(size: 14))
                    Text("Connexion disponible sur iPhone")
                }
                .font(.dsLegendeMoyenne)
                .foregroundStyle(Color.dsSecondaire)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                // Tuile dans la carte : translucide, pour rester juste sur le verre.
                .background(
                    RoundedRectangle(cornerRadius: Verre.rayonTuile, style: .continuous)
                        .fill(Verre.tuileInactive)
                )
                .padding(.horizontal, DS.paddingCarte)
                .padding(.bottom, DS.paddingCarte)
            }

            if let note = healthNote {
                Text(note)
                    .dsPolice(12)
                    .foregroundStyle(Color.dsSecondaire)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, DS.paddingCarte)
                    .padding(.bottom, DS.paddingCarte)
            }
        }
        .dsCard()
        .padding(.horizontal, DS.marge)
        .confirmationDialog("Apple Santé", isPresented: $showHealthManage, titleVisibility: .visible) {
            Button("Délier Apple Santé", role: .destructive) { disconnectHealth() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Pour gérer les données partagées, ouvre Réglages > Santé > Données et accès.")
        }
    }

    private func healthRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 12) {
            // L'icône s'aligne sur la pastille de l'en-tête (30 pt de large).
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Verre.iconeNeutre)
                .frame(width: ReglageMetrique.pastille)
                .accessibilityHidden(true)
            Text(label)
                .font(.dsCorps)
                .tracking(DSTracking.corps)
                .foregroundStyle(Color.dsTexte)
            Spacer()
            Text(value)
                .font(.dsValeurLigne)
                .foregroundStyle(Color.dsSecondaire)
        }
        .padding(.horizontal, DS.paddingCarte)
        .padding(.vertical, 12)
    }

    // MARK: - Liaison Apple Santé — actions

    private func connectHealth() {
        guard !healthSyncing else { return }
        healthSyncing = true
        healthNote = nil
        HapticService.shared.primary()
        Task {
            let granted = await HealthKitService.shared.requestAuthorization()
            guard granted else {
                healthSyncing = false
                healthNote = "Apple Santé n'a pas répondu. Tu peux ouvrir l'accès dans Réglages, Confidentialité, Santé."
                HapticService.shared.error()
                return
            }
            let snap = await HealthKitService.shared.importSnapshot()
            healthSnapshot = snap
            healthLinked = true
            healthSyncing = false
            if snap.isEmpty {
                healthNote = "Connecté, mais aucune donnée partagée pour l'instant."
                HapticService.shared.success()
            } else {
                // Seules les valeurs d'Apple Santé sont écrites.
                annoncer(await EnregistrementProfil.modifier(dashboardVM) { Self.reprendre(snap, dans: &$0) })
            }
        }
    }

    private func disconnectHealth() {
        healthLinked = false
        healthSnapshot = nil
        healthNote = nil
        HapticService.shared.selection()
    }

    /// Reprend les valeurs importées, uniquement celles réellement présentes.
    private static func reprendre(_ snap: HealthKitService.HealthSnapshot, dans p: inout UserProfile) {
        if let kg = snap.weightKg { p.weight = HealthKitService.weightString(forKilograms: kg) }
        if let steps = snap.steps { p.strengthTraining = HealthKitService.activityLevel(forSteps: steps) }
        if let hours = snap.sleepHours { p.sleepHours = HealthKitService.sleepBucket(forHours: hours) }
    }

    private static let sansDonnee = "Pas de donnée"

    private func stepsDisplay(_ snap: HealthKitService.HealthSnapshot?) -> String {
        guard let steps = snap?.steps else { return Self.sansDonnee }
        return "\(steps) pas par jour"
    }

    private func weightDisplay(_ snap: HealthKitService.HealthSnapshot?) -> String {
        guard let kg = snap?.weightKg else { return Self.sansDonnee }
        return ObjectifPoids.affichageCourt(kg) + " kg"
    }

    private func sleepDisplay(_ snap: HealthKitService.HealthSnapshot?) -> String {
        guard let hours = snap?.sleepHours else { return Self.sansDonnee }
        let whole = Int(hours)
        let mins = Int((hours - Double(whole)) * 60)
        return "\(whole) h \(String(format: "%02d", mins))"
    }

    // MARK: - Section Card
    private func sectionCard(_ section: EditSection) -> some View {
        VStack(spacing: 0) {
            // Header
            Button {
                withAnimation(reduceMotion ? nil : Animation.kiwiFluide) {
                    expandedSection = expandedSection == section ? nil : section
                }
            } label: {
                HStack(spacing: 12) {
                    ReglagePastille(symbole: section.icon, encre: section.color)

                    Text(section.rawValue)
                        .font(.dsCorps)
                        .tracking(DSTracking.corps)
                        .foregroundStyle(Color.dsTexte)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.dsTertiaire)
                        .rotationEffect(.degrees(expandedSection == section ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, DS.paddingCarte)
                .padding(.vertical, 12)
                .frame(minHeight: ReglageMetrique.hauteurLigne)
                .contentShape(Rectangle())
            }
            .buttonStyle(.dsPress)

            // Content
            if expandedSection == section {
                DSSeparator(retrait: Self.retraitPastille)

                VStack(spacing: 0) {
                    let fields = fieldsForSection(section)
                    ForEach(Array(fields.enumerated()), id: \.element.id) { idx, field in
                        fieldRow(field)
                        if idx < fields.count - 1 {
                            DSSeparator()
                        }
                    }
                }
            }
        }
        .dsCard()
        .padding(.horizontal, DS.marge)
    }

    // MARK: - Field Row (tap-able, ouvre EditFieldSheet)
    private func fieldRow(_ field: EditableField) -> some View {
        Button {
            HapticService.shared.selection()
            editingField = field
        } label: {
            HStack(spacing: 12) {
                Text(field.label)
                    .font(.dsCorps)
                    .tracking(DSTracking.corps)
                    .foregroundStyle(Color.dsTexte)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Text(displayValue(for: field.id))
                    .font(.dsValeurLigne)
                    .foregroundStyle(Color.dsSecondaire)
                    .lineLimit(1)

                if champEnCours == field.id {
                    ProgressView().controlSize(.small)
                } else {
                    DSChevron()
                }
            }
            .padding(.horizontal, DS.paddingCarte)
            .padding(.vertical, 12)
            .frame(minHeight: DS.cibleTactile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel("\(field.label), valeur actuelle : \(displayValue(for: field.id))")
        .accessibilityHint("Touche deux fois pour modifier.")
    }

    // MARK: - Enregistrer

    /// La réponse change à l'écran, elle part au serveur, et l'écran dit si
    /// c'est fait. En cas d'échec, la réponse d'avant revient.
    private func enregistrer(_ id: String, _ valeur: [String]) {
        champEnCours = id
        Task {
            let issue = await EnregistrementProfil.modifier(dashboardVM) { Self.appliquer(id, valeur, a: &$0) }
            if champEnCours == id { champEnCours = nil }
            annoncer(issue)
        }
    }

    private func annoncer(_ issue: EnregistrementProfil.Issue) {
        if let probleme = issue.probleme {
            HapticService.shared.error()
            saveError = probleme
        } else if issue == .enregistre {
            HapticService.shared.success()
            ToastService.shared.confirmer("Enregistré. Tes chiffres sont à jour.")
        }
    }

    /// Écrit la réponse d'un champ dans le profil. Une valeur pour un champ
    /// simple, la liste entière pour un choix multiple.
    nonisolated static func appliquer(_ fieldId: String, _ valeur: [String], a p: inout UserProfile) {
        let simple = valeur.first ?? ""
        switch fieldId {
        case "firstName": p.firstName = simple
        case "age": p.age = simple
        case "gender":
            p.gender = simple == "femme" ? .femme : .homme
        case "height": p.height = simple
        case "weight": p.weight = simple
        case "weightTrend": p.weightTrend = simple
        case "indoorWork": p.indoorWork = simple
        case "sunExposure": p.sunExposure = simple
        case "skinType": p.skinType = simple
        case "strengthTraining": p.strengthTraining = simple
        case "stressLevel": p.stressLevel = simple
        case "sleepHours": p.sleepHours = simple
        case "wakeFeeling": p.wakeFeeling = simple
        case "caffeineIntake": p.caffeineIntake = simple
        case "waterIntake": p.waterIntake = simple
        case "alcohol": p.alcohol = simple
        case "dietType": p.dietType = simple
        case "vegetableServings": p.vegetableServings = simple
        case "fruitServings": p.fruitServings = simple
        case "fattyFish": p.fattyFish = simple
        case "meatPoultry": p.meatPoultry = simple
        case "dairyServings": p.dairyServings = simple
        case "nutsPerWeek": p.nutsPerWeek = simple
        case "symptoms": p.symptoms = valeur
        case "medications": p.medications = valeur
        case "digestiveConditions": p.digestiveConditions = valeur
        case "surgicalHistory": p.surgicalHistory = valeur
        case "medicalHistory": p.medicalHistory = valeur
        case "allergies": p.allergies = valeur
        default: return
        }
    }

    // MARK: - Current value extractor
    private func currentValueForField(_ id: String) -> [String] {
        let p = profile
        switch id {
        case "firstName": return [p.firstName]
        case "age": return [p.age]
        case "gender": return [p.gender == .femme ? "femme" : "homme"]
        case "height": return [p.height]
        case "weight": return [p.weight]
        case "weightTrend": return [p.weightTrend]
        case "indoorWork": return [p.indoorWork]
        case "sunExposure": return [p.sunExposure]
        case "skinType": return [p.skinType]
        case "strengthTraining": return [p.strengthTraining]
        case "stressLevel": return [p.stressLevel]
        case "sleepHours": return [p.sleepHours]
        case "wakeFeeling": return [p.wakeFeeling]
        case "caffeineIntake": return [p.caffeineIntake]
        case "waterIntake": return [p.waterIntake]
        case "alcohol": return [p.alcohol]
        case "dietType": return [p.dietType]
        case "vegetableServings": return [p.vegetableServings]
        case "fruitServings": return [p.fruitServings]
        case "fattyFish": return [p.fattyFish]
        case "meatPoultry": return [p.meatPoultry]
        case "dairyServings": return [p.dairyServings]
        case "nutsPerWeek": return [p.nutsPerWeek]
        case "symptoms": return p.symptoms
        case "medications": return p.medications
        case "digestiveConditions": return p.digestiveConditions
        case "surgicalHistory": return p.surgicalHistory
        case "medicalHistory": return p.medicalHistory
        case "allergies": return p.allergies
        default: return []
        }
    }

    // MARK: - Field Definitions
    /// Alignée sur le questionnaire Home.jsx web (CLAUDE.md §6).
    /// Les options d'un champ viennent du questionnaire, jamais d'une liste
    /// recopiée ici.
    ///
    /// Historique : ces listes étaient écrites en dur et avaient divergé.
    /// L'écran écrivait par exemple `unintentional_loss` là où le
    /// questionnaire et `RedFlagDetector` attendent `losing_unintentionally`
    /// — modifier sa tendance de poids depuis le profil désactivait donc en
    /// silence l'alerte de perte de poids involontaire. Même dérive sur
    /// `stressLevel`, `wakeFeeling`, `waterIntake`, `alcohol`, `dietType`,
    /// `skinType`, `symptoms`, `medications` et `digestiveConditions` : les
    /// moteurs ne reconnaissaient pas la valeur et retombaient sur 0.
    /// Corrigé le 2 août 2026, verrouillé par `EditProfileParityTests`.
    private func options(_ questionId: String) -> [(String, String)] {
        QuestionnaireSection.optionPairs(id: questionId)
    }

    /// Options : mirror exact des select/picker du questionnaire pour
    /// que les scores health.js calculent identiquement.
    private func fieldsForSection(_ section: EditSection) -> [EditableField] {
        switch section {
        case .profil:
            return [
                EditableField(id: "firstName", label: "Prénom", emoji: "👤", kind: .text(placeholder: "Ton prénom")),
                EditableField(id: "age", label: "Âge", emoji: "🎂", kind: .number(unit: "ans", min: AgeMinimum.ans, max: 110)),
                EditableField(id: "gender", label: "Genre", emoji: "⚧", kind: .pickerSingle(options: options("gender"))),
                EditableField(id: "height", label: "Taille", emoji: "📏", kind: .number(unit: "cm", min: 120, max: 230)),
                EditableField(id: "weight", label: "Poids", emoji: "⚖️", kind: .decimal(unit: "kg", min: ObjectifPoids.bornes.lowerBound, max: ObjectifPoids.bornes.upperBound)),
                EditableField(id: "weightTrend", label: "Tendance poids", emoji: "📈", kind: .pickerSingle(options: options("weightTrend"))),
            ]
        case .modeDeVie:
            return [
                EditableField(id: "indoorWork", label: "Travail à l'intérieur", emoji: "🏢", kind: .pickerSingle(options: options("indoorWork"))),
                EditableField(id: "sunExposure", label: "Exposition soleil", emoji: "☀️", kind: .pickerSingle(options: options("sunExposure"))),
                EditableField(id: "skinType", label: "Type de peau", emoji: "🖐️", kind: .pickerSingle(options: options("skinType"))),
                EditableField(id: "strengthTraining", label: "Activité physique", emoji: "🏋️", kind: .pickerSingle(options: options("strengthTraining"))),
            ]
        case .sante:
            return [
                EditableField(id: "stressLevel", label: "Niveau de stress", emoji: "🧘", kind: .pickerSingle(options: options("stressLevel"))),
                // Le sommeil est un choix, pas un nombre libre : les moteurs
                // comparent à des paliers ("4", "5.5", "6.5"…). Saisir « 7 »
                // ne correspondait à aucun palier et annulait le modificateur.
                EditableField(id: "sleepHours", label: "Heures de sommeil", emoji: "😴", kind: .pickerSingle(options: options("sleepHours"))),
                EditableField(id: "wakeFeeling", label: "Réveil", emoji: "🌅", kind: .pickerSingle(options: options("wakeFeeling"))),
                EditableField(id: "caffeineIntake", label: "Caféine", emoji: "☕", kind: .pickerSingle(options: options("caffeineIntake"))),
                EditableField(id: "waterIntake", label: "Eau", emoji: "💧", kind: .pickerSingle(options: options("waterIntake"))),
                EditableField(id: "alcohol", label: "Alcool", emoji: "🍷", kind: .pickerSingle(options: options("alcohol"))),
            ]
        case .nutrition:
            let regime = EditableField(id: "dietType", label: "Régime", emoji: "🍽️", kind: .pickerSingle(options: options("dietType")))
            // Avec des courses remplies, le calcul lit le caddie : ces quantités
            // n'y changeaient rien. On ne les propose que sans caddie. Les
            // laitages se comptent par SEMAINE, comme le reste et comme le
            // calcul (« 2 par jour » saisis en « portions/j » valaient 2 par
            // semaine, soit « très peu de produits laitiers »).
            guard profile.groceries.isEmpty else { return [regime] }
            return [
                regime,
                EditableField(id: "vegetableServings", label: "Légumes/semaine", emoji: "🥦", kind: .number(unit: "portions", min: 0, max: 30)),
                EditableField(id: "fruitServings", label: "Fruits/semaine", emoji: "🍎", kind: .number(unit: "portions", min: 0, max: 30)),
                EditableField(id: "fattyFish", label: "Poisson gras/semaine", emoji: "🐟", kind: .number(unit: "portions", min: 0, max: 10)),
                EditableField(id: "meatPoultry", label: "Viande/semaine", emoji: "🥩", kind: .number(unit: "portions", min: 0, max: 21)),
                EditableField(id: "dairyServings", label: "Produits laitiers/semaine", emoji: "🥛", kind: .number(unit: "portions", min: 0, max: 30)),
                EditableField(id: "nutsPerWeek", label: "Noix/semaine", emoji: "🥜", kind: .number(unit: "portions", min: 0, max: 14)),
            ]
        case .symptomes:
            return [
                EditableField(id: "symptoms", label: "Symptômes ressentis", emoji: "🩺", kind: .pickerMulti(options: options("symptoms"))),
            ]
        case .medical:
            return [
                EditableField(id: "medications", label: "Médicaments", emoji: "💊", kind: .pickerMulti(options: options("medications"))),
                EditableField(id: "digestiveConditions", label: "Conditions digestives", emoji: "🫁", kind: .pickerMulti(options: options("digestiveConditions"))),
                EditableField(id: "surgicalHistory", label: "Opérations", emoji: "🩹", kind: .pickerMulti(options: options("surgicalHistory"))),
                EditableField(id: "medicalHistory", label: "Antécédents", emoji: "📋", kind: .pickerMulti(options: options("medicalHistory"))),
                EditableField(id: "allergies", label: "Allergies", emoji: "⚠️", kind: .pickerMulti(options: options("allergies"))),
            ]
        }
    }

    // MARK: - Display value
    private func displayValue(for id: String) -> String {
        let p = profile
        switch id {
        case "firstName": return p.firstName.isEmpty ? Self.aRemplir : p.firstName
        case "age": return p.age.isEmpty ? Self.aRemplir : "\(p.age) ans"
        case "gender": return p.gender == .homme ? "Homme" : "Femme"
        case "height": return p.height.isEmpty ? Self.aRemplir : "\(p.height) cm"
        case "weight": return p.weight.isEmpty ? Self.aRemplir : SaisieProfil.nombre(p.weight).map { "\(ObjectifPoids.affichageCourt($0)) kg" } ?? "\(p.weight) kg"
        case "weightTrend": return friendlyLabel("weightTrend", p.weightTrend)
        case "indoorWork": return p.indoorWork == "yes" ? "Oui" : (p.indoorWork == "no" ? "Non" : Self.aRemplir)
        case "sunExposure": return friendlyLabel("sunExposure", p.sunExposure)
        case "skinType": return friendlyLabel("skinType", p.skinType)
        case "strengthTraining": return friendlyLabel("strengthTraining", p.strengthTraining)
        case "stressLevel": return friendlyLabel("stressLevel", p.stressLevel)
        case "sleepHours": return friendlyLabel("sleepHours", p.sleepHours)
        case "wakeFeeling": return friendlyLabel("wakeFeeling", p.wakeFeeling)
        case "caffeineIntake": return friendlyLabel("caffeineIntake", p.caffeineIntake)
        case "waterIntake": return friendlyLabel("waterIntake", p.waterIntake)
        case "alcohol": return friendlyLabel("alcohol", p.alcohol)
        case "dietType": return friendlyLabel("dietType", p.dietType)
        case "vegetableServings": return p.vegetableServings.isEmpty ? Self.aRemplir : p.vegetableServings
        case "fruitServings": return p.fruitServings.isEmpty ? Self.aRemplir : p.fruitServings
        case "fattyFish": return p.fattyFish.isEmpty ? Self.aRemplir : p.fattyFish
        case "meatPoultry": return p.meatPoultry.isEmpty ? Self.aRemplir : p.meatPoultry
        case "dairyServings": return p.dairyServings.isEmpty ? Self.aRemplir : p.dairyServings
        case "nutsPerWeek": return p.nutsPerWeek.isEmpty ? Self.aRemplir : p.nutsPerWeek
        case "symptoms": return resume("symptoms", p.symptoms, aucun: "Aucun")
        case "medications": return resume("medications", p.medications, aucun: "Aucun")
        case "digestiveConditions": return resume("digestiveConditions", p.digestiveConditions, aucun: "Aucune")
        case "surgicalHistory": return resume("surgicalHistory", p.surgicalHistory, aucun: "Aucune")
        case "medicalHistory": return resume("medicalHistory", p.medicalHistory, aucun: "Aucun")
        case "allergies": return resume("allergies", p.allergies, aucun: "Aucune")
        default: return Self.aRemplir
        }
    }

    /// Un champ vide le dit, au lieu d'un tiret.
    private static let aRemplir = "À remplir"

    /// Une seule réponse se lit en toutes lettres, plusieurs se comptent.
    /// « Aucun » est une réponse, pas un symptôme : il s'affichait « 1 symptôme ».
    private func resume(_ id: String, _ liste: [String], aucun: String) -> String {
        let reponses = SaisieProfil.reponses(liste)
        guard let premiere = reponses.first else { return aucun }
        return reponses.count == 1 ? friendlyLabel(id, premiere) : "\(reponses.count) réponses"
    }

    /// Le libellé humain vient du questionnaire (même source que les options des
    /// pickers) : une table recopiée diverge dès que les options bougent. La
    /// précédente affichait les valeurs techniques post-A3, et son doublon de
    /// clé « medium » faisait trapper Dictionary.init au dépliage d'une section
    /// (crash « Modifier mon profil », présent depuis mai en Release).
    private func friendlyLabel(_ fieldId: String, _ value: String) -> String {
        guard !value.isEmpty else { return Self.aRemplir }
        return QuestionnaireSection.optionPairs(id: fieldId).first { $0.0 == value }?.1 ?? value
    }
}

#Preview {
    NavigationStack {
        EditProfileView()
            .environmentObject(DashboardViewModel())
    }
}
