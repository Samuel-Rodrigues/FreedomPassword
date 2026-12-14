import FreedomCore
import SwiftUI

/// Random password / passphrase generator (docs/DESIGN.md §9.1). In the editor it fills the password field;
/// in its own window it copies.
struct PasswordGeneratorView: View {
    enum Mode {
        case use((String) -> Void)
        case copy
    }

    static let recipeKey = "passwordRecipe"
    static let windowID = "generator"

    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @Environment(ClipboardManager.self) private var clipboard
    @AppStorage(Self.recipeKey) private var storedRecipe = Data()
    @State private var recipe = PasswordRecipe()
    @State private var password = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            preview
            StrengthMeter(level: PasswordStrength.level(forBits: bits), detail: "≈ \(Int(bits.rounded())) bits")
            Picker("Tipo", selection: $recipe.kind) {
                Text("Aleatória").tag(PasswordRecipe.Kind.random)
                Text("Frase-senha").tag(PasswordRecipe.Kind.passphrase)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch recipe.kind {
                case .random: randomOptions
                case .passphrase: passphraseOptions
                }
            }
            .frame(minHeight: 132, alignment: .top)

            HStack {
                Spacer()
                switch mode {
                case .use(let onUse):
                    Button("Cancelar", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Usar esta senha") {
                        onUse(password)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                case .copy:
                    Button {
                        let seconds = UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds)
                        clipboard.copy(password, message: "Senha copiada", isSecret: true, clearAfter: seconds)
                    } label: {
                        Label("Copiar", systemImage: "doc.on.doc")
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(Spacing.xl)
        .frame(width: 400)
        .onAppear(perform: load)
        .onChange(of: recipe) { _, newValue in
            guard loaded else { return }
            storedRecipe = (try? JSONEncoder().encode(newValue)) ?? Data()
            regenerate()
        }
    }

    private var bits: Double { PasswordGenerator.entropyBits(recipe) }

    private var preview: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            SecretText(value: password)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel("Senha gerada")
            Button(action: regenerate) {
                Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("r")
            .help("Gerar outra (⌘R)")
            .accessibilityLabel("Gerar outra")
        }
        .padding(Spacing.md)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.block))
        .overlay(RoundedRectangle(cornerRadius: Radius.block).strokeBorder(.separator))
    }

    private var randomOptions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Comprimento")
                Slider(value: Binding(
                    get: { Double(recipe.length) },
                    set: { recipe.length = Int($0.rounded()) }
                ), in: Double(PasswordRecipe.lengthRange.lowerBound)...Double(PasswordRecipe.lengthRange.upperBound))
                .accessibilityValue("\(recipe.length) caracteres")
                Text("\(recipe.length)").monospacedDigit().frame(width: 26, alignment: .trailing)
            }
            Toggle("Maiúsculas (A–Z)", isOn: $recipe.includeUppercase)
            Toggle("Números (0–9)", isOn: $recipe.includeDigits)
            Toggle("Símbolos (! @ # …)", isOn: $recipe.includeSymbols)
            Toggle("Evitar caracteres parecidos (l, I, O, 0, 1)", isOn: $recipe.avoidAmbiguous)
        }
        .toggleStyle(.checkbox)
    }

    private var passphraseOptions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Stepper(value: $recipe.wordCount, in: PasswordRecipe.wordCountRange) {
                Text("Palavras: \(recipe.wordCount)").monospacedDigit()
            }
            Picker("Separador", selection: $recipe.separator) {
                Text("Hífen ( - )").tag("-")
                Text("Espaço").tag(" ")
                Text("Ponto ( . )").tag(".")
                Text("Sublinhado ( _ )").tag("_")
            }
            .fixedSize()
            Toggle("Iniciais maiúsculas", isOn: $recipe.capitalizeWords)
            Toggle("Incluir um número", isOn: $recipe.includeNumber)
        }
        .toggleStyle(.checkbox)
    }

    private func load() {
        if let saved = try? JSONDecoder().decode(PasswordRecipe.self, from: storedRecipe) {
            recipe = saved.clamped
        }
        loaded = true
        regenerate()
    }

    private func regenerate() {
        password = (try? PasswordGenerator.generate(recipe)) ?? ""
    }
}
