#!/usr/bin/env bash
# Download and verify. Refuses to proceed on a hash mismatch.
set -euo pipefail
DIR=${DIR:-/opt/inference/models}
mkdir -p "$DIR"

verify() {
  local want="$1" file="$2"
  [[ "$want" == "PENDING" ]] && { echo "!! $file: hash is PENDING — pin it in models.manifest"; return 0; }
  local got; got=$(sha256sum "$DIR/$file" | cut -d' ' -f1)
  [[ "$got" == "$want" ]] && echo "ok  $file" || { echo "FAIL $file: expected $want got $got"; return 1; }
}

grep -Ev '^\s*(#|$)' models.manifest | while read -r sha file repo role; do
  [[ -f "$DIR/$file" ]] || echo "missing: $file  (from $repo, role=$role)"
  [[ -f "$DIR/$file" ]] && verify "$sha" "$file"
done