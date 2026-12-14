# Freedom Password — guia para o Claude

Gerenciador de senhas próprio (Mac + iPhone + extensão do Chrome). O plano completo, com o modelo de
segurança e as etapas, está em [docs/PLANO.md](docs/PLANO.md). Convenções gerais: as mesmas de
`../MacPulse/CLAUDE.md` (Swift 6 estrito, SwiftUI, sem dependências, Swift Testing, interface em pt-BR,
código e comentários em inglês).

## Comandos

```bash
cd FreedomCore && swift test
cd FreedomCore && swift build --build-tests -Xswiftc -warnings-as-errors
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -configuration Debug -destination 'platform=macOS' -derivedDataPath build -allowProvisioningUpdates SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -destination 'platform=macOS' -derivedDataPath build -allowProvisioningUpdates test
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

## Regras
- Nunca logar nem imprimir senha, Chave Secreta ou chaves (`SecretKey.description` é redigido).
- Nada de criptografia própria: só CryptoKit, CommonCrypto e Security.
- Ao fim de cada etapa: build sem warnings, testes passando, commit, resumo e esperar o OK.
