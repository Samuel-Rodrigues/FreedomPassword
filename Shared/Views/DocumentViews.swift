import FreedomCore
import SwiftUI

/// The document fields of the editor, the same on the Mac and the iPhone (docs/DESIGN.md §21).
struct DocumentFields: View {
    @Binding var draft: ItemDraft

    var body: some View {
        Section {
            Picker("Tipo", selection: Binding(
                get: { DocumentType(rawValue: draft.documentType) ?? .other },
                set: { draft.chooseDocumentType($0) })) {
                ForEach(DocumentType.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            TextField("Número", text: $draft.documentNumber)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
            TextField("Nome no documento", text: $draft.holderName)
                .autocorrectionDisabled()
            #if os(iOS)
            // The iPhone shows only the prompt, not the label: an example there would leave the field unnamed.
            TextField("Órgão emissor", text: $draft.issuer).autocorrectionDisabled()
            #else
            TextField("Órgão emissor", text: $draft.issuer, prompt: Text("Ex.: Detran SP, Polícia Federal"))
                .autocorrectionDisabled()
            #endif
        }
        Section {
            OptionalDayField(title: "Data de emissão", day: $draft.issuedOn)
            OptionalDayField(title: "Data de validade", day: $draft.expiresOn)
            if let issued = draft.issuedOn, let expires = draft.expiresOn, expires < issued {
                Label("A validade está antes da emissão. Confira as datas.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Color.fpWarning)
            }
        } header: {
            Text("Datas")
        } footer: {
            Text("O app avisa na lista quando faltarem \(DocumentValidity.warningDays) dias para vencer. "
                 + "Depois de salvar, adicione fotos e arquivos em Anexos.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// A date that may be empty: the switch turns it on, starting from today.
private struct OptionalDayField: View {
    let title: String
    @Binding var day: CalendarDay?

    var body: some View {
        Toggle(title, isOn: Binding(get: { day != nil }, set: { day = $0 ? (day ?? CalendarDay(.now)) : nil }))
            .tint(Color.fpAccent)
        if let current = day {
            DatePicker(title, selection: Binding(
                get: { current.date() ?? .now }, set: { day = CalendarDay($0) }), displayedComponents: .date)
                .environment(\.calendar, CalendarDay.calendar)
                .environment(\.locale, Locale(identifier: "pt_BR"))
        }
    }
}

/// "Vence em 12 dias" or "Venceu em…", with an icon: color is never the only signal.
struct ValidityBanner: View {
    let validity: DocumentValidity

    var body: some View {
        if validity.needsAttention, let text = validity.text {
            Label(text, systemImage: validity.isExpired ? "exclamationmark.octagon" : "calendar.badge.exclamationmark")
                .font(.callout.weight(.medium))
                .foregroundStyle(validity.isExpired ? Color.fpDanger : Color.fpWarning)
        }
    }
}
