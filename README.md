[🇧🇷 Leia em português](README.pt-BR.md)

# Freedom Password

**A password manager for the Mac that keeps your data with you.** Your vault is encrypted on your Mac and synced through **your own** private iCloud database. There is no account to create and no server of ours in the middle.

<p align="center"><img src="docs/imagens/freedom-password.png" width="720" alt="Freedom Password: sidebar with vault, types and Watchtower; item list; login detail with a 2FA code"></p>

A native app written in Swift and SwiftUI, using only Apple's cryptography (CryptoKit, CommonCrypto, Security) and no third-party dependencies.

> **The app is currently in Portuguese (pt-BR) only.** Version 0.13: the Mac app works day to day, with AutoFill, passkeys, documents, photo and video albums, attachments, import from 1Password and a Chrome extension. The iPhone app is in testing (build it from source for now).

## Download

1. Download **FreedomPassword.zip** from the [latest release](../../releases/latest).
2. Unzip it and drag **Freedom Password** into your **Applications** folder.
3. Open it. The app is signed and notarized by Apple, so it opens without a security warning.

Requires **macOS 14 (Sonoma) or later**. Sync uses the iCloud account signed in on your Mac.

## Highlights

- **Two secrets:** your master password and a 128-bit **Secret Key** generated on your Mac. Both are needed to open the vault; neither ever leaves your devices. A printable **Emergency Kit** (PDF) keeps the Secret Key safe.
- Logins, secure notes and cards, with search, favorites and password history.
- **Touch ID** unlock, backed by the Secure Enclave.
- **Password generator**: random passwords or Portuguese passphrases.
- **2FA codes (TOTP)**: paste the key or read the QR code from an image; the code refreshes with a countdown.
- **Watchtower**: weak, reused and breached passwords. The breach check is opt-in and uses Have I Been Pwned's k-anonymity (only the first 5 characters of each password's SHA-1 leave your Mac).
- **iCloud sync** in your private database, item by item; conflicts keep both passwords.
- Copied passwords are hidden from clipboard history apps and cleared after 60 seconds.
- **Sensitive items**: showing, copying or editing their secrets asks for Touch ID (or the Mac password) first.
- Windows are hidden from screenshots and screen sharing (can be turned off).
- **Emergency Kit test**: check that the Secret Key on paper and your master password open the vault, without changing anything.
- iCloud changes are checked: a vault header not signed with your vault key, an item that does not open with it, or an older version of an item sent again are all refused.
- Auto-lock after inactivity, when the screen locks and when the Mac sleeps. Rotating local backups.
- **AutoFill** in Safari and apps: pick the site's login and fill it with Touch ID; also fills 2FA codes (macOS 15+). Turn it on in System Settings › General › AutoFill & Passwords.
- **Trash**: deleted items, attachments, passkeys, photos and videos stay 60 days and can be restored to where they were; closed browser tabs are listed for 60 days too. Deletions coming from iCloud also go to the trash.
- **Vault backup** (File › Backup do cofre…): export an encrypted copy to keep outside iCloud and restore missing items from it.
- **Attachments**: photos, PDFs and files up to 50 MB in any item, encrypted and synced through iCloud (each device downloads only what it opens); scan documents on iPhone.
- **Documents** (Documentos): driver's license, ID, passport and more, with expiry warnings and attached photos or PDFs.
- **Albums** (Mídias): encrypted photo and video albums with a gallery by month and a full-screen viewer; sensitive albums stay hidden until Touch ID or Face ID.
- **Cofres (vault groups)**: sort items into groups (Personal, Work, Family…) with a name, color and symbol, and view one at a time or all together. Everything stays in the same encrypted iCloud vault.
- **Passkeys**: create and use passkeys through AutoFill on Mac and iPhone; they live inside the login, encrypted, and sync through iCloud.
- **Browser** (Navegador): open sites inside the app, with tabs and favorites encrypted and synced through iCloud, tracker blocking, and passwords and 2FA codes filled only on the right site.
- **Chrome extension** (also Brave, Edge, Arc): fills logins from the toolbar or a shield in login fields, shows 2FA codes, generates passwords and offers to save new logins. The vault stays in the Mac app. See `ChromeExtension/README.md`.
- **Import from 1Password** (File › Importar do 1Password…): reads the `.1pux` export with logins, 2FA, history, cards, notes and every other item type, shows a summary before writing and skips what is already in the vault.

## How your data is protected

- The master password goes through **PBKDF2-HMAC-SHA256 (650,000 iterations)** and is combined with the Secret Key via **HKDF-SHA256** into the unlock key. This follows the public design of 1Password's two-secret key derivation; no code was copied.
- A random **AES-256** vault key, wrapped by the unlock key, encrypts every item with **AES-GCM**. Titles, usernames and URLs are encrypted too; only IDs, versions and dates are in clear text.
- iCloud only ever receives already-encrypted items and the vault header (salt, iterations and the wrapped key). The Secret Key is kept in your Mac's Keychain and in your Emergency Kit, **never in iCloud**.
- **There is no recovery.** Without the master password *and* the Secret Key nobody can open the vault, including the author. Keep your Emergency Kit somewhere safe.
- This is a personal project and has **not been audited** by a third party. Read the code, and judge for yourself before trusting it with everything.

## Quick start

| To… | Do this |
| --- | --- |
| Create the vault | Open the app and follow the three steps (password, Secret Key, Emergency Kit) |
| Add an item | ⌘N or the **+** in the toolbar |
| Copy password / username / 2FA code | ⇧⌘C / ⌘B / ⌥⌘C |
| Generate a password | **Gerar** in the editor, or **Cofre › Gerador de senhas…** (⇧⌘G) |
| Lock | ⌘L |
| Use another Mac | Install the app there with the same iCloud account: it finds the vault and asks for the Secret Key and master password |

## Privacy

Freedom Password collects nothing: no analytics, no ads, no servers of its own. The only network requests are to your own iCloud (when sync is on) and, if you ask for it, the breach check described above, plus the sites you open yourself in the browser.

## Building from source

Requires **Xcode 26 or later**.

Sync uses the iCloud container `iCloud.com.samuelrodrigues.FreedomPassword`, which belongs to the author's developer team. To build your own copy, pick your team in Xcode and replace the bundle ID and container (in `Config/FreedomPassword.entitlements` and `CloudRecords.containerIdentifier`) with your own. Debug builds can run without sync and without touching a real vault: `-debugVaultDirectory <folder>`.

```bash
cd FreedomCore && swift test
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -destination 'platform=macOS,arch=arm64' -allowProvisioningUpdates test
```

The plan, design system and security model (in Portuguese) are in [`docs/`](docs).

## License

[MIT](LICENSE)
