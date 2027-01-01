---
title: "Workflow drift step DOPPLER_TOKEN stripping, jq @tsv IFS tab-collapse, and ADR-193 vacuity-floor construction"
date: 2027-01-01
category: workflow-issues
module: infra-drift-and-followthroughs
tags: [github-actions, doppler, dnssec, jq, shell, adr-193, guard-vacuity-floor]
related_issues: ["#12982", "#15100", "#7797", "#7708"]
---

# Learning: Workflow drift step `DOPPLER_TOKEN` stripping, `jq @tsv` IFS tab-collapse, and ADR-193 vacuity-floor construction

## Problem

While implementing `#12982` (`soleur.ai` DNSSEC re-enablement, PR `#15100`), multi-agent review and repo ratchets surfaced three recurring defect classes in shell drift/follow-through probes and their test suites:

1. **Missing `DOPPLER_TOKEN` env binding under `infra-credentials` strip:** Adding a new step (`soleur_ai_dnssec`) to `.github/workflows/scheduled-terraform-drift.yml` that ran `doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain` without an explicit `env:` block would fail unauthenticated on every live scheduled run, because `.github/actions/infra-credentials/action.yml` strips `DOPPLER_TOKEN` via `META_NAMES` and removes its temp `HOME` on exit. The initial static PyYAML wiring test only inspected `run:` text needles and never checked `env:` or executed the extracted `run:` body under `env -i`.
2. **`jq @tsv` + `IFS=$'\t' read` field shift and `tostring` precedence:** Combining `IFS=$'\t' read -r` with `jq @tsv` collapses consecutive `\t\t` (IFS whitespace) whenever an intermediate field (e.g., `.result.status` when `.result` is `null`) is empty, shifting `.errors[0].code` into the status slot. In addition, `(.errors[0].code | tostring) // "none"` turns `null` into the truthy string `"null"` before `//` evaluates, and `if ! resp=$(...); then curl_rc=$?` always records `curl_rc=0` because `!` negates `$?`.
3. **ADR-193 vacuity-floor and fixture-containment traps in new `*.test.sh` suites:** Binding `MIN_CASES` at the top of a test file instead of flush above the floor `if`, incrementing `CASES` inside verdict helpers (`_ok`/`_fail`), and writing throwaway self-test copies (`_st_rec`) tripped `scripts/guard-vacuity-floor.test.sh` live. Separately, a test helper accepting `local d="$1"` and running `rm -rf "$d"` tripped `fixture-relative-assert.test.sh` (`scan_relative`) until rooted under `$TMPD`.

## Solution

1. **Explicit `env:` binding + Tier-B precedence + `env -i` runtime execution test (T16):** Bound `DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}`, `DOPPLER_PROJECT: soleur`, and `DOPPLER_CONFIG: prd_terraform` on `soleur_ai_dnssec`, preferred `${CF_API_TOKEN:-}` before falling back to `doppler secrets get CF_API_TOKEN --plain`, and added T16 in `tests/scripts/test-soleur-ai-dnssec-drift.sh` to extract the live step `run:` body via PyYAML and execute it under `env -i` with stubbed `terraform`/`doppler`/`curl` across both Tier-B and Doppler-fallback paths.
2. **Newline-delimited non-empty `jq -er` fields + `mapfile -t` + `|| curl_rc=$?`:** Validated `type == "object"`, emitted three guaranteed non-empty newline-delimited tokens (`((.success // false) | tostring)`, explicit `"empty"` status fallback, `((.errors[0].code // "none") | tostring)`), read them with `mapfile -t` asserting `${#fields[@]} -eq 3`, and captured transport failures with `resp="$(...)" || curl_rc=$?`. For DoH JSON parsing, required integer `.Status` via explicit `if (.Status | type) != "number" or (.Status != (.Status | floor)) then error("bad status") else . end` (never `select(...)` inside `[...]`, which silently drops elements to `empty`) and passed JSON to inline Python via stdin (`printf '%s' "$json" | python3 -I -c '...'`, never combining a pipe with a heredoc on FD 0).
3. **Canonical ADR-193 footer + real-helper self-tests + `$TMPD`-rooted helpers:** Incremented `CASES` at every test call site, invoked the real `_report` / `_ok`+`_fail` helpers in self-tests, placed `PASS + FAIL != CASES` conservation before `MIN_CASES=<N>` flush above the floor `if`, rooted `make_scenario()` inside `$TMPD`, and verified `scripts/guard-vacuity-floor.test.sh` (32/32) and `fixture-scan.py` (0 hits) live.

## Key Insight

- Static workflow wiring tests that grep `run:` needles do not verify runner environment contracts (`env:` bindings, `infra-credentials` token stripping, Tier-B fallback); always pair PyYAML `env:` assertions with an `env -i` runtime execution test of the extracted `run:` body.
- Never parse `jq @tsv` with bash `IFS=$'\t' read -r` when any column can be empty, never place `//` after `| tostring`, and never use `select(...)` inside a `jq` array constructor when a missing field must error.
- Always run `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/lib/fixture-scan.py`, and `scripts/lint-infra-no-human-steps.py` locally whenever adding new `*.test.sh` suites or spec decision tables.

## Session Errors

1. **Duplicate `#15037` preflight launch before checking sibling processes:** Started `jump-flip-preflight.sh` while another live session was running it on the same PR; killed duplicate immediately. **Prevention:** Always run `ps -ef` / `collision-precheck.sh` before starting any long-running GitHub-polling preflight script.
2. **Curl stub stdin hang in `soleur-ai-dnssec-12982.test.sh`:** Unconditional `cat >/dev/null` blocked on public curl calls without stdin. **Prevention:** Pass `</dev/null` on non-stdin `curl` calls and gate `cat >/dev/null` in test stubs on `--config -`.
3. **ShellCheck `SC2329` on `red()` helper in `soleur-ai-dnssec-drift.sh`:** Required by `_cf-admin-token.sh` sourcing contract but unused directly. **Prevention:** Annotate contract-required sourced helpers with `# shellcheck disable=SC2329` and run `review-scan-gate.sh` before committing.
4. **Missing `env.DOPPLER_TOKEN` & Tier-B fallback in `scheduled-terraform-drift.yml` (`soleur_ai_dnssec`):** Caught by 6 review seats (P1); fixed in `dbfbce4307` with T16 `env -i` runtime execution. **Prevention:** Execute extracted workflow `run:` bodies under `env -i` with stubbed CLIs in workflow wiring tests.
5. **ADR-193 vacuity-floor regression in `soleur-ai-dnssec-12982.test.sh`:** Caught by `test-design-reviewer` (P1) against `scripts/guard-vacuity-floor.test.sh`; fixed in `dbfbce4307` (32/32 PASS). **Prevention:** Always increment `CASES` at call sites, bind `MIN_CASES` flush above the floor `if`, test real verdict helpers in self-tests, and run `scripts/guard-vacuity-floor.test.sh` before pushing.
6. **`jq @tsv` IFS tab-collapse, `tostring` before `//`, and `if ! ...; then rc=$?` in `soleur-ai-dnssec-drift.sh`:** Caught in review (P2); fixed in `dbfbce4307` with `mapfile -t` and `|| curl_rc=$?`. **Prevention:** Use newline-delimited non-empty `jq -er` fields with `mapfile -t`, keep `//` inside `tostring`, and capture exit codes with `cmd || rc=$?`.
7. **Pipe + heredoc FD-0 collision (`python3 -I - <<'PY'`) and `jq` `select()` array shrinkage:** Caught immediately by unit test C15b; fixed with `python3 -I -c '...'` and explicit `if ... then error(...)`. **Prevention:** Use `python3 -I -c` whenever piping data on stdin, and use explicit `error()` instead of `select()` inside `jq` array constructors.
8. **`fixture-relative-assert.test.sh` 18 hits on `make_scenario()`:** Caught locally before push; fixed by rooting `local d="$TMPD/${raw#"$TMPD/"}"`. **Prevention:** Root every test-fixture directory helper directly in `$TMPD/` and check `fixture-scan.py` locally.
9. **`lint-infra-no-human-steps.py` match on `decision-challenges.md:12`:** Co-occurrence of `operator` and `terraform apply` tripped the lint; reworded to CI push-apply (`591/591 OK`). **Prevention:** Describe CI-applied Terraform changes as CI push-apply rather than naming `terraform apply` beside `operator`.
10. **ShellCheck `SC2337` on `printf '%s' "$var" | grep -q` in `test-soleur-ai-dnssec-drift.sh`:** Caught by `review-scan-gate.sh`; replaced with `grep -q ... <<< "$var"` (`0 findings`). **Prevention:** Use here-strings (`<<<`) when grepping shell variables and run dual `review-scan-gate.sh` after every test edit.
11. **Untracked stray file `24` in worktree root:** Caught by verification pass and deleted (`rm -f 24`). **Prevention:** Always verify `git status --short` is completely clean after verification commands.
12. **Wedged overnight `scripts/test-all.sh --affected` (`task-414`) inside `lint-shell-trace-credential-refusal.test.sh`:** Cancelled cleanly; CI's sharded `Infra Validation`, `CI/test-bun`, `CI/e2e`, `CI/guards-ruleset`, and all 51 non-draft-light checks passed green on PR `#15100`. **Prevention:** Rely on targeted local suites + CI shards when local host contention stalls long-running oracle batteries.

## Tags
category: workflow-issues
module: infra-drift-and-followthroughs
