import FreedomCore
import SwiftUI

/// Random password or passphrase (docs/DESIGN.md §9.1, §12.3). Copies in its tab, fills the editor in a sheet.
struct GeneratorView: View {
    enum Mode {
        case copy
        case use((String) -> Void)
    }

    let mode: Mode
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("passwordRecipe") private var storedRecipe = Data()
    @State private var recipe = PasswordRecipe()
    @State private var password = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                HStack(alignment: .center) {
                    SecretText(value: password).lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: regenerate) {
                        Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Gerar outra")
                }
                .frame(minHeight: 56)
                StrengthMeter(level: PasswordStrength.level(forBits: bits), detail: "≈ \(Int(bits.rounded())) bits")
            }
            Section {
                Picker("Tipo", selection: $recipe.kind) {
                    Text("Aleatória").tag(PasswordRecipe.Kind.random)
                    Text("Frase-senha").tag(PasswordRecipe.Kind.passphrase)
                }
                .pickerStyle(.segmented)
                switch recipe.kind {
                case .random:
                    Stepper(value: $recipe.length, in: PasswordRecipe.lengthRange) {
                        Text("Comprimento: \(recipe.length)").monospacedDigit()
                    }
                    Toggle("Maiúsculas (A–Z)", isOn: $recipe.includeUppercase)
                        .tint(Color.fpAccent)
                    Toggle("Números (0–9)", isOn: $recipe.includeDigits)
                        .tint(Color.fpAccent)
                    Toggle("Símbolos (! @ # …)", isOn: $recipe.includeSymbols)
                        .tint(Color.fpAccent)
                    Toggle("Evitar caracteres parecidos", isOn: $recipe.avoidAmbiguous)
                        .tint(Color.fpAccent)
                case .passphrase:
                    Stepper(value: $recipe.wordCount, in: PasswordRecipe.wordCountRange) {
                        Text("Palavras: \(recipe.wordCount)").monospacedDigit()
                    }
                    Picker("Separador", selection: $recipe.separator) {
                        Text("Hífen ( - )").tag("-")
                        Text("Espaço").tag(" ")
                        Text("Ponto ( . )").tag(".")
                        Text("Sublinhado ( _ )").tag("_")
                    }
                    Toggle("Iniciais maiúsculas", isOn: $recipe.capitalizeWords)
                        .tint(Color.fpAccent)
                    Toggle("Incluir um número", isOn: $recipe.includeNumber)
                        .tint(Color.fpAccent)
                }
            }
            Section {
                switch mode {
                case .copy:
                    Button {
                        model.copy(password, message: "Senha copiada", isSecret: true)
                    } label: {
                        Label("Copiar", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 44)
                    }
                case .use(let onUse):
                    Button {
                        onUse(password)
                        dismiss()
                    } label: {
                        Text("Usar esta senha").bold().frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle("Gerador")
        .toolbar {
            if case .use = mode {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            }
        }
        .copyToast()
        .onAppear(perform: load)
        .onChange(of: recipe) { _, newValue in
            guard loaded else { return }
            storedRecipe = (try? JSONEncoder().encode(newValue)) ?? Data()
            regenerate()
        }
    }

    private var bits: Double { PasswordGenerator.entropyBits(recipe) }

    private func load() {
        if let saved = try? JSONDecoder().decode(PasswordRecipe.self, from: storedRecipe) { recipe = saved.clamped }
        loaded = true
        regenerate()
    }

    private func regenerate() {
        password = (try? PasswordGenerator.generate(recipe)) ?? ""
    }
}
