#!/usr/bin/env bash
# Prüft contracts/: Lint, brechende Änderungen, erzeugter Code (AD-34).
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"

if [[ -e contracts/fbs ]]; then
  echo "FEHLER: contracts/fbs gibt es jetzt, die Prüfung mit flatc --conform gegen den letzten Tag fehlt noch (AD-34)." >&2
  exit 1
fi

tag="$(git tag --list 'contracts-v*' --sort=-v:refname | head -n 1)"
[[ -n "$tag" ]] || { echo "FEHLER: kein Tag contracts-v* vorhanden, checkout mit fetch-depth: 0?" >&2; exit 1; }
# Entpackt statt über buf aus Git gelesen: gilt so auch in flachen oder verlinkten Klonen.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git archive "$tag" contracts/proto | tar -x -C "$work"
old="$work/contracts/proto"

buf lint contracts/proto
buf breaking contracts/proto --against "$old"
echo "ok: nichts bricht gegenüber $tag"

# Gegenprobe: Die Prüfung muss ein entferntes Feld bemerken.
cp -R contracts/proto "$work/broken"
file="$work/broken/flagme/iam/v1/auth.proto"
grep -v 'string link_token = 1;' "$file" >"$file.new"
if cmp -s "$file" "$file.new"; then echo "FEHLER: Gegenprobe ändert nichts" >&2; exit 1; fi
mv "$file.new" "$file"
if buf breaking "$work/broken" --against "$old" >/dev/null 2>&1; then
  echo "FEHLER: buf breaking bemerkt ein entferntes Feld nicht" >&2
  exit 1
fi
echo "ok: ein entferntes Feld wird bemerkt"

(cd contracts/rust && cargo run --quiet --locked -p flagme-contracts-codegen && cargo fmt --all)
if [[ -n "$(git status --porcelain contracts/rust/src/gen)" ]]; then
  git --no-pager diff --stat contracts/rust/src/gen
  echo "FEHLER: contracts/rust/src/gen passt nicht zu contracts/proto" >&2
  exit 1
fi
echo "ok: erzeugter Code ist aktuell"
