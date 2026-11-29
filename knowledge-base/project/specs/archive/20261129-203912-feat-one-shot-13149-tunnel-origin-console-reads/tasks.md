---
lane: single-domain
plan: knowledge-base/project/plans/2026-11-29-fix-tunnel-origin-console-reads-plan.md
---

# Tasks: #13149 tunnel-verify console read

## 1. RED

- [x] 1.1 Infradir suite: make the `terraform` stub's `console` arm last-result-only (known lines, quoted patterns, exit 1 on unknown, `STUB_CONSOLE_RAW`); run it, the must-PASS row reds on the unfixed script.
- [x] 1.2 Sweep suite: make `VT_DOPPLER` `run)` answer only the tuple, one line, builtins only.

## 2. GREEN

- [x] 2.1 Edit the "Expected origins" block of `verify-tunnel-ingress-origin.sh` per the plan (tuple, guards, joint annotation; D6 added the rc and encoding checks). No other hunk.
- [x] 2.2 Add fail-closed rows (empty, plain string, two lines, tuple plus junk, bad IP, bad endpoint): non-zero, joint annotation, empty curl log.
- [x] 2.3 Add the real-binary rows (non-canonical values, `env -i`, `STUB_TFROOT`; FAIL if absent under CI, skip and continue locally).
- [x] 2.4 Add mutants M1-M5 (review added M6-M13), each asserting its named observable; raise `G3_FLOOR` (unconditional rows, plus real-binary rows when terraform resolved).

## 3. Verify

- [x] 3.1 Infradir suite (with 1.10.5 and 1.17.2), argv-bearer sweep (`EXPECTED_TESTS`, 833 since #13101), trio census, grep-q pipe guard, `bash -n`, shellcheck on the script.
- [x] 3.2 AC5 sweep grep and AC6 diff scope; hand-run H1 and record it in the PR.
- [x] 3.3 PR #13155 body per AC7.
- [ ] 3.4 Re-read the #12931 merge hold before marking ready, arming or queueing (AC7b).

## 4. Post-merge (read-only)

- [ ] 4.0 (2026-11-29) The merge carries the skip-apply token per the #12931 ruling (AC8b); 4.1 applies to the first apply after the reopen.
- [ ] 4.1 Read the push-triggered apply run log per AC8; reopen #13149 only if "could not resolve" repeats.
