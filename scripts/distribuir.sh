#!/bin/zsh
# Gera dist/FreedomPassword.zip para qualquer Mac: assinado com Developer ID, notarizado pela Apple (abre sem
# aviso de segurança) e usando o iCloud de produção. Cada pessoa usa o iCloud conectado no próprio Mac; nenhum
# cofre ou configuração vai no app.
#
# Uso: scripts/distribuir.sh            (gera o zip)
#      scripts/distribuir.sh --instalar (gera o zip e instala esta cópia em /Applications)
#
# A notarização usa a conta da Apple que está no Xcode (Ajustes › Contas); leva de 1 a 10 min.
set -euo pipefail
cd "$(dirname "$0")/.."

ARQUIVO=build/FreedomPassword.xcarchive
NOTARIZADO=build/notarized
DIST=dist
APP_NOME="Freedom Password.app"

echo "Arquivando (Release)…"
rm -rf "$ARQUIVO" build/notarize "$NOTARIZADO"
xcodebuild archive -project FreedomPassword.xcodeproj -scheme FreedomPassword -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARQUIVO" -derivedDataPath build \
  -allowProvisioningUpdates -quiet

echo "Assinando com Developer ID e enviando para a notarização da Apple…"
xcodebuild -exportArchive -archivePath "$ARQUIVO" -exportPath build/notarize \
  -exportOptionsPlist Config/ExportOptions-Notarize.plist -allowProvisioningUpdates -quiet

echo "Aguardando a Apple (até 30 min)…"
for tentativa in {1..90}; do
  if xcodebuild -exportNotarizedApp -archivePath "$ARQUIVO" -exportPath "$NOTARIZADO" \
       -allowProvisioningUpdates >/dev/null 2>&1; then
    break
  fi
  if [[ $tentativa -eq 90 ]]; then
    echo "A notarização não terminou em 30 min. Rode o script de novo mais tarde." >&2
    exit 1
  fi
  sleep 20
done

APP="$NOTARIZADO/$APP_NOME"
echo "Conferindo com o Gatekeeper…"
spctl -a -t exec -vv "$APP" 2>&1 | grep -q "source=Notarized Developer ID" || {
  echo "O Gatekeeper não aceitou o app como notarizado:" >&2
  spctl -a -t exec -vv "$APP" >&2 || true
  exit 1
}
xcrun stapler validate -q "$APP"

VERSAO=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
mkdir -p "$DIST"
rm -f "$DIST/FreedomPassword.zip"
ditto -c -k --keepParent "$APP" "$DIST/FreedomPassword.zip"
cp "$DIST/FreedomPassword.zip" "$DIST/FreedomPassword-$VERSAO-$(date +%Y%m%d-%H%M).zip"
echo "Pronto: $DIST/FreedomPassword.zip (versão $VERSAO). Descompacte em qualquer Mac com macOS 14 ou mais novo."

if [[ "${1:-}" == "--instalar" ]]; then
  if pgrep -x "Freedom Password" >/dev/null; then
    osascript -e 'quit app id "com.samuelrodrigues.FreedomPassword"' 2>/dev/null || pkill -x "Freedom Password" || true
    for _ in {1..20}; do pgrep -x "Freedom Password" >/dev/null || break; sleep 0.25; done
  fi
  rm -rf "/Applications/$APP_NOME"
  ditto "$APP" "/Applications/$APP_NOME"
  echo "Instalado em /Applications/$APP_NOME"
fi
