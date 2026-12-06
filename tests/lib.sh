#!/usr/bin/env bash
# Tiny test harness: define functions named test_*, then call run_tests.
# Each test runs in its own subshell with a scratch directory and an isolated
# git/HOME environment, so nothing touches the real machine.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
export ROOT

# Safe to build a secret-shaped string at run time; the source never holds it whole.
fake_secret() { printf '%s%s' 'ghp_' 'xK9mQ2vL7bR4nT8cW3yZ6pD1fH5jS0aGeU2i'; }

isolate_env() {
  TMP=$(mktemp -d)
  export TMP
  export HOME=$TMP/home
  mkdir -p "$HOME"
  export GIT_CONFIG_GLOBAL=$TMP/gitconfig
  export GIT_CONFIG_NOSYSTEM=1
  : >"$GIT_CONFIG_GLOBAL"
  unset AGENTKIT_SKIP_IDENTITY AGENTKIT_SKIP_GITLEAKS AGENTKIT_ALLOW_PROTECTED_REWRITE \
    AGENTKIT_IDENTITY_CONF AGENTKIT_GITLEAKS_BIN
}

assert_eq() { # <expected> <actual> <what>
  if [[ $1 != "$2" ]]; then
    printf '    expected %s: %s\n    actual:   %s\n' "$3" "$1" "$2"
    exit 1
  fi
}
assert_contains() { # <haystack> <needle> <what>
  if [[ $1 != *"$2"* ]]; then
    printf '    expected %s to contain: %s\n    got: %s\n' "$3" "$2" "$1"
    exit 1
  fi
}
assert_not_contains() { # <haystack> <needle> <what>
  if [[ $1 == *"$2"* ]]; then
    printf '    expected %s not to contain: %s\n    got: %s\n' "$3" "$2" "$1"
    exit 1
  fi
}

# Runs a command, capturing combined output in $out and status in $status.
# shellcheck disable=SC2034 # read by the test files that source this one
capture() {
  set +e
  out=$("$@" 2>&1)
  status=$?
  set -e
}

run_tests() {
  local failed=0 total=0 t rc
  for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
    total=$((total + 1))
    # Not inside an `if`: bash switches `set -e` off in conditional contexts.
    set +e
    (
      set -euo pipefail
      isolate_env
      trap 'rm -rf "$TMP"' EXIT
      "$t"
    )
    rc=$?
    set -e
    if [[ $rc -eq 0 ]]; then
      printf 'PASS  %s\n' "$t"
    else
      printf 'FAIL  %s\n' "$t"
      failed=$((failed + 1))
    fi
  done
  printf '%d tests, %d failed\n' "$total" "$failed"
  [[ $failed -eq 0 ]]
}
