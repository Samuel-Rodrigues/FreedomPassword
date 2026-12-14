import AppKit
import AuthenticationServices
import SwiftUI

/// The AutoFill window macOS shows over Safari and apps (docs/DESIGN.md §13). Same rules as on the iPhone: it opens the
/// shared vault with Touch ID or the master password, fills the chosen login or 2FA code, never syncs or writes.
final class CredentialProviderViewController: ASCredentialProviderViewController {
    private let model = AutoFillModel()

    override func loadView() {
        model.finishWithPassword = { [weak self] user, password in
            self?.extensionContext.completeRequest(
                withSelectedCredential: ASPasswordCredential(user: user, password: password), completionHandler: nil)
        }
        model.finishWithCode = { [weak self] code in
            guard let self else { return }
            if #available(macOS 15.0, *) {
                self.extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: code), completionHandler: nil)
            }
        }
        model.finishRegistration = { [weak self] relyingParty, clientDataHash, credentialID, attestation in
            self?.extensionContext.completeRegistrationRequest(using: ASPasskeyRegistrationCredential(
                relyingParty: relyingParty, clientDataHash: clientDataHash, credentialID: credentialID,
                attestationObject: attestation), completionHandler: nil)
        }
        model.finishAssertion = { [weak self] userHandle, relyingParty, signature, clientDataHash, authData, credentialID in
            self?.extensionContext.completeAssertionRequest(using: ASPasskeyAssertionCredential(
                userHandle: userHandle, relyingParty: relyingParty, signature: signature, clientDataHash: clientDataHash,
                authenticatorData: authData, credentialID: credentialID), completionHandler: nil)
        }
        model.cancel = { [weak self] in
            self?.extensionContext.cancelRequest(withError: NSError(
                domain: ASExtensionErrorDomain, code: ASExtensionError.userCanceled.rawValue))
        }
        let host = NSHostingView(rootView: AutoFillMacView()
            .environment(model)
            .environment(model.session)
            .tint(Color.fpAccentText))
        host.frame = NSRect(x: 0, y: 0, width: 460, height: 520)
        view = host
        preferredContentSize = host.frame.size
    }

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.begin(.passwords, sites: serviceIdentifiers.map(\.identifier))
    }

    @available(macOS 15.0, *)
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        model.begin(.oneTimeCodes, sites: serviceIdentifiers.map(\.identifier))
    }

    @available(macOS 14.0, *)
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier],
                                        requestParameters: ASPasskeyCredentialRequestParameters) {
        model.begin(passkey: .init(kind: .assertion(allowed: requestParameters.allowedCredentials),
                                   relyingPartyID: requestParameters.relyingPartyIdentifier,
                                   clientDataHash: requestParameters.clientDataHash))
    }

    @available(macOS 14.0, *)
    override func prepareInterface(forPasskeyRegistration registrationRequest: any ASCredentialRequest) {
        guard let request = registrationRequest as? ASPasskeyCredentialRequest,
              let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity,
              request.supportedAlgorithms.contains(.ES256) else {
            model.cancel()
            return
        }
        model.begin(passkey: .init(kind: .registration(userName: identity.userName, userHandle: identity.userHandle),
                                   relyingPartyID: identity.relyingPartyIdentifier,
                                   clientDataHash: request.clientDataHash))
    }

    @available(macOS 14.0, *)
    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        if let request = credentialRequest as? ASPasskeyCredentialRequest,
           let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity {
            model.begin(passkey: .init(kind: .assertion(allowed: [identity.credentialID]),
                                       relyingPartyID: identity.relyingPartyIdentifier,
                                       clientDataHash: request.clientDataHash, preselected: identity.credentialID))
            return
        }
        let record = credentialRequest.credentialIdentity.recordIdentifier.flatMap(UUID.init(uuidString:))
        var wantsCode = false
        if #available(macOS 15.0, *) { wantsCode = credentialRequest.type == .oneTimeCode }
        model.begin(wantsCode ? .oneTimeCodes : .passwords,
                    sites: [credentialRequest.credentialIdentity.serviceIdentifier.identifier], preselected: record)
    }

    @available(macOS 14.0, *)
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: NSError(
            domain: ASExtensionErrorDomain, code: ASExtensionError.userInteractionRequired.rawValue))
    }
}
