# Freedom Password — Design System (macOS)

Gerado com a skill **UI UX Pro Max** (busca `--design-system` "password manager security productivity desktop app",
densidade 7, variância 2, movimento 2, mais buscas de `color`, `product`, `ux` e `--stack swiftui`) e adaptado às
Human Interface Guidelines do macOS. O iPhone vai adaptar este documento na etapa 5.

A prévia visual da etapa 2 foi feita num canvas privado; as telas finais estão no próprio app.

## 1. Direção

| Item | Resultado da skill | Como fica no app nativo |
|---|---|---|
| Padrão | *App Shell: sidebar + lista filtrável + painel de detalhe*; prioriza velocidade de leitura e teclado | `NavigationSplitView` de três colunas |
| Estilo | **Minimalismo e estilo suíço** (+ "Accessible & Ethical") — limpo, funcional, alto contraste, grade, sem decoração | Controles nativos, poucos elementos de cor, hierarquia pela tipografia |
| Paleta | "Azul-cofre + verde-seguro + neutro escuro" | Azul-cofre como cor de destaque; verde só para estados de segurança; superfícies do sistema |
| Tipografia | Plus Jakarta Sans (fonte web) | **SF Pro** (fonte do sistema) e **SF Mono** para segredos — ver §3 |
| Evitar | Decoração em excesso; indicador só por cor | Todo estado tem ícone + texto, além da cor |

O que **não** se aplica de um app nativo (vem do lado web da skill): fontes do Google, GSAP, breakpoints de 375–1440 px,
`cursor-pointer`. A regra equivalente no Mac é seguir os controles do sistema.

## 2. Cores

As superfícies (janela, sidebar, listas, campos) usam as **cores semânticas do sistema**, para respeitar modo claro/escuro,
"Aumentar contraste" e a cor de destaque do material da sidebar. Só estes tokens são do app (Asset Catalog, variantes
claro/escuro). Nenhuma view usa hex direto: sempre `Color.fpAccent`, `Color.fpSuccess` etc.

| Token | Uso | Claro | Escuro | Contraste medido |
|---|---|---|---|---|
| `fpAccent` (= `AccentColor`) | Botão principal, seleção, foco, ícone do app | `#1E3A5F` | `#3D6A9E` | branco sobre ele: 11,5:1 / 5,6:1 |
| `fpAccentText` | Links, ícones com tinta, valor em destaque | `#1E3A5F` | `#8DB4E2` | 10,6:1 sobre `#F5F5F7` / 6,7:1 sobre `#2A2A2A` |
| `fpSuccess` | Senha forte, "Copiado", cofre seguro | `#047857` | `#34D399` | 5,0:1 / 7,5:1 |
| `fpWarning` | Senha razoável, aviso | `#B45309` | `#FBBF24` | 4,6:1 / 8,6:1 |
| `fpDanger` | Senha fraca, erro, excluir | `#B91C1C` | `#F87171` | 5,9:1 / 5,2:1 |
| Texto secundário | Rótulos, metadados | `.secondary` do sistema | `.secondary` do sistema | — |

- Texto normal sempre ≥ 4,5:1 nos dois modos; ícones e bordas com significado ≥ 3:1.
- O verde original da skill (`#059669`) tem só 3,8:1 no claro; foi escurecido para `#047857`.
- O azul-cofre `#1E3A5F` some no fundo escuro (1,3:1); por isso o modo escuro tem variantes próprias.

## 3. Tipografia

Fonte do sistema com os **estilos de texto** do SwiftUI (`.title2`, `.headline`, `.body`, `.callout`, `.caption`), que
acompanham o tamanho de texto do sistema. Sem fontes embutidas (regra de "sem dependências" e consistência com o macOS).

| Papel | Estilo |
|---|---|
| Título do item no detalhe | `.title2.weight(.semibold)` |
| Título de tela (assistente, desbloqueio) | `.largeTitle.weight(.bold)` |
| Linha da lista: título / subtítulo | `.body` / `.callout` + `.secondary` |
| Rótulo de campo | `.caption` + `.secondary`, sempre visível (nunca só placeholder) |
| Valor de campo | `.body` |
| Senha revelada, Chave Secreta, código 2FA | `.body.monospaced()` (SF Mono); senha revelada com dígitos em `fpAccentText` e símbolos em `fpWarning`, para distinguir `0/O` e `l/1` |

## 4. Espaçamento, forma e ícones

- **Ritmo de 4/8 pt**: `xs 4`, `sm 8`, `md 12`, `lg 16`, `xl 24`, `xxl 32`. Margem do painel de detalhe: 24.
- **Cantos**: 6 pt em campos e cartões pequenos, 10 pt em blocos (cartão de campos do detalhe, Kit de Emergência).
- **Ícones**: só **SF Symbols**, estilo de contorno na lista/sidebar e preenchido só para estado selecionado. Nada de emoji.
  - Login `person.badge.key`, Nota `note.text`, Cartão `creditcard`, Favoritos `star`, Todos `square.stack`,
    Bloquear `lock`, Copiar `doc.on.doc`, Revelar `eye` / `eye.slash`, Gerar `wand.and.stars`, Touch ID `touchid`.
- Ícone do item na lista: 28 pt, dentro de um quadrado arredondado com a cor do tipo em 15% de opacidade
  (Login azul, Nota amarelo, Cartão verde do sistema), sempre acompanhado do texto.
- Sem sombras, exceto as do próprio sistema (sheets, popovers).

## 5. Movimento

- Mínimo: transições do sistema e `.animation(.easeOut(duration: 0.2))` só em mudanças de estado (revelar senha,
  "Copiado"). Nada de animação contínua.
- Com **Reduzir movimento** ligado, troca por fade ou nenhuma animação (`@Environment(\.accessibilityReduceMotion)`).

## 6. Componentes

| Componente | Regras |
|---|---|
| **Campo de senha** | `SecureField` com botão de olho (`eye`/`eye.slash`) com `accessibilityLabel` "Mostrar senha"/"Ocultar senha". Aceita colar e preenchimento de outros gerenciadores (regra de *autenticação acessível* da skill). |
| **Medidor de força** | 4 segmentos + rótulo em texto ("Fraca", "Razoável", "Boa", "Forte") + dica ("Use 4 palavras ou mais"). A cor nunca é o único sinal. |
| **Linha de campo no detalhe** | Rótulo em cima, valor embaixo; ao passar o mouse aparecem os botões "Copiar" (e "Revelar" se for secreto). Clique no valor também copia. |
| **Feedback de cópia** | Uma faixa discreta na base do detalhe: ✓ "Senha copiada — limpa em 60 s" com contagem; some sozinha (confirmação não crítica). |
| **Erros** | Sempre junto ao campo, em `fpDanger` com ícone `exclamationmark.triangle`, e ficam até serem corrigidos (nunca só num aviso temporário). |
| **Excluir** | `confirmationDialog` com o nome do item e botão destrutivo; atalho ⌘⌫. |
| **Estados vazios** | Ícone grande do tipo + frase + botão de ação ("Nenhum login ainda" → "Novo login"). Busca sem resultado: "Nada encontrado para “x”". |
| **Carregando** | Derivar a chave leva ~0,3 s: o botão "Desbloquear" mostra `ProgressView` pequeno e fica desativado; sem tela de carregamento. |
| **Foco** | Anel de foco do sistema em todos os controles; ordem de tabulação = ordem visual. |
| **Atalhos** | ⌘N novo item, ⌘F buscar, ⌘E editar, ⌘L bloquear, ⌘⇧C copiar senha, ⌘B copiar usuário, ⌘, ajustes. |

## 7. Telas (macOS)

### 7.1 Assistente de criação (janela de 560 × 560, sem redimensionar)

Três passos com indicador "Passo 1 de 3" em texto (não só bolinhas).

```
┌──────────────────────────────────────────────────────┐
│                      [ícone 64]                      │
│            Crie sua senha mestra        Passo 1 de 3 │
│  É a única senha que você vai precisar lembrar.      │
│  Ninguém consegue recuperá-la — nem nós.             │
│                                                      │
│  Senha mestra                                        │
│  [••••••••••••••••••••••••••        ] (olho)         │
│  ▰▰▰▱  Boa · Use 4 palavras ou mais                  │
│  Confirme a senha mestra                             │
│  [••••••••••••••••••••••••••        ]                │
│  ✕ As senhas não coincidem   (só depois de sair)     │
│                                                      │
│                                [Continuar]  (⏎)      │
└──────────────────────────────────────────────────────┘
```

- **Passo 2 — Sua Chave Secreta**: a chave em SF Mono, grande, dentro de um bloco com cantos de 10 pt; texto
  explicando que ela fica só neste Mac e no Kit; botão "Copiar" ausente de propósito (a chave não vai para a área de
  transferência).
- **Passo 3 — Kit de Emergência**: prévia do PDF, botões "Salvar PDF…" e "Imprimir…"; caixa de seleção
  "Guardei o Kit de Emergência em lugar seguro" que habilita "Abrir o cofre".

### 7.2 Desbloqueio (mesma janela principal, conteúdo substituído)

```
┌──────────────────────────────────────────────────────┐
│                                                      │
│                      [ícone 80]                      │
│                   Freedom Password                   │
│                                                      │
│        [ Senha mestra ••••••••••     ] (olho)        │
│        ✕ Senha mestra incorreta                      │
│              [ Desbloquear ]   ou  [touchid]         │
│                                                      │
│        Usar Touch ID na próxima vez  ☐               │
└──────────────────────────────────────────────────────┘
```

- Foco inicial no campo; ⏎ desbloqueia. Touch ID é oferecido automaticamente ao abrir se estiver ativado.
- Erro fica abaixo do campo até a próxima tentativa; o campo é selecionado para redigitar.
- A lista e o detalhe **não** aparecem desfocados por trás: nada do cofre é desenhado enquanto bloqueado.

### 7.3 Janela principal (mín. 900 × 560)

```
┌────────────┬───────────────────────────┬───────────────────────────────────┐
│ ⌕ Buscar   │ Logins            [+] [⇅] │ [ícone] Banco Exemplo     [Editar]│
│            │ ───────────────────────── │         banco.example.com      ★  │
│ COFRE      │ [👤] Banco Exemplo         │ ┌───────────────────────────────┐ │
│ ▣ Todos 42 │      samuel@example.com    │ │ usuário                       │ │
│ ☆ Favoritos│ [👤] Correio               │ │ samuel@example.com     [⧉]    │ │
│            │      samuel                │ │ senha                         │ │
│ TIPOS      │ [👤] Loja                  │ │ ••••••••••••       [👁] [⧉]   │ │
│ 👤 Logins  │      samuel@…              │ │ site                          │ │
│ 🗒 Notas    │                           │ │ https://banco.example.com ↗   │ │
│ 💳 Cartões │                           │ └───────────────────────────────┘ │
│            │                           │  Notas                            │
│            │                           │  conta corrente                   │
│ [🔒 Bloquear]                          │  Modificado em 13/12/2026 22:30   │
└────────────┴───────────────────────────┴───────────────────────────────────┘
```
(Os pictogramas acima são só para o rascunho; no app são SF Symbols.)

- **Sidebar**: seções "Cofre" (Todos, Favoritos) e "Tipos" (Logins, Notas seguras, Cartões), com contagem à direita
  em `.secondary`; botão "Bloquear" fixo no rodapé.
- **Lista**: ordenação por nome ou por data de modificação; busca no título, usuário e URL (filtra enquanto digita);
  ícone do tipo + título + subtítulo (usuário, começo da nota ou final do cartão `•••• 1111`).
- **Detalhe**: cabeçalho com ícone 40 pt, título e domínio; campos num bloco agrupado; notas abaixo; metadados no rodapé
  em `.caption`. Campos vazios não aparecem.
- **Barra de ferramentas**: "Novo item" (menu com os três tipos), busca, "Editar", "Excluir" (no menu de contexto e ⌘⌫).

### 7.4 Editor de item (sheet de 520 pt de largura)

- `Form` agrupado (`.formStyle(.grouped)`), rótulos visíveis, campo de senha com olho e botão "Gerar" (o gerador
  completo chega na etapa 3; aqui gera uma senha aleatória de 20 caracteres).
- URLs como lista editável ("Adicionar site").
- Cartão: número com espaços a cada 4 dígitos ao exibir; validade como dois menus (mês/ano).
- Botões "Cancelar" (esc) e "Salvar" (⌘S / ⏎), "Salvar" desativado enquanto o título estiver vazio, com o motivo
  mostrado embaixo do campo.

### 7.5 Ajustes (`Settings` com abas, 480 pt)

- **Segurança**: bloquear após inatividade (1, 5, 15, 30 min, 1 h, nunca), bloquear ao bloquear a tela, bloquear ao
  dormir, limpar área de transferência após (30 s, 60 s, 2 min, nunca), usar Touch ID.
- **Cofre**: local do arquivo (só leitura, "Mostrar no Finder"), backups (quantos guardar, "Abrir pasta de backups"),
  "Trocar senha mestra…", "Gerar novo Kit de Emergência…".

## 8. Checklist antes de entregar cada tela (da skill, adaptado)

- [ ] Só SF Symbols, um estilo por nível; ícones decorativos com `.accessibilityHidden(true)`.
- [ ] Botões só com ícone têm `accessibilityLabel` e `.help()` (dica ao passar o mouse).
- [ ] Contraste conferido no modo claro **e** no escuro, e com "Aumentar contraste".
- [ ] Funciona com o maior tamanho de texto do sistema, sem cortar.
- [ ] Reduzir movimento respeitado.
- [ ] Tudo alcançável pelo teclado, ordem de foco = ordem visual, anel de foco visível.
- [ ] Nenhum estado indicado só por cor.
- [ ] Erros junto ao campo e persistentes; confirmação antes de excluir.
- [ ] Campos de senha aceitam colar.
- [ ] Tokens de cor em todo lugar, nada de hex nas views.

## 9. Etapa 3 — gerador, 2FA, Vigilância e histórico

Buscas na skill **UI UX Pro Max** (`--domain ux`: "countdown timer", "password generator options", "security alerts
severity", "status badge count", "empty state", "live region"; `--stack swiftui`: "list", "timer", "popover"). O banco
não tem regra específica para contador regressivo nem popover em SwiftUI: nesses pontos vale a convenção do macOS. Regras
da skill aplicadas: *aceitar colar* em campos de código, *atualização de selo com texto* (não só número), *estado vazio
com ação*, *erro persistente junto ao campo*, *confirmação breve*, *List para conteúdo rolável*.

### 9.1 Gerador de senhas
- Abre em **popover** a partir do botão "Gerar" do editor e numa janela própria pelo menu *Cofre › Gerador de senhas…*
  (⌘⇧G), que tem "Copiar" no lugar de "Usar".
- Topo: a senha gerada em SF Mono (mesmas cores de dígitos/símbolos da senha revelada) + medidor de força + botão
  `arrow.clockwise` "Gerar outra".
- `Picker` segmentado **Aleatória | Frase-senha**.
  - Aleatória: comprimento (slider 8–64 + número), maiúsculas, números, símbolos, "Evitar caracteres parecidos".
  - Frase-senha: número de palavras (3–10, padrão 6 ≈ 66 bits), separador (hífen, espaço, ponto, sublinhado), "Iniciais maiúsculas",
    "Incluir um número". Palavras em português, sem acento (lista própria do app).
- Botão principal "Usar esta senha" (editor) ou "Copiar" (janela). As opções ficam lembradas.

### 9.2 Código 2FA (TOTP)
- **Editor de login**: seção "Verificação em duas etapas" com campo "Chave ou link otpauth://" (aceita colar),
  botão "Ler QR code de imagem…" (`qrcode.viewfinder`) e arrastar uma imagem para a seção. Erro persistente abaixo do
  campo ("Não é uma chave 2FA válida. Cole a chave em base32 ou o link otpauth://").
- **Detalhe**: linha "código 2FA" com o código em SF Mono separado em grupos de 3 ("123 456") e um anel de contagem
  (`fpAccent`, vira `fpWarning` nos últimos 5 s) com os segundos em texto ao lado. Clique copia (concealed; limpo ao
  fim do período). O leitor de tela lê "código 2FA 123 456, válido por 18 segundos" ao focar — o contador **não** é
  anunciado a cada segundo.

### 9.3 Vigilância
- Nova seção da sidebar **"Vigilância"**: *Senhas fracas* (`exclamationmark.shield`), *Senhas repetidas*
  (`arrow.triangle.2.circlepath`), *Senhas vazadas* (`exclamationmark.triangle`). Contagem à direita só quando > 0,
  com rótulo de acessibilidade completo ("3 senhas fracas").
- A lista da coluna do meio tem um cabeçalho explicando o problema e o que fazer, e cada linha mostra o motivo
  (ex.: "Repetida em 3 itens", "Fraca", "Em 12.345 vazamentos").
- *Senhas vazadas* só consulta a internet quando o usuário clica **"Verificar agora"**, com texto explicando o
  método (k-anonimato do Have I Been Pwned: só os 5 primeiros caracteres do SHA-1 saem do Mac). Resultado só em
  memória, apagado ao bloquear.
- Estados vazios positivos: "Nenhuma senha fraca" com `checkmark.shield` em `fpSuccess`.

### 9.4 Histórico de senhas
- Ao salvar um login com senha diferente, a anterior vai para o histórico do item (até 20).
- No detalhe, abaixo dos campos: `DisclosureGroup` "Histórico de senhas (n)", fechado por padrão; cada linha mostra a
  senha oculta, a data em que foi trocada e os botões Mostrar/Copiar.

## 10. Etapa 4 — iCloud

Buscas na skill (`--domain ux`: "sync status indicator offline", "sensitive data reveal timeout", "onboarding choice
existing account", "qr code pairing device"). Sem regra específica para sincronização ou QR; aplicadas as gerais:
*mostrar carregando → sucesso/erro*, *uma mensagem de status com contexto* (não só ícone), *sempre um caminho de volta
no assistente*, *erros que dizem o que fazer*.

### 10.1 Status da sincronização
- Rodapé da sidebar, acima de "Bloquear": ícone + texto curto em `.caption`/`.secondary`:
  `checkmark.icloud` "Sincronizado às 10:24" · `arrow.triangle.2.circlepath.icloud` "Sincronizando…" ·
  `icloud.slash` "iCloud desligado" / "Sem conta do iCloud" · `exclamationmark.icloud` (em `fpWarning`) "Erro ao
  sincronizar" com a explicação no `.help` e nos Ajustes. Clique = "Sincronizar agora" (também em *Cofre ›
  Sincronizar agora*).

### 10.2 Ajustes › Cofre › iCloud
- Chave "Sincronizar com o iCloud" + status + explicação: "Só sobem os itens já criptografados. A Chave Secreta e a
  senha mestra nunca vão para o iCloud."
- "Mostrar Chave Secreta para outro aparelho…": pede a senha mestra, depois mostra o QR code (240 pt, fundo branco,
  margem) e a chave em SF Mono embaixo; aviso "Mostre só para o seu aparelho. Fecha sozinho em 2 minutos." com
  contagem; botão "Fechar".

### 10.3 Assistente num Mac novo
- Antes do passo 1, se o iCloud tiver um cofre: tela "Encontramos um cofre no iCloud" (ícone `icloud`), com data de
  criação e quantidade de itens; botões **"Usar este cofre"** (principal) e "Criar um cofre novo".
- "Usar este cofre": campos Chave Secreta (do Kit, SF Mono) e senha mestra, erro junto ao campo, botões "Voltar" e
  "Abrir o cofre" (com `ProgressView` enquanto baixa e deriva a chave).

## 11. Proteções extras (0.4.1)

Mesmas regras da skill aplicadas antes (erro persistente junto ao campo, confirmação breve, nunca só cor).
- **Item sensível:** chave no fim do editor ("Item sensível", com explicação). Na lista, `lock.fill` discreto à direita;
  no detalhe, selo "Sensível" (`lock.fill`, `fpAccentText`) ao lado do subtítulo. Mostrar, copiar ou editar segredos pede
  Touch ID ou a senha do Mac (`LAContext`, `.deviceOwnerAuthentication`), válido por 30 s para aquele item. Notas e
  código 2FA de itens sensíveis aparecem ocultos ("Conteúdo oculto…", "••• •••") com botão de olho; o subtítulo da nota
  na lista vira "Conteúdo oculto".
- **Ajustes › Segurança › Tela:** "Ocultar as janelas em capturas e compartilhamento de tela" (ligado por padrão).
- **Ajustes › Cofre:** "Testar o Kit de Emergência…" — Chave Secreta digitada olhando o papel + senha mestra; sucesso em
  `fpSuccess` com `checkmark.shield.fill`, erro junto ao campo dizendo o que fazer.
- **Aviso de segurança da sincronização:** linha "Mudança recusada" (`exclamationmark.shield`, `fpWarning`) acima do status
  no rodapé da sidebar e o texto completo em Ajustes › Cofre › iCloud.

## 12. iPhone (etapa 5)

Gerado com a skill **UI UX Pro Max**: `--design-system "password manager security mobile app iOS"` (densidade 6,
variância 2, movimento 2) confirmou a mesma direção do Mac — **Minimalismo e estilo suíço**, azul-cofre + verde-seguro,
sem decoração, nunca só cor. Buscas complementares: `--stack swiftui` ("navigation stack tab", "list swipe actions"),
`--domain ux` ("touch target size spacing", "bottom navigation limit", "swipe gesture discoverability") e o checklist de
`references/pro-rules.md` (apps nativos). Como no Mac, ficam de fora as partes web do resultado (fonte do Google,
GSAP, seções de landing page). Algumas buscas voltaram fora do tema (mapas, foco de web) e foram ignoradas.

### 12.1 Regras da skill aplicadas no iPhone
- **Alvos de toque ≥ 44 × 44 pt** e 8 pt entre eles; ícones menores ganham área de toque ampliada.
- **Safe areas** respeitadas (notch, Dynamic Island, indicador de início); listas com inset para não ficarem atrás da
  barra de abas nem do aviso de cópia.
- **Feedback de toque** em até ~150 ms (destaque nativo) + **háptico** (`sensoryFeedback`): sucesso ao copiar, aviso em erro.
- **Gestos:** um gesto por região; deslizar na lista é atalho, **nunca o único caminho** (tudo também no menu de contexto
  e no detalhe). Nada de gesto horizontal no conteúdo principal além das ações de linha do sistema.
- **Navegação:** `TabView` com 4 abas (≤ 5) e `NavigationStack` + `navigationDestination` em cada uma; voltar sempre
  previsível.
- **Tipografia:** estilos de texto do sistema com **Dynamic Type** (até os tamanhos de acessibilidade, sem cortar);
  SF Mono para segredos. Mesmos tokens de cor do Mac (Asset Catalog compartilhado), contraste medido nos dois modos.
- **VoiceOver:** ordem = ordem visual, botões de ícone com nome, ícones decorativos ocultos, código 2FA lido com o tempo.
- **Autenticação acessível:** Face ID primeiro, senha mestra sempre disponível, colar permitido em todos os campos.

### 12.2 Estrutura

| Aba | Ícone | Conteúdo |
|---|---|---|
| **Cofre** | `lock.shield` | Lista com busca, filtro (Todos, Favoritos, Logins, Notas, Cartões) e **+** |
| **Gerador** | `wand.and.stars` | Gerador completo com "Copiar" |
| **Vigilância** | `exclamationmark.shield` | Resumo (fracas, repetidas, vazadas) → lista de cada problema |
| **Ajustes** | `gearshape` | Segurança, iCloud, Cofre, Sobre |

### 12.3 Telas
- **Primeiro uso:** "Bem-vindo" com o ícone e dois caminhos. Se o iCloud tiver um cofre: cartão "Encontramos o seu
  cofre" (data, quantidade de itens) → **"Escanear o QR code do Mac"** (câmera; explicação antes da permissão: "Para ler
  a Chave Secreta mostrada em Ajustes › Cofre no Mac. Nada é gravado.") ou "Digitar a Chave Secreta" → senha mestra →
  oferta do Face ID. Sem cofre no iCloud: o mesmo assistente do Mac (senha → Chave Secreta → Kit de Emergência com
  "Compartilhar PDF").
- **Desbloqueio:** tela cheia, ícone 80 pt, Face ID pedido sozinho ao abrir; botão principal "Desbloquear com Face ID"
  e secundário "Usar a senha mestra" (campo aparece no lugar, com olho). Erro embaixo do campo.
- **Privacidade ao sair:** ao ir para segundo plano a tela é coberta (ícone sobre o fundo), para o seletor de apps não
  mostrar segredos; bloqueio ao sair do app conforme Ajustes (imediatamente, 1, 5 ou 15 min).
- **Cofre (lista):** título grande, `searchable` na barra, menu de filtro (`line.3.horizontal.decrease.circle`) e menu
  **+**. Linha 60 pt: ícone do tipo 32 pt, título, subtítulo, `lock.fill` para sensível, `star.fill` para favorito.
  Deslizar para a esquerda: Excluir (pede confirmação) e Favorito; para a direita: Copiar senha. Toque longo: menu com
  copiar usuário/senha/código 2FA, editar, favorito, excluir.
- **Detalhe:** `List` agrupada (`insetGrouped`): cabeçalho com ícone 48 pt, título e domínio; seção de campos (tocar
  copia; botões de olho e copiar com 44 pt à direita); linha 2FA com anel e segundos; notas; histórico recolhido;
  datas no rodapé. "Editar" na barra. Itens sensíveis pedem Face ID para mostrar/copiar/editar.
- **Aviso de cópia:** cápsula na base, acima da barra de abas ("Senha copiada — limpa em 60 s"), com háptico de sucesso.
- **Editor:** sheet com `NavigationStack` + `Form`; "Cancelar" / "Salvar" na barra; senha com olho e "Gerar" (abre o
  gerador em sheet com "Usar esta senha"); 2FA com "Escanear QR code" (câmera) e colar; "Item sensível".
- **Vigilância:** três linhas-resumo grandes (ícone, nome, contagem com rótulo completo) → lista de itens com o motivo;
  "Verificar agora" para vazadas, com a explicação do k-anonimato.
- **Ajustes:** `Form` agrupado — Segurança (Face ID, bloquear ao sair do app, bloquear por inatividade, limpar área de
  transferência, ocultar em gravação de tela), iCloud (situação, Sincronizar agora), Cofre (Testar o Kit, Gerar novo
  Kit, Trocar senha mestra), Sobre.
- **Preenchimento automático (AutoFill):** a folha do sistema mostra o Freedom Password: Face ID pedido na hora; seção
  "Para banco.example.com" com as sugestões do domínio (e subdomínios), depois "Todos os logins" com busca; tocar
  preenche. Item sensível pede Face ID de novo só se o desbloqueio tiver sido há mais de 30 s. "Cancelar" no topo.

## 13. Preenchimento automático no Mac (etapa 5, parte 2)

Janela fixa de 460 × 520 pt que o macOS abre sobre o Safari ou o app. Feita para o teclado (guia UI UX Pro Max:
foco visível, ordem de tabulação igual à visual, estado vazio com sugestão).

- **Cabeçalho:** ícone 28 pt, "Freedom Password" e o site do pedido em texto secundário.
- **Bloqueado:** ícone 64 pt, "O cofre está bloqueado", botão principal "Desbloquear com Touch ID" (quando ligado),
  campo de senha mestra com rótulo visível e erro logo abaixo, "Desbloquear" (Return). Com Touch ID, o botão da senha
  fica em cinza para não competir com o principal. Esc cancela.
- **Lista:** busca focada ao abrir ("Buscar por nome, usuário ou site"); ↑↓ mudam a seleção sem sair da busca;
  seções "Para <site>" e "Todos os logins" (ou "Logins com código 2FA"); duplo clique ou Return preenche.
  Rodapé: o que vai ser preenchido, "Cancelar" (Esc) e "Preencher" (botão principal, desativado sem seleção).
- **Estados:** sem cofre → abrir o app; Chave Secreta ainda não compartilhada → "Abra o Freedom Password uma vez";
  busca sem resultado → "Tente o nome do site, do serviço ou o usuário".
- **Ajustes › Segurança › Preenchimento automático:** situação (Ativado em verde / Desativado), botão para os Ajustes
  do Sistema (macOS 15+) e o caminho por extenso no rodapé.

## 14. Importar do 1Password (só no Mac)

Janela própria de 520 pt (Arquivo › Importar do 1Password…, só com o cofre aberto). Fluxo em três passos, nada é
gravado antes da confirmação (guia UI UX Pro Max: confirmação antes de ação irreversível, mensagem de sucesso curta).

1. **Como exportar:** passos numerados (1Password › Arquivo › Exportar › formato 1PUX), aviso em amarelo de que o arquivo
   exportado não é criptografado, "Escolher arquivo .1pux…" (botão principal).
2. **Resumo:** nome do arquivo e dos cofres; três blocos (Logins, Cartões, Notas seguras) com o número de itens novos;
   linhas com ícone para o que muda: repetidos pulados, itens sensíveis que vão pedir Touch ID, outros tipos virando
   notas, arquivados e anexos não importados. Botão "Importar N itens" (desativado se não houver nada novo).
3. **Concluído:** "N itens importados" em verde, aviso de que o arquivo continua no disco, "Mover o arquivo para o Lixo"
   (principal) ou "Manter o arquivo". Depois do Lixo: lembrar de esvaziar o Lixo e apagar outras cópias.

## 15. Itens apagados e backup do cofre (0.6)

- **Itens apagados:** agora são as lixeiras (§24), com 60 dias no lugar de 30.
- **Backup do cofre** (Mac, Arquivo › Backup do cofre…): dois cartões, "Exportar backup" (cópia criptografada do cofre)
  e "Restaurar de um backup" (com atalho para os backups automáticos). Backup de outro cofre pede senha mestra e Chave
  Secreta; o resumo lista os itens que voltam e diz quantos ainda estão no cofre ou na lixeira.

## 16. Extensão do Chrome (etapa 6)

Prévia: quadro "Freedom Password — layouts", linha "Extensão do Chrome" (6 telas). Feita com a skill UI UX Pro Max:
foco visível em todo controle (anel de 2 px `#3D6A9E`), caminho completo pelo teclado (↑↓, Enter, Esc), rótulos de
acessibilidade em todo botão só com ícone, mostrar/ocultar senha, avisos que somem em 3–5 s, contraste ≥ 4,5:1.

### 16.1 Como funciona (o cofre nunca vai para o Chrome)

```
Chrome: extensão (Manifest V3, JS puro, sem dependências)
   │  chrome.runtime.connectNative — o Chrome só deixa a extensão com o ID fixo do Freedom Password abrir
   ▼
FreedomPasswordBridge (ajudante dentro do Freedom Password.app; o Chrome o inicia)
   │  socket local na pasta do App Group, só do usuário (0600); o app confere a assinatura de quem conecta
   ▼
App do Mac (cofre aberto, Touch ID, regras de site do `DomainMatcher`)
```

- **O que a extensão pede e recebe:** a lista de logins para o site da aba (título, usuário, se tem 2FA). O site vem do
  próprio Chrome (URL da aba), nunca do que a página diz. A senha só sai quando você escolhe "Preencher" ou "Copiar";
  itens sensíveis pedem Touch ID antes. Nada é guardado no Chrome (nem cache): fechou o popup, sumiu.
- **Bloqueado:** a extensão nunca pede a senha mestra. "Desbloquear com Touch ID" pede ao app, que mostra o Touch ID do
  macOS (ou abre a janela do app).
- **Preencher:** só em campos visíveis da página principal da aba, e só se o site casa com o login (mesmas regras do
  Safari: `banco.com.golpe.net` nunca recebe a senha de `banco.com`). Em iframes de outro domínio, não preenche.
- **Salvar login:** depois de um envio de formulário com senha que o cofre não tem, a extensão oferece salvar.
- **Funciona também** no Brave, Edge e Arc (mesmo mecanismo, outra pasta de registro do ajudante).

### 16.2 Telas

1. **Popup — bloqueado (360 × 520):** cabeçalho com ícone, nome e o site da aba; "O cofre está bloqueado",
   "Desbloqueie no Mac. A senha mestra nunca é digitada no Chrome.", botão principal "Desbloquear com Touch ID" e
   "Abrir o Freedom Password".
2. **Popup — logins:** busca com foco ao abrir; seção "Para github.com" primeiro e "Todos os logins" depois; a linha
   selecionada mostra copiar usuário, copiar senha e "Preencher" (Enter). Aviso "Senha copiada · limpa em 60 s" por
   3 s. Abas no rodapé: Logins | Gerador (o mesmo gerador do app). Botão de cadeado no topo bloqueia o cofre.
3. **Popup — login:** usuário, senha (oculta, com olho) e código 2FA com anel de contagem; cada um com copiar;
   rodapé "Abrir no app" e "Preencher nesta página" (principal).
4. **App do Mac não encontrado:** "Não foi possível falar com o app do Mac", três passos (instalar, abrir e desbloquear,
   tentar de novo), "Tentar de novo" e "Baixar o Freedom Password".
5. **Ícone no campo de login:** escudo de 24 px dentro da borda direita do campo de usuário/senha (some em campos com
   menos de 120 px de largura). Clique ou ↓ abre a lista dos logins do site abaixo do campo (`role="listbox"`), com a
   dica "↑↓ escolher · Enter preencher · Esc fechar". A lista vive num Shadow DOM fechado, para a página não ler nem
   mudar o que mostramos.
6. **Salvar login:** cartão no canto superior direito da página: site, usuário, senha oculta; "Agora não" e "Salvar"
   (principal); "Nunca oferecer neste site". Se o usuário já existe com outra senha: "Atualizar a senha no Freedom
   Password?". Some sozinho depois de 20 s sem resposta (conta como "Agora não").

### 16.3 Cores e tipo

Mesmos tokens do app (seção 2) em variáveis CSS, com variantes de `prefers-color-scheme` para o modo escuro; fonte do
sistema (`-apple-system`), 14 px no corpo, 12 px em rótulos; código 2FA em monoespaçada. Sem imagens externas nem
fontes baixadas.

## 17. Passkeys (etapa 7)

Prévia: quadro "Freedom Password — layouts", linha "Passkeys" (4 telas). Skill UI UX Pro Max: confirmação antes de
apagar (não tem volta), mensagem curta de sucesso, rótulos em botões só com ícone. Passkey tem ícone e cor próprios
(pessoa + chave, roxo `#6D28D9` sobre `#7C3AED22`), distinto do azul dos logins.

### 17.1 Como funciona

- **Onde:** no mesmo preenchimento automático do iPhone e do Mac (Safari e apps). O sistema chama a nossa extensão
  quando um site pede para **criar** uma passkey ou para **entrar** com uma. iOS 17 e macOS 14, que o app já exige.
- **O que guardamos:** cada passkey é uma chave P-256 (ES256, CryptoKit) criada no aparelho, guardada **dentro de um
  login** (`LoginItem.passkeys`, novo campo opcional): site (RP ID), usuário, ID da credencial, user handle e a chave
  privada. Tudo fica no item, criptografado como as senhas, e sincroniza pelo iCloud: a passkey criada no iPhone serve
  no Mac.
- **O que o site recebe:** ao criar, só a chave pública (atestado "none", sem identificar o aparelho); ao entrar, só
  uma assinatura do desafio do site. A chave privada nunca sai do cofre.
- **Confirmação:** criar e usar sempre pedem Face ID / Touch ID (ou a senha mestra, se o cofre estiver bloqueado).
- **Sugestões:** o app passa ao sistema só site, usuário e ID de cada passkey (como faz com as senhas), para elas
  aparecerem na barra do teclado e na folha de entrar do sistema.
- **Limites:** passkeys que já estão no iCloud Keychain ou no 1Password não podem ser trazidas (os dois não exportam
  passkeys). No Chrome, depende de o Chrome usar as passkeys do sistema; a extensão não cria nem usa passkeys nesta
  etapa.

### 17.2 Telas

1. **Salvar passkey (iPhone, folha do sistema):** ícone de passkey 56 pt, "Salvar passkey", "github.com pediu uma
   passkey para samuel-dev. Ela fica no seu cofre, criptografada, e sincroniza pelo iCloud." Seção "Guardar em":
   o login existente do site com o mesmo usuário (marcado por padrão) ou "Novo item, só com a passkey". Botão
   principal "Salvar passkey" com Face ID.
2. **Entrar com passkey (iPhone):** quando o sistema precisa da nossa folha (cofre bloqueado ou mais de uma conta):
   "Passkeys para github.com" com uma linha por conta (rótulo "Passkey" à direita) e, abaixo, "Senhas" para o mesmo
   site. Tocar entra; o Face ID confirma.
3. **Login com passkey (detalhe, iPhone e Mac):** seção "Passkey" com site, usuário e data de criação, e
   "Apagar passkey…" (vermelho, com confirmação). Rodapé: "Apagar aqui não remove a passkey da sua conta no site.
   Remova lá também, em Segurança." A lista mostra o ícone de passkey ao lado do login.
4. **Salvar passkey (Mac, janela da extensão 460 × 520):** o mesmo conteúdo com botões de rádio, "Cancelar" e
   "Salvar com Touch ID" (principal, Return).

## 18. Anexos (0.9)

Prévia: quadro "Freedom Password — layouts", linha "Anexos" (4 telas). Skill UI UX Pro Max: progresso visível ao
adicionar, nada só por arrastar (sempre há o botão "Adicionar arquivo…"), erro anunciado (`role=alert`) logo abaixo de
onde aconteceu, miniaturas pequenas, confirmação antes de apagar.

### 18.1 Como funciona

- **Em qualquer item** (login, nota, cartão): fotos, PDFs e qualquer arquivo, até **50 MB cada**.
- **Criptografia:** cada arquivo é criptografado com AES-256-GCM pela chave do cofre, com o ID do cofre e do anexo como
  dados autenticados (como os itens). O nome, o tipo e o tamanho ficam **dentro do item** criptografado
  (`VaultItem.attachments`, campo novo opcional); o arquivo cifrado fica separado em `Anexos/<id>.fpanexo`, ao lado do
  cofre, porque um item precisa continuar pequeno.
- **iCloud:** um tipo de registro novo, `VaultAttachment` (ID do cofre + arquivo cifrado como asset do CloudKit). É uma
  mudança no esquema de produção: publicar uma vez pelo CloudKit Console antes da versão sair (só acrescenta, como
  manda a regra do esquema). Os aparelhos baixam o arquivo quando ele é aberto pela primeira vez, não todos de uma vez.
- **Nada decifrado no disco:** visualizar abre o arquivo só na memória (imagens e PDFs). "Salvar cópia…" (Mac) e
  "Compartilhar" (iPhone) gravam uma cópia **sem criptografia** onde você escolher, com esse aviso na tela.
- **Itens sensíveis:** abrir, salvar ou compartilhar um anexo pede Touch ID / Face ID antes.
- **Lixeira e backup:** o anexo apagado sozinho também vai para a lixeira (§24); os outros acompanham o item. "Exportar backup"
  passa a gerar um `.fpbackup` (o cofre + a pasta de anexos, tudo ainda criptografado); restaurar aceita os dois formatos.
- **Importar do 1Password:** os documentos e anexos do `.1pux` passam a vir junto (hoje ficam de fora).

### 18.2 Telas

1. **Anexos no detalhe (Mac):** seção "Anexos (3)" com o limite ao lado; uma linha por arquivo (miniatura 40 px para
   imagem, selo PDF/TXT para os outros, nome, tamanho, data); a linha selecionada mostra "Visualizar", "Salvar cópia…"
   e "Apagar…". Abaixo, a área "Arraste arquivos para cá ou Adicionar arquivo…", a barra "Criptografando x… 60%" e o
   erro de tamanho em vermelho.
2. **Visualizar (Mac, janela):** nome no topo, "Salvar cópia…" e "Fechar" (principal); imagem ou PDF no centro; rodapé
   "Aberto só na memória: nada decifrado é gravado no disco."
3. **Anexos no iPhone:** seção "Anexos" com linhas (toque abre) e "＋ Adicionar anexo", que oferece **Escanear documento**
   (câmera, recorta o papel), **Escolher foto** e **Escolher arquivo**. Rodapé: "Itens sensíveis pedem Face ID para abrir
   os anexos." Deslizar apaga (com confirmação).
4. **Ver anexo (iPhone, tela cheia):** "Fechar", nome, "Compartilhar"; pinça para ampliar; aviso de que compartilhar cria
   uma cópia sem criptografia.

## 19. Cofres (grupos de itens, 0.10)

Prévia: quadro "Freedom Password — layouts", linha "Cofres" (4 telas). Skill UI UX Pro Max: nunca só cor (todo cofre tem
ícone + nome, além da cor), confirmação antes de apagar com o nome e o que acontece com os itens, alvos de 44 pt no
iPhone, `List` + `navigationDestination` (stack SwiftUI), rótulos visíveis no editor.

### 19.1 Como funciona
- **Um só cofre do iCloud.** Os "Cofres" são grupos dentro dele: mesma senha mestra, mesma Chave Secreta, mesma zona
  do iCloud. Cada cofre é um registro criptografado como os itens (tipo de conteúdo novo `vaultGroup`: nome, cor,
  ícone); o item ganha `groupID` (campo opcional, dentro do item criptografado). Nada de esquema novo no CloudKit.
- **Escolher o cofre** muda o escopo do app inteiro: lista, contagens da sidebar, Favoritos, tipos, Vigilância e busca
  mostram só aquele cofre. **"Todos os cofres"** mostra tudo, sem filtro. "Sem cofre" aparece só se houver itens sem
  cofre. A escolha é lembrada entre aberturas.
- **Item novo** entra no cofre escolhido (em "Todos os cofres", fica sem cofre até você escolher). O editor tem o campo
  "Cofre".
- **Mover:** campo "Cofre" no editor; etiqueta do cofre no detalhe (clique = "Mover para"); menu de contexto "Mover para o
  cofre"; no Mac, vários itens selecionados (⌘/⇧ clique) → "Mover N itens para o cofre"; "Mover os itens sem cofre…" em
  Gerenciar cofres.
- **Importar do 1Password:** "Separar em cofres como no 1Password" cria um cofre por cofre do 1Password e põe cada item
  nele. Reimportar o mesmo `.1pux` separa também os itens que já tinham sido importados sem cofre.
- **Apagar um cofre** pergunta o que fazer com os itens: mover para outro cofre, deixar sem cofre, ou apagar junto
  (vão para a lixeira, 60 dias).
- Preenchimento automático, extensão do Chrome e passkeys continuam vendo **todos** os itens.
- Aparelhos com versão antiga não enxergam os cofres; editar um item numa versão antiga tira o item do cofre. Atualize
  Mac e iPhone juntos.

### 19.2 Telas
1. **Mac — escolher o cofre:** no topo da sidebar, botão com ícone, cor e nome do cofre atual e ▾; o menu lista "Todos
   os cofres", cada cofre com contagem, "Sem cofre", "Novo cofre…" e "Gerenciar cofres…". O subtítulo da lista diz o
   cofre. O detalhe mostra o cofre do item numa etiqueta (clique = mover).
2. **Mac — novo/editar cofre (sheet 480 pt):** prévia ao vivo, Nome, Cor (8, cada uma com nome para o VoiceOver), Ícone
   (16 SF Symbols), "Criar cofre"/"Salvar". Gerenciar cofres = lista com editar, apagar e arrastar para ordenar.
3. **iPhone — escolher o cofre:** o título da aba Cofre (pequeno, com ▾: o menu de título do iOS não abre num título
   grande) abre o mesmo menu. O filtro por tipo continua no botão de filtro; o título fica "Trabalho · Logins".
4. **iPhone — gerenciar cofres:** lista (tocar edita, deslizar apaga), "Novo cofre", seção "Sem cofre" com "Mover os N
   itens sem cofre…", e a folha de apagar com as três escolhas.

## 20. Mídias (álbuns de fotos e vídeos) — fotos na 0.11, vídeos na 0.13

Prévia: quadro "Freedom Password — layouts", linha "Mídias" (8 telas, com desenhos no lugar das fotos). Skill UI UX Pro
Max: miniaturas em vez de originais na grade, carregamento sob demanda com espaço reservado, setas além do deslizar,
alvos de 44 pt, nada só por arrastar, erro junto do arquivo.

### 20.1 Como funciona
- **Tipo novo de item**, ao lado de Logins, Notas e Cartões. Cada registro é um **álbum**: título, notas, cofre, favorito
  e vários arquivos, até **50 MB cada** (o limite é por arquivo, não por álbum). Os arquivos usam os anexos da §18.
- **Álbuns | Galeria:** a Galeria junta as fotos e vídeos de todos os álbuns do cofre escolhido, por mês, com filtro Tudo /
  Fotos / Vídeos. Anexos de logins, notas e cartões não entram.
- **Álbum sensível:** capa e conteúdo ocultos até o Touch ID / Face ID; na Galeria fica de fora, com aviso no rodapé e
  "Mostrar com Touch ID…" / "Mostrar com Face ID…".
- **Miniaturas** pequenas, também criptografadas, sincronizadas à parte do original. O original só baixa ao abrir
  (símbolo de nuvem na miniatura enquanto não está no aparelho).
- **Vídeo acima de 50 MB:** "Reduzir qualidade" ou "Remover". A reprodução não grava nada decifrado no disco.
- **Originais:** adicionar não apaga a foto do app Fotos nem do Finder; a tela de adicionar avisa.
- **Backup:** "Exportar backup" baixa antes os arquivos que ainda não estão no Mac; se algum não vier, pergunta se exporta
  sem ele (até a 0.10 ficavam de fora sem aviso).
- **Duas partes:** 1) fotos, álbuns, galeria, miniaturas e backup; 2) vídeos e redução de qualidade.

### 20.3 Trava com a senha mestra
- Mesmo com o cofre aberto, ver qualquer álbum, a Galeria ou uma capa pede a **senha mestra** (nunca Touch ID / Face ID).
  Uma vez aberta, vale para todos os álbuns; os sensíveis ainda pedem a própria confirmação.
- Tranca de novo: ao bloquear o cofre, no botão "Trancar Mídias", após 5 minutos sem abrir foto e, no iPhone, ao sair do app.
- Trancadas, as listas "Todos" e Favoritos mostram só o título e a quantidade de fotos, com
  cadeado no lugar da capa.
- É uma checagem do app: os arquivos continuam cifrados com a chave do cofre, não com uma segunda chave.

### 20.4 Vídeos (0.13)
- Mesmos álbuns, mesmo limite de 50 MB. A grade mostra a capa com a duração; a Galeria ganha Tudo / Fotos / Vídeos quando há
  algum vídeo.
- **Reduzir qualidade:** acima de 50 MB, o app oferece uma cópia MP4 menor, na melhor qualidade que couber (de 1080p para
  baixo). O original não muda. Se nem a menor couber, o vídeo é recusado.
- **Reprodução direto da memória**, sem tela cheia flutuante, sem outra tela (AirPlay) e sem aparecer na tela bloqueada.
- **Cópias de trabalho:** ao *adicionar*, o sistema entrega o vídeo como arquivo e a redução grava outro; ficam numa pasta
  temporária do app e são apagados em seguida (e ao abrir o app). O que sai do cofre nunca vai para o disco.
- iPhone: "Tirar foto ou gravar vídeo" pede o microfone na primeira gravação.

### 20.5 Continuar de onde parou (aprovado em 24/12/2026)
- O vídeo reabre parado no ponto em que estava, mesmo com o app fechado, com "Continuar em 0:42" embaixo do botão. Visto até o
  fim (ou parado nos 3 primeiros segundos), recomeça. Cada aparelho guarda o seu ponto (§22.5).

### 20.2 Telas
1. **Mac — álbum:** três colunas; a lista mostra a capa, o detalhe mostra a grade e "Adicionar fotos…".
2. **Mac — galeria:** a grade ocupa a lista e o detalhe; controle de tamanho das miniaturas.
3. **Mac — visualizador:** fundo escuro, setas, tira de miniaturas, "Salvar cópia…", "Apagar…"; ← → navega, Esc fecha.
4. **Mac — adicionar (sheet):** situação de cada arquivo, erro de tamanho na própria linha, aviso sobre os originais.
5. **iPhone — álbuns e galeria:** aba nova **Mídias** (cinco abas no total); álbuns em duas colunas, galeria em três.
6. **iPhone — álbum:** "+" abre Escolher do Fotos, Tirar foto ou gravar, Escanear documento e Escolher arquivo.
7. **iPhone — ver foto ou vídeo:** deslizar ou setas, pinça para ampliar, tira de miniaturas, compartilhar e apagar.

## 21. Documentos (0.12)

- **Tipo novo de item** entre Cartões e Mídias, ícone `person.text.rectangle`: RG, CNH, passaporte, CPF, título, certidão,
  carteira de trabalho, plano de saúde, veículo ou outro. Escolher o tipo preenche o título, se você não escreveu um.
- **Campos:** número (oculto, como uma senha), nome no documento, órgão emissor, emissão e validade (opcionais) e notas.
- **Anexos** da §18: fotos, PDFs e, no iPhone, escanear. Não passam pela trava de Mídias.
- **Validade:** a lista mostra "Válido até…", "Vence em N dias" (a partir de 60) ou "Venceu em…"; o detalhe repete o aviso com
  ícone, laranja ou vermelho.
- **Sensível por padrão:** documento novo já nasce com "Item sensível" ligado (Touch ID / Face ID); dá para desligar.
- O número não aparece na lista nem entra na busca.

## 22. Navegador (0.14, aprovado em 23/12/2026)

Prévia: quadro "Freedom Password — layouts", linha "Navegador" (5 telas).

### 22.1 Onde fica
- **Mac:** linha "Navegador" (`globe`) na barra lateral, na seção "Web", entre Favoritos e Tipos, com o número de abas. A área
  da lista e do detalhe vira o navegador, como na Galeria de Mídias.
- **iPhone:** aba "Navegador", a segunda. O limite é de cinco abas, então o **Gerador** sai da barra e passa para o menu **+**
  do Cofre ("Gerar senha"); continua também dentro do editor.

### 22.2 Como funciona
- WebKit do sistema (`WKWebView`), sem dependências. HTTPS por padrão, bloqueio de rastreadores, aba privada (não sincroniza
  nem guarda dados) e "Limpar dados de navegação".
- **Uma lista única de abas:** abrir ou fechar vale em todos os aparelhos. O ícone mostra onde a aba foi aberta. Aba vinda de
  outro aparelho só carrega a página ao ser escolhida.
- Favoritos e abas são selados com a chave do cofre e vão pelo mesmo iCloud. Cookies e sessões **não** sincronizam: cada
  aparelho entra uma vez no site.
- **Preencher:** só logins que o `DomainMatcher` aceita, só com um toque; item sensível pede Touch ID / Face ID.
- Cofre bloqueado: nada do navegador fica na tela.

### 22.3 Telas
1. **Mac — nova aba:** favoritos em grade e abas abertas, com o aparelho e a hora.
2. **Mac — site:** endereço, rastreadores bloqueados, aba privada, downloads, abas, favoritos e "Logins deste site".
3. **iPhone — nova aba:** favoritos, abas recentes e endereço embaixo, ao alcance do polegar.
4. **iPhone — site:** cartão "Login deste site" acima do endereço, com "Preencher".
5. **iPhone — abas:** cartões em duas colunas, Abas | Privadas | Fechadas (§24), "Fechar todas" e "Concluído".

### 22.4 Trava com a senha mestra (0.14.1)
- Como nas Mídias (§20.3): mesmo com o cofre aberto, entrar no Navegador pede a **senha mestra** (nunca Touch ID / Face ID).
- Tranca de novo: ao bloquear o cofre, em "Trancar Navegador", após 5 minutos sem uso e, no iPhone, ao sair do app. Tocar,
  rolar, digitar ou ver um vídeo com som conta como uso; uma página sozinha não mantém o Navegador aberto.
- As páginas esperam 10 minutos na memória: depois da senha, tudo volta como estava. Passado isso, as abas privadas somem.
- Trancado, só o número de abas continua na barra lateral do Mac. É uma checagem do app, sem uma segunda chave.

### 22.5 Continuar de onde parou (aprovado em 24/12/2026)
- Fechar o app não perde o lugar: depois da senha, a última aba volta com o Voltar, a rolagem e os vídeos no ponto em que
  estavam, parados. A página e o vídeo são baixados de novo; só o lugar é guardado.
- Fica em `continuar.fpestado`, ao lado do cofre e selado com a chave dele. Nunca vai para o iCloud nem para o backup.
- **Aba privada:** nada é guardado. **Fechar a aba** apaga o lugar na hora; "Limpar dados dos sites" apaga todos.
- O endereço e o título de uma aba fechada (e de um favorito removido) ficam **60 dias** no cofre, na lista de fechadas (§24).
- **Aba que enviou um formulário** volta sem o Voltar: o registro do WebKit teria o que foi digitado, senhas inclusive, e
  enviaria tudo de novo.
- O vídeo é reconhecido pela duração: o anúncio antes do filme não toma o lugar dele. Transmissão ao vivo não tem ponto.

## 23. Menus trancados (aprovado e programado em 24/12/2026)

Prévia: quadro "Freedom Password — layouts", linha "Menus trancados" (7 telas). Skill UI UX Pro Max: erro junto do campo,
mostrar/ocultar senha, colar permitido, confirmação breve depois de abrir.

### 23.1 Como funciona
- **Ajustes › Menus trancados:** cria uma senha própria e escolhe o que trancar: **Mídias**, **Navegador** ou os dois.
  Desligado por padrão. Pelo menos 6 caracteres e diferente da senha mestra, porque ela aparece no campo Buscar.
- **Trancados, os menus somem** da barra do iPhone e da barra lateral do Mac. Com Mídias trancado, os álbuns também saem das
  listas, favoritos, filtros, contagens, busca, lixeira e do menu **+**.
- **Abrir:** digitar em **Buscar** a senha dos menus ou a senha mestra e confirmar (tecla buscar / Return). A senha só é
  conferida ao confirmar, nunca a cada letra. Certa: a busca se limpa, os menus aparecem e o aviso "Menus visíveis" some
  sozinho.
- **Uma senha só:** quem abriu pela busca entra em Mídias e no Navegador sem digitar de novo. Um menu que não foi trancado
  continua pedindo a senha mestra (§20.3 e §22.4). Álbum sensível ainda pede Touch ID / Face ID.
- **Senha errada:** só "Nada encontrado", sem repetir o texto digitado e sem dizer que há menus escondidos. O campo não
  corrige nem sugere palavras.
- **Trancar de novo:** ao bloquear o cofre, ao sair do app (iPhone), após 5 minutos sem uso, em "Trancar agora" e nos botões
  "Trancar Mídias" e "Trancar Navegador".
- **Ativar, ou incluir mais um menu depois, pede também a senha mestra** (campo a mais que a prévia não tinha). Sem isso, quem
  achasse o cofre aberto criaria a própria senha dos menus e entraria em Mídias sem a senha mestra.
- O campo Buscar do Cofre fica sempre visível no iPhone, porque é por ele que os menus voltam.
- **Mudar ou desligar** pede antes uma das duas senhas. Esqueceu a dos menus: a senha mestra permite criar outra.
- **iCloud:** a escolha e o verificador da senha (derivado, nunca a senha) ficam cifrados no cofre e valem nos dois aparelhos.
- **Limites:** a linha "Menus trancados" continua visível em Ajustes, igual com a função ligada ou desligada. É uma checagem
  do app, sem uma segunda chave, e o backup continua levando os álbuns.

### 23.2 Telas
1. **iPhone — ativar:** menus, senha e repetição numa tela só.
2. **iPhone — menus escondidos:** Cofre, Vigilância e Ajustes.
3. **iPhone — Buscar:** a senha digitada e "Nada encontrado" até tocar em buscar.
4. **iPhone — menus visíveis:** as cinco abas de volta, com o aviso.
5. **iPhone — Ajustes › Menus trancados:** ligar e desligar, escolher os menus, trocar a senha, trancar agora.
6. **Mac — menus escondidos:** barra lateral sem "Web" nem "Mídias", com a senha em Buscar.
7. **Mac — ativar:** a mesma configuração numa folha aberta em Ajustes › Segurança.

## 24. Lixeiras (aprovado em 24/12/2026)

Cada lugar tem a sua, e tudo fica **60 dias**: depois disso sai de vez, sozinho, de todos os aparelhos.

| Lixeira | O que vai para ela |
|---|---|
| **Cofre** | logins, cartões, notas, documentos, anexos, passkeys e cofres apagados |
| **Mídias** | álbuns, e cada foto ou vídeo apagado de um álbum |
| **Navegador** ("Fechadas") | abas fechadas, como histórico, e favoritos removidos |

### 24.1 Como funciona
- **Apagar não pergunta:** vai para a lixeira e aparece "“Banco” foi para a lixeira · **Desfazer**" por alguns segundos.
  Só "Apagar de vez", "Esvaziar" e "Limpar tudo" pedem confirmação, porque não têm volta.
- **Restaurar põe de volta no lugar:** a foto no álbum, o anexo e a passkey no item, o cofre com os itens que foram apagados
  junto com ele. A aba reabre a página, sem o ponto do vídeo nem a rolagem.
- **Travas:** as lixeiras de Mídias e do Navegador ficam atrás da trava de cada um. A do Cofre não cita álbuns nem fotos.
- **Aba privada** nunca deixa rastro. Limpar as fechadas tira o endereço e o título de todos os aparelhos.
- **Espaço:** fotos e vídeos na lixeira continuam ocupando o aparelho e o iCloud; a tela de Mídias diz quanto.
- **Limite das abas fechadas:** com muitas em 60 dias, as mais antigas somem antes (o registro do iCloud tem 1 MB).
- **Versões antigas** apagam em 30 dias e não conhecem a lixeira de fotos e anexos: atualize Mac e iPhone juntos.

### 24.2 Telas
1. **iPhone — Cofre:** ícone de lixeira no topo; filtro por tipo, busca, "Login · faltam 57 dias" e "Restaurar" em cada linha.
2. **iPhone — Mídias:** ícone de lixeira no topo; Fotos e vídeos | Álbuns, em grade, com os dias que faltam sobre a miniatura.
3. **iPhone — Navegador:** Abas | Privadas | **Fechadas**, com busca e agrupadas por dia; "Abrir" em cada uma.
4. **Mac:** "Lixeira" na barra lateral (Cofre), botão de lixeira em Mídias e "Abas fechadas…" na barra de abas.
