import Foundation
import FreedomCore
import os
import WebKit

/// Fills logins and 2FA codes of the vault in a page (docs/DESIGN.md §22.2). The rules of the Chrome extension: only
/// a login of this very site, only after a tap, sensitive items only after Touch ID / Face ID. Only the main frame:
/// a form of someone else inside the page gets nothing.
enum PageLogins {
    /// What the page on screen asks for.
    struct Fields: Equatable {
        var login = false
        var code = false
        var isEmpty: Bool { !login && !code }
    }

    enum Part { case login, code }

    enum Failure: LocalizedError, Equatable {
        case wrongSite, pageChanged, noField, noCode, cancelled

        var errorDescription: String? {
            switch self {
            case .wrongSite: "Esse login não é deste site, então não é preenchido aqui."
            case .pageChanged: "A página mudou. Nada foi preenchido."
            case .noField: "Não achei o campo nesta página. Use Copiar."
            case .noCode: "Esse login não tem código de verificação."
            case .cancelled: nil
            }
        }
    }

    static func logins(for url: URL?, in session: VaultSession) -> [VaultItem] {
        guard session.isUnlocked, let url, url.scheme == "https" else { return [] }
        return DomainMatcher.logins(in: session.items, for: url.absoluteString)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func totp(of item: VaultItem) -> TOTP? {
        guard case .login(let login) = item.content, !login.oneTimePassword.isEmpty else { return nil }
        return try? TOTP(parsing: login.oneTimePassword)
    }

    static func fill(_ part: Part, of itemID: UUID, in page: BrowserPage, session: VaultSession, gate: ConfirmationGate) async throws(Failure) {
        // The site is the one of the document itself: `webView.url` already names the next page while it loads.
        guard let host = await page.documentHost(), let item = login(itemID, in: session) else { throw .pageChanged }
        guard logins(for: URL(string: "https://\(host)/"), in: session).contains(where: { $0.id == itemID }) else { throw .wrongSite }
        let what = part == .login ? "preencher “\(item.title)”" : "preencher o código de “\(item.title)”"
        guard await gate.confirm(for: item, reason: "\(what) em \(host)") else { throw .cancelled }
        // Again after the question: the vault may have locked, or the item changed.
        guard let current = login(itemID, in: session), case .login(let login) = current.content else { throw .pageChanged }
        let result: String?
        switch part {
        case .login:
            result = await page.runFill("login", host: host, values: [login.username, login.password])
        case .code:
            guard let totp = totp(of: current) else { throw .noCode }
            result = await page.runFill("code", host: host, values: [totp.code(at: .now)])
        }
        switch result {
        case "ok": return
        case "nofield": throw .noField
        default: throw .pageChanged
        }
    }

    private static func login(_ id: UUID, in session: VaultSession) -> VaultItem? {
        guard session.isUnlocked, let item = session.item(id: id), item.kind == .login, !item.isInTrash else { return nil }
        return item
    }

    // MARK: - Script

    static let world = WKContentWorld.world(name: "FreedomPassword")
    private static let messageName = "fields"

    static func install(in controller: WKUserContentController, model: BrowserModel) {
        controller.add(Reporter(model: model), contentWorld: world, name: messageName)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
    }

    private final class Reporter: NSObject, WKScriptMessageHandler {
        private weak var model: BrowserModel?
        init(model: BrowserModel) { self.model = model }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let webView = message.webView, let body = message.body as? [String: Bool] else { return }
            model?.page(showing: webView)?.fieldsChanged(Fields(login: body["login"] ?? false, code: body["code"] ?? false))
        }
    }

    /// Field rules shared with `ChromeExtension/content.js`. It runs in a world of its own: the page sees the filled
    /// values, as in any form, but not this code. Secrets only come in as arguments of `fill`.
    private static let script = #"""
        (() => {
          const visible = input => {
            const box = input.getBoundingClientRect(), style = getComputedStyle(input);
            return box.width > 0 && box.height > 0 && style.visibility !== "hidden" && style.display !== "none"
              && !input.disabled && !input.readOnly;
          };
          const isText = input => ["text", "email", "tel", ""].includes(input.type);
          const inputs = scope => [...scope.querySelectorAll("input")];
          const CODE = /one-?time|otp|totp|2fa|mfa|two-?factor|verification|verifica|authenticator|token|c[oó]digo|(^|[^a-z])code/i;
          const NOT_CODE = /zip|postal|cep|promo|coupon|cupom|country|area|ddd|discount|desconto|security-?code|cvv|cvc/i;
          const label = input => [input.name, input.id, input.placeholder, input.getAttribute("aria-label")].join(" ");
          const looksLikeCode = input => {
            if (!["text", "tel", "number", "password", ""].includes(input.type) || !visible(input)) return false;
            if (input.autocomplete === "one-time-code") return true;
            if (input.type === "password" || input.autocomplete.startsWith("cc-")) return false;
            return CODE.test(label(input)) && !NOT_CODE.test(label(input));
          };
          const codeFields = () => inputs(document).filter(looksLikeCode);
          const passwords = () => inputs(document).filter(input => input.type === "password" && visible(input) && !looksLikeCode(input));
          const usernameFor = password => {
            const fields = inputs(password.form ?? document).filter(input => isText(input) && visible(input) && !looksLikeCode(input));
            return fields.find(input => /username|email/.test(input.autocomplete))
              ?? fields.filter(input => input.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING).at(-1) ?? null;
          };
          // Sites that ask for the e-mail first and the password on a later screen.
          const IDENTIFIER = /user|login|e-?mail|phone|account|ident|conta|usu[aá]rio|celular|telefone|cpf/i;
          const LOGIN_PAGE = /log-?in|sign-?in|signin|auth|entrar|acessar|acesso/i;
          const LOGIN_BUTTON = /^\s*(log ?in|sign ?in|entrar|acessar|next|continue|continuar|pr[oó]ximo|avan[cç]ar)\s*$/i;
          const looksLikeIdentifier = input => {
            if (!isText(input) || !visible(input) || looksLikeCode(input)) return false;
            if (/username|email|webauthn/.test(input.autocomplete)) return true;
            if (input.closest('[role="search"]') || /search|busca|^q$/i.test(input.name)) return false;
            return input.type === "email" || IDENTIFIER.test(label(input));
          };
          const hasLoginButton = scope => [...scope.querySelectorAll('button, input[type="submit"], [role="button"]')]
            .some(button => LOGIN_BUTTON.test(button.textContent || button.value || ""));
          const identifiers = () => inputs(document).filter(input => looksLikeIdentifier(input)
            && inputs(input.form ?? document).filter(looksLikeIdentifier).length === 1
            && (input.form ? hasLoginButton(input.form)
                           : LOGIN_PAGE.test(location.pathname + " " + document.title) || hasLoginButton(document)));

          const setValue = (input, value) => {
            input.focus();
            Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
            input.dispatchEvent(new Event("input", { bubbles: true }));
            input.dispatchEvent(new Event("change", { bubbles: true }));
            // iPhone: no keyboard over a form that is already filled. On the Mac Return can send it.
            if (navigator.maxTouchPoints > 0) input.blur();
          };
          const fillLogin = (username, password) => {
            const all = passwords(), near = document.activeElement;
            const target = all.includes(near) ? near : all.find(field => near?.form && field.form === near.form) ?? all[0];
            if (!target) {
              const user = identifiers()[0];
              if (!user || !username) return "nofield";
              setValue(user, username);
              return "ok";
            }
            const user = usernameFor(target);
            if (user && username) setValue(user, username);
            if (password) setValue(target, password);
            return "ok";
          };
          const fillCode = code => {
            const fields = codeFields();
            const first = fields.includes(document.activeElement) ? document.activeElement : fields[0];
            if (!first) return "nofield";
            // One box per digit.
            if (first.maxLength === 1) {
              const boxes = inputs(first.form ?? document).filter(input => input.maxLength === 1 && visible(input));
              if (boxes.length < code.length) return "nofield";
              [...code].forEach((digit, index) => setValue(boxes[index], digit));
            } else {
              setValue(first, code);
            }
            return "ok";
          };
          globalThis.freedomPassword = {
            fill(what, host, values) {
              // The document is checked in the same step that writes: it cannot be swapped in between.
              if (location.protocol !== "https:" || location.hostname !== host) return "changed";
              return what === "code" ? fillCode(values[0]) : fillLogin(values[0], values[1]);
            }
          };

          let last = "";
          const report = () => {
            const fields = { login: passwords().length > 0 || identifiers().length > 0, code: codeFields().length > 0 };
            const text = JSON.stringify(fields);
            if (text === last) return;
            last = text;
            webkit.messageHandlers.fields.postMessage(fields);
          };
          let timer = 0;
          const schedule = () => { timer ||= setTimeout(() => { timer = 0; report(); }, 250); };
          new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, attributes: true,
            attributeFilter: ["type", "style", "class", "hidden", "disabled"] });
          addEventListener("load", schedule);
          addEventListener("pageshow", event => { if (event.persisted) { last = ""; schedule(); } }); // back from the page cache
          report();
        })();
        """#
}

extension BrowserPage {
    /// Host of the document in the main frame, as the document itself knows it. Nil if it is not an https page.
    func documentHost() async -> String? {
        let value = try? await webView.callAsyncJavaScript(
            "return location.protocol === 'https:' ? location.hostname : ''", contentWorld: PageLogins.world)
        guard let host = value as? String, !host.isEmpty else { return nil }
        return host
    }

    func runFill(_ what: String, host: String, values: [String]) async -> String? {
        do {
            return try await webView.callAsyncJavaScript(
                "return globalThis.freedomPassword ? freedomPassword.fill(what, host, values) : 'changed'",
                arguments: ["what": what, "host": host, "values": values], contentWorld: PageLogins.world) as? String
        } catch {
            Log.app.error("Fill script failed") // no details: they could carry page content
            return nil
        }
    }
}
