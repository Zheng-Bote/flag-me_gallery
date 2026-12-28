#!/usr/bin/env bash
# Alle Rust-Services müssen denselben Stand von service-core und
# flagme-contracts nutzen (AD-48). Verglichen wird der Commit in Cargo.lock.
set -euo pipefail

[[ $# -ge 2 ]] || { echo "Aufruf: same-versions.sh <repo-ordner> <repo-ordner> …" >&2; exit 2; }

source_of() { # <crate> <Cargo.lock>
  awk -v name="name = \"$1\"" '
    $0 == name { found = 1 }
    found && /^source = / { gsub(/^source = "|"$/, ""); print; exit }
    /^$/ { found = 0 }' "$2"
}

failed=0
for crate in flagme-service-core flagme-contracts; do
  expected=""
  for dir in "$@"; do
    source="$(source_of "$crate" "$dir/Cargo.lock")"
    [[ -n "$source" ]] || { echo "FEHLER: $crate fehlt in $dir/Cargo.lock"; failed=1; continue; }
    echo "$(basename "$dir"): $crate ${source##*/}"
    expected="${expected:-$source}"
    [[ "$source" == "$expected" ]] || { echo "FEHLER: $(basename "$dir") nutzt einen anderen Stand von $crate"; failed=1; }
  done
done
exit "$failed"
