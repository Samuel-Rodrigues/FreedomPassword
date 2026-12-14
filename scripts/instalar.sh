#!/bin/zsh
# Compila o Freedom Password (Release, assinado com o certificado Apple Development) e instala em /Applications.
# Uso: scripts/instalar.sh          (instala)
#      scripts/instalar.sh --abrir  (instala e abre)
# O cofre fica em ~/Library/Application Support/Freedom Password e não é tocado.
set -euo pipefail
cd "$(dirname "$0")/.."

DESTINO="/Applications"
APP="Freedom Password.app"
if [[ ! -w "$DESTINO" ]]; then
  echo "Sem permissão para gravar em $DESTINO (a conta precisa ser de administrador)." >&2
  exit 1
fi

echo "Compilando (Release)…"
xcodebuild -project FreedomPassword.xcodeproj -scheme FreedomPassword -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build -allowProvisioningUpdates -quiet build

# Encerra a cópia aberta antes de substituir o app (ela limpa a área de transferência ao sair).
if pgrep -x "Freedom Password" >/dev/null; then
  osascript -e 'quit app id "com.samuelrodrigues.FreedomPassword"' 2>/dev/null || pkill -x "Freedom Password" || true
  for _ in {1..20}; do pgrep -x "Freedom Password" >/dev/null || break; sleep 0.25; done
fi

rm -rf "$DESTINO/$APP"
cp -R "build/Build/Products/Release/$APP" "$DESTINO/"
echo "Instalado em $DESTINO/$APP"

if [[ -d "$HOME/Applications/$APP" ]]; then
  rm -rf "$HOME/Applications/$APP"
  echo "Removida a cópia antiga em ~/Applications/$APP"
fi

if [[ "${1:-}" == "--abrir" ]]; then
  open "$DESTINO/$APP"
fi
