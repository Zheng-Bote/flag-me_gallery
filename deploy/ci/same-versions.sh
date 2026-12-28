#!/usr/bin/env bash
# Alle Rust-Repos müssen denselben Stand von service-core und flagme-contracts
# nutzen (AD-48). Verglichen werden die Commits in Cargo.lock.
set -euo pipefail

[[ $# -ge 2 ]] || { echo "Aufruf: same-versions.sh <repo-ordner> <repo-ordner> …" >&2; exit 2; }

# Alle Stände eines Crates; „self“, wenn das Repo ihn selbst enthält.
sources_of() { # <crate> <Cargo.lock>
  awk -v name="name = \"$1\"" '
    function done() { if (found) print (source == "" ? "self" : source); found = 0; source = "" }
    /^\[\[package\]\]/ { done() }
    $0 == name { found = 1 }
    found && /^source = / { source = $0; gsub(/^source = "|"$/, "", source) }
    END { done() }' "$2" | sort -u
}

failed=0
for crate in flagme-service-core flagme-contracts; do
  expected=""
  for dir in "$@"; do
    repo="$(basename "$dir")"
    found="$(sources_of "$crate" "$dir/Cargo.lock")"
    [[ -n "$found" ]] || { echo "FEHLER: $crate fehlt in $dir/Cargo.lock"; failed=1; continue; }
    [[ "$found" != self ]] || continue
    while read -r source; do
      echo "$repo: $crate ${source##*/}"
      expected="${expected:-$source}"
      [[ "$source" == "$expected" ]] || { echo "FEHLER: $repo nutzt einen anderen Stand von $crate"; failed=1; }
    done <<<"$found"
  done
done
exit "$failed"
