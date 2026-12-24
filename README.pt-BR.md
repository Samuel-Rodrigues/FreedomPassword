[🇺🇸 Read in English](README.md)

# Freedom Password

**Um gerenciador de senhas para o Mac que deixa os seus dados com você.** O cofre é criptografado no seu Mac e sincronizado pelo **seu próprio** banco privado do iCloud. Não há conta para criar nem servidor nosso no meio.

<p align="center"><img src="docs/imagens/freedom-password.png" width="720" alt="Freedom Password: barra lateral com cofre, tipos e Vigilância; lista de itens; detalhe de um login com código 2FA"></p>

App nativo em Swift e SwiftUI, só com a criptografia da Apple (CryptoKit, CommonCrypto, Security) e sem dependências de terceiros.

> Versão 0.13: o app do Mac já serve para o dia a dia, com preenchimento automático, passkeys, documentos, álbuns de fotos e vídeos, anexos, importação do 1Password e a extensão do Chrome. O app do iPhone está em teste (por enquanto só compilando o código).

## Baixar

1. Baixe o **FreedomPassword.zip** da [versão mais recente](../../releases/latest).
2. Descompacte e arraste o **Freedom Password** para a pasta **Aplicativos**.
3. Abra. O app é assinado e notarizado pela Apple, então abre sem aviso de segurança.

Precisa do **macOS 14 (Sonoma) ou mais novo**. A sincronização usa a conta do iCloud conectada no seu Mac.

## Destaques

- **Dois segredos:** a senha mestra e uma **Chave Secreta** de 128 bits gerada no seu Mac. Os dois são necessários para abrir o cofre e nenhum sai dos seus aparelhos. Um **Kit de Emergência** em PDF guarda a Chave Secreta.
- Logins, notas seguras e cartões, com busca, favoritos e histórico de senhas.
- Desbloqueio com **Touch ID**, protegido pelo Secure Enclave.
- **Gerador de senhas**: aleatórias ou frases-senha em português.
- **Códigos 2FA (TOTP)**: cole a chave ou leia o QR code de uma imagem; o código se renova com contagem regressiva.
- **Vigilância**: senhas fracas, repetidas e vazadas. A consulta de vazamentos só acontece quando você pede e usa o k-anonimato do Have I Been Pwned (só os 5 primeiros caracteres do SHA-1 de cada senha saem do Mac).
- **Sincronização pelo iCloud** no seu banco privado, item por item; num conflito, as duas senhas ficam guardadas.
- Senhas copiadas ficam ocultas para apps de histórico da área de transferência e são apagadas depois de 60 segundos.
- **Itens sensíveis**: mostrar, copiar ou editar os segredos deles pede Touch ID (ou a senha do Mac) antes.
- Janelas ocultas em capturas de tela e compartilhamento de tela (dá para desligar).
- **Teste do Kit de Emergência**: confere se a Chave Secreta do papel e a sua senha mestra abrem o cofre, sem mudar nada.
- Mudanças do iCloud são conferidas: cabeçalho do cofre sem a assinatura da sua chave, item que não abre com ela ou versão antiga de um item reenviada são recusados.
- Bloqueio automático por inatividade, ao bloquear a tela e quando o Mac dorme. Backups locais rotativos.
- **Preenchimento automático** no Safari e em apps: escolha o login do site e preencha com Touch ID; também preenche códigos 2FA (macOS 15+). Ative em Ajustes do Sistema › Geral › Preenchimento Automático e Senhas.
- **Lixeiras**: itens, anexos, passkeys, fotos e vídeos apagados ficam 60 dias e voltam para o lugar de onde saíram; as abas fechadas do Navegador também ficam 60 dias numa lista. Exclusões vindas do iCloud também passam pela lixeira.
- **Backup do cofre** (Arquivo › Backup do cofre…): exporte uma cópia criptografada para guardar fora do iCloud e restaure dela os itens que sumiram.
- **Anexos**: fotos, PDFs e arquivos até 50 MB em qualquer item, criptografados e sincronizados pelo iCloud (cada aparelho baixa só o que abrir); no iPhone, dá para escanear documentos.
- **Documentos**: CNH, RG, passaporte e outros, com validade, aviso de vencimento e fotos ou PDFs anexados.
- **Mídias**: álbuns de fotos e vídeos criptografados, com galeria por mês e tela cheia; álbuns sensíveis ficam ocultos até o Touch ID ou Face ID.
- **Cofres**: separe os itens em grupos (Pessoal, Trabalho, Família…) com nome, cor e ícone, e veja um de cada vez ou todos juntos. Tudo fica no mesmo cofre criptografado do iCloud.
- **Passkeys**: crie e use passkeys pelo preenchimento automático do Mac e do iPhone; ficam dentro do login, criptografadas, e sincronizam pelo iCloud.
- **Navegador**: abra sites dentro do app, com abas e favoritos criptografados e sincronizados pelo iCloud, bloqueio de rastreadores e preenchimento de senhas e códigos 2FA só no site certo.
- **Extensão do Chrome** (também Brave, Edge, Arc): preenche logins pelo botão da barra ou por um escudo no campo de login, mostra códigos 2FA, gera senhas e oferece salvar logins novos. O cofre continua só no app do Mac. Veja `ChromeExtension/README.md`.
- **Importar do 1Password** (Arquivo › Importar do 1Password…): lê a exportação `.1pux` com logins, 2FA, histórico, cartões, notas e os outros tipos de item, mostra um resumo antes de gravar e pula o que já está no cofre.

## Como os seus dados são protegidos

- A senha mestra passa por **PBKDF2-HMAC-SHA256 (650.000 iterações)** e é combinada com a Chave Secreta via **HKDF-SHA256** na chave de desbloqueio. É o mesmo desenho público da derivação com dois segredos do 1Password; nenhum código foi copiado.
- Uma chave do cofre **AES-256** aleatória, embrulhada pela chave de desbloqueio, criptografa cada item com **AES-GCM**. Títulos, usuários e sites também são criptografados; em claro ficam só IDs, versões e datas.
- O iCloud só recebe itens já criptografados e o cabeçalho do cofre (salt, iterações e a chave embrulhada). A Chave Secreta fica nas Chaves do seu Mac e no Kit de Emergência, **nunca no iCloud**.
- **Não existe recuperação.** Sem a senha mestra *e* a Chave Secreta ninguém abre o cofre, nem o autor. Guarde o Kit de Emergência em lugar seguro.
- É um projeto pessoal e **não passou por auditoria** de terceiros. Leia o código e avalie antes de confiar tudo a ele.

## Como usar

| Para… | Faça assim |
| --- | --- |
| Criar o cofre | Abra o app e siga os três passos (senha, Chave Secreta, Kit de Emergência) |
| Novo item | ⌘N ou o **+** da barra de ferramentas |
| Copiar senha / usuário / código 2FA | ⇧⌘C / ⌘B / ⌥⌘C |
| Gerar uma senha | **Gerar** no editor, ou **Cofre › Gerador de senhas…** (⇧⌘G) |
| Bloquear | ⌘L |
| Usar em outro Mac | Instale lá com a mesma conta do iCloud: o app encontra o cofre e pede a Chave Secreta e a senha mestra |
| Ver a Chave Secreta em QR code | **Ajustes › Cofre › iCloud › Mostrar Chave Secreta para outro aparelho…** |

## Privacidade

O Freedom Password não coleta nada: sem análise de uso, sem anúncios, sem servidores próprios. As únicas conexões são com o seu iCloud (com a sincronização ligada) e, se você pedir, a consulta de vazamentos descrita acima, além dos sites que você mesmo abrir no Navegador.

## Compilar o código

Precisa do **Xcode 26 ou mais novo**.

A sincronização usa o container `iCloud.com.samuelrodrigues.FreedomPassword`, que pertence ao time de desenvolvedor do autor. Para compilar a sua cópia, escolha o seu time no Xcode e troque o bundle ID e o container (em `Config/FreedomPassword.entitlements` e `CloudRecords.containerIdentifier`) pelos seus. Builds de Debug rodam sem sincronização e sem tocar num cofre real com `-debugVaultDirectory <pasta>`.

```bash
cd FreedomCore && swift test
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -destination 'platform=macOS,arch=arm64' -allowProvisioningUpdates test
```

O plano, o design system e o modelo de segurança estão em [`docs/`](docs).

## Licença

[MIT](LICENSE)
