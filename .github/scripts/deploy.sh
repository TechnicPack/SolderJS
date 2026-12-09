#!/usr/bin/env bash
# Run on the deployment host with the release tar stream on stdin.
set -euo pipefail
root=$(printf %s "$1" | base64 -d)
revision=$2
app=$(printf %s "$3" | base64 -d)
[[ $root == /* && $revision =~ ^[0-9a-f]{40}$ && -n $app ]]
cd -- "$root"
(umask 077; touch .deploy.log)
mkdir -p releases
stage=$(mktemp -d releases/.incoming.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
exec >.deploy.log 2>&1
release=releases/$revision
[[ -f shared/.env && -r shared/.env ]]
export PNPM_HOME="${PNPM_HOME:-$HOME/.local/share/pnpm}"
export PATH="$PNPM_HOME:$PATH"
if [[ ! -d $release ]]; then
  mkdir "$stage/tree"
  tar -xf - -C "$stage/tree"
  (
    cd "$stage/tree"
    version=$(node -p 'require("./package.json").engines.pnpm')
    npx --yes --package "pnpm@$version" -- pnpm install --prod --frozen-lockfile
  )
  mv -T -- "$stage/tree" "$release"
else
  cat >/dev/null
fi
previous=$(readlink current || :)
ln -s -- "$release" "$stage/link"
ln -s ../../shared/.env "$stage/env-link"
mv -Tf -- "$stage/env-link" "$release/.env"
mv -Tf -- "$stage/link" current
if ! pm2 reload "$app"; then
  if [[ -n $previous ]]; then
    ln -s -- "$previous" "$stage/link"
    mv -Tf -- "$stage/link" current
    pm2 reload "$app"
  else
    rm -f current
  fi
  exit 1
fi
# Retain the active revision and the three most recently built alternatives.
count=0
while read -r _ name; do
  [[ $name =~ ^[0-9a-f]{40}$ && $name != "$revision" ]] || continue
  ((++count <= 3)) || rm -rf -- "releases/$name"
done < <(find releases -mindepth 1 -maxdepth 1 -type d -printf '%T@ %f\n' | sort -nr)
