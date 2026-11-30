#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
project="shared-storage-$(date +%s)-$$"
d(){ docker compose --project-name "$project" "$@"; }
trap 'd down -v >/dev/null 2>&1 || true' EXIT
d run --rm -T initialize
written=$(d run --rm -T writer)
readback=$(d run --rm -T reader)
test "$written" = "$readback"
d run --rm -T unrelated
echo 'PASS: distinct non-root containers shared one local file with matching SHA-256, and unrelated UID was denied'
