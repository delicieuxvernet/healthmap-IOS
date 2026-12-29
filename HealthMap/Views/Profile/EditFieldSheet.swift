import SwiftUI

// MARK: - Editable Field Descriptor
/// Décrit un champ éditable : son type d'éditeur et ses options. Chaque champ
/// s'édite dans sa propre feuille, plutôt que dans un gros formulaire.
struct EditableField: Identifiable, Equatable {
    enum Kind: Equatable {
        case text(placeholder: String)
        case number(unit: String, min: Int, max: Int)
        /// Un nombre à une décimale (le poids), écrit `74` ou `74.5`.
        case decimal(unit: String, min: Double, max: Double)
        case pickerSingle(options: [(value: String, label: String)])
        case pickerMulti(options: [(value: String, label: String)])

        static func == (lhs: Kind, rhs: Kind) -> Bool {
            // Equatable simplifié : suffisant pour .sheet(item:)
            switch (lhs, rhs) {
            case (.text, .text), (.number, .number), (.decimal, .decimal),
                 (.pickerSingle, .pickerSingle), (.pickerMulti, .pickerMulti):
                return true
            default: return false
            }
        }
    }

    let id: String        // ex: "age", "firstName"
    let label: String     // ex: "Âge"
    let emoji: String
    let kind: Kind
}

// MARK: - Ce qui a été saisi, vérifié (pur, testé)

/// Lit une saisie et la rend prête à écrire dans le profil. `nil` : la saisie
/// n'est pas utilisable, on ne l'enregistre pas.
enum SaisieProfil {
    static let aucun = "none"

    /// « 74,5 » ou « 74.5 », espaces compris. Avant, la virgule du clavier
    /// français n'était pas lue, et le minimum s'enregistrait à la place.
    static func nombre(_ texte: String) -> Double? {
        let propre = texte
            .replacingOccurrences(of: ",", with: ".")
            .filter { !$0.isWhitespace }
        guard !propre.isEmpty, let valeur = Double(propre), valeur.isFinite else { return nil }
        return valeur
    }

    static func entier(_ texte: String, min: Int, max: Int) -> String? {
        guard let valeur = nombre(texte), valeur == valeur.rounded(),
              valeur >= Double(min), valeur <= Double(max) else { return nil }
        return String(Int(valeur))
    }

    static func decimal(_ texte: String, min: Double, max: Double) -> String? {
        guard let valeur = nombre(texte), valeur >= min, valeur <= max else { return nil }
        return ObjectifPoids.stockage(valeur)
    }

    static func prenom(_ texte: String) -> String? {
        let propre = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        return propre.isEmpty ? nil : propre
    }

    /// Un choix touché dans une liste à réponses multiples, avec la règle du
    /// questionnaire : « Aucun » exclut le reste, et une liste vide redevient
    /// « Aucun ».
    static func bascule(_ valeur: String, dans liste: [String], aucunPropose: Bool) -> [String] {
        if valeur == aucun { return [aucun] }
        var suite = liste.filter { $0 != aucun }
        if suite.contains(valeur) {
            suite.removeAll { $0 == valeur }
        } else {
            suite.append(valeur)
        }
        return suite.isEmpty && aucunPropose ? [aucun] : suite
    }

    /// Les vraies réponses d'une liste : « Aucun » n'en est pas une.
    static func reponses(_ liste: [String]) -> [String] {
        liste.filter { $0 != aucun }
    }
}

// MARK: - Edit Field Sheet
/// La feuille d'un champ. « Enregistrer » ne s'allume que si la saisie est
/// valable ; rien n'est écrit si rien n'a changé.
struct EditFieldSheet: View {
    let field: EditableField
    /// Une liste pour un choix multiple, un seul élément sinon.
    let currentValue: [String]
    let onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    // Aucune valeur ici : avec Xcode 27, une valeur donnée à la déclaration
    // l'emporte sur celle posée dans `init`. La fiche s'ouvrirait vide.
    @State private var texte: String
    @State private var liste: [String]
    @FocusState private var saisieActive: Bool

    init(field: EditableField, currentValue: [String], onSave: @escaping ([String]) -> Void) {
        self.field = field
        self.currentValue = currentValue
        self.onSave = onSave
        let premier = currentValue.first ?? ""
        var depart = premier
        // Un nombre s'affiche avec sa virgule, et sans rien arrondir : « 74.5 »
        // se lit « 74,5 ».
        if case .decimal = field.kind { depart = premier.replacingOccurrences(of: ".", with: ",") }
        // D'anciens profils portent « 45.0 » pour un nombre entier.
        if case .number = field.kind, let valeur = SaisieProfil.nombre(premier), abs(valeur) < 100_000 {
            depart = String(Int(valeur.rounded()))
        }
        _texte = State(initialValue: depart)
        _liste = State(initialValue: currentValue)
    }

    /// La valeur à écrire ; `nil` : la saisie n'est pas utilisable.
    private var sortie: [String]? {
        switch field.kind {
        case .text: return SaisieProfil.prenom(texte).map { [$0] }
        case .number(_, let min, let max): return SaisieProfil.entier(texte, min: min, max: max).map { [$0] }
        case .decimal(_, let min, let max): return SaisieProfil.decimal(texte, min: min, max: max).map { [$0] }
        case .pickerSingle: return texte.isEmpty ? nil : [texte]
        case .pickerMulti: return liste
        }
    }

    /// Ce qui manque, dit sous le champ dès qu'une saisie n'est pas valable.
    private var aide: String? {
        switch field.kind {
        case .number(let unite, let min, let max): return "Entre \(min) et \(max) \(unite)."
        case .decimal(let unite, let min, let max):
            return "Entre \(ObjectifPoids.affichageCourt(min)) et \(ObjectifPoids.affichageCourt(max)) \(unite)."
        case .text, .pickerSingle, .pickerMulti: return nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editeur
                    if let aide {
                        Text(aide)
                            .font(.dsLegende)
                            .foregroundStyle(sortie == nil && !texte.isEmpty ? Color.dsAComblerTexte : Color.dsSecondaire)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, DS.marge)
                .padding(.top, 8)
                .padding(.bottom, DS.marge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { boutonEnregistrer }
            .navigationTitle(field.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .verreFeuille()
    }

    private var boutonEnregistrer: some View {
        DSCapsuleButton(titre: "Enregistrer") {
            guard let sortie else { return }
            if sortie != currentValue { onSave(sortie) }
            dismiss()
        }
        .disabled(sortie == nil)
        .opacity(sortie == nil ? 0.5 : 1)
        .padding(.horizontal, DS.marge)
        .padding(.vertical, 12)
    }

    // MARK: - L'éditeur du champ

    @ViewBuilder
    private var editeur: some View {
        switch field.kind {
        case .text(let placeholder):
            TextField(placeholder, text: $texte)
                .font(.dsCorps)
                .focused($saisieActive)
                .textInputAutocapitalization(.words)
                .textContentType(.givenName)
                .submitLabel(.done)
                .reglageChampVerre()
                .accessibilityLabel(field.label)
                .onAppear { saisieActive = true }
        case .number(let unite, let min, let max):
            champNombre(unite: unite, clavier: .numberPad) { pasAPas(min: min, max: max) }
        case .decimal(let unite, _, _):
            champNombre(unite: unite, clavier: .decimalPad) { EmptyView() }
        case .pickerSingle(let options):
            listeDeChoix(options) { $0 == texte } toucher: { texte = $0 }
        case .pickerMulti(let options):
            listeDeChoix(options) { liste.contains($0) } toucher: { valeur in
                liste = SaisieProfil.bascule(valeur, dans: liste,
                                             aucunPropose: options.contains { $0.value == SaisieProfil.aucun })
            }
        }
    }

    /// Un nombre se tape ; les petits comptes ont aussi leur moins et leur plus.
    private func champNombre<Suite: View>(unite: String, clavier: UIKeyboardType,
                                          @ViewBuilder suite: () -> Suite) -> some View {
        HStack(alignment: .center, spacing: 8) {
            TextField("0", text: $texte)
                .keyboardType(clavier)
                .font(.dsValeur24)
                .foregroundStyle(Color.dsTexte)
                .focused($saisieActive)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 32, alignment: .leading)
                .accessibilityLabel("\(field.label), en \(unite)")
            Text(unite)
                .font(.dsCorps)
                .foregroundStyle(Color.dsSecondaire)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            suite()
        }
        .padding(.vertical, 8)
        .reglageChampVerre()
        .contentShape(Rectangle())
        .onTapGesture { saisieActive = true }
        .onAppear { saisieActive = true }
    }

    private func pasAPas(min: Int, max: Int) -> some View {
        // Bornée à la lecture : une valeur hors plage donnée à un `Stepper`
        // ferme l'app (plantage du 20 juin 2026).
        Stepper(field.label, value: Binding(
            get: {
                let valeur = SaisieProfil.nombre(texte) ?? Double(min)
                return Int(Swift.min(Double(max), Swift.max(Double(min), valeur)))
            },
            set: { texte = String($0) }
        ), in: min...max)
        .labelsHidden()
        .tint(Color.dsAccent)
    }

    private func listeDeChoix(_ options: [(value: String, label: String)],
                              choisi: @escaping (String) -> Bool,
                              toucher: @escaping (String) -> Void) -> some View {
        DSGroupedList {
            ForEach(Array(options.enumerated()), id: \.element.value) { rang, option in
                if rang > 0 { DSSeparator() }
                LigneDeChoix(libelle: option.label, choisi: choisi(option.value)) {
                    HapticService.shared.selection()
                    toucher(option.value)
                }
            }
        }
    }
}

/// Une réponse qui se touche : le libellé, puis la coche.
struct LigneDeChoix: View {
    let libelle: String
    let choisi: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DSRow(titre: libelle) {
                Image(systemName: choisi ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(choisi ? Color.dsAccent : Color.dsTertiaire)
                    .verrePop(choisi)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.dsPress)
        .accessibilityLabel(libelle)
        .accessibilityValue(choisi ? "choisi" : "non choisi")
        .accessibilityAddTraits(choisi ? [.isButton, .isSelected] : .isButton)
    }
}
