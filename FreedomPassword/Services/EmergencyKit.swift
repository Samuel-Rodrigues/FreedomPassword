import AppKit
import FreedomCore
import PDFKit
import UniformTypeIdentifiers
import SwiftUI

/// Saving and printing the Emergency Kit on the Mac (the PDF itself is in Shared/Services/EmergencyKitPDF.swift).
extension EmergencyKit {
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
