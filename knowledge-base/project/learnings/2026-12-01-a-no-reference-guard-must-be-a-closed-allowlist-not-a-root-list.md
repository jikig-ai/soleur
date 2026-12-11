---
title: "A 'nothing references X' guard must be a closed allowlist over tracked files, not a grep of hand-picked roots"
date: 2026-12-01
category: test-failures
tags: [guard-test, scope-guard, ghcr, package-visibility, merge-effect, attestation, review-panel]
module: apps/web-platform/test/infra/iron-proxy-image-pin.test.ts
issue: 11637
pr: 13316
---

# Learning: a "nothing references X" guard must be a closed allowlist

## Problem

PR-2 of #11637 pinned the iron-proxy image by digest. Gate A-5 says no production configuration may
reference the image before PR-3. Guard 3 enforced it with a literal `/iron-?proxy/i` grep over seven
hand-listed roots (`server`, `lib`, `supabase`, `infra/*.tf`, `infra/cloud-init-*.yml`, two scripts).
The author ran a 28-row mutation matrix, and every row came back red or green as intended.

The review panel showed the guard covered far less than its name. Edits that passed it:

- the web-host user_data `infra/cloud-init.yml`, which the `cloud-init-*` glob does not match;
- `ci-deploy.sh`, `egress-gateway-bootstrap.sh`, module `.tf` below the top directory, `*.service`
  units, the Dockerfile, and the deploy workflows;
- the spellings `iron_proxy` and digest-only, which the regex does not match.

The DPIA memo and the provenance file both said "a guard test fails if any [production config] does".
Two legal records therefore carried a claim stronger than the code.

The same panel found three more claims that one command would have refuted:

- **"Merging changes no registry state."** Any `apps/web-platform/**` path fires
  `web-platform-release.yml`, which publishes a patch release.
- **"GHCR is zot's restore source."** The image is not in `REQUIRED_PINS` in
  `scripts/registry-pull-path-health.sh`.
- **"The image holds no personal data."** The upstream SLSA provenance attestation carries the
  release actor's login and the commit authors' emails (#13322).

## Solution

- **Guard 3:** a closed set. `git grep -lIiE 'iron[^a-z0-9]{0,3}proxy|<pin hex>'` over the tracked tree must
  equal a reviewed allowlist (exact files plus `knowledge-base/` and the spike directory).
  - Every allowlist entry must still hit, so the list cannot go stale.
  - No allowlisted path may be production configuration, except the pin file, the mirror workflow, and test files (`*.test.sh`, `*.test.ts`), which never ship to a host.
  - On its first run it caught the author's own new mention, in the crane parity test.
- **Guard 2:** compare exact literals: each job's `if`, permissions deep-equal, `environment`, and the
  dispatch default. Each job must have exactly one engine step, and its run text must start with
  `set -euo pipefail` and contain no `||`, `set +e`, `exit 0` or continuation line. Each engine step
  must be followed by a completion-line step that has no `if`.
- **Visibility:** read the GHCR package visibility before the push (404 proceeds; an existing public
  package fails) and right after it. GitHub cannot make a public package private again, so a check
  after the push only detects. Guard 2b pins the order of those calls in the engine.
- **Records:** corrected each claim in place within the PR, with a CLO ruling where it was legal
  (R-L7 to R-L9).

The 14 mutants the seats reported all go red now.

## Key Insight

A guard's name states a property. A list of roots is an assertion about where the property can be
broken. Name the property ("only reviewed files mention X"), then build its closed set from the
tracked tree, with a staleness check. A mutation matrix written by the author of the root list only
tests inside that list, so it cannot show the gap.

## Session Errors

1. **Guard 1 keepTags regex stopped lazily at the first `] }`.**
   Recovery: anchored on the array's closing line, later replaced by parsing the zot config as JSON.
   **Prevention:** parse structured config with a parser, never a regex.
2. **First push was rejected as non-fast-forward after a local rebase.**
   Recovery: `--force-with-lease=<branch>:<old sha>`.
   **Prevention:** after rebasing a pushed branch, push with a pinned lease.
3. **`gh issue create` was hook-blocked three times (#13319 twice, #13322 once).** The first two
   lacked a milestone and a filing exit; the third lacked a filing exit.
   Recovery: `--milestone`, plus `--label meta/machinery` or `Mandated-By:` on its own line.
   **Prevention:** already hook-enforced; write the milestone and exit into the first call.
4. **The affected gate failed (RC=1) on the new engine.** Causes: lint-shell-capture-exit S1, the
   missing xtrace credential refusal, and curl without `--noproxy '*'`.
   Recovery: fixed in the engine.
   **Prevention:** covered by the gate; run `lint-shell-*` on any new `scripts/*.sh` during work.
5. **Guard 3 scanned hand-listed roots** (the P1 above).
   Recovery: closed allowlist.
   **Prevention:** plan sharp-edges bullet (routed).
6. **The Merge Effect said "no registry state changes"**, but a web-platform release fires.
   Recovery: corrected in the plan and PR body.
   **Prevention:** ship's `merge-effect-class.sh` classifies this; at plan time, read every matched
   workflow's inner change gate.
7. **Wrong epic cite (#9842, taken from the brief) and #6425 cited for an unrelated claim.**
   Recovery: #9601 and #9543, as #11637 states; #6425 dropped.
   **Prevention:** cite the parent issue's own links, never the brief's.
8. **"zot restores from GHCR" and "the image holds no personal data" were written as fact.**
   Recovery: reworded to future tense; attestation data recorded (R-L7).
   **Prevention:** for each causal or universal sentence added, run the command that would falsify it.
9. **`sed -i` with `#` as the delimiter failed on a pattern containing `#`.**
   Recovery: did the edit in Python.
   **Prevention:** one-off.
10. **`seat-liveness.sh sweep` reported every seat as `crash`.** The seats never registered
    heartbeats; all 9 returned reports.
    **Prevention:** one-off for this session; register seats at spawn when using the liveness ledger.
11. **The legal seat would not write its report file.** Its agent definition forbids writing audit
    findings to files, which conflicts with the review brief.
    **Prevention:** one-off; the hand-back message is the deliverable.

## Tags

category: test-failures
module: iron-proxy image pin guards
