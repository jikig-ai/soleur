---
title: A withhold-by-stem loader needs every spelling and every carrier, and the review found each one separately
date: 2026-12-17
category: security-issues
module: .github/actions/infra-credentials (Tier-B loader), tests/scripts/test-infra-privileged-tier-census.sh, relay-inngest-flip-read-token.sh
tags: [adr-241, tier-b, doppler, loader, withhold, census, relay, review-fix-rounds]
issue: 12158
pr: 14328
---

# Learning: a withhold-by-stem loader needs every spelling and every carrier

## Problem

PR #14328 (#12158 D2-3, PR 1) made the inngest flip-read Doppler token seedable into
`soleur-infra-privileged/prd` (Tier B). The loader must keep the token out of every job that has not
opted in, while it is still being seeded. The first version withheld the exact key name. Fifteen P2 findings across a
12-seat panel and two fix rounds came down to one thing: what counts as "the token" is wider than one
name.

- **Spelling.** Case variants (`inngest_flip_read`), suffixes (`…_NEXT`), and aliases all carry the
  same value under a different name. The fix was to withhold every key that contains the stem
  `INNGEST_FLIP_READ`, with an ASCII case fold under `LC_ALL=C`, plus an `_aliased` verdict when
  another key holds the same value.
- **State.** "withheld" alone could not tell apart *the canonical key held a value* and *only a copy
  held one*. The new `withheld_copy` state lets an operator see which.
- **Carrier.** The census matched `with:` keys case-sensitively, so `Inngest-Flip-Read-Token: true`
  bypassed it. The fix was `with_ci()` plus `ci_key.upper()`.
- **Consumer.** `battery-owed.sh` INFRA_RE did not list the loader path, so a loader-only diff
  would not owe the full battery (ARCH-F1).
- **Relay.** The `verify` stage ignored in-flight runs. It now fails closed.

## Solution

- Withhold by the stem, under the case fold, in both loader loops. Report a four-value state:
  `delivered`, `withheld`, `withheld_copy`, `absent`.
- Delivery is opt-in only (`inngest-flip-read-token: true`, Tier-B arm). The census pins
  `IFR_OPTIN_EXPECTED` as empty until PR 2.
- The relay script is a durable v2 operator script beside the root, not in the spec dir. D2-2's relay
  had been broken by the ship-time KB archive move. The owner seed is the stage chain
  `preflight → relay-tierb-secret (plan) → --apply --plan-digest → verify`.

## Key Insight

When a guard withholds a secret *by name*, the property is "no carrier of this value reaches an
un-opted job". A name is one carrier among several. List the carriers before you write the
withhold: spellings, case, aliases holding the same value, a key that matches only case-insensitively,
and every consumer path list that must name the new file. Each review seat found one carrier. The
complete map would have been one structural-enumeration pass.

## Session Errors

1. **Hook and lint rejections in plan and work** (an issue label, the wording of a Doppler
   command, the shape of a technical-ruling gate, a guard-contract row floor, an encryption-posture
   lint invocation). Recovery: each was fixed in-session. **Prevention:** none needed. The hooks
   did their job.
2. **Rebase conflicts with main.** Recovery: resolved as unions of both sides. **Prevention:** run
   `git merge-tree` before the panel (already a review step).
3. **ARCH-F1, the loader was missing from `battery-owed.sh` INFRA_RE.** Recovery: added
   (b00f64e9a8). **Prevention:** when a PR adds a file under `.github/actions/`, grep every path-list
   consumer (`battery-owed.sh`, `test-affected-paths.sh`) for its sibling directory.
4. **A process-kill loop matched my own shell.** Recovery: it killed only my own processes.
   **Prevention:** match on a PID recorded at spawn, never on `pgrep -f` with a pattern that the
   killing command line also contains.
5. **The loader suite timed out under host load.** Recovery: a re-run passed 610/0.
   **Prevention:** give long suites `timeout -k 5 900` when the host is shared.
6. **The local affected gate refused (rc 4).** Recovery: the runner edit forced full mode while
   sibling full-gate runs were in flight. CI's full battery at ready is the gate. **Prevention:**
   already covered. rc 4 is not a pass, and was not reported as one.
7. **The `Reviewed-*` trailers were emitted only at review synthesis, after the fix rounds.**
   Recovery: both trailers were emitted, then pushed. **Prevention:** already enforced by ship's
   trailer gate.
8. **The Review-Evidence comment was blocked by the unpushed-commits hook.** Recovery: ran the
   secret scan, pushed, then posted. **Prevention:** already enforced by the hook. Push before the
   evidence post.
9. **A false QA alarm on AC9: a grep keyed on the dir stem matched the corrected archive path.**
   Recovery: re-ran the AC's exact live-path string (0 hits) and confirmed the archived target
   exists. **Prevention:** check an AC with the exact string it names, never a looser substring
   (qa Notes: "tick an AC only by running the command it names").
10. **Seat count: 13 seats returned, but the trailer recorded 12/12.** structural-enumeration was
    not counted. Recovery: disclosed in the evidence comment, and the format check printed
    `seat-count=unchecked`. **Prevention:** pass `--agents-ran` from the spawn records, not from
    the planned roster.
