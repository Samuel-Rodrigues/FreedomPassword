#if DEBUG
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import FreedomCore

/// Debug only: `-debugDemoVault YES` opens a throwaway vault with sample items (for screenshots). It lives in a
/// temporary folder, keeps its Secret Key in memory (no Keychain) and never syncs. Release builds do not have it.
enum DemoVault {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "debugDemoVault") }

    static func makeSession() -> VaultSession {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "FreedomPasswordDemo-\(UUID().uuidString)", directoryHint: .isDirectory)
        return VaultSession(storage: VaultStorage(location: VaultLocation(directory: directory)),
                            secretKeys: MemorySecretKeyStore(), iterations: 1_000)
    }

    /// Creates the vault with a random password nobody needs to know (or `-debugDemoPassword`, to try the Mídias
    /// and Navegador locks) and fills it in. `-debugOpenMedia YES` leaves Mídias open. Returns the password.
    @discardableResult
    static func fill(_ session: VaultSession) async throws -> String {
        let password = try UserDefaults.standard.string(forKey: "debugDemoPassword") ?? PasswordGenerator.random(length: 32)
        _ = try await session.createVault(password: password)
        session.finishSetup()
        let now = Date.now
        let items: [(VaultItem, TimeInterval)] = [
            (VaultItem(content: .login(LoginItem(
                title: "Banco Exemplo", username: "ana@example.com", password: "Vj9PN$nf#zo&h+8Y9Aeb",
                urls: ["https://banco.example.com"], notes: "Conta corrente",
                oneTimePassword: "JBSWY3DPEHPK3PXP")), isFavorite: true), -3_600),
            (VaultItem(content: .login(LoginItem(
                title: "E-mail", username: "ana@example.com", password: "rosa-aninhado-compadre-cochichar-gema-tatu",
                urls: ["https://mail.example.com"]))), -86_400),
            (VaultItem(content: .login(LoginItem(
                title: "Loja Online", username: "ana", password: "123456", urls: ["https://loja.example.com"]))), -172_800),
            (VaultItem(content: .login(LoginItem(
                title: "Streaming", username: "ana@example.com", password: "123456", urls: ["https://tv.example.com"]))), -259_200),
            (VaultItem(content: .secureNote(SecureNote(
                title: "Wi-Fi de casa", text: "Rede: CasaDaAna\nSenha: abacaxi-azul-42"))), -400_000),
            (VaultItem(content: .secureNote(SecureNote(
                title: "Documentos", text: "CPF: 000.000.000-00\nPassaporte: XX000000")), requiresConfirmation: true), -450_000),
            (VaultItem(content: .card(CardItem(
                title: "Cartão de crédito", cardholderName: "ANA EXEMPLO", number: "4111111111111111",
                expirationMonth: 7, expirationYear: 2031, securityCode: "987"))), -500_000),
        ]
        for (item, offset) in items {
            let date = now.addingTimeInterval(offset)
            try session.save(VaultItem(content: item.content, createdAt: date, isFavorite: item.isFavorite,
                                       requiresConfirmation: item.requiresConfirmation), now: date)
        }
        // Sample "Cofres" (0.10): most items are personal, two are work, one has no cofre.
        try session.save(VaultItem(content: .login(LoginItem(
            title: "E-mail da empresa", username: "ana@empresa.example", password: "Tq7!mZ2#rLx9@wPe",
            urls: ["https://mail.empresa.example"]))), now: now.addingTimeInterval(-7_200))
        // A public practice site for logins (its user and password are written on the page), to try the browser's filling.
        try session.save(VaultItem(content: .login(LoginItem(
            title: "Site de treino", username: "tomsmith", password: "SuperSecretPassword!",
            urls: ["https://the-internet.herokuapp.com/login"], oneTimePassword: "JBSWY3DPEHPK3PXP"))), now: now.addingTimeInterval(-600_000))
        let personal = try session.createGroup(name: "Pessoal", color: "blue", symbol: "person")
        let work = try session.createGroup(name: "Trabalho", color: "orange", symbol: "briefcase")
        let byTitle = Dictionary(session.items.map { ($0.title, $0.id) }, uniquingKeysWith: { first, _ in first })
        try session.moveItems(["E-mail da empresa", "Loja Online"].compactMap { byTitle[$0] }, toGroup: work.id)
        try session.moveItems(["Banco Exemplo", "E-mail", "Streaming", "Documentos", "Cartão de crédito"]
            .compactMap { byTitle[$0] }, toGroup: personal.id)
        // Sample documents (0.12): one expiring soon, one valid, one expired.
        let today = CalendarDay.calendar
        for (title, type, number, issuer, days) in [("CNH", DocumentType.driverLicense, "00000000000", "Detran SP", 25),
                                                    ("Passaporte", .passport, "XX000000", "Polícia Federal", 2_000),
                                                    ("Carteirinha do plano", .healthCard, "0000 0000 0000", "Saúde Exemplo", -40)] {
            let expires = today.date(byAdding: .day, value: days, to: .now).map { CalendarDay($0) }
            var item = VaultItem(content: .document(DocumentItem(
                title: title, type: type.rawValue, number: number, holderName: "ANA EXEMPLO", issuer: issuer,
                issuedOn: CalendarDay(year: 2022, month: 3, day: 14), expiresOn: expires)),
                requiresConfirmation: type != .healthCard)
            item.groupID = personal.id
            try session.save(item)
            if type == .driverLicense {
                try await session.addAttachment(to: item.id, fileName: "CNH frente.png", contentType: "public.png", data: sampleImage())
            }
        }
        // Sample tabs and favorites (0.14), as if some were opened on another device.
        let pages = [("Wikipédia, a enciclopédia livre", "https://pt.wikipedia.org/wiki/Wikip%C3%A9dia:P%C3%A1gina_principal", "iPhone", 300.0),
                     ("Example Domain", "https://example.com/", "Mac", 1_500), ("Swift.org", "https://www.swift.org/", "Mac", 9_000),
                     ("MDN Web Docs", "https://developer.mozilla.org/pt-BR/", "iPhone", 90_000)]
        var browserState = BrowserState()
        for (index, (title, url, device, age)) in pages.enumerated() {
            browserState.tabs.append(BrowserEntry(url: url, title: title, device: device, order: Double(index),
                                                  changedAt: now.addingTimeInterval(-age)))
            browserState.favorites.append(BrowserEntry(url: url, title: title, order: Double(index), changedAt: now))
        }
        try session.saveBrowserState(browserState)
        session.onRemoteBrowserChange?()
        // Screenshots: `-debugScope Trabalho` opens with that cofre chosen.
        let wanted = UserDefaults.standard.string(forKey: "debugScope")
        session.scope = session.groups.first { $0.title == wanted }.map { .group($0.id) } ?? .all
        try await fillAlbums(session, groupID: personal.id)
        if UserDefaults.standard.bool(forKey: "debugOpenMedia") { try await session.openMedia(password: password) }
        // `-debugLockMenus <password>`: "Menus trancados" on, with both menus.
        if let menuPassword = UserDefaults.standard.string(forKey: "debugLockMenus") {
            try await session.lockMenus(Set(MenuLock.Menu.allCases), password: menuPassword, masterPassword: password)
        }
        // Sample attachments on "Documentos" (screenshots of the attachments section).
        if let documents = session.items.first(where: { $0.title == "Documentos" }) {
            try await session.addAttachment(to: documents.id, fileName: "RG frente e verso.png", contentType: "public.png",
                                            data: sampleImage())
            try await session.addAttachment(to: documents.id, fileName: "frase-de-recuperacao.txt",
                                            contentType: "public.plain-text",
                                            data: Data("(exemplo) palavra1 palavra2 palavra3 palavra4\n".utf8))
        }
        if UserDefaults.standard.bool(forKey: "debugFillTrash") { try await fillTrash(session, password: password) }
        return password
    }

    /// `-debugFillTrash YES`: something in each trash, deleted over the last weeks.
    private static func fillTrash(_ session: VaultSession, password: String) async throws {
        func ago(_ days: Double) -> Date { .now.addingTimeInterval(-days * 86_400) }
        func item(_ title: String) -> VaultItem? { session.items.first { $0.title == title } }
        let old = try session.createGroup(name: "Viagens", color: "green", symbol: "airplane")
        try session.deleteGroup(id: old.id, items: .moveItems(to: nil), now: ago(20))
        for (title, days) in [("Streaming", 2.0), ("Wi-Fi de casa", 12), ("Carteirinha do plano", 33), ("Exames", 41)] {
            if let id = item(title)?.id { try session.moveToTrash(id: id, now: ago(days)) }
        }
        if let documents = item("Documentos"), let file = documents.attachments.first {
            try session.trashAttachment(file.id, from: documents.id, now: ago(48))
        }
        if var login = item("E-mail"), case .login(var content) = login.content {
            let passkey = try PasskeyAuthenticator.register(relyingPartyID: "mail.example.com", userName: "ana@example.com",
                                                            userHandle: Data([1]), clientDataHash: Data(count: 32))
            content.passkeys = [passkey.credential]
            login.content = .login(content)
            try session.save(login)
            try session.trashPasskey(itemID: login.id, credentialID: passkey.credential.credentialID, now: ago(5))
        }
        for (index, album) in session.items.filter({ $0.kind == .mediaAlbum }).enumerated() {
            for (offset, ref) in album.attachments.prefix(2).enumerated() {
                try session.trashAttachment(ref.id, from: album.id, now: ago(Double(index * 14 + offset * 9)))
            }
        }
        var state = session.browserState
        for (index, (title, url)) in [("Receita de pão de queijo", "https://receitas.example.com/pao"), ("Previsão do tempo", "https://tempo.example.com/"),
                                      ("Notícias", "https://www.noticias.example.com/hoje"), ("Mapa do parque", "https://mapas.example.com/parque")].enumerated() {
            var tab = BrowserEntry(url: url, title: title, device: "iPhone", order: Double(10 + index), changedAt: ago(Double(index) * 1.6))
            tab.removedAt = tab.changedAt
            state.tabs.append(tab)
        }
        var favorite = BrowserEntry(url: "https://loja.example.com/", title: "Loja antiga", order: 10, changedAt: ago(15))
        favorite.removedAt = favorite.changedAt
        state.favorites.append(favorite)
        try session.saveBrowserState(state)
        session.onRemoteBrowserChange?()
        session.withdrawUndo()
    }

    /// Sample albums (0.11), with drawn pictures over two months; "Exames" is sensitive.
    private static func fillAlbums(_ session: VaultSession, groupID: UUID) async throws {
        let calendar = Calendar.current
        for (title, notes, count, sensitive) in [("Documentos do carro", "Seguro vence em março.", 9, false),
                                                 ("Viagem Nordeste", "", 14, false), ("Exames", "Resultado de exemplo", 3, true)] {
            var album = VaultItem(content: .mediaAlbum(MediaAlbum(title: title, notes: notes)), requiresConfirmation: sensitive)
            album.groupID = groupID
            try session.save(album)
            for index in 0..<count {
                let data = samplePhoto(hue: Double((index * 47 + title.count * 13) % 360) / 360, wide: index % 3 != 0)
                let taken = calendar.date(byAdding: .day, value: -index * 5, to: .now)
                let preview = MediaImage.preview(of: data).map { MediaImage.Preview(jpeg: $0.jpeg, capturedAt: taken) }
                try await session.addAttachment(to: album.id, fileName: "Foto \(index + 1).png", contentType: "public.png",
                                                data: data, preview: preview)
            }
            if title == "Viagem Nordeste", let clip = try? await sampleVideo(seconds: 8) {
                defer { MediaTemporary.remove(clip) }
                let cover = await MediaVideo.preview(of: clip).map {
                    MediaImage.Preview(jpeg: $0.jpeg, capturedAt: .now, duration: $0.duration)
                }
                try await session.addAttachment(to: album.id, fileName: "Pôr do sol.mov", contentType: "com.apple.quicktime-movie",
                                                data: Data(contentsOf: clip), preview: cover)
            }
        }
    }

    /// A short clip: the sun crosses the sky. Also used by the tests.
    static func sampleVideo(seconds: Int = 4, side: Int = 480) async throws -> URL {
        let url = try MediaTemporary.newFile(extension: "mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
            context?.setFillColor(CGColor(red: 0.15, green: 0.35, blue: 0.6, alpha: 1))
            context?.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context?.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.45, alpha: 1))
            context?.fillEllipse(in: CGRect(x: frame * side / (seconds * 10), y: side / 2, width: side / 5, height: side / 5))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        return url
    }

    /// Sky, sun and hills in a given hue.
    private static func samplePhoto(hue: Double, wide: Bool) -> Data {
        let width = wide ? 1200 : 800, height = wide ? 800 : 1200
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        func tone(_ light: Double) -> CGColor {
            func channel(_ shift: Double) -> Double { light * (0.7 + 0.3 * cos(2 * .pi * (hue - shift))) }
            return CGColor(red: channel(0), green: channel(1.0 / 3), blue: channel(2.0 / 3), alpha: 1)
        }
        context.setFillColor(tone(0.95))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.7, alpha: 1))
        context.fillEllipse(in: CGRect(x: width * 2 / 3, y: height * 2 / 3, width: 140, height: 140))
        for (index, light) in [0.65, 0.4].enumerated() {
            context.setFillColor(tone(light))
            let radius = width * (index == 0 ? 7 : 6) / 10
            context.fillEllipse(in: CGRect(x: index == 0 ? -width / 5 : width / 3, y: -radius, width: radius * 2,
                                           height: radius * 2 - height * index / 6))
        }
        return context.makeImage().flatMap(png) ?? Data()
    }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A small "ID card" drawing, made here so no real document is needed.
    private static func sampleImage() -> Data {
        let width = 480, height = 300
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        context.setFillColor(CGColor(red: 0.79, green: 0.85, blue: 0.92, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.30, green: 0.42, blue: 0.55, alpha: 1))
        context.fill(CGRect(x: 30, y: 60, width: 130, height: 170))
        for row in 0..<5 {
            context.fill(CGRect(x: 190, y: 200 - row * 32, width: 240 - row * 20, height: 14))
        }
        return context.makeImage().flatMap(png) ?? Data()
    }
}

/// Keychain stand-in for the demo vault.
final class MemorySecretKeyStore: SecretKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [UUID: SecretKey] = [:]

    func contains(vaultID: UUID) -> Bool { lock.withLock { keys[vaultID] != nil } }
    func load(vaultID: UUID) throws -> SecretKey? { lock.withLock { keys[vaultID] } }
    func save(_ key: SecretKey, vaultID: UUID) throws { lock.withLock { keys[vaultID] = key } }
    func delete(vaultID: UUID) throws { lock.withLock { keys[vaultID] = nil } }
}
#endif
