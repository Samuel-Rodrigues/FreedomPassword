#!/bin/zsh
# Publica uma versão no GitHub: envia o código, cria a tag vX.Y.Z e a release com o dist/FreedomPassword.zip
# notarizado e as notas de docs/novidades/X.Y.Z.md. Na primeira vez também cria o repositório público.
#
# Antes: scripts/distribuir.sh (gera o zip) e escrever docs/novidades/<versão>.md.
# Precisa do gh com login feito (brew install gh; gh auth login).
#
# Uso: scripts/publicar.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REPOSITORIO=Samuel-Rodrigues/FreedomPassword
APP="build/notarized/Freedom Password.app"
ZIP=dist/FreedomPassword.zip

command -v gh >/dev/null || { echo "Falta o gh: brew install gh e depois gh auth login" >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Faça login no GitHub: gh auth login" >&2; exit 1; }
[[ -f "$ZIP" && -d "$APP" ]] || { echo "Falta o app notarizado: rode scripts/distribuir.sh antes" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Há mudanças sem commit; faça o commit antes de publicar" >&2; exit 1; }

VERSAO=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
NO_PROJETO=$(grep -m1 -o 'MARKETING_VERSION = [0-9.]*' FreedomPassword.xcodeproj/project.pbxproj | awk '{print $3}')
[[ "$VERSAO" == "$NO_PROJETO" ]] || {
  echo "O zip é da versão $VERSAO, mas o projeto está em $NO_PROJETO: rode scripts/distribuir.sh de novo" >&2; exit 1; }
TAG="v$VERSAO"
NOTAS="docs/novidades/$VERSAO.md"
[[ -f "$NOTAS" ]] || { echo "Escreva as notas da versão em $NOTAS" >&2; exit 1; }
if gh release view "$TAG" --repo "$REPOSITORIO" >/dev/null 2>&1; then
  echo "A release $TAG já existe. Suba MARKETING_VERSION para publicar outra." >&2; exit 1
fi

if ! git remote get-url origin >/dev/null 2>&1; then
  echo "Criando o repositório público $REPOSITORIO…"
  gh repo create "$REPOSITORIO" --public --source=. --remote=origin \
    --description "Gerenciador de senhas para o Mac com o cofre no seu próprio iCloud · A Mac password manager that keeps your vault in your own iCloud"
fi

echo "Enviando o código…"
git push origin HEAD:main

if git rev-parse "$TAG" >/dev/null 2>&1; then
  [[ "$(git rev-list -n1 "$TAG")" == "$(git rev-parse HEAD)" ]] || {
    echo "A tag $TAG já existe em outro commit" >&2; exit 1; }
else
  git tag -a "$TAG" -m "Freedom Password $VERSAO"
fi
git push origin "$TAG"

echo "Criando a release $TAG…"
gh release create "$TAG" "$ZIP" --repo "$REPOSITORIO" --verify-tag \
  --title "Freedom Password $VERSAO" --notes-file "$NOTAS"
echo "Pronto: https://github.com/$REPOSITORIO/releases/tag/$TAG"
