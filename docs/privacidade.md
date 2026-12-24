# Política de privacidade do Freedom Password

*Última atualização: 24 de dezembro de 2026*

O Freedom Password é um gerenciador de senhas para Mac e iPhone. O resumo desta política é simples: **o autor do app
não coleta, não recebe e não consegue ler nenhum dado seu.**

## O que fica onde

- **No seu aparelho:** o cofre com as suas senhas, notas, cartões, documentos, fotos, passkeys e anexos, sempre criptografado (AES-256-GCM).
  A chave que abre o cofre vem da sua senha mestra combinada com a sua Chave Secreta, e nenhuma das duas sai dos seus
  aparelhos.
- **No seu iCloud (se você ligar a sincronização):** uma cópia do cofre, já criptografada, no banco de dados privado da
  sua conta do iCloud. Só os seus aparelhos com a sua conta da Apple acessam esse banco. A Apple guarda os dados
  criptografados, mas não tem a chave para abri-los, e o autor do app não tem acesso nenhum.
- **Com o autor do app:** nada. O app não tem servidor próprio, não tem conta, não tem análise de uso, não tem anúncios
  e não usa rastreamento.

## Conexões com a internet

O app só se conecta a:

1. **iCloud (Apple)**, para sincronizar o cofre criptografado entre os seus aparelhos, se você ligar essa opção.
2. **Have I Been Pwned (api.pwnedpasswords.com)**, só quando você toca em "Verificar agora" na Vigilância, para saber se
   alguma senha aparece em vazamentos conhecidos. O app envia apenas os 5 primeiros caracteres do resumo SHA-1 de cada
   senha (técnica chamada *k-anonimato*). A senha, o resumo completo e o nome do site nunca são enviados; a comparação é
   feita no seu aparelho. O resultado fica só na memória e é apagado quando o cofre é bloqueado.
3. **Os sites que você abrir no Navegador**, e o buscador escolhido por você (DuckDuckGo, se você não trocar) quando
   digita uma busca. Cada site segue a própria política de privacidade.

## Navegador

- **Abas e favoritos** ficam no cofre, criptografados, e sincronizam pelo seu iCloud junto com ele. Abas privadas não são
  guardadas nem sincronizadas.
- **Abas fechadas e favoritos removidos:** o endereço e o título ficam mais 60 dias no cofre, criptografados, numa
  lista que você vê em "Fechadas" e pode limpar quando quiser. Depois são apagados. Abas privadas nunca entram nela.
- **Onde você parou** (histórico da aba, rolagem e ponto dos vídeos, também os das Mídias) fica só no aparelho,
  criptografado com a chave do cofre. É apagado ao fechar a aba. Abas privadas não guardam nada disso.
- **Cookies e dados dos sites** ficam só no aparelho, separados do Safari, e podem ser apagados no menu do Navegador.
- **Senhas e códigos** só vão para um site depois do seu toque, e só para o site daquele login.
- Rastreadores conhecidos são bloqueados. O aviso de site fraudulento é o do próprio sistema da Apple.
- O autor do app não recebe os sites que você visita nem o que você faz neles.

## Lixeiras

O que você apaga (itens, anexos, fotos, vídeos) fica 60 dias na lixeira, ainda criptografado, no aparelho e no seu iCloud
se a sincronização estiver ligada. Depois sai de vez. Você pode esvaziar antes. (Até a versão 0.15, o prazo é de 30 dias.)

## Câmera, Face ID e fotos

- **Câmera:** usada só quando você pede, para ler QR codes (Chave Secreta e verificação em duas etapas), escanear
  documentos, tirar fotos e gravar vídeos para guardar. O microfone só é usado enquanto você grava um vídeo. O resultado
  vai para o cofre criptografado; um vídeo passa por um arquivo temporário do app, apagado assim que entra no cofre.
- **Face ID:** o reconhecimento é feito pelo próprio iPhone; o app só recebe a resposta "autorizado" ou "não autorizado".
- **Fotos e arquivos:** só os que você escolher para guardar, e eles vão criptografados para o cofre.

## Preenchimento automático

A extensão de preenchimento automático abre o cofre no próprio aparelho, depois do Face ID ou da senha mestra, e entrega
ao site ou app só o login que você escolheu. As sugestões acima do teclado mostram apenas o site e o nome de usuário.

## Seus direitos

Como o autor não tem nenhum dado seu, não há nada para pedir, corrigir ou apagar do lado dele. Para apagar tudo, apague o
app dos seus aparelhos e os dados do Freedom Password em Ajustes › [seu nome] › iCloud › Gerenciar Armazenamento.

**Não existe recuperação:** sem a senha mestra e a Chave Secreta ninguém abre o cofre, nem o autor. Guarde o Kit de
Emergência em lugar seguro.

## Contato

Dúvidas sobre privacidade: abra uma *issue* em https://github.com/Samuel-Rodrigues/FreedomPassword/issues

O código do app é aberto e pode ser conferido em https://github.com/Samuel-Rodrigues/FreedomPassword

---

# Privacy policy (English)

*Last updated: December 24, 2026*

Freedom Password does not collect any data. Your vault is encrypted on your device (AES-256-GCM) with a key derived from
your master password and Secret Key, which never leave your devices. If you turn on sync, the encrypted vault is stored in
your own iCloud private database; the developer has no server and no access to it. There are no accounts, analytics, ads
or tracking.

The app connects only to iCloud (sync, if enabled), to the sites you open in its browser (and the search engine you chose,
DuckDuckGo by default) and, when you tap "Verificar agora", to Have I Been Pwned
(api.pwnedpasswords.com), sending only the first 5 characters of each password's SHA-1 hash (k-anonymity); the match is
done on your device. Tabs and favorites are kept encrypted in the vault; private tabs are not kept; a closed tab's address and title
stay encrypted in the vault, in a list you can clear, and are removed after 60 days; deleted items, photos and files stay
encrypted in the trash for 60 days (30 days up to version 0.15); where you stopped (tab history, scroll and video position) is kept encrypted on the device
only; cookies stay on the device; passwords are filled only after your tap and only on that login's site. The developer never receives what you
browse. The camera is used only when you scan a QR code or a document; Face ID is handled by iOS.

Questions: https://github.com/Samuel-Rodrigues/FreedomPassword/issues
