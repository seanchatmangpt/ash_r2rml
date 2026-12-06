#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT
#
# Projection sync for ash_r2rml (dev-only): ggen sync run -> sha256 manifest.
# Only priv/graphlaw.pins is projected, from ontology/projection-target.ttl.
#
# Usage: scripts/ggen_sync.sh [--check | --list-projections | --help]
#   (none)              run the sync once, print the sha256 manifest.
#   --check             determinism self-check: sync twice, compare manifests.
#   --list-projections  print every projected path; strictly read-only.
#
# Staging happens only inside run_sync.
# Exit codes: 0 ok, 2 ggen missing, 4 sync failed, 6 non-deterministic, 64 usage.
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECTIONS=(
  priv/graphlaw.pins
)

usage() { echo "usage: scripts/ggen_sync.sh [--check | --list-projections | --help]" >&2; }

manifest() {
  local f
  for f in "${PROJECTIONS[@]}"; do
    if [ -f "$f" ]; then shasum -a 256 "$f"; else printf 'MISSING  %s\n' "$f"; fi
  done | LC_ALL=C sort -k2
}

run_sync() {
  command -v ggen >/dev/null 2>&1 || { echo "REFUSED(tool:ggen-missing)" >&2; exit 2; }
  mkdir -p ontology/.staged
  cp ontology/projection-target.ttl ontology/.staged/projection-target.ttl
  local log
  log=$(mktemp)
  ggen sync run >"$log" 2>&1 || { cat "$log" >&2; rm -f "$log"; echo "REFUSED(sync:failed)" >&2; exit 4; }
  rm -f "$log"
  echo "ggen sync ok"
}
case "${1:-}" in
  "") run_sync; manifest ;;
  --check)
    run_sync; first=$(manifest)
    run_sync; second=$(manifest)
    if [ "$first" != "$second" ]; then
      echo "REFUSED(determinism:differs)" >&2
      exit 6
    fi
    printf '%s\n' "$second"
    echo "determinism ok: two syncs byte-identical"
    ;;
  --list-projections) printf '%s\n' "${PROJECTIONS[@]}" ;;
  -h|--help) usage ;;
  *) echo "REFUSED(usage:unknown-flag $1)" >&2; usage; exit 64 ;;
esac
