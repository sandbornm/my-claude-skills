# agent-kit

Shared home for agent skills and deterministic guardrails, usable by Claude Code, Codex and Grok CLI. It also carries Claude Code plugins: static binary analysis (angr), dynamic binary instrumentation (Frida), network capture analysis (pcap), crash triage, and plain-language editing (unslop).

## Agent kit

Skills are plain folders with a `SKILL.md`, so one checkout can feed Claude Code, Codex and Grok CLI. Rules that must always hold live in scripts, not in prompts.

```mermaid
flowchart LR
  repo["this repo<br/>skills + bin/ + config/"]
  repo -- "symlink per skill<br/>(skills.manifest)" --> claude["~/.claude/skills"]
  repo -- symlink --> codex["~/.codex/skills"]
  repo -- symlink --> grok["~/.grok/skills"]
  repo -- "symlink as pre-push" --> hook["git pre-push hook"]
  hook --> push{"git push"}
  push -- "identity, secrets,<br/>protected branch" --> remote[("remote")]
  doctor["bin/doctor"] -. "read-only check" .-> claude
  doctor -.-> codex
  doctor -.-> grok
  doctor -.-> hook
```

### What belongs here

A script is added only when a rule has been broken twice, or a routine has repeated the same manual steps three times. Every script ships wired to a hook, a CI job or a routine from day one, and with tests. A script nothing calls gets deleted.

### What is here

| Piece | Does |
| --- | --- |
| `bin/pre-push-guard` | Git pre-push hook. Blocks a push whose commits (author or committer) are not an identity allowed for the remote, whose outgoing commits contain a secret (gitleaks, fail-closed), or that force-pushes or deletes `main`, `master` or the remote's default branch. |
| `config/identities.conf` | Which commit identities may push to which remotes. Covers `sandbornm/*` and `momnt-dev/*` only. Edit it to add an address. |
| `bin/doctor` | Read-only check that every skill in `skills.manifest` is symlinked into the three agent folders, the hook git actually runs is this one (per `--repo`, or the global hooks path) and gitleaks is present. Exits 1 with a report. `--skills-only` skips the hook check on purpose. |
| `skills.manifest` | The skills that must reach every agent. |
| `tests/run.sh` | Builds throwaway repos and proves each rule. Needs `git` and `gitleaks`. |

Known limits, by design:

- "Outgoing" means not reachable from a remote-tracking ref or the remote's current tip. Run `git fetch --prune` now and then so a deleted remote branch does not leave a stale ref that hides its commits.
- The default branch is protected through `refs/remotes/<remote>/HEAD`, which `git clone` sets. For a remote added by hand, run `git remote set-head <remote> --auto`. `main` and `master` are always protected.
- A remote that matches no `remote` line in `config/identities.conf` skips the identity check and says so.

Overrides exist for the rare deliberate case. Set them for one command only: `AGENTKIT_SKIP_IDENTITY=1`, `AGENTKIT_SKIP_GITLEAKS=1` (also the only way to push without gitleaks installed) and `AGENTKIT_ALLOW_PROTECTED_REWRITE=1`. The guard prints a warning when one is used. `git push --no-verify` skips every hook; CI and branch protection remain the backstop.

### Install

Nothing here installs itself. Run these once per machine, then run `bin/doctor` with a `--repo` for each guarded repo.

```bash
# 1. Sparse clone: only the folders you link are checked out (same pattern as pstack)
git clone --filter=blob:none --sparse https://github.com/sandbornm/agent-kit.git ~/.local/share/agent-kit
git -C ~/.local/share/agent-kit sparse-checkout set bin config tufte-data-viz

# 2. Link each skill listed in skills.manifest into the three agents
kit=~/.local/share/agent-kit
for agent in claude codex grok; do
  mkdir -p ~/."$agent"/skills
  ln -s "$kit/tufte-data-viz" ~/."$agent"/skills/tufte-data-viz
done

# 3. Install the hook in each repo you want guarded (per repo; touches only .git/hooks)
ln -s "$kit/bin/pre-push-guard" /path/to/repo/.git/hooks/pre-push

# 4. Check the skills and every guarded repo
"$kit/bin/doctor" --repo /path/to/repo --repo /path/to/another
```

Per-repo is the recommended install. It leaves repos that run their own hooks (husky, lefthook) alone: if `.git/hooks/pre-push` or a repo-level `core.hooksPath` already exists, do not overwrite it. A linked worktree shares its main repo's hooks, so hook the main repo once.

To guard every repo on a machine instead, symlink the file into a hooks directory and set a global `core.hooksPath`. That replaces each repo's own `.git/hooks`, so check first that no repo depends on one. `bin/doctor` with no `--repo` checks the global path and fails if none is set; `--skills-only` is for machines that only want the skills.

Skill links are named after the skill folder. If another source already links that name (pstack ships its own `unslop`), keep this repo's copy out of `skills.manifest`.

### Develop

```bash
shellcheck -x bin/* tests/*.sh
tests/run.sh
```

CI runs the same two commands plus a gitleaks scan, with a read-only `GITHUB_TOKEN`.

## Install the Claude Code plugins

Add the marketplace once:

```bash
claude plugin marketplace add sandbornm/agent-kit
```

Then install what you want:

```bash
claude plugin install unslop@my-claude-skills          # plain-language editing
claude plugin install angr-analyzer@my-claude-skills   # static binary analysis
claude plugin install frida-instrument@my-claude-skills # dynamic instrumentation
claude plugin install pcap-analyzer@my-claude-skills   # network capture analysis
claude plugin install crash-triage@my-claude-skills    # crash triage
```

Restart Claude Code afterwards so plugin commands register.

## Plugins

### angr-analyzer

Static binary analysis using angr's Python framework. Decompile executables, recover control flow graphs, find vulnerabilities via symbolic execution, and extract symbols from stripped binaries.

**Prerequisites:** Python 3.8+, `pip install angr`

### frida-instrument

Dynamic binary instrumentation using Frida. Trace function calls at runtime, hook APIs, inspect process memory, enumerate loaded modules, and perform instruction-level tracing on live processes.

**Prerequisites:** Python 3, `pip install frida-tools`

### pcap-analyzer

Network capture analysis for digital forensics and reverse engineering. Extract TCP/UDP streams, DNS queries, HTTP transactions, cleartext credentials, and transferred files. Detect C2 beaconing, port scanning, data exfiltration, and DNS tunneling.

**Prerequisites:** Python 3.8+, `pip install scapy` (optional: install tshark via Wireshark for enhanced features)

### crash-triage

Triage and classify program crashes by bug class and exploitability. Reproduce a crashing input under ASAN/UBSan or a debugger, classify ASAN reports and GDB/LLDB backtraces (memory-bug, segv, ubsan, assertion, trap, leak, …), and emit a severity-ranked verdict with the responsible source frame and a recommended action. Useful for reviewing fuzzer-found crashes and deciding what to report upstream.

**Prerequisites:** Python 3 (stdlib only). For reproduction: the target binary (ideally an ASAN+UBSan build); optionally `gdb` or `lldb` for a backtrace fallback.

### unslop

Plain-language editing for any prose a person will read — docs, READMEs, PR
descriptions, reports, chat replies. Removes eleven recurring tics of
machine-sounding writing: "it's not X, it's Y", borrowed-jargon modifiers
("load-bearing", "byte-identical", "surface area"), stacked nouns, SAT words,
throat-clearing, empty amplifiers, inflated significance, manufactured
profundity, rule-of-three lists, hedge stacks, and question mirroring. Ships a
substitution phrasebook and a grep detector. Keeps numbers, caveats, and genuine
terms of art, and forbids inventing specifics to replace vague ones.

Ships a `/unslop:fix` command alongside the skill:

```
/unslop:fix README.md docs/*.md     # rewrite in place, report each tic removed
/unslop:fix --check CHANGELOG.md    # report only, change nothing
/unslop:fix                         # rewrite the file you last edited
```

The skill itself loads on its own whenever you're writing docs, PR descriptions,
or reports — no command needed. Use `/unslop:fix` when you want to point it at
specific files.

**Prerequisites:** none.

## Standalone skills

Not packaged as plugins. Copy the directory into `~/.claude/skills/` to use.

### tufte-data-viz

Data visualization in the tradition of Edward Tufte: maximize data-ink, erase
chartjunk, direct-label instead of using legends, small multiples.
