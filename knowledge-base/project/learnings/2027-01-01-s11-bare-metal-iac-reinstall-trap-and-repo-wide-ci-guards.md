---
title: "Stage-0 Spike S11 Bare-Metal IaC Reinstall Trap, Dual-Period Pricing, and Repo-Wide CI Guard Landmines"
date: 2027-01-01
category: architecture-patterns
tags:
  - s11-kvm-eu-iac
  - adr-355
  - scaleway
  - hetzner-robot
  - terraform
  - semgrep
  - repo-wide-guards
module: apps/web-platform/test/s11-kvm-eu-iac-spike
---

# Learning: Stage-0 Spike S11 Bare-Metal IaC Reinstall Trap, Dual-Period Pricing, and Repo-Wide CI Guard Landmines

## Problem

While designing, implementing, and reviewing Stage-0 Spike S11 (`#9866`, Epic `#9842`, `ADR-355`) at strictly `$0.00` incremental spend (quarantined offline bare-metal IaC conformance harness under `apps/web-platform/test/s11-kvm-eu-iac-spike/`), five high-signal architecture, security, and CI-guard traps surfaced:

1. **Scaleway `reinstall_on_config_changes = true` does NOT reinstall on `cloud_init` edits alone:** Scaleway's `scaleway_baremetal_server` provider triggers reinstalls on `ssh_key_ids`, `user`, `password`, and `os` changes, not `cloud_init`. Relying on `reinstall_on_config_changes = true` alone silently breaks `hr-prod-host-config-change-immutable-redeploy`. Furthermore, Scaleway `ListOffers` returns TWO entries per offer (`hourly` and `monthly`), and atomic destroy-before-create `replace_triggered_by` requires `subscription_period = "hourly"` (`$315.04/mo` VAT-incl. 24×7, CTS `52.6%` at `N=1`, viable at `N >= 2`), whereas `monthly` (`$168.47/mo` 12m amort.) requires an OS-reinstall workflow instead of destroy/replace.
2. **Steady-state Terraform `lifecycle { precondition }` blocks can wedge no-op plans when bare-metal stock later drops to `"empty"`:** Placing `data.scaleway_baremetal_offer.kvm.stock != "empty"` in a resource `precondition` guards initial creation, but Terraform also evaluates preconditions on steady-state no-op updates. Any Gate `P4` promotion must pair/scope stock enforcement with CI plan-JSON preflight filtered to `.change.actions | index("create")`.
3. **Six repo-wide CI static guards aggressively scan quarantined `apps/web-platform/test/` files and `ADR-355`:**
   - `repo-wide-containment.test.ts` bans literal repo-root helper tokens and 3+ consecutive `..` hops even in comments.
   - `r2-p4-fence.test.sh` bans bare `terraform init` without `-backend=false` on any non-`//` line (including JSDoc `*` lines).
   - `bwrap-test-wrapper.test.ts` flags literal Claude SDK package tokens anywhere in non-allowlisted test files.
   - `r2-legacy-endpoint-shrink.test.ts` scans all `.ts` files for literal `r2.cloudflarestorage.com` and the legacy R2 account ID.
   - `lint-cve-safe-status.py` flags weak status words such as `"fixed"` (even `"Fixed COGS"`) anywhere in the same contiguous markdown table as `S6`'s tracked advisory ID (`ADR-322`).
   - `review-scan-gate.sh` (Semgrep `detect-non-literal-regexp`) flags `new RegExp(...)` even on `.source` forwarding or Vitest `.toThrow(new RegExp(...))`.
4. **`String.prototype.localeCompare` breaks cross-host deterministic SHA-256 hashing:** Replacing `Object.keys().sort()` with `Object.entries().sort(([a], [b]) => a.localeCompare(b))` during TypeScript cast cleanup introduces host ICU/OS locale ordering variance (`LC_ALL=C` vs. `en_US.UTF-8`).
5. **Escaping only the first dot in dynamic `..` regexes (`\..`) creates a wildcard false positive:** Writing `\\${DOT_DOT}` where `DOT_DOT = ".."` produces `\..`, which matches `.a` and `.b` instead of literal `..`.

## Solution

1. **Enforce `replace_triggered_by = [terraform_data.cloud_init_hash]` + dual-period stock preflight + honest dual-model economics:** `iac-prototype.ts` requires `terraform_data.cloud_init_hash` hashing `local.rendered_cloud_init` and `replace_triggered_by` on every `scaleway_baremetal_server`, `stock-preflight.ts` requires and filters by `subscriptionPeriod: "hourly" | "monthly"`, and `candidate-matrix.ts` / `s11-kvm-eu-iac-results.md` / `ADR-355` report both Scaleway hourly (`$315.04/mo` VAT-incl.) and monthly (`$168.47/mo` VAT-incl. 12m amort.) models alongside live `expenses.md` `cpx32` pricing (`$41.00/mo` VAT-incl.) and the Gate `P4` create-only plan-JSON preflight requirement.
2. **Assemble negative guard needles dynamically and keep regexes strictly literal:** In `boundary-guard.test.ts`, assemble forbidden needles at runtime, escape both dots via `ESC_DOT_DOT = ["\\.", "\\."].join("")` (verified by benign `[".a", ".b", ".c"]` negative control), use literal `/.../` regexes in all runtime modules, and use Vitest `.toThrow(string)` instead of `new RegExp(...)`.
3. **Use deterministic UTF-16 code-unit sort in canonical serializers:** Replace `a.localeCompare(b)` with `(a < b ? -1 : a > b ? 1 : 0)` in `sortKeysCanonical`.
4. **Keep `ADR-355` Status Summary wording free of CVE weak terms:** Use `"Standing Platform COGS"` instead of `"Fixed COGS"` inside the `ADR-355` Stage-0 Status Summary table.

## Session Errors

1. **S10 Phase B (`#9865`) host contention:** Run 1 spiked `loadavg 6.05 -> 27.34` mid-run (`CONTENDED-INVALID`), and pre-launch checks 1–3 remained `>= 8.0`, requiring clean teardown of draft PR `#15090` and pivot to S11 (`#9866`).
   **Prevention:** Check `1-min loadavg < 8.0` before launching latency-sensitive live benchmarks and enforce the bounded pre-launch check limit before pivoting.
2. **`source-scan.ts › overlay()` arity mismatch:** Initial `boundary-guard.test.ts` passed 2 arguments to 1-argument `overlay(planted)`, causing 4 mutation rows to fail.
   **Prevention:** Read helper signatures in `test/approval/source-scan.ts` before invoking them or wrap with a typed local `overlayReader(base, planted)`.
3. **`bwrap-test-wrapper.test.ts` flagged SDK literal in `boundary-guard.test.ts`:** A string needle naming the Claude SDK tripped the repo-wide bwrap census guard.
   **Prevention:** Enforce external package allowlists (`SPIKE_ALLOWED_RUNTIME_PACKAGES`) rather than embedding forbidden SDK package literals in spike test files, and run `bwrap-test-wrapper.test.ts` before pushing.
4. **`terraform fmt -check` alignment mismatch on `main.tf`:** Attributes above `endpoints = {` were aligned with attributes below it, failing `terraform fmt -check`.
   **Prevention:** Run `runTerraformFmtCheck` against the synthesized `os.tmpdir()` directory immediately after writing HCL templates.
5. **Next.js `ProcessEnv` type required `NODE_ENV`:** `tsc --noEmit` rejected the minimal `spawnSync` `env` object in `iac-prototype.ts` lacking `NODE_ENV`.
   **Prevention:** Always include `NODE_ENV: "test"` in custom `spawnSync` `env` objects under `apps/web-platform/` and run `tsc --noEmit --incremental false`.
6. **`tsc --noEmit` OOM-killed (`137`) at 4 GiB heap under shared-host load:** Running `tsc` alongside concurrent workers exceeded 4 GiB heap.
   **Prevention:** Run `NODE_OPTIONS="--max-old-space-size=6144" ./node_modules/.bin/tsc --noEmit --incremental false` isolated from heavy parallel suites.
7. **`lint-cve-safe-status.py` flagged `"Fixed COGS"` in `ADR-355`:** The word `"Fixed"` in the same contiguous markdown table as `S6`'s tracked advisory ID matched `WEAK_TERMS` (`ADR-322`).
   **Prevention:** Never use `WEAK_TERMS` anywhere in the `ADR-355` Status Summary table; always stage/track new files and run `python3 -I scripts/lint-cve-safe-status.py` after editing `ADR-355` or any learning doc.
8. **Semgrep `detect-non-literal-regexp` fired on `iac-prototype.ts` and `s11-evaluator.test.ts`:** `new RegExp(headerRe.source, flags)` and `new RegExp(\`CLO C2...\`)` triggered SAST findings.
   **Prevention:** Use `/g` regex literals with `lastIndex = 0` + `matchAll` and string-based Vitest `.toThrow(...)` assertions, then verify `review-scan-gate.sh` reports `findings=0`.
9. **Locale-dependent `localeCompare` in `sortKeysCanonical`:** Cast cleanup introduced `a.localeCompare(b)` in canonical SHA-256 serialization (caught by fix-round `typescript-reviewer`).
   **Prevention:** Always use UTF-16 code-unit comparison `(a < b ? -1 : a > b ? 1 : 0)` for canonical JSON hashing.
10. **`resolveModuleFile` runtime `undefined` vs. TS `string | null`:** Narrowing only `resolved === null` threw `TypeError` on `undefined` in `boundary-guard.test.ts`.
    **Prevention:** Guard both `resolved === null || resolved === undefined` when interacting with loosely typed helper returns and re-run both Vitest and `tsc` after narrowing edits.
11. **Stray untracked file `24` at worktree root:** Left behind during local shell testing and caught by the Fresh-Eyes Verification Seat.
    **Prevention:** Always inspect `git status --short` for untracked files before committing and before shipping.
12. **Transient GitHub HTTPS TLS EOF / connection reset on `git push`:** Two pushes aborted with SSL/peer-reset errors before succeeding under `git -c http.version=HTTP/1.1 push`.
    **Prevention:** Retry transient GitHub HTTPS resets with `-c http.version=HTTP/1.1` when default HTTP/2 transport drops.
