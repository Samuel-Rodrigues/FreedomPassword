# Freedom Password — guia para o Claude

Gerenciador de senhas próprio (Mac + iPhone + extensão do Chrome). O plano completo, com o modelo de
segurança e as etapas, está em [docs/PLANO.md](docs/PLANO.md). Convenções gerais: as mesmas de
`../MacPulse/CLAUDE.md` (Swift 6 estrito, SwiftUI, sem dependências, Swift Testing, interface em pt-BR,
código e comentários em inglês).

## Comandos

```bash
cd FreedomCore && swift test
cd FreedomCore && swift build --build-tests -Xswiftc -warnings-as-errors
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath build -allowProvisioningUpdates SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -destination 'platform=macOS,arch=arm64' -derivedDataPath build -allowProvisioningUpdates test
TEST_RUNNER_FP_CLOUD_TESTS=1 xcodebuild … test        # inclui o teste de integração com o iCloud real (desenvolvimento)
"build/Build/Products/Debug/Freedom Password.app/Contents/MacOS/Freedom Password" --cloud-check
xcrun xcresulttool get test-results tests --path "$(ls -td build/Logs/Test/*.xcresult | head -1)"
open -n "build/Build/Products/Debug/Freedom Password.app" --args -debugVaultDirectory /caminho/de/teste
scripts/instalar.sh --abrir
```

- `-debugVaultDirectory` (só Debug) usa outra pasta de cofre, para testar sem tocar no cofre real. A Chave Secreta do
  cofre de teste vai para o Keychain: apague depois com
  `security delete-generic-password -s com.samuelrodrigues.FreedomPassword.secret-key -a <vaultID>`.
- O aviso `appintentsmetadataprocessor ... no AppIntents.framework dependency` é da ferramenta, não do código.
- O `xcodebuild test` não imprime a mensagem das falhas do Swift Testing; leia com o `xcresulttool` acima.

## FreedomCore (etapa 1)
- `SecretKey`: 128 bits, texto `F1-XXXXXXX-XXXXXXX-XXXXXXX-XXXXXXX` (base32 Crockford, 26 caracteres de chave + 2 de checksum).
- `KeyDerivation.unlockKey`: PBKDF2-HMAC-SHA256 (650.000 iterações, CommonCrypto) sobre a senha em NFKD,
  combinado via HKDF-SHA256 com a Chave Secreta e o ID do cofre. Decisão de 13/12/2026: PBKDF2, sem Argon2id.
- `UnlockedVault`: chave do cofre AES-256 aleatória, embrulhada com AES-GCM pela chave de desbloqueio.
  `rewrapped` troca senha e/ou Chave Secreta sem recriptografar itens. Itens são selados com AES-GCM e AAD
  = ID do cofre + ID do item (registros não podem ser trocados entre si nem entre cofres).
- `VaultFile`: JSON (`cofre.fpvault`) com `format`, `header` (sem segredos) e `items`; em claro só `id`,
  `version`, `modifiedAt` de cada item.
- Nos testes use poucas iterações (`Fixture.iterations`); um teste cobre o padrão de 650.000.

## App do Mac (etapa 2)
- `FreedomPassword.xcodeproj` (escrito à mão, pastas sincronizadas, mesmo modelo do MacPulse) usa o pacote local
  `FreedomCore`. Mude o `project.pbxproj` só com edições pontuais. Produto "Freedom Password.app", módulo `FreedomPassword`.
- Assinatura: **Apple Development, time UD9LSJAYDC, automática** (igual ao Bilhetes), não "Sign to Run Locally".
  Motivo (14/12/2026): com assinatura ad-hoc cada build vira um "app novo" para o Keychain e o macOS pede a senha
  do Mac para liberar a Chave Secreta. Testes continuam ad-hoc. Sem App Sandbox e sem Hardened Runtime.
- `main.swift`: hospedando testes, o app não abre janela nem lê o cofre/Keychain.
- `VaultSession` (@Observable, main actor): fases `loading → needsSetup → locked ⇄ unlocked`; derivação de chave em
  `Task.detached`. Bloquear descarta chave do cofre, chave de desbloqueio e itens decifrados. Nada do cofre é
  desenhado bloqueado (o `RootView` troca o conteúdo da única janela).
- Chave Secreta: Keychain de login (`KeychainSecretKeyStore`, serviço `…FreedomPassword.secret-key`, conta = ID do
  cofre). Se faltar (outro Mac, backup), a tela de desbloqueio pede a do Kit e a guarda.
- Touch ID: chave P-256 no Secure Enclave com `biometryCurrentSet`; a chave de desbloqueio é selada com HPKE
  (CryptoKit) para ela e gravada em `touchid.json`. Trocar a senha mestra re-sela; se a chave não abrir mais o cofre
  ou as digitais mudarem, o Touch ID é desligado. O Keychain "data protection" não funciona com assinatura sem perfil.
- Arquivos: `~/Library/Application Support/Freedom Password/` (`cofre.fpvault` 0600, pasta 0700, `Backups/`).
  Backup do arquivo anterior antes de gravar, no máximo um a cada 10 min, guardando os N mais novos (padrão 10).
- Área de transferência: segredos com `org.nspasteboard.ConcealedType` e limpos após o tempo dos Ajustes, só se
  ninguém tiver copiado outra coisa; ao encerrar, limpa se ainda for nosso. Usuário e site não são limpos.
- Bloqueio automático: inatividade do sistema (`CGEventSource`), `com.apple.screenIsLocked`, `willSleepNotification`.
- Busca: título, usuário, sites e nome no cartão; senhas, números de cartão e texto de notas não entram na busca.
- Kit de Emergência: PDF A4 gerado em memória (`ImageRenderer`), só vai para o disco onde o usuário salvar.

## Etapa 3 — gerador, 2FA, Vigilância, histórico
- FreedomCore: `PasswordGenerator`/`PasswordRecipe` (aleatória e frase-senha, escolha sem viés), `Wordlist.portuguese`
  (~2.100 palavras próprias, sem acento, em `WordlistPortuguese.swift`), `TOTP` (RFC 6238/4226, base32 e
  `otpauth://`), `PasswordStrength` (movido do app; textos pt-BR ficam no app), `Watchtower` (fracas/repetidas) e
  `PwnedPasswords` (k-anonimato).
- `LoginItem` ganhou `oneTimePassword` e `passwordHistory` com `decodeIfPresent`: cofres antigos continuam abrindo.
  Campo novo em item = sempre opcional na decodificação, com teste.
- Histórico: `VaultSession.save` aplica `recordingPasswordChange` (até 20 senhas).
- Vazadas: só com o botão "Verificar agora"; `PwnedPasswordsClient` manda o prefixo de 5 caracteres com
  `Add-Padding: true`; resultado só em memória (`VaultSession.breaches`), limpo ao bloquear e ao trocar a senha do item.
- QR code de 2FA: `QRCodeReader` (Core Image), de arquivo ou arrastando a imagem para o editor.
- Lição (14/12/2026): `.fixedSize(horizontal: false, vertical: true)` em texto dentro de uma coluna do
  `NavigationSplitView` explode a altura mínima (o texto é medido com largura mínima) e a janela inteira fica
  deslocada. Cabeçalhos de coluna vão em `.safeAreaInset(edge: .top)` e sem `fixedSize`.

## Etapa 4 — iCloud (CloudKit)
- Container `iCloud.com.samuelrodrigues.FreedomPassword`, banco privado, **uma zona por cofre** (`Cofre-<UUID>`).
  Registros: `VaultHeader` (nome `header`: `vaultID`, `header` = JSON do cabeçalho, `changedAt`) e `VaultItem` (nome =
  UUID do item: `vaultID`, `version`, `modifiedAt`, `ciphertext`). Nada em claro além disso; Chave Secreta nunca sobe.
- `Sync/CloudSync` (`CKSyncEngine`, só com o cofre desbloqueado; mudanças feitas offline ficam no estado do motor),
  `CloudRecords`, `SyncStateFile` (`sync-development.json`/`sync-production.json` ao lado do cofre: estado do motor,
  change tags e o nosso token da zona), `SyncMerge` (vence o `modifiedAt` mais novo, empate = servidor; a senha do
  perdedor vai para o histórico do vencedor), `CloudVaultLocator` (assistente num Mac novo), `CloudCheck`.
- **Lições (14/12/2026, teste de integração):** (1) em `serverRecordChanged` o motor já tirou o save da fila: trate
  sempre como conflito com edição local (`resolveConflict`), senão a edição local é sobrescrita; (2) depois da primeira
  passada, `CKSyncEngine.fetchChanges()` volta em ~1 ms sem ir à rede se não chegou push (e push não chega entre
  sessões no mesmo Mac): o "Sincronizar agora" também lê a zona direto (`fetchZoneDirectly`, token próprio); (3) uma
  passada por vez (`syncNow` encadeia).
- Teste de integração (`CloudIntegrationTests`, só com `FP_CLOUD_TESTS=1`): dois "Macs" numa zona `Teste-<id>-…`, apaga
  todas as zonas `Teste-` no início e no fim. Debug: `-debugVaultDirectory <pasta>` desliga a sincronização, a menos que
  venha `-debugSyncZone <nome>` (zona `Teste-<nome>-Cofre-…`).
- Instalação: `scripts/instalar.sh` arquiva e exporta com **Developer ID** (`Config/ExportOptions-DeveloperID.plist`,
  iCloud de **produção**, hardened runtime no Release). Debug e testes usam o ambiente de desenvolvimento. O esquema de
  produção foi publicado em 14/12/2026 pelo CloudKit Console (tipos `VaultHeader` e `VaultItem`, índices padrão, papéis
  padrão) e daqui para frente **só pode ganhar campos** (nunca remover nem mudar o tipo de um campo).
- Assinatura: `CODE_SIGN_ENTITLEMENTS = Config/FreedomPassword.entitlements` (CloudKit + push); todo `xcodebuild`
  precisa de `-allowProvisioningUpdates`. O app instalado e o Debug têm o mesmo bundle ID: o controle de apps (computer
  use) não distingue as duas cópias — para ver a cópia de teste, capture a janela pelo PID (`screencapture -l`).

## Distribuição e GitHub (14/12/2026)
- Repositório público `Samuel-Rodrigues/FreedomPassword` (MIT). `scripts/distribuir.sh [--instalar]` arquiva, exporta
  com `Config/ExportOptions-Notarize.plist` (Developer ID, notarização pela conta do Xcode), espera a Apple, confere o
  `spctl` e gera `dist/FreedomPassword.zip`. `scripts/publicar.sh` (com o `gh` logado, árvore limpa e
  `docs/novidades/<versão>.md`) envia `main`, cria a tag `v<versão>` e a release. **Só publique com o OK do usuário.**
  Versão nova: suba `MARKETING_VERSION` (0.4.0 = etapa 4).
- Imagem do README (`docs/imagens/freedom-password.png`): só Debug, `-debugDemoVault YES -debugSelectItem "Banco
  Exemplo" -hideFromScreenCapture NO` abre um cofre descartável com itens de exemplo (pasta temporária, Chave Secreta só na memória, sem iCloud);
  capture a janela pelo PID com `screencapture -l`. Nunca use o cofre real nem a tela do usuário.

## Revisão de segurança (14/12/2026, 0.4.1)
- Cabeçalho no iCloud assinado: campo `header` = JSON `{header, mac}`, HMAC-SHA256 com chave derivada da chave do cofre
  (`UnlockedVault.headerMAC`/`isAuthentic`). Cabeçalho sem assinatura válida é recusado (`CloudSync.securityWarning`);
  um cabeçalho sem MAC igual ao local (escrito pela 0.4.0) é reenviado assinado.
- Itens do iCloud: só entram se abrirem com a chave do cofre; versão mais antiga que a local (pela data **de dentro** do
  item, autenticada) é recusada e a local é reenviada (proteção contra repetir uma versão antiga).
- Exclusões vindas do iCloud ainda valem na hora (proteção: os backups locais). Ideia futura: "Itens apagados".
- `sync-*.json` com 0600; senha copiada também com `org.nspasteboard.TransientType`.
- `VaultItem.requiresConfirmation` (decodeIfPresent): `ConfirmationGate` pede Touch ID/senha do Mac para mostrar,
  copiar ou editar segredos; 30 s por item; zera ao bloquear. Subtítulo de nota sensível = "Conteúdo oculto".
- `WindowPrivacy`: `sharingType = .none` em todas as janelas (ajuste `hideFromScreenCapture`, ligado por padrão).
  Para a imagem do README, rode o demo com `-hideFromScreenCapture NO`.
- Senha mestra nova precisa de força "Boa". "Testar o Kit de Emergência…" (`VaultSession.verifyRecovery`).
- O binário Release não contém os argumentos de Debug (confira com `grep -a -o debugDemoVault`), nem
  `get-task-allow`; hardened runtime ligado.

## iPhone (etapa 5)
- Alvo `FreedomPasswordiOS` (pasta `FreedomPasswordiOS/`, esquema `FreedomPasswordiOS`, iOS 17+, iPhone, retrato) e o
  código comum em **`Shared/`** (pasta sincronizada nos dois alvos do app: cofre, Chave Secreta, biometria, iCloud,
  modelos, componentes e o PDF do Kit). Só o que é de cada plataforma fica em `FreedomPassword/` (AppKit) ou
  `FreedomPasswordiOS/` (UIKit/SwiftUI do iPhone, `ClipboardManager` com `UIPasteboard` local e com validade).
- iPhone: cofre no **App Group** `group.com.samuelrodrigues.FreedomPassword` (para o AutoFill), gravado com
  `.completeFileProtection`; Chave Secreta no Keychain (data protection) no grupo `…FreedomPassword.shared`, o primeiro de
  `keychain-access-groups` (é o padrão sem `kSecAttrAccessGroup`). Entitlements: `Config/FreedomPasswordiOS.entitlements`
  (Debug: iCloud de desenvolvimento) e `-Release.entitlements` (produção, como o Mac instalado). `CloudEnvironment` no
  iOS: Debug = desenvolvimento, Release = produção.
- Comandos: `xcodebuild … -scheme FreedomPasswordiOS -destination 'generic/platform=iOS Simulator' build` e, para o
  aparelho, `-destination 'generic/platform=iOS' -configuration Release` (perfil criado pelo `-allowProvisioningUpdates`).
  Demo (só Debug): `xcrun simctl launch booted com.samuelrodrigues.FreedomPassword -debugDemoVault YES`.
- Tela coberta fora de primeiro plano e durante gravação/espelhamento (`sceneCaptureState`); bloqueio ao sair do app
  conforme `lockOnLeaveSeconds` (0 = na hora). QR codes: VisionKit `DataScannerViewController` ou foto (`QRCodeReader`).

## AutoFill no iPhone (etapa 5, parte 2)
- Alvo `FreedomPasswordAutoFill` (app extension `com.samuelrodrigues.FreedomPassword.AutoFill`, embutida no app do iPhone;
  pastas `FreedomPasswordAutoFill/` + `Shared/`). Info em `Config/AutoFill-iOS-Info.plist` (senhas e códigos 2FA);
  entitlements `Config/FreedomPasswordAutoFill.entitlements` (AutoFill, App Group, grupo de Keychain compartilhado).
- A extensão abre o cofre do App Group (Face ID ou senha mestra), sugere os logins do site e devolve usuário/senha
  ou o código (iOS 18+). Nunca sincroniza nem grava o cofre. Sem preenchimento sem interação
  (`userInteractionRequired`).
- `DomainMatcher` (FreedomCore): mesmo host ou subdomínio por rótulos inteiros; `www.` ignorado; parecidos
  (`banco.com.golpe.net`, `falsobanco.com`) nunca casam.
- O app mantém as sugestões do teclado (`ASCredentialIdentityStore`, `CredentialIdentities`): só site, usuário e ID do
  item, atualizadas 1 s depois de qualquer mudança com o cofre aberto.
- Para testar no simulador: crie um cofre de teste no app (o demo não fica no App Group), ative em Ajustes › Geral ›
  Preenchimento Automático e Senhas, abra uma página de login no Safari e toque em "Senhas" acima do teclado.
- Ícone do iPhone: `icon-1024.png` quadrado, sem transparência, gerado do ícone do Mac (fundo = coluna do degradê, escudo
  ampliado). O SpringBoard guarda o ícone em cache: para ver um ícone novo, desinstale e instale de novo.
- Build para o aparelho precisa de uma conta Apple logada no Xcode (Ajustes › Contas) para o perfil ganhar o AutoFill.

## AutoFill no Mac (0.5)
- Alvo `FreedomPasswordAutoFillMac` (`com.samuelrodrigues.FreedomPassword.AutoFillMac`, sandbox, embutido no app do Mac;
  pastas `FreedomPasswordAutoFillMac/` + `AutoFillShared/` + `Shared/`). `AutoFillShared/AutoFillModel.swift` serve às
  duas extensões; `CredentialIdentities`/`CredentialIdentitySync` (sugestões) ficam em `Shared/` e rodam nos dois apps.
- Cofre do Mac no App Group **`UD9LSJAYDC.com.samuelrodrigues.FreedomPassword`** (prefixo do time, funciona com Developer
  ID): `~/Library/Group Containers/UD9LSJAYDC.com.samuelrodrigues.FreedomPassword/Freedom Password/`.
  `VaultMigration.copyIfNeeded` copia a pasta antiga (`~/Library/Application Support/Freedom Password/`) uma vez, confere
  o cofre byte a byte e **não apaga a pasta antiga**. Se a cópia falhar, o app continua na pasta antiga.
- Chave Secreta no Mac: Keychain "data protection" no grupo `…FreedomPassword.shared` (a extensão em sandbox lê);
  o item do Keychain de login (0.4) fica e é copiado na primeira leitura. Sem perfil (testes), cai no Keychain de login.
- Builds assinados precisam de conta Apple no Xcode. Para só compilar: `-derivedDataPath build/unsigned
  CODE_SIGNING_ALLOWED=NO` (e `test` do mesmo jeito).

## Importar do 1Password (Mac)
- `FreedomCore/OnePasswordImport`: lê o `export.data` do `.1pux` (JSON). Login (001) e Senha (005) → login com usuário,
  senha, sites, 2FA (`totp`), histórico e campos extras nas notas; Cartão (002) → cartão; Nota (003) → nota; o resto →
  nota segura com todos os campos (banco, passaporte, SSN, API, SSH e cripto com `requiresConfirmation`). Arquivados
  e anexos ficam de fora (só contados). `newItems` pula o que já está no cofre (login: sites + usuário + senha).
- `OnePasswordFile` abre o zip com `/usr/bin/unzip -p … export.data`, direto na memória (nada vai para o disco).
  `VaultSession.addImported` grava tudo de uma vez. Janela `OnePasswordImportView` (Arquivo › Importar do 1Password…).
- Debug: `-debugImportFile <caminho>` abre a janela já com o arquivo (use com `-debugDemoVault YES`).

## Itens apagados e backup (0.6)
- `VaultItem.deletedAt` (decodeIfPresent). `VaultSession.allItems` tem tudo; `items` só os vivos (listas, busca,
  Vigilância, AutoFill). As lixeiras (60 dias, `Trash.retention`) estão na seção "Lixeiras".
- Exclusão vinda do iCloud: item vivo vai para a lixeira e volta ao iCloud como item apagado; item já na lixeira é
  apagado de vez (sem laço). Protege contra quem apague registros pela conta do iCloud.
- Versões antigas (≤ 0.5) ignoram `deletedAt` e mostram itens apagados como vivos: atualize todos os aparelhos juntos.
- Backup = o próprio `cofre.fpvault` (criptografado). `VaultSession.items(inBackup:)` abre com a chave do cofre atual
  (mesmo `vaultID`, mesmo depois de trocar a senha) ou com senha + Chave Secreta de outro cofre; `BackupRestorePlan`
  devolve só os itens que não estão mais no cofre. Janela `BackupView` (Arquivo › Backup do cofre…).

## Extensão do Chrome (etapa 6, 0.7)
- `ChromeExtension/` (Manifest V3, JS puro, sem dependências): `service-worker.js` (único que fala com o app, via
  `chrome.runtime.connectNative`; a URL de todo pedido é a da aba, vinda do Chrome), `popup.*`, `content.js` (escudo
  no campo, lista, preencher, oferta de salvar; tudo num Shadow DOM fechado). ID fixo `fpmfjhhfcnklbpbeepfddgjbgjboknid`
  pela chave pública em `manifest.json`; a chave privada fica em `Config/chrome-extension-key.pem` (fora do git).
- `FreedomPasswordBridge` (alvo tool, embutido em `Contents/MacOS/`, identificador de assinatura
  `com.samuelrodrigues.FreedomPassword.Bridge`): host de native messaging; aceita só a origem da nossa extensão e repassa
  cada mensagem ao app por um socket Unix em `confstr(_CS_DARWIN_USER_TEMP_DIR)/FreedomPassword-chrome.sock` (0600).
  Se o app não está aberto, abre com `open -g -b`.
- App: `FreedomPassword/Bridge/BrowserBridgeServer` (socket; recusa quem não tem a assinatura do helper pelo nosso time,
  via audit token + `SecCodeCheckValidity`), `BrowserRequestHandler` (decide tudo: `DomainMatcher`, Touch ID nos
  sensíveis, preencher só no site do login, salvar/atualizar), `BrowserHostRegistration` (JSON do host para Chrome,
  Chromium, Brave, Edge, Arc). Ajuste "Permitir a extensão do Chrome" (`chromeExtensionEnabled`, desligado por padrão).
- Protocolo em `FreedomCore/BrowserBridge` (`Request`/`Response`, `NativeMessageFrame`).
- Testar sem o Chrome: rode o Debug com `-debugDemoVault YES -chromeExtensionEnabled YES` (argumento, não grava) e
  mande quadros ao helper com a origem da extensão. Depois apague os JSON de `NativeMessagingHosts` que apontam para
  `build/`. Prévia do popup: servir `popup.html` com um `chrome` falso.
- No Chrome: chrome://extensions › Modo do desenvolvedor › Carregar sem compactação › pasta `ChromeExtension`.

## Passkeys (etapa 7, 0.8)
- `FreedomCore/Passkeys`: `PasskeyCredential` (RP ID, usuário, user handle, ID, chave privada P-256 `rawRepresentation`,
  data) dentro de `LoginItem.passkeys` (decodeIfPresent; só é gravado se houver). `PasskeyAuthenticator.register`
  (atestado "none", AAGUID próprio, flags UP|UV|BE|BS|AT, COSE ES256) e `assert` (authData + assinatura DER de
  authData‖clientDataHash, contador 0). `CBOR` mínimo só para isso. Assinatura e chaves só com CryptoKit.
- Extensões (iPhone e Mac): `ProvidesPasskeys`; `prepareInterface(forPasskeyRegistration:)`,
  `prepareCredentialList(for:requestParameters:)` e `prepareInterfaceToProvideCredential` com `ASPasskeyCredentialRequest`.
  Modelo comum em `AutoFillShared/AutoFillModel` (`passkeyRequest`, `register(into:)`, `signIn(with:)`).
- A extensão **não grava o cofre**: a passkey nova vai para `entrada.json` (itens selados com a chave do cofre) ao lado do
  cofre; a extensão já a usa (`includeInbox`) e o app a incorpora (`absorbInbox`, no desbloqueio, ao voltar ao app e a
  cada 20 s no Mac), juntando passkeys a um login editado no meio-tempo. `ItemDraft.item(from:)` preserva as passkeys.
- Teste ponta a ponta sem site de terceiros: página local `http://localhost` com `navigator.credentials.create/get`
  (RP ID `localhost`) no Safari do simulador, verificando a assinatura com `crypto.subtle` na própria página.

## Revisão de segurança (15/12/2026, 0.8.1)
- **Ajudante do Chrome:** além da assinatura do próprio ajudante, o app exige que o processo pai dele seja um navegador
  assinado (Google `EQHXZ8M8AV`, Brave `KL8N8XSYF4`, Microsoft `UBF8T346G9`, The Browser Company `S6N382Y83G`;
  `BrowserBridge.browserRequirement`). Antes, qualquer programa do usuário podia rodar o ajudante e pedir senhas com o
  cofre aberto (confirmado em teste). Chromium sem assinatura deixou de ser registrado. Debug: `-debugBridgeAnyParent YES`.
- **Preencher no Chrome:** a credencial só vai para a aba se ela ainda está no mesmo site (service worker e content
  script conferem o host); páginas recebem só os logins do próprio site (sem a lista "Todos os logins"); a senha do
  gerador é copiada pelo app (oculta e limpa depois), não pela área de transferência do Chrome.
- **Lição (16/12/2026, 0.10.1 da extensão):** sem a permissão "tabs", `chrome.tabs.get(id).url` vem vazio (a não ser
  com `activeTab`, que só o clique no botão da barra concede). A conferência "a aba ainda está no mesmo site" feita assim
  recusava todo preenchimento pelo escudo ("A página mudou"). Pedidos do content script usam `sender.url`; a resposta
  volta ao mesmo documento, e o content script confere o host antes de preencher. Teste sem o Chrome: um `chrome` falso
  sem `url` em `tabs.get`.
- **Sites:** `DomainMatcher.sharedParents` (sufixos públicos como `com.br` e hospedagens como `github.io`,
  `vercel.app`): ali só vale o domínio exato, nunca subdomínios.
- **iCloud:** antes de uma exclusão definitiva vinda do iCloud, `backUpBeforeRemoteDeletion` guarda
  `Backups/antes-de-apagar-<data>.fpvault` (no máximo um a cada 10 min, mantido por 60 dias, fora da contagem dos
  backups normais). Quem tiver a conta do iCloud pode apagar duas vezes, mas o item continua nessa cópia.
- **Limites conhecidos (documentados, sem correção simples):** a chave pública da extensão está no `manifest.json`;
  uma extensão "sem compactação" instalada por um programa malicioso no perfil do Chrome poderia usar o mesmo ID.
  Programa malicioso rodando como o usuário já é o pior caso de qualquer gerenciador. iOS 18 `excludedCredentials`
  ainda não é usado (pode criar uma segunda passkey para a mesma conta).
- Espelhamento do iPhone no Mac não aciona `sceneCaptureState`: o rodapé do ajuste avisa.

## Anexos (0.9)
- `FreedomCore/Attachments`: `AttachmentRef` (nome, UTI, tamanho, data) em `VaultItem.attachments` (decodeIfPresent;
  só gravado se houver); `UnlockedVault.sealAttachment/openAttachment` (AES-GCM, AAD = "FreedomPassword/v1/attachment"
  + ID do cofre + ID do anexo); limite 50 MB (`attachmentTooLarge`).
- Arquivo cifrado em `Anexos/<id>.fpanexo` ao lado do cofre (0600; iOS com file protection). `VaultSession`:
  `addAttachment`, `attachmentData` (lê daqui ou baixa pelo `attachmentFetcher`), `trashAttachment`,
  `removeOrphanAttachments`; exclusão definitiva apaga os arquivos, exclusão vinda do iCloud os põe em
  `Anexos/Apagados` por 60 dias. `addRestored` restaura itens de backup com os arquivos (re-cifra se for outro cofre).
- iCloud: zona própria `Anexos-<ID do cofre>` (fora do `CKSyncEngine`; `nextFetchChangesOptions` limita o motor à zona
  do cofre), registro `VaultAttachment` (`vaultID`, `file` = CKAsset do arquivo já cifrado). `AttachmentCloud` envia e
  apaga (pendências em `anexos-<ambiente>.json`) e baixa só o arquivo aberto. **Esquema de produção:** publicar o tipo
  `VaultAttachment` (campos `vaultID` String, `file` Asset) pelo CloudKit Console antes de instalar/publicar a 0.9.
- Mac: `AttachmentsSection` no detalhe (lista, arrastar ou "Adicionar arquivo…", visualizar em memória com NSImage/
  PDFKit, "Salvar cópia…", apagar). iPhone: `AttachmentsSection` (escanear com `VNDocumentCameraViewController` → PDF,
  PhotosPicker, Arquivos; tela cheia com pinça; `ShareLink`). Itens sensíveis passam pelo `ConfirmationGate`.
- Backup exportado: `.fpbackup` (zip via `ditto` com `cofre.fpvault` + `Anexos/`, tudo cifrado; `BackupArchive`).
  Importar do 1Password traz os arquivos de `files/<documentId>__<nome>` (`OnePasswordFile.fileEntries/fileData`).
- Demo (Debug): o item "Documentos" ganha dois anexos de exemplo.

## Cópia de teste x app instalado (15/12/2026)
- Incidente: o JSON do native messaging apontava para `build/…/Debug` (o Debug se registrava ao abrir, porque o ajuste
  `chromeExtensionEnabled` é do bundle ID). O Chrome abria a cópia Debug, que usava o **cofre real** e o iCloud de
  **desenvolvimento**: a importação do 1Password não chegou ao iPhone. Correções: Debug sem argumentos usa
  `~/Library/Application Support/Freedom Password (Debug)/`; Debug só mexe no registro dos navegadores com
  `-debugRegisterBrowserHost YES`; `CloudSync.start` enfileira itens sem `systemFields` (nunca confirmados pelo iCloud
  daquele ambiente).
- Depois de compilar, tire as cópias de `build/` do Launch Services (`lsregister -u <app>`), senão o Spotlight e o
  `open -b` podem abrir a cópia de teste. Um `default.profraw` dentro do `.app` impede a assinatura: apague.

## Cofres (0.10)
- Um "Cofre" é um grupo dentro do único cofre do iCloud: um `VaultItem` com conteúdo `.vaultGroup(VaultGroup)` (nome,
  `color` e `symbol` por chave, `order`), selado e sincronizado como qualquer item (sem esquema novo no CloudKit). O item
  aponta para ele com `VaultItem.groupID` (decodeIfPresent; nil = "Sem cofre"; grupo apagado/inexistente = sem cofre).
  `ItemKind.itemKinds` são os tipos de verdade: use-o em menus, nunca `ItemKind.allCases`.
- `VaultSession`: `items` (todos os cofres, sem grupos: Vigilância, AutoFill, Chrome), `scopedItems` (o escopo escolhido:
  listas, contagens, busca), `groups`, `scope`/`effectiveScope` (`VaultScope`, guardado em `SettingsKey.vaultScope`),
  `createGroup`/`updateGroup`/`reorderGroups`/`moveItems`/`deleteGroup` (o grupo vai para a lixeira) e `organize(byGroupName:)` (importação do 1Password). `saveAll` grava muitos
  itens com uma escrita só (atribui `allItems` uma vez: cada mudança refaz a Vigilância).
- Paleta e ícones dos cofres: `Shared/Models/VaultGroups.swift` (`GroupColor`, `GroupSymbol`, `ScopePresentation`,
  `GroupBadge`, `GroupPicker`). Mac: `FreedomPassword/Views/Main/GroupViews.swift` (seletor no topo da sidebar, editor,
  gerenciar, apagar, seleção múltipla). iPhone: `FreedomPasswordiOS/Views/Vault/GroupViews.swift`; o menu fica no título
  **inline** (`toolbarTitleMenu` não abre em título grande).
- Versões antigas recusam o registro do grupo (tipo desconhecido) e o descartam: `SyncStateFile.fullFetchLevel` faz a 0.10
  reler a zona inteira uma vez, para trazer os grupos que uma 0.9 do mesmo aparelho pulou.
- Demo: `-debugDemoVault YES` cria "Pessoal" e "Trabalho"; `-debugScope Trabalho` abre com esse cofre escolhido.

## Vídeos nas Mídias (0.13)
- `Shared/Services/MediaVideo.swift`: `preview` (capa, data, duração), `reduce` (`AVAssetExportSession`, do melhor preset para o
  pior até caber), `MemoryVideo` (`AVAssetResourceLoader` servindo os bytes decifrados da memória; mantenha-o vivo enquanto o
  player existir) e `MediaTemporary` (cópias de trabalho só ao adicionar; `remove` só apaga dentro da própria pasta).
- `AttachmentRef.duration`; `isVideo`/`durationText` em `MediaLibrary.swift`. `MediaVideoPlayer` usa `AVPlayerView` /
  `AVPlayerViewController` sem PiP nem "Reproduzindo"; assistir chama `keepMediaOpen`.
- Demo: "Viagem Nordeste" tem um vídeo gerado; `-debugMediaSheet video` abre nele.

## Mídias (0.11: fotos)
- Álbum = `VaultItem` com conteúdo `.mediaAlbum(MediaAlbum)` (título, notas); as fotos são os anexos do item. Sem esquema
  novo no CloudKit. Versões antigas descartam o registro: `fullFetchLevel` 2 relê a zona uma vez.
- `AttachmentRef.thumbnailID`: miniatura JPEG (480 px) cifrada como um arquivo próprio em `Anexos/` e na zona de anexos;
  `capturedAt`: data EXIF. **Use sempre `AttachmentRef.fileIDs`** (original + miniatura) ao apagar, enviar, restaurar ou
  procurar órfãos. `VaultSession.thumbnail(for:)` nunca baixa o original; cache só em memória, limpo ao bloquear.
- `MediaImage` (ImageIO) faz miniatura e decodificação; `MediaLibrary` agrupa por mês e tira os álbuns sensíveis.
  `SyncMerge` junta as fotos dos dois lados num conflito de álbum (pode trazer de volta uma foto apagada, nunca perder).
- Telas: `Shared/Views/MediaComponents.swift`, Mac `Views/Main/MediaViews.swift`, iPhone `Views/Vault/MediaView.swift`.
  Na Galeria do Mac o `MainView` troca para duas colunas e nada fica selecionado.
- **Trava:** `VaultSession.mediaIsOpen` (`openMedia(password:)`, `closeMedia`, 5 min sem uso). A recusa fica em
  `attachmentData`/`thumbnail` (`isClosedMedia`), não só nas telas; `MediaLockView` pede a senha mestra. Demo:
  `-debugOpenMedia YES` ou `-debugDemoPassword <senha>`.
- Backup: `downloadMissingAttachments` traz do iCloud o que falta antes de exportar; `BackupArchive` copia arquivos, não dados.
- Demo: `-debugDemoVault YES -debugShowMedia YES -mediaMode albums|gallery`, `-debugMediaSheet viewer|<pasta>` (Debug).
- Build do simulador precisa de assinatura local: com `CODE_SIGNING_ALLOWED=NO` o app do iPhone fecha ao abrir.

## Documentos (0.12)
- `FreedomCore/Documents`: `DocumentItem` (conteúdo `.document`), `DocumentType` (gravado como texto: tipo desconhecido é
  preservado) e `CalendarDay` (dia sem hora nem fuso). `fullFetchLevel` 3 relê a zona uma vez.
- `Shared/Models/DocumentPresentation.swift` (nomes pt-BR, `DocumentValidity`) e `Shared/Views/DocumentViews.swift`
  (`DocumentFields` serve aos dois editores, `ValidityBanner`). Fotos e arquivos = anexos comuns do item.
- **Lição (20/12/2026):** `photosPicker`, `fileImporter`, `sheet` etc. nunca num `Section` de `List`: o SwiftUI os repete em
  cada linha e nada abre. No `AttachmentsSection` do iPhone eles ficam no cabeçalho da seção.
- `ItemDraft(kind: .document)` já começa com `requiresConfirmation`. Demo: `-debugShowDocuments YES`, `-debugNewDocument YES`.

## Navegador (0.14)
- Etapas em `docs/PLANO.md`, telas em DESIGN §22. Código em **`BrowserShared/`** (pasta só dos dois apps, fora das extensões).
- **Modelo:** `FreedomCore/Browser.swift`. Abas e favoritos são **um item só** do cofre (`ItemKind.browser`), com ID derivado
  do cofre; `BrowserState.merged` junta entrada por entrada e as removidas viram marcas por 60 dias. O item é interno
  (`isInternal`): fora de listas, busca, lixeira, AutoFill e restauração. Gravar abas **não cria backup** (empurraria os úteis).
- `BrowserModel` (abas, gravação agrupada, `flush` ao bloquear ou sair da tela) e `BrowserPage` (uma `WKWebView` por aba; o nome
  `WebPage` é do WebKit). Trancado: nada na tela; as páginas esperam 10 min na memória. Aba de outro aparelho só carrega ao
  ser escolhida.
- **Nada do navegador em `UserDefaults` ou log** (só o buscador escolhido): endereço é dado do cofre. Não baixamos favicon.
- Proteções: http vira https (sem opção de abrir sem criptografia), `TrackerList` em `WKContentRuleList`, câmera/microfone
  negados, download e outro app só com um sim, quarentena nos arquivos do Mac. O número de rastreadores é um mínimo: o WebKit
  não avisa o que bloqueou, um script isolado conta o que falhou.
- **Sync das abas:** vai como qualquer item (`CloudSync`). `keepUnsent` guarda no `SyncStateFile` o que falta enviar ao bloquear ou
  sair (o motor avisa o estado tarde demais e a mudança se perdia); no iPhone, `sendBeforeSuspension` pede tempo ao sistema
  para enviar; com o navegador na tela, `refresh` busca a cada 60 s (push nem sempre chega). Teste real: `tabsThroughICloud`.
- **Preencher** (`PageLogins`, tela em `SiteLoginsView`): script num `WKContentWorld` próprio, só no quadro principal. O site é o
  do **documento** (`location.hostname`), nunca `webView.url`, que já traz o próximo endereço durante o carregamento; é
  conferido antes do Touch ID e de novo no mesmo passo que escreve. Segredos entram só como argumentos, nunca no texto do
  script nem em log. Regras de campo iguais às de `ChromeExtension/content.js`: mudou lá, mude aqui.
- Todo diálogo de página precisa ser respondido (`BrowserPage.tearDown` responde os pendentes): o WebKit derruba o app se não.
- **Trava** (DESIGN §22.4): `BrowserModel.isOpen` (`unlock(password:)`, `lock`, 5 min sem uso por `UseReporter`). A recusa fica em
  `select`/`open`/`openTab`, não só na tela; `BrowserGate` tira o `BrowserView` inteiro. Demo: `-debugOpenBrowser YES` abre sem senha.
- Demo: `-debugDemoVault YES -debugShowBrowser YES -debugBrowserURL "site|site"`. O WebKit não desenha janela coberta: traga-a
  para a frente antes da captura.

## Continuar de onde parou (0.16, DESIGN §20.5 e §22.5)
- `FreedomCore/ResumeState` selado em `continuar.fpestado` ao lado do cofre (só neste aparelho, fora do iCloud e dos backups). Escrita:
  `VaultSession.updateResume` (no máximo uma a cada 10 s) e `flushResume` (ao bloquear, sair da tela ou encerrar).
- `BrowserShared/PagePlace`: script em todos os quadros, no `WKContentWorld` isolado; aba privada não o recebe.
- **Lições (24/12/2026):** (1) `WKWebView.interactionState` guarda o corpo dos formulários enviados (senha em claro) e **reenvia o POST**
  ao restaurar: aba com `sentForm` não guarda histórico. (2) O YouTube carrega o vídeo, descarta e carrega de novo no play, e põe
  `&ra=m` no endereço: o ponto é devolvido até o vídeo andar, e a comparação de endereços é `ResumeState.isSamePage`. (3) Nos testes, o
  WebKit só carrega vídeo com a `WKWebView` numa janela.
- Teste com site real: `TEST_RUNNER_FP_WEB_TESTS=1`.

## Menus trancados (0.15)
- DESIGN §23. `FreedomCore/MenuLock` (menus escolhidos + verificador PBKDF2 com sal próprio; nunca a senha) é **um item só** do cofre
  (`ItemKind.menuLock`, ID derivado, `VaultItem.isSingleton` como o `.browser`): fora de listas e restauração; exclusão vinda do
  iCloud o põe de volta. `fullFetchLevel` 5 relê a zona uma vez.
- `VaultSession`: `isHidden(_:)`, `openMenus(password:)` (senha dos menus ou mestra), `hideMenus`, `lockMenus`, `setLockedMenus`. **Ligar
  ou incluir um menu pede a senha mestra**: sem isso, quem achasse o cofre aberto criaria a própria senha e abriria Mídias. Abertos pela
  busca, os menus fecham juntos (5 min sem uso de nenhum, `opensWithMenus`).
- Álbuns escondidos: telas usam `listedItems`/`scopedItems`/`listedKinds`, nunca `items`. `vaultTrash` e `deleteGroup` não tocam no que
  está escondido. A busca não repete o texto digitado na tela (pode ser a senha).
- **Lições (24/12/2026):** (1) no iOS 17 o `TabView` reaproveita as telas pela posição: aba que entra ou sai deixa outra em branco. A
  barra é um `UITabBarController` (`MainTabView`), uma tela fixa por aba. (2) Passe os objetos do app um a um às telas dele:
  `environment(\.self, …)` as deixa fora do VoiceOver no iOS 27. (3) No Mac o `onSubmit(of: .search)` não é chamado (macOS 27): o
  Return do campo vem de um monitor de teclado (`SearchReturnKey`).
- Demo: `-debugLockMenus <senha>` (com `-debugDemoVault YES`; `-debugDemoPassword <senha>` define a mestra). Para testar no Mac sem
  confundir com o app instalado: copie o `.app`, troque o `CFBundleIdentifier`, tire `PlugIns` e assine com `codesign -s -`.

## Lixeiras (0.16, DESIGN §24)
- Três: `VaultSession.vaultTrash`, `mediaTrash` (vazia com Mídias fechadas) e `BrowserModel.closedTabs`/`removedFavorites`. Uma linha é
  um `TrashEntry` (item, anexo ou passkey). `restore(_:)`, `deleteForGood(_:)`, `purgeExpiredTrash` (no desbloqueio, 60 dias).
- Anexo e passkey apagados ficam **dentro do item**: `VaultItem.trashedAttachments`, `LoginItem.trashedPasskeys` (só gravados se
  houver). Para apagar, enviar, copiar ou procurar órfãos use **`storedAttachments`** (vivos + lixeira), nunca `attachments`.
- A limpeza por prazo **mantém o `modifiedAt`**: não pode vencer uma edição feita em outro aparelho. No conflito, vale o lugar
  (vivo ou lixeira) do lado vencedor; o que só o perdedor tem na lixeira é mantido.
- Fechadas = as marcas de `BrowserState` com endereço; `erase` apaga endereço e título e mantém a marca. Tetos em `pruned`
  (300 KB, 2.000 marcas), porque tudo é um registro só do CloudKit.
- `undoOffer` + `.undoToast()`: só para o que o usuário apagou aqui, nunca para exclusão vinda do iCloud.
- Demo: `-debugFillTrash YES` (com `-debugDemoVault YES`) enche as três.

## Regras
- Nunca logar nem imprimir senha, Chave Secreta ou chaves (`SecretKey.description` é redigido).
- Nada de criptografia própria: só CryptoKit, CommonCrypto e Security.
- Ao fim de cada etapa: build sem warnings, testes passando, commit, resumo e esperar o OK.
