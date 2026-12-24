import FreedomCore
import SwiftUI

extension MenuLock.Menu {
    var title: String { kind.pluralName }
    var symbolName: String { kind.symbolName }

    private var kind: ItemKind {
        switch self {
        case .media: .mediaAlbum
        case .browser: .browser
        }
    }
}

/// Ajustes › Menus trancados (docs/DESIGN.md §23): turning it on, the password, or the options, whichever comes now.
struct MenuLockSettingsView: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// Keeps the form on screen while it closes, instead of a glimpse of the password screen.
    @State private var isTurningOn = false

    var body: some View {
        Group {
            if !session.menuLock.isOn || isTurningOn {
                MenuLockSetupForm(isTurningOn: $isTurningOn)
            } else if !session.menusAreVisible {
                AreaLockView(title: "Menus trancados", message: "Digite a senha dos menus ou a senha mestra para mudar.",
                             action: "Continuar", fieldTitle: "Senha") { try await session.openMenus(password: $0) }
                #if os(macOS)
                .frame(height: 340)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
                #endif
            } else {
                MenuLockOptionsForm()
            }
        }
        .navigationTitle("Menus trancados")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: session.isUnlocked) { _, unlocked in if !unlocked { dismiss() } }
    }
}

private struct MenuLockSetupForm: View {
    @Binding var isTurningOn: Bool
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var menus = Set(MenuLock.Menu.allCases)
    @State private var password = ""
    @State private var confirmation = ""
    @State private var masterPassword = ""
    @State private var problem: String?
    @State private var masterProblem: String?
    @FocusState private var focus: Field?

    private enum Field { case password, confirmation, master }

    var body: some View {
        Form {
            Section {
                VStack(spacing: Spacing.sm) {
                    Image(systemName: "lock").font(.system(size: 34)).foregroundStyle(Color.fpAccentText).accessibilityHidden(true)
                    Text("Os menus escolhidos somem da tela. Para vê-los, digite esta senha em **Buscar** e confirme.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(MenuLock.Menu.allCases, id: \.self) { menu in
                    Toggle(isOn: Binding(get: { menus.contains(menu) },
                                         set: { if $0 { menus.insert(menu) } else { menus.remove(menu) } })) {
                        Label(menu.title, systemImage: menu.symbolName)
                    }
                    .tint(Color.fpAccent)
                }
            } header: { Text("Quais menus trancar") } footer: {
                if menus.isEmpty { InlineError(message: "Escolha pelo menos um menu.") }
            }
            Section {
                NamedPasswordField(title: "Senha dos menus", text: $password)
                    .focused($focus, equals: .password).submitLabel(.next).onSubmit { focus = .confirmation }
                NamedPasswordField(title: "Repetir a senha", text: $confirmation)
                    .focused($focus, equals: .confirmation).submitLabel(.next).onSubmit { focus = .master }
                if let problem { InlineError(message: problem) }
            } header: { Text("Senha dos menus") } footer: {
                Text("Pelo menos \(MenuLock.minimumPasswordLength) caracteres e diferente da senha mestra: ela aparece na tela quando você "
                     + "digita em Buscar. Se esquecer, a senha mestra também abre os menus.")
            }
            Section {
                NamedPasswordField(title: "Senha mestra", text: $masterPassword)
                    .focused($focus, equals: .master).submitLabel(.done).onSubmit(turnOn)
                if let masterProblem { InlineError(message: masterProblem) }
            } header: { Text("Senha mestra") } footer: {
                Text("Para confirmar que é você: a senha dos menus passa a abrir o que antes só a senha mestra abria. "
                     + "Vale em todos os seus aparelhos, pelo iCloud.")
            }
        }
        .formStyle(.grouped)
        .disabled(isTurningOn)
        // An error goes away as soon as its field changes.
        .onChange(of: password + confirmation) { _, _ in problem = nil }
        .onChange(of: masterPassword) { _, text in if !text.isEmpty { masterProblem = nil } }
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            #endif
            ToolbarItem(placement: .confirmationAction) {
                if isTurningOn { ProgressView().controlSize(.small) } else {
                    Button("Ativar", action: turnOn)
                        .disabled(menus.isEmpty || password.isEmpty || confirmation.isEmpty || masterPassword.isEmpty)
                }
            }
        }
    }

    private func turnOn() {
        guard !isTurningOn, !menus.isEmpty, !masterPassword.isEmpty else { return }
        problem = MenuPasswordCheck.problem(password, confirmation)
        guard problem == nil else { return }
        isTurningOn = true
        Task {
            do {
                try await session.lockMenus(menus, password: password, masterPassword: masterPassword)
                dismiss()
            } catch {
                switch error as? VaultSession.SessionError {
                case .menuPasswordIsMaster, .menuPasswordTooShort: problem = error.localizedDescription
                default:
                    masterProblem = error.localizedDescription
                    masterPassword = ""
                }
                isTurningOn = false
            }
        }
    }
}

/// On the Mac a form's field has its name on the left; on the iPhone the name is the placeholder.
private struct NamedPasswordField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        #if os(macOS)
        LabeledContent(title) { PasswordField(title: title, text: $text).frame(width: 230) }
        #else
        PasswordField(title: title, text: $text)
        #endif
    }
}

private enum MenuPasswordCheck {
    static func problem(_ password: String, _ confirmation: String) -> String? {
        if !MenuLock.isLongEnough(password) { return VaultSession.SessionError.menuPasswordTooShort.errorDescription }
        return password == confirmation ? nil : "As senhas não coincidem."
    }
}

private struct MenuLockOptionsForm: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var adding: MenuLock.Menu?
    @State private var masterPassword = ""
    @State private var error: String?
    @State private var showsPasswordChange = false

    var body: some View {
        Form {
            Section {
                Toggle("Menus trancados", isOn: Binding(get: { session.menuLock.isOn }, set: { if !$0 { change(to: []) } }))
                    .tint(Color.fpAccent)
            } footer: {
                Text("Ao desligar, os menus voltam para a tela e pedem só a senha mestra, como antes.")
            }
            Section {
                ForEach(MenuLock.Menu.allCases, id: \.self) { menu in
                    Toggle(isOn: Binding(get: { session.menuLock.menus.contains(menu) }, set: { set(menu, locked: $0) })) {
                        Label(menu.title, systemImage: menu.symbolName)
                    }
                    .tint(Color.fpAccent)
                }
                if let error { InlineError(message: error) }
            } header: { Text("Quais menus trancar") }
            Section {
                Button("Trocar a senha dos menus…") { showsPasswordChange = true }
            } header: { Text("Senha") }
            Section {
                Button("Trancar agora") {
                    session.hideMenus()
                    dismiss()
                }
            } footer: { Text(Self.hidingText) }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Concluído") { dismiss() } } }
        #endif
        .sheet(isPresented: $showsPasswordChange) {
            NavigationStack { MenuPasswordChangeForm() }
                #if os(macOS)
                .frame(width: 440)
                #endif
        }
        .alert("Trancar \(adding?.title ?? "")", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }),
               presenting: adding) { menu in
            SecureField("Senha mestra", text: $masterPassword)
            Button("Trancar") { change(to: session.menuLock.menus.union([menu]), masterPassword: masterPassword) }
            Button("Cancelar", role: .cancel) { masterPassword = "" }
        } message: { _ in
            Text("Digite a senha mestra: a senha dos menus também vai abrir este menu.")
        }
    }

    private static var hidingText: String {
        #if os(iOS)
        "Também trancam sozinhos ao sair do app, ao bloquear o cofre e após 5 minutos sem uso."
        #else
        "Também trancam sozinhos ao bloquear o cofre e após 5 minutos sem uso."
        #endif
    }

    private func set(_ menu: MenuLock.Menu, locked: Bool) {
        if locked {
            masterPassword = ""
            adding = menu
        } else {
            change(to: session.menuLock.menus.subtracting([menu]))
        }
    }

    private func change(to menus: Set<MenuLock.Menu>, masterPassword: String? = nil) {
        error = nil
        self.masterPassword = ""
        Task {
            do { try await session.setLockedMenus(menus, masterPassword: masterPassword) } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct MenuPasswordChangeForm: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var problem: String?
    @State private var isWorking = false
    @FocusState private var confirms: Bool?

    var body: some View {
        Form {
            Section {
                NamedPasswordField(title: "Nova senha", text: $password)
                    .focused($confirms, equals: false).submitLabel(.next).onSubmit { confirms = true }
                NamedPasswordField(title: "Repetir a senha", text: $confirmation)
                    .focused($confirms, equals: true).submitLabel(.done).onSubmit(change)
                if let problem { InlineError(message: problem) }
            } header: { Text("Nova senha dos menus") } footer: {
                Text("Pelo menos \(MenuLock.minimumPasswordLength) caracteres e diferente da senha mestra.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: password + confirmation) { _, _ in problem = nil }
        .navigationTitle("Trocar a senha")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Trocar", action: change).disabled(isWorking || password.isEmpty || confirmation.isEmpty)
            }
        }
        // Without use, or with the vault: this goes with the menus.
        .onChange(of: session.menusAreVisible) { _, visible in if !visible { dismiss() } }
    }

    private func change() {
        problem = MenuPasswordCheck.problem(password, confirmation)
        guard problem == nil, !isWorking else { return }
        isWorking = true
        Task {
            do {
                try await session.changeMenuPassword(to: password)
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// The search field also takes the password of the locked menus (docs/DESIGN.md §23.1). It is checked only on
/// Return, and a wrong one looks like any search without results.
private struct MenuPasswordSearch: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    @Environment(VaultSession.self) private var session
    @State private var isChecking = false
    #if os(macOS)
    @State private var returnKey = SearchReturnKey()
    #endif

    func body(content: Content) -> some View {
        content
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            #if os(macOS)
            .onAppear { returnKey.start { check($0) } }
            .onDisappear { returnKey.stop() }
            #else
            .onSubmit(of: .search) { check(text) }
            #endif
    }

    private func check(_ typed: String) {
        guard session.menuLock.isOn, !session.menusAreVisible, !isChecking, !typed.isEmpty else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            guard (try? await session.openMenus(password: typed)) != nil else { return }
            if text == typed { text = "" }
            isPresented = false
        }
    }
}

#if os(macOS)
/// Return in the search field: `onSubmit(of: .search)` is not called on the Mac (macOS 27).
@MainActor
private final class SearchReturnKey {
    private var monitor: Any?

    func start(_ action: @escaping (String) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Return or Enter, with the cursor in a search field and no accent or character being composed.
            if [36, 76].contains(event.keyCode), let editor = event.window?.firstResponder as? NSTextView, !editor.hasMarkedText(),
               let field = editor.delegate as? NSSearchField {
                action(field.stringValue)
            }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
#endif

/// "Menus visíveis", for a moment after the password opens them.
private struct MenusVisibleNotice: ViewModifier {
    @Environment(VaultSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if isShown {
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.fpSuccess)
                        Text("Menus visíveis")
                    }
                    .font(.callout)
                    .padding(.horizontal, Spacing.lg)
                    .frame(minHeight: 40)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.separator))
                    .padding(.bottom, Spacing.lg)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .combine)
                }
            }
            .animation(.easeOut(duration: 0.2), value: isShown)
            .task(id: session.menusAreVisible) {
                isShown = session.menusAreVisible
                guard isShown else { return }
                AccessibilityNotification.Announcement("Menus visíveis").post()
                try? await Task.sleep(for: .seconds(2.5))
                isShown = false
            }
    }
}

extension View {
    /// After `.searchable`, with the same bindings.
    func opensLockedMenus(from text: Binding<String>, isPresented: Binding<Bool>) -> some View {
        modifier(MenuPasswordSearch(text: text, isPresented: isPresented))
    }

    func menusVisibleNotice() -> some View { modifier(MenusVisibleNotice()) }
}
