---
title: Wire-preserving JSON stubs and closing the RFC 8259 raw-vs-decoded split in jq guards
date: 2026-12-24
category: test-failures
module: scripts/followthroughs/inngest-provision-rehearsal-capture.sh
tags: [jq, rfc8259, unicode-escapes, test-stubs, hcl-lexing, meta-mutation]
issues: [14638, 13777, 13780]
---

# Learning: wire-preserving JSON stubs and closing the RFC 8259 raw-vs-decoded split in jq guards

## Problem

While fixing `#14638` (unblocking live Phase-B `inngest-provision-rehearsal.yml`), three subtle failure modes surfaced during multi-agent review of the new `phase-b` `jq` exclusion predicate and its unit test harnesses:

1. **Raw-vs-decoded desync in two-layer `jq` guards:** `inngest-provision-rehearsal-capture.sh` pairs raw-line `jq` regex checks (to catch duplicate keys and second-unit smuggling before `fromjson` collapses duplicates) with decoded `fromjson` field checks. Under RFC 8259, JSON `\uXXXX` escapes (e.g. `\u0046ailed to start ...` or `\u0055NIT`) are invisible to raw ASCII regexes yet decode to matching strings inside `fromjson`. Similarly, duplicate `SYSLOG_IDENTIFIER`, `JOB_RESULT`, or outer `"raw"` keys let a smuggled `"Failed to start soleur-inngest-tls.service"` sit in an earlier key while the last-key-wins decoded value matched the exemption.
2. **Test stub re-serialization hid the exact bug it tested:** `bs-stub.py` in `scripts/followthroughs/inngest-provision-rehearsal-capture.test.sh` filtered rows via `json.loads(line)` and emitted `json.dumps(obj)`. That silently collapsed duplicate outer `"raw"` keys before the capture script ever saw them, making `r-phaseb-dup-outer-raw.json` pass vacuously (`rc=0`) while the production code still missed duplicate outer keys.
3. **Vacuous mutant self-tests and hand-rolled HCL stripping:** An initial Guard-1 test in `apps/web-platform/infra/inngest-provision-rehearsal.test.sh` hand-rolled `strip_hcl_comments()` without heredoc lexing (when `apps/web-platform/infra/lib/hcl-server-image.py` already exported `strip_hcl_comments_and_heredocs` and `find_override_files`) and tested inline re-implementations instead of calling the parameterized real checker functions. Meanwhile `r-phaseb-nonstring-message.json` used `message: null`, which short-circuited on the presence check before exercising the `type == "string"` guard.

## Solution

1. **Close the RFC 8259 split (CTO Option 2A-r2):** Reject any raw `\u[0-9A-Fa-f]{4}` escape in the exempt predicate, require an explicit raw `Failed to start soleur-inngest-provision\.service` anchor, bound raw occurrences of `"UNIT"`, `"SYSLOG_IDENTIFIER"`, `"JOB_RESULT"` (`<=1`) and outer `"raw"` (`==1`), enforce exact outer keys `["dt","raw"]`, check decoded `del(.message)` for any remaining `Failed to start`, exclude U+0085 NEL alongside C0/U+2028/U+2029, and fail closed (`exit 64`) on unknown `$mode`.
2. **Keep HTTP wire stubs wire-verbatim:** In `bs-stub.py`, parse `json.loads(line)` only to filter by `dt`, and emit the original `print(line)` verbatim so duplicate keys, escape sequences, and raw formatting reach the script under test intact.
3. **Reuse shared lexers and meta-mutate real checkers:** Import `strip_hcl_comments_and_heredocs` and `find_override_files` from `apps/web-platform/infra/lib/hcl-server-image.py`, parameterize Guard-1 checkers so every mutant self-test invokes the real checker function against a mutated copy of the parsed state (plus a trailing real-resource control), and feed an array `message: ["Failed to start soleur-inngest-provision.service."]` so the `type == "string"` guard is genuinely exercised.

## Key Insight

Whenever a guard combines raw-text checks with parsed-JSON checks (for last-key-wins defense), treat RFC 8259 `\uXXXX` escapes and duplicate keys at *every* nesting level as first-class bypass vectors — and ensure any HTTP/log test stub echoes raw fixture lines verbatim (`print(line)`) rather than round-tripping through `json.loads`/`json.dumps`.

## Session Errors

1. **`grep-q-pipe-guard.test.sh` failed twice (`unlisted pair` + `PJ_TRIPLES` mismatch)** after adding `jq` and `sed` PATH fault-injection shims in `inngest-provision-rehearsal-capture.test.sh`. Recovery: drained stdin (`cat >/dev/null`) in both shims, registered both `PRODUCER_JOIN` exempt rows, and recomputed `PJ_TRIPLES` (`505 -> 507`). **Prevention:** one-off; existing guard caught the missing stdin drain and registration as designed.
2. **`review-scan-gate.sh` returned a transient `unscannable-timeout-high-load` (`load=18.02/16`)** while scanning `.claude/hooks/grep-q-pipe-guard.test.sh`. Recovery: reran once per the gate's `next:` instruction; both plugin and repo copies returned `ok unscannable=0`. **Prevention:** one-off environmental load spike; handled by the gate's built-in retry guidance.
3. **Hand-rolled `strip_hcl_comments()` in `inngest-provision-rehearsal.test.sh` omitted heredoc lexing despite its comment.** Recovery: replaced with `strip_hcl_comments_and_heredocs` and `find_override_files` from `apps/web-platform/infra/lib/hcl-server-image.py`. **Prevention:** before writing a lexer/stripper in a test, grep `apps/web-platform/infra/lib/` for an existing shared parser.
4. **RFC 8259 `\uXXXX` escapes, duplicate keys, and U+0085 NEL bypassed the initial two-layer `jq` guard (Item 2-r).** Recovery: escalated to CTO (`Item 2-r2`, Option 2A-r2), implemented the raw `\uXXXX` ban and strict key/outer-envelope checks, and live-verified 35 payloads on `jq`. **Prevention:** any two-layer raw+parsed JSON guard must test `\uXXXX`-escaped keys/values and duplicate keys at both outer and inner envelopes.
5. **`bs-stub.py` round-tripped rows through `json.loads`/`json.dumps`, collapsing duplicate outer `"raw"` keys and masking a missing guard.** Recovery: changed `bs-stub.py` to emit `print(line)` verbatim and removed `\u0046` from `r-phaseb-dup-outer-raw.json` so duplicate outer `"raw"` is tested directly. **Prevention:** wire-level HTTP/JSONL test stubs must emit fixture lines verbatim rather than re-serializing parsed objects.
6. **Fix-round 1 Guard-1 mutant self-tests and `r-phaseb-nonstring-message.json` were vacuous.** Recovery: parameterized real checker functions with trailing real-resource controls (`MIN=110`), changed `r-phaseb-nonstring-message.json` to an array payload, and asserted `VIOLATION: 1 'Failed to start` on all 27 loop-`#4` arms (`MIN=148`). **Prevention:** meta-mutate the actual production/checker predicate (never a re-implemented twin) and ensure negative fixtures pass every earlier predicate except the one under test.
7. **A stray untracked file `24` was left in the worktree root** by an earlier command redirect. Recovery: caught via `git status -s` and removed before committing. **Prevention:** one-off; `git status -s` before commit catches stray files.
8. **Pre-existing local failure in `apps/web-platform/infra/inngest-host.test.sh` (1/223 rows: 1-day cert boundary).** Recovery: verified pre-existing on `main` and already tracked in `#14614` / `#13687`. **Prevention:** already tracked; no action needed in this PR.

## Tags

category: test-failures
module: scripts/followthroughs/inngest-provision-rehearsal-capture.sh
