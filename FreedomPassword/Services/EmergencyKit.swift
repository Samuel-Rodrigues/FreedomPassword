import AppKit
import FreedomCore
import PDFKit
import UniformTypeIdentifiers
import SwiftUI

/// The printable Emergency Kit: the Secret Key plus a blank for the master password.
/// The PDF is built in memory; it only reaches the disk where the user saves it.
enum EmergencyKit {
    static let pageSize = CGSize(width: 595, height: 842) // A4 in points
    static let suggestedFileName = "Freedom Password - Kit de Emergência.pdf"

    static func pdfData(secretKey: SecretKey, createdAt: Date, vaultPath: String) -> Data {
        let page = EmergencyKitPage(secretKey: secretKey.formatted, createdAt: createdAt, vaultPath: vaultPath)
            .frame(width: pageSize.width, height: pageSize.height)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: page)
        let data = NSMutableData()
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &box, nil)
            else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        return data as Data
    }

    /// Save panel; returns true if the user saved it.
    @discardableResult
    static func save(_ data: Data, in window: NSWindow?) async -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFileName
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    static func print(_ data: Data, in window: NSWindow?) {
        guard let document = PDFDocument(data: data),
              let operation = document.printOperation(for: .shared, scalingMode: .pageScaleToFit, autoRotate: true)
        else { return }
        operation.jobTitle = "Kit de Emergência"
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }
}

/// One A4 page, always light (it is meant for paper).
struct EmergencyKitPage: View {
    let secretKey: String
    let createdAt: Date
    let vaultPath: String

    private let ink = Color(.sRGB, red: 0.11, green: 0.11, blue: 0.12)
    private let muted = Color(.sRGB, red: 0.35, green: 0.35, blue: 0.38)
    private let vaultBlue = Color(.sRGB, red: 0x1E / 255, green: 0x3A / 255, blue: 0x5F / 255)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Freedom Password").font(.system(size: 22, weight: .bold)).foregroundStyle(ink)
                    Text("Kit de Emergência").font(.system(size: 15, weight: .medium)).foregroundStyle(vaultBlue)
                }
                Spacer()
                Text("Criado em \(createdAt.formatted(date: .long, time: .omitted))")
                    .font(.system(size: 10)).foregroundStyle(muted)
            }

            Text("Para abrir o seu cofre você precisa de duas coisas: a senha mestra e a Chave Secreta. "
                 + "Guarde esta folha num lugar seguro e fora do computador. Sem as duas, ninguém consegue "
                 + "abrir o cofre — nem você, porque não existe recuperação.")
                .font(.system(size: 11)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)

            section(title: "Chave Secreta") {
                Text(secretKey)
                    .font(.system(size: 21, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(vaultBlue, lineWidth: 1.5))
                Text("Fica guardada só no Mac onde o cofre foi criado (nas Chaves do macOS) e nesta folha. "
                     + "Ela é pedida ao abrir o cofre em outro Mac ou se sumir deste.")
                    .font(.system(size: 10)).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            section(title: "Senha mestra") {
                VStack(spacing: 26) {
                    Rectangle().fill(muted.opacity(0.5)).frame(height: 0.75)
                    Rectangle().fill(muted.opacity(0.5)).frame(height: 0.75)
                }
                .padding(.top, 22)
                Text("Escreva à mão, se quiser. Nunca digite a senha mestra num documento no computador.")
                    .font(.system(size: 10)).foregroundStyle(muted)
            }

            section(title: "Onde fica o cofre") {
                Text(vaultPath).font(.system(size: 10, design: .monospaced)).foregroundStyle(ink)
                Text("Os backups ficam na pasta Backups, ao lado do arquivo.")
                    .font(.system(size: 10)).foregroundStyle(muted)
            }

            Spacer()
            Text("Freedom Password · guarde em lugar seguro · não compartilhe")
                .font(.system(size: 9)).foregroundStyle(muted)
                .frame(maxWidth: .infinity)
        }
        .padding(48)
        .background(Color.white)
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(vaultBlue)
            content()
        }
    }
}
