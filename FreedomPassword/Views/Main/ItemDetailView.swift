import FreedomCore
import SwiftUI

struct ItemDetailView: View {
    let item: VaultItem
    let handler: ItemHandler

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                fields
                metadata
            }
            .padding(Spacing.xl)
            .padding(.bottom, 56) // room for the copy feedback strip
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(item.id) // fresh reveal state per item
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            ItemIcon(kind: item.kind, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Sem título" : item.title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                Text(headerSubtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                handler.toggleFavorite(item)
            } label: {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(item.isFavorite ? Color.fpWarning : .secondary)
            }
            .buttonStyle(.borderless)
            .help(item.isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos")
            .accessibilityLabel(item.isFavorite ? "Remover dos favoritos" : "Adicionar aos favoritos")
            Button("Editar") { handler.edit(item) }
                .help("Editar (⌘E)")
        }
    }

    private var headerSubtitle: String {
        switch item.content {
        case .login(let login): ItemFormatting.domain(of: login.urls.first) ?? item.kind.singularName
        default: item.kind.singularName
        }
    }

    @ViewBuilder
    private var fields: some View {
        let specs = fieldSpecs
        let totp = oneTimePassword
        if !specs.isEmpty || totp != nil {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(specs.enumerated()), id: \.offset) { index, spec in
                    if index > 0 { Divider().padding(.leading, Spacing.lg) }
                    FieldRow(spec: spec, handler: handler)
                }
                if let totp {
                    if !specs.isEmpty { Divider().padding(.leading, Spacing.lg) }
                    OneTimeCodeRow(totp: totp, handler: handler)
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: Radius.block))
            .overlay(RoundedRectangle(cornerRadius: Radius.block).strokeBorder(.separator))
        }
        switch item.content {
        case .login(let login):
            NotesSection(text: login.notes, handler: handler)
            if !login.passwordHistory.isEmpty {
                PasswordHistorySection(entries: login.passwordHistory, handler: handler)
            }
        case .secureNote(let note): NotesSection(text: note.text, title: "nota", handler: handler)
        case .card(let card): NotesSection(text: card.notes, handler: handler)
        }
    }

    /// The login's 2FA generator; nil without one (or if the stored key no longer parses).
    private var oneTimePassword: TOTP? {
        guard case .login(let login) = item.content, !login.oneTimePassword.isEmpty else { return nil }
        return try? TOTP(parsing: login.oneTimePassword)
    }

    /// Empty fields are left out.
    private var fieldSpecs: [FieldSpec] {
        var specs: [FieldSpec] = []
        switch item.content {
        case .login(let login):
            if !login.username.isEmpty {
                specs.append(FieldSpec(label: "usuário", value: login.username, copyMessage: "Usuário copiado"))
            }
            if !login.password.isEmpty {
                specs.append(FieldSpec(label: "senha", value: login.password, isSecret: true, copyMessage: "Senha copiada"))
            }
            for url in login.urls where !url.isEmpty {
                specs.append(FieldSpec(label: "site", value: url, copyMessage: "Site copiado", link: link(for: url)))
            }
        case .secureNote:
            break
        case .card(let card):
            if !card.cardholderName.isEmpty {
                specs.append(FieldSpec(label: "nome no cartão", value: card.cardholderName, copyMessage: "Nome copiado"))
            }
            if !card.number.isEmpty {
                specs.append(FieldSpec(
                    label: "número", value: ItemFormatting.groupedCardNumber(card.number), isSecret: true,
                    copyValue: ItemFormatting.cardDigits(card.number), copyMessage: "Número copiado",
                    maskedValue: ItemFormatting.maskedCardNumber(card.number)))
            }
            if let expiration = ItemFormatting.expiration(month: card.expirationMonth, year: card.expirationYear) {
                specs.append(FieldSpec(label: "validade", value: expiration, copyMessage: "Validade copiada"))
            }
            if !card.securityCode.isEmpty {
                specs.append(FieldSpec(label: "código de segurança", value: card.securityCode, isSecret: true,
                                       copyMessage: "Código copiado"))
            }
            if !card.pin.isEmpty {
                specs.append(FieldSpec(label: "PIN", value: card.pin, isSecret: true, copyMessage: "PIN copiado"))
            }
        }
        return specs
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Modificado em \(item.modifiedAt.formatted(date: .numeric, time: .shortened))")
            Text("Criado em \(item.createdAt.formatted(date: .numeric, time: .shortened))")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func link(for text: String) -> URL? {
        guard let url = URL(string: ItemFormatting.normalizedURL(text)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { return nil }
        return url
    }
}

private struct FieldSpec {
    let label: String
    let value: String
    var isSecret = false
    var copyValue: String?
    let copyMessage: String
    var maskedValue: String?
    var link: URL?
}

/// Label above value; Copy (and Reveal for secrets) show on hover. Clicking the value copies it.
private struct FieldRow: View {
    let spec: FieldSpec
    let handler: ItemHandler

    private var label: String { spec.label }
    private var value: String { spec.value }
    private var isSecret: Bool { spec.isSecret }
    private var link: URL? { spec.link }

    @State private var isRevealed = false
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                FieldLabel(text: label)
                valueView
                    .contentShape(Rectangle())
                    .onTapGesture(perform: copy)
            }
            Spacer(minLength: Spacing.sm)
            HStack(spacing: Spacing.xs) {
                if isSecret {
                    iconButton(isRevealed ? "eye.slash" : "eye", label: isRevealed ? "Ocultar" : "Mostrar") {
                        isRevealed.toggle()
                    }
                }
                if let link {
                    iconButton("arrow.up.right.square", label: "Abrir site") { NSWorkspace.shared.open(link) }
                }
                iconButton("doc.on.doc", label: "Copiar", action: copy)
            }
            .opacity(isHovering || isRevealed ? 1 : 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue(isSecret && !isRevealed ? "oculto" : value)
        .accessibilityAction(named: "Copiar", copy)
        .accessibilityAction(named: isRevealed ? "Ocultar" : "Mostrar") { isRevealed.toggle() }
    }

    @ViewBuilder
    private var valueView: some View {
        if isSecret && !isRevealed {
            Text(spec.maskedValue ?? String(repeating: "•", count: 12))
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
        } else if isSecret {
            SecretText(value: value)
        } else {
            Text(value).textSelection(.enabled)
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func copy() {
        handler.copyField(spec.copyValue ?? value, spec.copyMessage, isSecret)
    }
}

private struct NotesSection: View {
    let text: String
    var title = "notas"
    let handler: ItemHandler

    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack {
                    FieldLabel(text: title)
                    Spacer()
                    Button {
                        handler.copyField(text, "Texto copiado", false)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copiar")
                    .accessibilityLabel("Copiar \(title)")
                }
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Current 2FA code in groups of three, with a ring counting down to the next one. Clicking copies it.
private struct OneTimeCodeRow: View {
    let totp: TOTP
    let handler: ItemHandler
    @State private var isHovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = totp.code(at: context.date)
            let remaining = totp.secondsRemaining(at: context.date)
            HStack(alignment: .center, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    FieldLabel(text: "código 2FA")
                    Text(Self.grouped(code))
                        .font(.title3.monospacedDigit().weight(.medium))
                        .foregroundStyle(Color.fpAccentText)
                        .contentShape(Rectangle())
                        .onTapGesture { copy(code) }
                }
                Spacer(minLength: Spacing.sm)
                CountdownRing(remaining: remaining, period: totp.period)
                Button {
                    copy(code)
                } label: {
                    Image(systemName: "doc.on.doc").frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Copiar código")
                .opacity(isHovering ? 1 : 0)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("código 2FA")
            .accessibilityValue("\(Self.grouped(code)), válido por \(remaining) segundos")
            .accessibilityAction(named: "Copiar") { copy(code) }
        }
        .onHover { isHovering = $0 }
    }

    private func copy(_ code: String) {
        handler.copyField(code, "Código copiado", true)
    }

    /// "123456" → "123 456"; "12345678" → "1234 5678".
    static func grouped(_ code: String) -> String {
        let size = code.count == 8 ? 4 : 3
        var groups: [String] = []
        var rest = Substring(code)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return groups.joined(separator: " ")
    }
}

/// Seconds left as text plus a ring; turns to the warning color in the last 5 seconds.
private struct CountdownRing: View {
    let remaining: Int
    let period: Int

    var body: some View {
        let color: Color = remaining <= 5 ? .fpWarning : .fpAccent
        HStack(spacing: Spacing.xs) {
            Text("\(remaining) s")
                .font(.callout.monospacedDigit())
                .foregroundStyle(remaining <= 5 ? Color.fpWarning : .secondary)
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: CGFloat(remaining) / CGFloat(max(period, 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
        }
        .accessibilityHidden(true)
    }
}

/// Previous passwords, collapsed by default.
private struct PasswordHistorySection: View {
    let entries: [PasswordHistoryEntry]
    let handler: ItemHandler
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    if index > 0 { Divider() }
                    HistoryRow(entry: entry, handler: handler)
                }
            }
            .padding(.top, Spacing.sm)
        } label: {
            Text("Histórico de senhas (\(entries.count))").font(.callout.weight(.medium))
        }
    }
}

private struct HistoryRow: View {
    let entry: PasswordHistoryEntry
    let handler: ItemHandler
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                if isRevealed {
                    SecretText(value: entry.password)
                } else {
                    Text(String(repeating: "•", count: 12)).font(.body.monospaced()).foregroundStyle(.secondary)
                }
                Text("Trocada em \(entry.replacedAt.formatted(date: .numeric, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                isRevealed.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye").frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help(isRevealed ? "Ocultar" : "Mostrar")
            .accessibilityLabel(isRevealed ? "Ocultar senha antiga" : "Mostrar senha antiga")
            Button {
                handler.copyField(entry.password, "Senha antiga copiada", true)
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help("Copiar")
            .accessibilityLabel("Copiar senha antiga")
        }
        .padding(.vertical, Spacing.sm)
    }
}
