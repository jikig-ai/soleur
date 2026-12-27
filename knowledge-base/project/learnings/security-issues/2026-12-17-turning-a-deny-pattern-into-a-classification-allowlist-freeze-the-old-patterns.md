---
title: Turning a deny pattern into a classification allowlist, freeze the old patterns as a CI check
date: 2026-12-17
category: security-issues
module: apps/keyward (custody audit)
tags: [keyward, custody-audit, allowlist, fail-closed, cloudflare, review-fix-rounds]
issues: ["#13783", "#14322", "#14341"]
---

# Learning: turning a deny pattern into a classification allowlist

## Problem

The keyward custody audit (`apps/keyward/bin/keyward-custody-audit.sh`) decided whether a Cloudflare
permission group or role was dangerous with two case-insensitive regexes (`DANGER`, `DANGER_ROLE`).
Any name the regexes did not match was treated as harmless, so a new Cloudflare group with a
custody capability under an unexpected name passed the audit silently: the guard failed open on
exactly the names it had never seen.

#13783 replaced the regexes with a committed classification file
(`apps/keyward/bin/keyward-custody-names.json`, namespaces `permission_groups` and `roles`, each
split `custody` / `safe`, looked up with exact `has()`); any name not in the file exits 2 before a
verdict.

## Solution

The conversion was simple; keeping it from regressing was not. What the review rounds forced in:

1. **Freeze the old patterns as a regression check.** `old_danger_check` in the test suite carries
   main's `DANGER`/`DANGER_ROLE` byte-for-byte, applies them case-insensitively to every name in
   the file, and requires every match to be `custody`, with an anti-vacuity bound (`>= 48`
   matches). Without it, the move from patterns to a list could silently reclassify a name the old
   guard caught as `safe`, and no other check would notice.
2. **Snapshot the floor, and say what kind of check it is.** `FLOOR` is a snapshot of every custody
   pair at merge (365 pairs), checked as a SUBSET of custody plus a count/sort anti-vacuity check.
   A subset check guards the names present when it was written; a custody name added later is not
   guarded until it is added to `FLOOR`. Three reviewers independently flagged prose claiming the
   floor "holds every custody name": true at merge, false after the next addition.
3. **Keep namespaces in agreement mechanically.** Role names also appear as permission-group names
   in member policies, so every `roles` name is copied into `permission_groups` with the same class,
   and `ns_agree_check` requires roles ⊆ permission_groups with equal class.
4. **Make "could not measure" a distinct exit.** An EXIT trap maps any exit 1 that is not the flag
   verdict to 2, so an `errexit`, unbound variable or pipefail can never masquerade as "FLAG found"
   (exit 1); errexit itself keeps them from reading as clean (exit 0). Anything that runs before the
   trap is installed (the #7797 xtrace refusal must sit in the prologue) gets no such mapping, so each
   of its writes ends `|| :` and it exits with its own code. A sibling with the same pre-trap write,
   `scripts/apply-actions-event-policy.sh`, is recorded on #7842.
5. **Classify by what a read EXPOSES, not by its verb.** "Read" groups that return logs, telemetry,
   PII or stored content are custody (CTO rulings RV3, RV5). The policy line was sharpened across
   three rounds; the residual set of arguable safe reads is tracked in #14341.

## Key Insight

When a deny-pattern guard becomes an allowlist, the pattern is not dead: it is the only record of
what the old guard caught. Freeze it into a CI check over the new list, or the conversion itself is
an unguarded reclassification. And any universal sentence about a subset-check guard ("holds every
X") must carry its time scope ("at merge"), because the next legitimate addition makes it false.

## Session Errors

1. **A PreToolUse hook blocked a combined command** (writing a seat brief plus the
   `git show origin/main:<preflight> | bash -s` seat-guard preflight) as an unresolvable commit
   target. Recovery: split into separate Bash calls. **Prevention:** run the seat-guard preflight
   as its own Bash call, as the review skill already says; never chain it with file writes.
2. **A background `ls` glob exited 2 on no match**, making a suite run look failed. Recovery: read
   the per-suite results (gvf=0, worker 461/461). **Prevention:** do not end a background command
   with a convenience `ls`; echo `RC=$?` right after the command whose status matters.
3. **Fix agents collided:** one fix (RV2: copy role names into permission groups) put `Analytics`
   into `permission_groups.safe`, which a `placeholder_check` ban from an earlier round refused.
   Recovery: the ban was removed once `Analytics` was a real copied role name. **Prevention:** a
   fix brief that changes the classification file must list every CI check over that file
   (`placeholder_check`, `floor_check`, `ns_agree_check`, `old_danger_check`) so the agent runs them.
4. **The TypeScript seat saw 3 failures under the credential-strip prefix** (environmental; the
   lead's unprefixed run passed 461/461). **Prevention:** a seat reporting prefix-only failures
   states the unprefixed result before the lead acts on them.
5. **Prose misattributed two custody moves** to CTO ruling RV3 when they came from findings DI-7
   and DI-8 (SEC-R2-1). **Prevention:** when an ADR cites a ruling for a list, grep the ruling row
   for each listed name.
6. **A reviewer-proposed exit-127 message was adopted unchecked**: it blamed a missing audit
   script, which the deploy's git preflight already rules out (TSF2-1/CQ3-2). **Prevention:**
   before adopting a reviewer's diagnostic text, check each named cause against the preconditions
   already enforced upstream.
7. **A universal doc claim about a subset check** ("the floor holds every custody name") shipped in
   a fix round and drew three findings (UI-10, DI-11, CQ3-1). **Prevention:** for each universal
   sentence a fix adds, name the edit that falsifies it (here: add a custody name without a floor
   line) and run it.
8. **`gh issue create` was refused twice by the filing gate:** a `--body-file` in the scratchpad
   (unreadable to the gate), then no user-impact line or `meta/machinery` label. Recovery: Write
   the body under the run dir and label it `meta/machinery` (the audit is a guard). **Prevention:**
   write issue bodies under `.soleur/runs/<run>/` and pick the gate exit (machinery, User-Impact,
   Mandated-By) before the first call.
9. **The merge-gate hook refused `gh pr comment`** in a call that also pushed, because the push had
   not landed when the hook evaluated the line. Recovery: push in one call, comment in the next.
   **Prevention:** keep the push and the evidence comment in separate Bash calls.
10. **`guard-vacuity-floor.test.sh` timed out (rc 124) twice in a fix agent** at load 70 on 16
    cores. Recovery: the lead re-ran it in the foreground with a 590 s timeout (rc 0).
    **Prevention:** fix-agent briefs give ratchet suites a timeout of at least 590 s under load, or
    leave them to the lead.
11. **Forwarded from planning:** `plan-sharp-edges.md` was too large to read whole (read by entry),
    and the Context7 monthly quota was exhausted (jq `has`/`contains` behaviour measured directly on
    jq 1.8.2). **Prevention:** none needed; both degraded to a correct fallback.

## Tags

category: security-issues
module: keyward custody audit
