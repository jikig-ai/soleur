---
title: "A proof that nothing was read ran on an empty list, and a public sentence named one of the two cases of the check"
date: 2026-12-30
category: test-failures
module: apps/web-platform/supabase, docs/legal
issue: 13946
pr: 15032
tags: [postgres, migration, scan-counters, fixtures, legal-texts, verify, review]
---

# Learning: prove a negative with the neighbour row present (`#13946`)

## Problem

Migration 216 makes a database check answer "not on the list" before it reads the members of that workspace. The live test
counted table scans for an unlisted workspace and found none on the member table. Two controls showed that the counters work.

The list was empty in that test. A wrong version that forgets to compare the workspace id (`WHERE true`) passed it: on an empty
list it also answers "not listed" without a read. With one other workspace on the list, it reads members.

Separately, the public text for the same check described one trigger: "our server cannot read whether the feature is on". The
code has a second one, the feature read as on. The text would have promised something untrue for that case.

## Solution

- The live cases put another user's workspace on the list first. The wrong version was then run on purpose: three cases fail.
- The text names both cases, what happens in each, and what is logged. A reviewer who listed the callers of the function found it.

## Key Insight

- A test that shows "X was not read for this key" needs a row for another key. Without it, a filter that ignores the key passes.
- Write a text about when a check runs from the list of its callers, not from the change that prompted the text.
- When production and a test database return the same proof (same hash, same body), add the one field that differs, here
  `applied_at`. Otherwise a slip of the config prints the expected answer.

## Session Errors

1. **The plan declared a probe with credentials, and `test-bun` went red (133 expected, 134 found).** Recovery: raised
   `BASELINE_DECLARED_PROBES` with a dated note. **Prevention:** covered; the plan skill's
   sharp edges have this rule twice, and the plan phase did not apply it.
2. **The parity suite was cut off by my own 170-second limit, and the filtered output looked like a pass.** Recovery: ran it in
   the background and read the summary line. **Prevention:** one-off; read the summary line and the exit code, never a `grep`.
3. **The scan gate ended in `refuse` twice because one long shell suite timed out under load.** Recovery: `shellcheck` by hand,
   and the receipt reported as it is. **Prevention:** covered; the gate names this case and says what to do.
4. **The local ratchet run timed out under load.** Recovery: stopped it; CI runs the same members. **Prevention:** one-off.
5. **A roll-up job named `test` is red on every draft.** Recovery: read its log, "full battery owed at ready". **Prevention:**
   one-off; read the job's own reason before looking for a defect.
6. **A `pgrep` with the full-command flag was refused by a hook.** Recovery: not needed. **Prevention:** hook-enforced already.

## Tags

category: test-failures
module: apps/web-platform/supabase
