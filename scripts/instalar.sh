#!/bin/zsh
# Gera o Freedom Password assinado com Developer ID (iCloud de produção) e instala em /Applications.
# Uso: scripts/instalar.sh          (instala)
#      scripts/instalar.sh --abrir  (instala e abre)
# O cofre fica em ~/Library/Application Support/Freedom Password e não é tocado.
# Antes da primeira instalação com iCloud, o esquema (VaultHeader, VaultItem) precisa estar publicado em produção
# no CloudKit Console; depois disso o esquema de produção só pode ganhar campos.
set -euo pipefail
cd "$(dirname "$0")/.."

DESTINO="/Applications"
APP="Freedom Password.app"
if [[ ! -w "$DESTINO" ]]; then
  echo "Sem permissão para gravar em $DESTINO (a conta precisa ser de administrador)." >&2
  exit 1
fi

echo "Arquivando (Release)…"
rm -rf build/FreedomPassword.xcarchive build/export
xcodebuild archive -project FreedomPassword.xcodeproj -scheme FreedomPassword -configuration Release \
  -destination 'generic/platform=macOS' -archivePath build/FreedomPassword.xcarchive -derivedDataPath build \
  -allowProvisioningUpdates -quiet

echo "Assinando com Developer ID…"
xcodebuild -exportArchive -archivePath build/FreedomPassword.xcarchive -exportPath build/export \
  -exportOptionsPlist Config/ExportOptions-DeveloperID.plist -allowProvisioningUpdates -quiet

# Encerra a cópia aberta antes de substituir o app (ela limpa a área de transferência ao sair).
if pgrep -x "Freedom Password" >/dev/null; then
  osascript -e 'quit app id "com.samuelrodrigues.FreedomPassword"' 2>/dev/null || pkill -x "Freedom Password" || true
  for _ in {1..20}; do pgrep -x "Freedom Password" >/dev/null || break; sleep 0.25; done
fi

rm -rf "$DESTINO/$APP"
cp -R "build/export/$APP" "$DESTINO/"
echo "Instalado em $DESTINO/$APP"

if [[ -d "$HOME/Applications/$APP" ]]; then
  rm -rf "$HOME/Applications/$APP"
  echo "Removida a cópia antiga em ~/Applications/$APP"
fi

if [[ "${1:-}" == "--abrir" ]]; then
  open "$DESTINO/$APP"
fi
