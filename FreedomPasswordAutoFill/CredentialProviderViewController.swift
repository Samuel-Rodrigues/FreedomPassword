import AuthenticationServices
import SwiftUI
import UIKit

/// The AutoFill sheet iOS shows over Safari, apps and Chrome (docs/DESIGN.md §12.3). It opens the vault from the
/// App Group (Face ID or master password), suggests the logins for the page's site and returns the chosen
/// password or 2FA code. It never syncs and never writes the vault.
final class CredentialProviderViewController: ASCredentialProviderViewController {
    private let model = AutoFillModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.finishWithPassword = { [weak self] user, password in
            self?.extensionContext.completeRequest(
                withSelectedCredential: ASPasswordCredential(user: user, password: password), completionHandler: nil)
        }
        model.finishWithCode = { [weak self] code in
            guard let self else { return }
            if #available(iOS 18.0, *) {
                self.extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code), completionHandler: nil)
            }
        }
        model.cancel = { [weak self] in
            self?.extensionContext.cancelRequest(withError: NSError(
                domain: ASExtensionErrorDomain, code: ASExtensionError.userCanceled.rawValue))
        }
        let host = UIHostingController(rootView: AutoFillView()
            .environment(model)
            .environment(model.session)
            .tint(Color.fpAccentText))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    /// The user tapped the key icon / "Senhas" on a login form.
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.begin(.passwords, sites: serviceIdentifiers.map(\.identifier))
    }

    /// The user tapped "Código" on a 2FA field (iOS 18+).
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.begin(.oneTimeCodes, sites: serviceIdentifiers.map(\.identifier))
    }

    /// The user picked one of our suggestions above the keyboard: unlock, then fill that login.
    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        let record = credentialRequest.credentialIdentity.recordIdentifier.flatMap(UUID.init(uuidString:))
        var wantsCode = false
        if #available(iOS 18.0, *) { wantsCode = credentialRequest.type == .oneTimeCode }
        model.begin(wantsCode ? .oneTimeCodes : .passwords, sites: [credentialRequest.credentialIdentity.serviceIdentifier.identifier],
                    preselected: record)
    }

    /// Filling without showing anything would need the vault open; it never is here.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: NSError(
            domain: ASExtensionErrorDomain, code: ASExtensionError.userInteractionRequired.rawValue))
    }
}
