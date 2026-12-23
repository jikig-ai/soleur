---
title: "Terraform 1.10 after_unknown skeletons, literal -target pins, and multi-kind manifest isolation in web-1 management failover"
date: 2026-12-23
category: infrastructure
tags: [terraform, plan-gate, github-actions, command-manifest, rfc-8785, web1-replacement]
issue: "#14081"
pr: "#14592"
---

# Terraform 1.10 `after_unknown` Skeletons, Literal `-target` Pins, and Multi-Kind Manifest Isolation

## Problem

While building the non-destructive Vehicle (2) management failover prerequisite (`PR #14592`, `Ref #14081`), fix-round review and repo-wide CI censuses uncovered four subtle failure classes that synthetic unit tests initially masked:

1. **Terraform 1.10 `after_unknown` nested empty skeletons:** Checking `(.config // false) != false` on `.change.after_unknown` passes synthetic fixtures that omit `after_unknown`, but aborts every real `terraform show -json` plan for nested-block resources (`cloudflare_zero_trust_tunnel_cloudflared_config.web`) because Terraform emits shape-mirrored empty containers (`{"config":[{"ingress_rule":[{"origin_request":[{}]},{},{},{}],"origin_request":[]}]}`) even when zero attributes are unknown.
2. **Multi-kind manifest reachability into mutating workflows:** Admitting a read-only `command.kind: "readback_verify"` (`targets: []`, `saved_plan_sha256: null`) in `scripts/lib/command-manifest.py` without pinning `--expected-kind terraform_saved_plan_apply` at the mutating workflow (`.github/workflows/web1-mgmt-failover.yml`) and inside plan-hash grading allowed a read-only manifest to reach `terraform apply` and empty-out `target_ipv4` on `MGMT_FALLBACK`.
3. **Static workflow censuses on `-target="$var"` and `bash -euo pipefail -c`:** Using `-target="$target"` tripped `plugins/soleur/test/web-host-escrow-preflight-census.test.ts` (`NONLITERAL_ARG_RE`), and `bash -euo pipefail -c` tripped `scripts/lint-bot-synthetic-completeness.sh` because `pipefail` is a non-flag word before `-c`.
4. **Sourcing `bastion-host-replace-gate.sh` in a non-bastion-replacing workflow:** `tests/scripts/test-jump-holder-gate.sh` SW1 marks any workflow that `source`s `bastion-host-replace-gate.sh` as bastion-replacing; invoking `bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan <plan> || exit 1` directly avoids false SW1 classification while satisfying SW2 (C2/F8).

## Solution

- **Recursive leaf check for `after_unknown`:** Evaluate `(.change.after_unknown // {})` with `(type != "object") or ([(.config // {}), (.tunnel_id // false), (.account_id // false) | .. | select(. == true)] | length > 0)` and test both real Terraform 1.10 empty skeletons (must-PASS) and nested `true` leaves / non-object values (must-FAIL).
- **Explicit `--expected-kind` pin + plan-hash kind enforcement:** Added `--expected-kind` to `scripts/lib/command-manifest.py grade`, enforced `command.kind == "terraform_saved_plan_apply"` whenever `--graded-plan-sha256` / `--applied-plan-sha256` are passed, and pinned `--expected-kind terraform_saved_plan_apply` in `preview.grade`, `actuate.verify_approval`, and `actuate.apply`.
- **Literal `-target=` flags & `set -euo pipefail` inside `-c`:** Switched `actuate.plan` to explicit `case` arms with literal `-target="cloudflare_zero_trust_tunnel_cloudflared_config.web"` / `-target="cloudflare_record.app"`, and placed `set -euo pipefail` inside `bash -c '...'` payloads.
- **ADR-193 non-tautological `CASES` conservation:** Kept `CASES=$((CASES + 1))` at call sites / non-terminal assertion wrappers rather than inside `pass()`/`fail()`.

## Session Errors

1. **`technical-ruling-gate.sh --branch` rejected non-canonical `Class` labels (`technical (factual reconciliation)`).**
   **Prevention:** Use exact canonical classes (`technical` or `operator (production-mutating)`) in `decision-challenges.md` and run `technical-ruling-gate.sh --branch` immediately after CTO rulings.
2. **`FORBIDDEN_DIRECT_TOKENS_RE` false-positived on `inputs.route == "ssh"`.**
   **Prevention:** Match command-argument forms (`ssh\s+\S`) rather than bare single-word protocol tokens, and test all canonical route names in positive fixtures.
3. **`test-jump-holder-gate.sh` SW1 flagged `source bastion-host-replace-gate.sh` as bastion-replacing.**
   **Prevention:** In non-bastion-replacing workflows, call `bash "${GITHUB_WORKSPACE}/tests/scripts/lib/bastion-host-replace-gate.sh" connector-guard-plan <plan> || exit 1` directly without `source` (matching `cf-lb-overlay.yml`).
4. **`lint-bot-synthetic-completeness.sh` rejected `bash -euo pipefail -c` (non-flag word before `-c`).**
   **Prevention:** Always pass `bash -c 'case "$-" in *x*) exit 78 ;; esac; set -euo pipefail; ...'` so no non-flag word precedes `-c`.
5. **`web-host-escrow-preflight-census.test.ts` flagged `-target="$target"` as potentially host-creating.**
   **Prevention:** Use literal `-target="<resource>"` arguments in `case` arms for every non-host-creating Terraform workflow, never shell variables.
6. **Fix-round P1 #1: `(.config // false) != false` rejected real Terraform 1.10 nested empty `after_unknown` skeletons.**
   **Prevention:** Inspect `after_unknown` via `.. | select(. == true)` leaf traversal and include a must-PASS Terraform 1.10 nested empty skeleton fixture in every saved-plan gate suite.
7. **Fix-round P1 #2: Admitting `command.kind: "readback_verify"` without `--expected-kind` let a read-only manifest reach `terraform apply`.**
   **Prevention:** Require `--expected-kind` in every mutating workflow step and enforce `command.kind == "terraform_saved_plan_apply"` inside plan-hash binding.
8. **ADR-193 tautological `CASES` increment inside `pass()`/`fail()`.**
   **Prevention:** Increment `CASES` only at call sites or non-terminal assertion wrappers so neutering `fail()` trips `PASS + FAIL != CASES`.
9. **Stray untracked file `24` left in worktree root.**
   **Prevention:** Run `git status -s` before committing and remove any stray untracked scratch artifacts immediately.
