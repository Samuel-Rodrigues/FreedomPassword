# Freedom Password para o Chrome

Extensão que preenche logins do cofre do app Freedom Password para Mac (Chrome, Brave, Edge, Arc e Chromium).
O cofre fica no app: a extensão pede ao app só o que precisa, na hora, e não guarda nada.

## Instalar (modo de desenvolvedor)

1. Instale o Freedom Password 0.7 ou mais novo e, no app, ligue **Ajustes › Segurança › Permitir a extensão do Chrome**.
2. No Chrome, abra `chrome://extensions`, ligue **Modo do desenvolvedor** e clique em **Carregar sem compactação**.
3. Escolha esta pasta (`ChromeExtension`). O ícone do escudo aparece na barra (fixe-o pelo ícone de quebra-cabeça).

## Segurança

- Só esta extensão (ID `fpmfjhhfcnklbpbeepfddgjbgjboknid`) consegue abrir o canal com o app; o app só responde ao
  ajudante assinado pelo mesmo desenvolvedor.
- O site de cada pedido é o endereço real da aba. Um login só é preenchido no site dele (ou num subdomínio);
  sites parecidos nunca recebem a senha.
- A senha mestra nunca é digitada no navegador. Itens sensíveis pedem Touch ID no Mac.
