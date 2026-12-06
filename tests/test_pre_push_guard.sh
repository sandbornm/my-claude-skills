#!/usr/bin/env bash
# Proves the pre-push guard against real `git push` into throwaway repos.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

GOOD=1+sandbornm@users.noreply.github.com
BAD=someone-else@example.invalid

# A bare "remote" and a working clone with the guard installed as its pre-push hook.
# The remote URL is a local path; the config below maps it to the sandbornm identity.
setup() {
  git init -q --bare -b main "$TMP/remote.git"
  git init -q -b main "$TMP/work"
  cd "$TMP/work"
  git config user.name Tester
  git config user.email "$GOOD"
  git remote add origin "$TMP/remote.git"
  ln -s "$ROOT/bin/pre-push-guard" .git/hooks/pre-push
  cat >"$TMP/identities.conf" <<CONF
identity sandbornm *sandbornm@users.noreply.github.com
remote */remote.git sandbornm
CONF
  export AGENTKIT_IDENTITY_CONF=$TMP/identities.conf
}
commit() { # <file> [content]
  printf '%s\n' "${2:-$1}" >"$1"
  git add "$1"
  git commit -q -m "add $1"
}
remote_head() { git --git-dir="$TMP/remote.git" rev-parse --verify -q "refs/heads/$1" || echo none; }

test_clean_push_is_allowed() {
  setup
  commit a.txt
  capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
  assert_eq "$(git rev-parse main)" "$(remote_head main)" "remote main"
}

test_wrong_author_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  git -c user.email="$BAD" commit -q --allow-empty -m "wrong author"
  capture git push origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "author <$BAD> is not an allowed identity" "message"
  assert_eq "$(git rev-parse main~1)" "$(remote_head main)" "remote main unchanged"
}

test_wrong_committer_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  GIT_COMMITTER_EMAIL=$BAD git commit -q --allow-empty -m "wrong committer"
  capture git push origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "committer <$BAD> is not an allowed identity" "message"
}

test_wrong_identity_on_a_new_branch_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  git checkout -q -b feature
  git -c user.email="$BAD" commit -q --allow-empty -m "wrong author"
  capture git push origin feature
  assert_eq 1 "$status" "exit status"
  assert_eq none "$(remote_head feature)" "feature not pushed"
}

test_remote_with_no_config_line_skips_identity() {
  setup
  printf 'identity sandbornm *sandbornm@users.noreply.github.com\nremote */elsewhere.git sandbornm\n' >"$TMP/identities.conf"
  git config user.email "$BAD"
  commit a.txt
  capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
}

test_multiple_allowed_identities_are_accepted() {
  setup
  printf 'identity sandbornm *sandbornm@users.noreply.github.com\nidentity other *+other@users.noreply.github.com\nremote */remote.git other sandbornm\n' >"$TMP/identities.conf"
  commit a.txt
  git -c user.email=9+other@users.noreply.github.com commit -q --allow-empty -m "second identity"
  capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
}

test_missing_identity_config_is_blocked() {
  setup
  export AGENTKIT_IDENTITY_CONF=$TMP/does-not-exist.conf
  commit a.txt
  capture git push origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "identity config not readable" "message"
}

test_planted_secret_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  commit notes.txt "token = $(fake_secret)"
  capture git push origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "gitleaks found a possible secret" "message"
  assert_contains "$out" "leaks found: 1" "gitleaks's own finding"
  assert_contains "$out" "github-pat" "gitleaks rule that fired"
  assert_not_contains "$out" "$(fake_secret)" "output (secret must be redacted)"
  assert_eq "$(git rev-parse main~1)" "$(remote_head main)" "remote main unchanged"
}

test_secret_already_on_the_remote_is_not_rescanned() {
  setup
  commit a.txt
  commit notes.txt "token = $(fake_secret)"
  AGENTKIT_SKIP_GITLEAKS=1 git push -q origin main 2>/dev/null
  commit b.txt
  capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
}

test_missing_gitleaks_fails_closed() {
  setup
  commit a.txt
  export AGENTKIT_GITLEAKS_BIN=gitleaks-that-is-not-installed
  capture git push origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "gitleaks is not installed" "message"
  assert_eq none "$(remote_head main)" "nothing pushed"
}

test_skip_gitleaks_override_is_explicit_and_loud() {
  setup
  commit a.txt
  export AGENTKIT_GITLEAKS_BIN=gitleaks-that-is-not-installed
  AGENTKIT_SKIP_GITLEAKS=1 capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
  assert_contains "$out" "not scanning for secrets" "warning"
}

test_force_push_to_main_is_blocked() {
  setup
  commit a.txt
  commit b.txt
  git push -q origin main
  local before
  before=$(remote_head main)
  git reset -q --hard HEAD~1
  commit c.txt
  capture git push --force origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "force-push to refs/heads/main is blocked" "message"
  assert_eq "$before" "$(remote_head main)" "remote main unchanged"
}

test_force_push_when_remote_tip_is_unknown_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  git clone -q "$TMP/remote.git" "$TMP/other"
  (
    cd "$TMP/other"
    git config user.name Tester
    git config user.email "$GOOD"
    commit theirs.txt
    git push -q origin main 2>/dev/null
  )
  commit mine.txt
  capture git push --force origin main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "fetch first" "message"
}

test_delete_main_is_blocked() {
  setup
  commit a.txt
  git push -q origin main
  capture git push origin :main
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "deleting refs/heads/main is blocked" "message"
  assert_eq "$(git rev-parse main)" "$(remote_head main)" "remote main still there"
}

test_remote_default_branch_is_protected() {
  setup
  git checkout -q -b trunk
  commit a.txt
  commit b.txt
  git push -q origin trunk
  git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
  git reset -q --hard HEAD~1
  commit c.txt
  capture git push --force origin trunk
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "force-push to refs/heads/trunk is blocked" "message"
}

test_force_push_to_a_feature_branch_is_allowed() {
  setup
  commit a.txt
  git push -q origin main
  git checkout -q -b feature
  commit b.txt
  git push -q origin feature
  git reset -q --hard HEAD~1
  commit c.txt
  capture git push --force origin feature
  assert_eq 0 "$status" "exit status ($out)"
  assert_eq "$(git rev-parse feature)" "$(remote_head feature)" "remote feature"
}

test_fast_forward_to_main_is_allowed() {
  setup
  commit a.txt
  git push -q origin main
  commit b.txt
  capture git push origin main
  assert_eq 0 "$status" "exit status ($out)"
}

test_protected_rewrite_override_is_explicit() {
  setup
  commit a.txt
  commit b.txt
  git push -q origin main
  git reset -q --hard HEAD~1
  commit c.txt
  AGENTKIT_ALLOW_PROTECTED_REWRITE=1 capture git push --force origin main
  assert_eq 0 "$status" "exit status ($out)"
  assert_contains "$out" "allowing protected-branch rewrite" "warning"
}

run_tests
