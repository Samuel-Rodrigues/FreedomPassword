# Freedom Password — Plano

Gerenciador de senhas próprio para **Mac + iPhone + extensão do Chrome**, inspirado no
*modelo de segurança público* do 1Password (white paper), sem copiar código nem fazer
engenharia reversa. Tudo é feito com criptografia padrão da Apple; nada de criptografia inventada.

---

## 1. Visão geral

```
            ┌─────────────── iCloud (cofre criptografado) ───────────────┐
            │                                                             │
   ┌────────▼────────┐                                         ┌──────────▼─────────┐
   │   App do Mac    │◄── Native Messaging ──► Extensão Chrome  │   App do iPhone    │
   │  (+ AutoFill)   │                                          │    (+ AutoFill)    │
   └─────────────────┘                                          └────────────────────┘
            └──────── FreedomCore (Swift Package compartilhado) ────────┘
```

- **FreedomCore**: criptografia, formato do cofre, modelos de item, gerador de senhas, TOTP.
- **App do Mac** (SwiftUI): interface principal, Touch ID, host do Native Messaging.
- **App do iPhone** (SwiftUI): mesma lógica, interface adaptada, Face ID.
- **Extensões de AutoFill** (iOS e macOS): `ASCredentialProviderViewController`, que preenche
  senhas no Safari, em apps e no Chrome do iPhone.
- **Extensão do Chrome** (Manifest V3, TypeScript): detecta formulários e pede a credencial
  ao app do Mac. Ela **nunca** guarda senhas.

## 2. Modelo de segurança

| Peça | Decisão |
|---|---|
| Senha mestra | Nunca salva. Só serve para derivar a chave. |
| Chave Secreta | 128 bits aleatórios, gerada no primeiro uso, guardada só no Keychain dos aparelhos e no Kit de Emergência impresso. Nunca vai para o iCloud. |
| Derivação de chave | `PBKDF2-HMAC-SHA256` (CommonCrypto, 650.000 iterações) sobre a senha mestra, combinado via HKDF com a Chave Secreta → **Chave de Desbloqueio**. É o mesmo esquema do 1Password e não precisa de dependências. *(Alternativa: Argon2id via libsodium, mas isso quebra a regra de "sem dependências". Decidir na etapa 1.)* |
| Chave do cofre | Chave AES-256 aleatória, "embrulhada" pela Chave de Desbloqueio. Trocar a senha mestra só re-embrulha essa chave, sem recriptografar tudo. |
| Itens | Cada item é criptografado individualmente com **AES-256-GCM** (CryptoKit), com nonce aleatório. Os metadados (título, URL) também ficam criptografados. |
| Touch ID / Face ID | Chave de Desbloqueio guardada no Keychain com `kSecAccessControlBiometryCurrentSet`. |
| Memória | Bloqueio automático por inatividade, ao bloquear a tela e ao dormir. As chaves são descartadas ao bloquear. |
| Área de transferência | A senha copiada é limpa após 60 s e marcada como "concealed" para o histórico do sistema. |

**Kit de Emergência:** um PDF com a Chave Secreta (+ espaço para escrever a senha mestra) para imprimir.
Sem a senha mestra **e** a Chave Secreta, o cofre não abre. Não existe recuperação.

## 3. Armazenamento

- **Mac:** `~/Library/Application Support/Freedom Password/cofre.fpvault`, com backups rotativos
  (últimos 10) em `.../Backups/`.
- **iPhone:** contêiner do App Group (compartilhado com a extensão de AutoFill).
- **Formato:** um arquivo/registro por item (`id`, `versão`, `modificadoEm`, `blob criptografado`),
  o que facilita sincronizar e resolver conflitos item a item.
- **Sincronização (etapa 4):** CloudKit, banco **privado** do usuário. Só blobs criptografados sobem.
  Conflito: vence a versão mais nova, e a perdedora vai para o "Histórico" do item.

## 4. Convenções (iguais aos outros apps de Novos Apps)

Swift 6 (strict concurrency), SwiftUI, macOS 14+ / iOS 17+, `.xcodeproj` com pastas sincronizadas,
sem dependências de terceiros, Swift Testing, bundle ID `com.samuelrodrigues.FreedomPassword`,
interface em pt-BR e código/comentários em inglês, `scripts/instalar.sh` → `/Applications`.

**Design / layout — obrigatório:** todo o layout do app do **macOS** e do **iPhone** (telas,
componentes, tipografia, cores, espaçamentos, ícones, estados vazios, modo claro/escuro,
acessibilidade) deve ser feito usando a skill **UI UX Pro Max**. Antes de escrever qualquer tela,
carregar a skill, gerar com ela o design system do app (paleta, tipografia, componentes) e salvar em
`docs/DESIGN.md`. Depois, seguir esse documento nas duas plataformas, respeitando as Human Interface
Guidelines da Apple de cada uma (sidebar + lista + detalhe no Mac; navegação em pilha/abas no iPhone).
Se a skill não estiver instalada na sessão, **parar e avisar** antes de começar a parte visual.

**Exceções necessárias neste app:**
- Extensões de AutoFill e o iCloud **exigem** App Sandbox + App Group + entitlements e uma
  conta paga no **Apple Developer Program (US$ 99/ano)**. Até a etapa 3 dá para fazer tudo sem
  pagar. Da etapa 4 em diante, a conta paga é necessária.

## 5. Etapas

Ao fim de **cada** etapa: build sem warnings, testes passando, commit, resumo, e esperar OK.

### Etapa 1 — Núcleo criptográfico (FreedomCore)
- Swift Package `FreedomCore` com: derivação de chave (PBKDF2 + HKDF + Chave Secreta),
  embrulho da chave do cofre, criptografia/descriptografia de itens com AES-GCM.
- Modelos: `LoginItem`, `SecureNote`, `CardItem` (Codable).
- Formato `cofre.fpvault` (cabeçalho com versão, salt, iterações, chave embrulhada).
- Testes: ida e volta, senha errada falha, Chave Secreta errada falha, adulteração do blob detectada,
  troca de senha mestra preserva os itens, vetores de teste conhecidos de PBKDF2/HKDF.
- **Pronto quando:** `swift test` passa e não há nenhum segredo salvo em claro.

### Etapa 2 — App do Mac: cofre local
- **Primeiro:** usar a skill **UI UX Pro Max** para criar o design system e os layouts do Mac
  (assistente de criação, desbloqueio, sidebar/lista/detalhe, editor de item, ajustes) →
  `docs/DESIGN.md`. Mostrar o resultado e esperar OK antes de implementar as telas.
- Assistente de criação: senha mestra (com medidor de força) → gera a Chave Secreta → Kit de Emergência em PDF.
- Tela de desbloqueio (senha ou Touch ID) e bloqueio automático (tempo configurável, tela bloqueada, sono).
- Lista lateral por tipo, busca, criar/editar/excluir itens, copiar usuário/senha com limpeza automática.
- Backups rotativos e `scripts/instalar.sh`.
- **Pronto quando:** dá para usar no dia a dia só no Mac.

### Etapa 3 — Gerador, 2FA e Vigilância
- Gerador de senhas (aleatória e frase-senha) com opções.
- TOTP (RFC 6238): colar a chave ou ler o QR code de uma imagem, mostrar o código com contagem regressiva.
- Vigilância: senhas fracas, repetidas e (opcional) vazadas via Have I Been Pwned k-anonymity
  (só envia os 5 primeiros caracteres do hash SHA-1).
- Histórico de senhas por item.

### Etapa 4 — Sincronização iCloud *(precisa da conta paga)*
- CloudKit, banco privado, zona customizada, só blobs criptografados.
- Sincronização incremental, resolução de conflito por item e indicador de status.
- A Chave Secreta passa para o novo aparelho por QR code exibido no Mac (nunca pelo iCloud).

### Etapa 5 — App do iPhone + AutoFill
- **Primeiro:** usar a skill **UI UX Pro Max** para adaptar o design system de `docs/DESIGN.md` ao
  iPhone (desbloqueio com Face ID, lista, detalhe, editor, gerador, tela do AutoFill) e mostrar os
  layouts para aprovação antes de implementar.
- Target iOS reutilizando o FreedomCore, com interface SwiftUI e Face ID.
- Extensão de Credential Provider no iOS **e** no macOS: preenche logins no Safari, em apps e no Chrome do iPhone,
  e também códigos TOTP (iOS 18+).
- Associação item ↔ domínio (incluindo subdomínios).

### Etapa 6 — Extensão do Chrome (Mac)
- Extensão Manifest V3 em TypeScript: detecta campos de login, mostra o ícone, lista as sugestões do domínio
  e preenche ao clicar. Também oferece salvar um login novo depois do envio do formulário.
- Host de Native Messaging (executável dentro do app do Mac) + manifesto em
  `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`.
- Pareamento extensão ↔ app com código de confirmação, e o app confere o ID da extensão.
- O app só devolve credenciais do domínio exato da aba ativa e pede Touch ID se o cofre estiver bloqueado.
- Instalação "sem empacotar" para uso próprio. Chrome Web Store fica opcional (US$ 5).

### Navegador (0.14) — código pronto, falta publicar
Desenho em DESIGN.md §22. Cada parte espera o OK do usuário.
1. ✔ Telas do Mac e do iPhone (aprovadas em 23/12/2026).
2. ✔ Navegador básico: abas, favoritos, proteções. A página de login do Google abre; falta entrar com uma conta real (o
   Google pode recusar navegadores embutidos depois do e-mail).
3. ✔ Favoritos e abas sincronizados (lista única). Provado com o iCloud real (desenvolvimento) entre duas sessões no Mac;
   falta o teste do usuário com o Mac e o iPhone de verdade, depois de instalar a 0.14 nos dois.
4. ✔ Preencher senhas e códigos 2FA, só no site do login e só com um toque.

Ficou de fora: oferecer para salvar um login digitado (a extensão do Chrome já faz), formulários dentro de `iframe`, passkeys.

### Continuar de onde parou (0.16)
Desenho em DESIGN.md §20.5 e §22.5. Navegador e Mídias voltam ao mesmo ponto depois de fechar o app. Conferido no iPhone virtual
com o YouTube; falta o teste do usuário nos aparelhos dele.

### Lixeiras (0.16)
Desenho em DESIGN.md §24: Cofre, Mídias e Navegador ("Fechadas"), 60 dias. Conferido no iPhone virtual e no Mac, com o
cofre de demonstração; falta o teste do usuário nos aparelhos dele. Atualizar Mac e iPhone juntos.

### Futuro (opcional)
Passkeys, anexos, cofres compartilhados (família), importação de CSV do 1Password/Chrome,
auditoria de segurança por terceiros.

## 6. Como rodar depois

Abra uma sessão do Claude Code em `Novos Apps/Freedom Password` e cole:

> Leia `docs/PLANO.md` e siga as convenções de `../MacPulse/CLAUDE.md`. Para qualquer layout/tela
> (macOS e iPhone), use a skill **UI UX Pro Max**. Implemente a **Etapa 1**.
> Ao terminar, faça build sem warnings, rode os testes, faça o commit, me mostre o resumo e espere meu OK.

Nas próximas vezes, troque só o número da etapa.

## 7. Decisões em aberto
- [x] PBKDF2 (sem dependências) ou Argon2id (libsodium)? → **PBKDF2 + Chave Secreta** (decidido na etapa 1, 13/12/2026).
- [x] Assinar o Apple Developer Program antes da etapa 4? → **já assinado** (time UD9LSJAYDC, usado também pelo Bilhetes; 14/12/2026).
- [ ] Ícone e cor do app.
