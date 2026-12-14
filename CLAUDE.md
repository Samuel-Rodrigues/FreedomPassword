# Freedom Password — guia para o Claude

Gerenciador de senhas próprio (Mac + iPhone + extensão do Chrome). O plano completo, com o modelo de
segurança e as etapas, está em [docs/PLANO.md](docs/PLANO.md). Convenções gerais: as mesmas de
`../MacPulse/CLAUDE.md` (Swift 6 estrito, SwiftUI, sem dependências, Swift Testing, interface em pt-BR,
código e comentários em inglês).

## Comandos

```bash
cd FreedomCore && swift test
cd FreedomCore && swift build --build-tests -Xswiftc -warnings-as-errors
```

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

## Regras
- Nunca logar nem imprimir senha, Chave Secreta ou chaves (`SecretKey.description` é redigido).
- Nada de criptografia própria: só CryptoKit, CommonCrypto e Security.
- Ao fim de cada etapa: build sem warnings, testes passando, commit, resumo e esperar o OK.
