#!/usr/bin/env bash
# Runs every tests/test_*.sh; exits nonzero if any file fails.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
rc=0
for f in test_*.sh; do
  printf '== %s\n' "$f"
  bash "$f" || rc=1
done
exit $rc
