#!/usr/bin/env bash
# Proves bin/doctor reports a wired setup as healthy and every kind of drift as a failure.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# A fake repo root (doctor locates the manifest relative to itself) plus a wired-up HOME.
setup() {
  FAKE=$TMP/kit
  mkdir -p "$FAKE/bin" "$FAKE/alpha" "$FAKE/nested/beta"
  cp "$ROOT/bin/doctor" "$ROOT/bin/pre-push-guard" "$FAKE/bin/"
  touch "$FAKE/alpha/SKILL.md" "$FAKE/nested/beta/SKILL.md"
  printf '# comment\nalpha\n\nnested/beta  # trailing comment\n' >"$FAKE/skills.manifest"
  local agent
  for agent in claude codex grok; do
    mkdir -p "$HOME/.$agent/skills"
    ln -s "$FAKE/alpha" "$HOME/.$agent/skills/alpha"
    ln -s "$FAKE/nested/beta" "$HOME/.$agent/skills/beta"
  done
  mkdir -p "$HOME/hooks"
  ln -s "$FAKE/bin/pre-push-guard" "$HOME/hooks/pre-push"
  git config --global core.hooksPath "$HOME/hooks"
  GL=$TMP/stubbin
  mkdir -p "$GL"
  printf '#!/bin/sh\n' >"$GL/gitleaks"
  chmod +x "$GL/gitleaks"
  export PATH=$GL:$PATH
}
doctor() { "$FAKE/bin/doctor" "$@"; }

test_wired_setup_is_healthy() {
  setup
  capture doctor
  assert_eq 0 "$status" "exit status ($out)"
  assert_contains "$out" "All wired." "summary"
  assert_contains "$out" "ok    grok skill beta" "per-agent line"
}

test_missing_skill_link_is_reported() {
  setup
  rm "$HOME/.codex/skills/alpha"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "FAIL  ~/.codex/skills/alpha is missing" "report"
  assert_contains "$out" "ok    claude skill alpha" "other agents still reported ok"
}

test_link_to_somewhere_else_is_reported() {
  setup
  mkdir "$TMP/elsewhere"
  rm "$HOME/.grok/skills/beta"
  ln -s "$TMP/elsewhere" "$HOME/.grok/skills/beta"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "FAIL  ~/.grok/skills/beta points at" "report"
}

test_copied_folder_instead_of_symlink_is_reported() {
  setup
  rm "$HOME/.claude/skills/alpha"
  cp -R "$FAKE/alpha" "$HOME/.claude/skills/alpha"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "exists but is not a symlink" "report"
}

test_missing_agent_skills_directory_is_reported() {
  setup
  rm -rf "$HOME/.codex"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "FAIL  ~/.codex/skills does not exist" "report"
}

test_manifest_entry_without_skill_md_is_reported() {
  setup
  printf 'alpha\nghost\n' >"$FAKE/skills.manifest"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "manifest entry 'ghost' has no SKILL.md" "report"
}

test_two_skills_with_one_name_are_reported() {
  setup
  mkdir -p "$FAKE/other/alpha"
  touch "$FAKE/other/alpha/SKILL.md"
  printf 'alpha\nother/alpha\n' >"$FAKE/skills.manifest"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "two skills named 'alpha'" "report"
}

test_no_repo_and_no_global_hooks_path_fails_instead_of_passing_quietly() {
  setup
  git config --global --unset core.hooksPath
  capture doctor
  assert_eq 1 "$status" "exit status ($out)"
  assert_contains "$out" "hook not checked: pass --repo PATH" "report"
  assert_not_contains "$out" "All wired" "summary"
}

test_skills_only_skips_the_hook_check_on_purpose_and_says_so() {
  setup
  git config --global --unset core.hooksPath
  capture doctor --skills-only
  assert_eq 0 "$status" "exit status ($out)"
  assert_contains "$out" "skip  hook not checked (--skills-only)" "report"
  assert_contains "$out" "All wired (hook not checked)." "summary"
  capture doctor --skills-only --repo "$TMP"
  assert_eq 2 "$status" "exit status for the contradictory flags"
}

test_global_hooks_path_that_is_foreign_makes_a_per_repo_symlink_not_count() {
  setup
  git init -q "$TMP/proj"
  ln -s "$FAKE/bin/pre-push-guard" "$TMP/proj/.git/hooks/pre-push"
  mkdir "$TMP/other-hooks"
  git config --global core.hooksPath "$TMP/other-hooks"
  capture doctor --repo "$TMP/proj"
  assert_eq 1 "$status" "git would run other-hooks, not .git/hooks ($out)"
  assert_contains "$out" "no pre-push hook at $TMP/other-hooks/pre-push" "report names the directory git uses"
  assert_not_contains "$out" "All wired" "summary"
}

test_repo_local_hooks_path_makes_a_per_repo_symlink_not_count() {
  setup
  git config --global --unset core.hooksPath
  git init -q "$TMP/proj"
  ln -s "$FAKE/bin/pre-push-guard" "$TMP/proj/.git/hooks/pre-push"
  mkdir "$TMP/proj/.husky"
  git -C "$TMP/proj" config core.hooksPath .husky
  capture doctor --repo "$TMP/proj"
  assert_eq 1 "$status" "husky-style hooksPath wins ($out)"
  assert_contains "$out" "no pre-push hook at" "report"
  assert_not_contains "$out" "All wired" "summary"
}

test_hook_missing_is_reported() {
  setup
  rm "$HOME/hooks/pre-push"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "no pre-push hook at ~/hooks/pre-push" "report"
}

test_foreign_hook_is_reported() {
  setup
  rm "$HOME/hooks/pre-push"
  printf '#!/bin/sh\nexit 0\n' >"$HOME/hooks/pre-push"
  chmod +x "$HOME/hooks/pre-push"
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "is not this repo's bin/pre-push-guard" "report"
}

test_repo_mode_checks_that_repos_hooks_directory() {
  setup
  git init -q "$TMP/proj"
  git config --global --unset core.hooksPath
  capture doctor --repo "$TMP/proj"
  assert_eq 1 "$status" "exit status without hook"
  assert_contains "$out" "no pre-push hook at" "report"
  ln -s "$FAKE/bin/pre-push-guard" "$TMP/proj/.git/hooks/pre-push"
  capture doctor --repo "$TMP/proj"
  assert_eq 0 "$status" "exit status with hook ($out)"
  assert_contains "$out" "All wired." "summary"
}

test_several_repos_are_each_checked_and_the_unhooked_one_is_named() {
  setup
  git config --global --unset core.hooksPath
  git init -q "$TMP/hooked"
  git init -q "$TMP/bare-of-hooks"
  ln -s "$FAKE/bin/pre-push-guard" "$TMP/hooked/.git/hooks/pre-push"
  capture doctor --repo "$TMP/hooked" --repo "$TMP/bare-of-hooks"
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "ok    pre-push hook at $TMP/hooked/.git/hooks/pre-push" "hooked repo"
  assert_contains "$out" "FAIL  no pre-push hook at $TMP/bare-of-hooks/.git/hooks/pre-push" "unhooked repo"
}

test_worktree_checks_the_shared_hooks_directory() {
  setup
  git config --global --unset core.hooksPath
  git init -q "$TMP/main-repo"
  git -C "$TMP/main-repo" -c user.name=T -c user.email=t@example.invalid commit -q --allow-empty -m init
  git -C "$TMP/main-repo" worktree add -q "$TMP/wt" -b wt-branch
  ln -s "$FAKE/bin/pre-push-guard" "$TMP/main-repo/.git/hooks/pre-push"
  capture doctor --repo "$TMP/wt"
  assert_eq 0 "$status" "exit status ($out)"
}

test_repo_option_without_a_path_is_a_usage_error() {
  setup
  capture doctor --repo
  assert_eq 2 "$status" "exit status"
  assert_contains "$out" "usage:" "message"
}

test_missing_gitleaks_is_reported() {
  setup
  export AGENTKIT_GITLEAKS_BIN=gitleaks-that-is-not-installed
  capture doctor
  assert_eq 1 "$status" "exit status"
  assert_contains "$out" "gitleaks is not on PATH" "report"
}

test_doctor_changes_nothing() {
  setup
  rm "$HOME/.codex/skills/alpha"
  git config --global --unset core.hooksPath
  local before after
  before=$(find "$HOME" -print | sort | md5sum 2>/dev/null || find "$HOME" -print | sort | md5)
  capture doctor
  after=$(find "$HOME" -print | sort | md5sum 2>/dev/null || find "$HOME" -print | sort | md5)
  assert_eq "$before" "$after" "files under HOME"
}

test_this_repos_manifest_points_at_real_skills() {
  # Run the real doctor against an empty HOME: the only manifest complaints allowed are missing links.
  capture "$ROOT/bin/doctor"
  assert_not_contains "$out" "has no SKILL.md" "manifest check"
  assert_not_contains "$out" "two skills named" "manifest check"
}

run_tests
