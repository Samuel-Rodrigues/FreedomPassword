import Foundation

/// Reads the `export.data` JSON inside a 1Password `.1pux` export and turns it into vault items.
/// Logins and "Password" items become logins (with 2FA, sites and history), credit cards become cards, secure notes
/// stay notes, and every other category (bank account, crypto wallet, identity, SSH key…) becomes a secure note
/// with all its fields as text. Archived items and file attachments are not imported, only counted.
public enum OnePasswordImport {
    /// A file attached in 1Password: it lives in the export's `files/` folder as "<documentId>__<name>".
    public struct ImportedFile: Sendable, Equatable {
        public var itemID: UUID
        public var documentID: String
        public var fileName: String
    }

    public struct Result: Sendable {
        public var items: [VaultItem]
        public var archivedSkipped: Int
        /// Items that have attached files (documents, attachments); the files themselves are in `files`.
        public var withFilesLeftOut: Int
        public var vaultNames: [String]
        public var files: [ImportedFile] = []
        /// The 1Password vault each imported item came from (by item ID), to make "Cofres" with the same names.
        public var vaultNameByItem: [UUID: String] = [:]

        public func count(of kind: ItemKind) -> Int { items.filter { $0.kind == kind }.count }
    }

    public enum ImportError: Error, Equatable {
        case notA1PasswordExport
    }

    public static func parse(exportData: Data) throws -> Result {
        guard let root = try? JSONSerialization.jsonObject(with: exportData) as? [String: Any],
              let accounts = root["accounts"] as? [[String: Any]] else {
            throw ImportError.notA1PasswordExport
        }
        var result = Result(items: [], archivedSkipped: 0, withFilesLeftOut: 0, vaultNames: [])
        for account in accounts {
            for vault in account["vaults"] as? [[String: Any]] ?? [] {
                let vaultName = ((vault["attrs"] as? [String: Any])?["name"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !vaultName.isEmpty {
                    result.vaultNames.append(vaultName)
                }
                for raw in vault["items"] as? [[String: Any]] ?? [] {
                    if (raw["state"] as? String) == "archived" {
                        result.archivedSkipped += 1
                        continue
                    }
                    let item = convert(raw)
                    if item.hadFiles { result.withFilesLeftOut += 1 }
                    result.items.append(item.vaultItem)
                    if !vaultName.isEmpty { result.vaultNameByItem[item.vaultItem.id] = vaultName }
                    result.files += item.files.map {
                        ImportedFile(itemID: item.vaultItem.id, documentID: $0.documentID, fileName: $0.fileName)
                    }
                }
            }
        }
        return result
    }

    /// Items not already in the vault: a login with the same site, username and password, a card with the same
    /// number or a note with the same title and text counts as already there (also within the import itself).
    public static func newItems(_ imported: [VaultItem], existing: [VaultItem]) -> [VaultItem] {
        var seen = Set(existing.map(fingerprint))
        var fresh: [VaultItem] = []
        for item in imported {
            let key = fingerprint(item)
            if seen.insert(key).inserted { fresh.append(item) }
        }
        return fresh
    }

    /// For items already in the vault that match an imported one (same fingerprint as `newItems`): the 1Password
    /// vault it came from. Lets an earlier import be sorted into "Cofres" without importing again.
    public static func vaultNamesOfExisting(_ existing: [VaultItem], in result: Result) -> [UUID: String] {
        var nameByFingerprint: [String: String] = [:]
        for item in result.items {
            guard let name = result.vaultNameByItem[item.id] else { continue }
            nameByFingerprint[fingerprint(item)] = nameByFingerprint[fingerprint(item)] ?? name
        }
        var names: [UUID: String] = [:]
        for item in existing where !item.isVaultGroup {
            if let name = nameByFingerprint[fingerprint(item)] { names[item.id] = name }
        }
        return names
    }

    static func fingerprint(_ item: VaultItem) -> String {
        switch item.content {
        case .login(let login):
            let hosts = login.urls.compactMap(DomainMatcher.host(of:)).sorted().joined(separator: ",")
            let site = hosts.isEmpty ? login.title.lowercased() : hosts
            return "login|\(site)|\(login.username.lowercased())|\(login.password)"
        case .card(let card):
            return "card|\(card.number.filter(\.isNumber))|\(card.number.isEmpty ? card.title : "")"
        case .secureNote(let note):
            return "note|\(note.title)|\(note.text)"
        case .vaultGroup(let group):
            return "group|\(group.name)"
        case .mediaAlbum:
            return "album|\(item.id.uuidString)"
        case .browser:
            return "browser"
        case .menuLock:
            return "menuLock"
        case .document(let document):
            return "document|\(document.type)|\(document.number)|\(document.number.isEmpty ? document.title : "")"
        }
    }

    // MARK: - Conversion

    /// 1Password category IDs.
    private static let categoryNames: [String: String] = [
        "001": "Login", "002": "Cartão de crédito", "003": "Nota segura", "004": "Identidade", "005": "Senha",
        "006": "Documento", "100": "Licença de software", "101": "Conta bancária", "102": "Banco de dados",
        "103": "Carteira de motorista", "104": "Licença ao ar livre", "105": "Associação", "106": "Passaporte",
        "107": "Programa de recompensas", "108": "Documento de identidade (SSN)", "109": "Roteador Wi-Fi",
        "110": "Servidor", "111": "Conta de e-mail", "112": "Credencial de API", "113": "Registro médico",
        "114": "Chave SSH", "115": "Carteira de criptomoedas",
    ]
    /// Categories whose secrets ask for Touch ID before showing or copying.
    private static let sensitiveCategories: Set<String> = ["101", "106", "108", "112", "114", "115"]

    private struct Field {
        var title: String
        var id: String
        var kind: String
        var text: String
        var raw: Any
    }

    private static func convert(_ raw: [String: Any]) -> (vaultItem: VaultItem, hadFiles: Bool,
                                                          files: [(documentID: String, fileName: String)]) {
        let overview = raw["overview"] as? [String: Any] ?? [:]
        let details = raw["details"] as? [String: Any] ?? [:]
        let category = raw["categoryUuid"] as? String ?? ""
        let title = (overview["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Sem título"
        let notesPlain = details["notesPlain"] as? String ?? ""
        let fields = sectionFields(details)
        let hadFiles = category == "006" || details["documentAttributes"] != nil
            || !((raw["files"] as? [Any]) ?? []).isEmpty
            || fields.contains { $0.kind == "file" }
        var files: [(documentID: String, fileName: String)] = []
        if let document = details["documentAttributes"] as? [String: Any], let id = document["documentId"] as? String {
            files.append((id, document["fileName"] as? String ?? "documento"))
        }
        for field in fields where field.kind == "file" {
            if let file = field.raw as? [String: Any], let id = file["documentId"] as? String {
                files.append((id, file["fileName"] as? String ?? (field.title.isEmpty ? "anexo" : field.title)))
            }
        }

        let content: ItemContent
        switch category {
        case "001", "005":
            content = .login(login(title: title, overview: overview, details: details, fields: fields, notes: notesPlain))
        case "002":
            content = .card(card(title: title, fields: fields, notes: notesPlain))
        case "003":
            content = .secureNote(SecureNote(title: title, text: join(notesPlain, lines(fields))))
        default:
            var text = "Tipo no 1Password: \(categoryNames[category] ?? "outro")"
            let logins = loginFieldLines(details)
            text = join(text, join(logins, lines(fields)))
            let urls = siteList(overview)
            if !urls.isEmpty { text = join(text, "Sites: " + urls.joined(separator: ", ")) }
            content = .secureNote(SecureNote(title: title, text: join(text, notesPlain)))
        }

        var item = VaultItem(content: content, createdAt: date(raw["createdAt"]) ?? .now,
                             isFavorite: (raw["favIndex"] as? Int ?? 0) > 0,
                             requiresConfirmation: sensitiveCategories.contains(category))
        if let updated = date(raw["updatedAt"]) { item.modifiedAt = max(updated, item.createdAt) }
        return (item, hadFiles, files)
    }

    private static func login(title: String, overview: [String: Any], details: [String: Any], fields: [Field],
                              notes: String) -> LoginItem {
        var username = ""
        var password = details["password"] as? String ?? ""
        for field in details["loginFields"] as? [[String: Any]] ?? [] {
            let value = field["value"] as? String ?? ""
            guard !value.isEmpty else { continue }
            let designation = field["designation"] as? String ?? ""
            let type = field["fieldType"] as? String ?? ""
            if designation == "username" || (username.isEmpty && designation.isEmpty && (type == "E" || type == "T")) {
                if username.isEmpty { username = value }
            } else if designation == "password" || (password.isEmpty && type == "P") {
                if password.isEmpty { password = value }
            }
        }
        var oneTimePassword = ""
        var extras: [Field] = []
        for field in fields {
            if field.kind == "totp", oneTimePassword.isEmpty {
                oneTimePassword = field.text
            } else if field.kind == "file" {
                continue
            } else {
                extras.append(field)
            }
        }
        let history = (details["passwordHistory"] as? [[String: Any]] ?? []).compactMap { entry -> PasswordHistoryEntry? in
            guard let value = entry["value"] as? String, !value.isEmpty else { return nil }
            return PasswordHistoryEntry(password: value, replacedAt: date(entry["time"]) ?? .now)
        }
        return LoginItem(title: title, username: username, password: password, urls: siteList(overview),
                         notes: join(notes, lines(extras)), oneTimePassword: oneTimePassword,
                         passwordHistory: Array(history.sorted { $0.replacedAt > $1.replacedAt }.prefix(LoginItem.historyLimit)))
    }

    private static func card(title: String, fields: [Field], notes: String) -> CardItem {
        var card = CardItem(title: title)
        var extras: [Field] = []
        for field in fields {
            let id = field.id.lowercased()
            if field.kind == "creditCardNumber" || id == "ccnum" {
                card.number = field.text
            } else if id == "cvv" {
                card.securityCode = field.text
            } else if id == "pin" {
                card.pin = field.text
            } else if id == "cardholder" {
                card.cardholderName = field.text
            } else if field.kind == "monthYear", id == "expiry" || card.expirationYear == nil,
                      let value = field.raw as? Int, value > 100 {
                card.expirationYear = value / 100
                card.expirationMonth = value % 100
            } else if field.kind != "file" {
                extras.append(field)
            }
        }
        card.notes = join(notes, lines(extras))
        return card
    }

    // MARK: - Fields

    private static func sectionFields(_ details: [String: Any]) -> [Field] {
        var result: [Field] = []
        for section in details["sections"] as? [[String: Any]] ?? [] {
            for field in section["fields"] as? [[String: Any]] ?? [] {
                guard let value = field["value"] as? [String: Any], let (kind, raw) = value.first else { continue }
                let text = describe(kind: kind, raw: raw)
                guard !text.isEmpty || kind == "file" else { continue }
                result.append(Field(title: field["title"] as? String ?? "", id: field["id"] as? String ?? "",
                                    kind: kind, text: text, raw: raw))
            }
        }
        return result
    }

    private static func describe(kind: String, raw: Any) -> String {
        switch raw {
        case let text as String:
            return text
        case let number as Int:
            switch kind {
            case "date":
                return Date(timeIntervalSince1970: TimeInterval(number)).formatted(date: .numeric, time: .omitted)
            case "monthYear":
                return number > 100 ? String(format: "%02d/%d", number % 100, number / 100) : String(number)
            default:
                return String(number)
            }
        case let number as Double:
            return String(number)
        case let flag as Bool:
            return flag ? "Sim" : "Não"
        case let dictionary as [String: Any]:
            if kind == "email", let email = dictionary["email_address"] as? String { return email }
            if kind == "sshKey", let key = dictionary["privateKey"] as? String { return key }
            if kind == "file" { return "" }
            return dictionary.keys.sorted().compactMap { key in
                guard let value = dictionary[key], !(value is NSNull) else { return nil }
                let text = describe(kind: "", raw: value)
                return text.isEmpty ? nil : text
            }.joined(separator: ", ")
        default:
            return ""
        }
    }

    private static func loginFieldLines(_ details: [String: Any]) -> String {
        var lines: [String] = []
        if let password = details["password"] as? String, !password.isEmpty { lines.append("Senha: \(password)") }
        for field in details["loginFields"] as? [[String: Any]] ?? [] {
            guard let value = field["value"] as? String, !value.isEmpty else { continue }
            let designation = field["designation"] as? String ?? ""
            let name = designation == "username" ? "Usuário" : (designation == "password" ? "Senha" : (field["name"] as? String ?? "Campo"))
            lines.append("\(name): \(value)")
        }
        return lines.joined(separator: "\n")
    }

    private static func lines(_ fields: [Field]) -> String {
        fields.filter { $0.kind != "file" }
            .map { field in
                let label = field.title.isEmpty ? (field.id.isEmpty ? "Campo" : field.id) : field.title
                return field.text.contains("\n") ? "\(label):\n\(field.text)" : "\(label): \(field.text)"
            }
            .joined(separator: "\n")
    }

    private static func siteList(_ overview: [String: Any]) -> [String] {
        var urls = (overview["urls"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
        if let main = overview["url"] as? String, !main.isEmpty, !urls.contains(main) { urls.insert(main, at: 0) }
        var seen = Set<String>()
        return urls.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func join(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func date(_ value: Any?) -> Date? {
        guard let seconds = (value as? NSNumber)?.doubleValue, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
