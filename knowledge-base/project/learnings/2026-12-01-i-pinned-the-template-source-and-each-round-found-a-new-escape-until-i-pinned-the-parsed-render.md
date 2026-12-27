---
title: I pinned the template source and each round found a new escape, until I pinned the parsed render
date: 2026-12-01
category: test-failures
module: infra/cloud-init
tags: [cloud-init, test-design, mutation-testing, review-fix-rounds, curl, doppler]
issue: 12742
pr: 13292
---

# Learning: pin what the consumer reads, not the bytes the author wrote

## Problem

PR #13292 changed one line in `apps/web-platform/infra/cloud-init-inngest.yml`. The Doppler CLI download now uses `curl -fsSL -m 60 --retry 5 --retry-all-errors`. curl does not retry HTTP 618, so with `--retry 3` one 618 from GitHub's release CDN left the only scheduler dark after `inngest-host-replace`.

The test first pinned that line in the template source with a hand-written line scanner. Three targeted fix rounds and then an escalated panel each found a new way to keep the pin green while the shell cloud-init runs did something else:

- extra lines;
- shell state set by an earlier runcmd item, since cloud-init joins all items into one `/bin/sh` script;
- whitespace after a `\` continuation;
- an NBSP;
- a `${"\n"}` interpolation that terraform renders into a new item, injected through a comment the user_data stripper removes.

Each fix closed one spelling. The next round found another.

Separately, the panel found that `-m 60` gave a known gap (#10431) a new trigger. Under `set +e`, a cut-off last attempt left a partial archive that `tar` still extracted after `sha256sum -c` failed, and the host reported "installed".

## Solution

- **Structure on the parse.** The rendered rows run `terraform console` (via the same strip as `inngest-host.tf`) and load the result with PyYAML, reading raw strings. They assert:
  - top-level keys are a closed set;
  - runcmd items 0 up to the Doppler item are byte-exact;
  - nothing later in runcmd, packages or write_files fetches, writes or shadows the CLI or a command its item runs.

  Source-level rows DD-R1/DD-R2 stay only as the terraform-free floor (exact-once lines plus a surface scan).
- **Behaviour on a stub.** DD-R3/R4 run the shipped and old lines against a local server that redirects like GitHub and then answers 618 once, and assert the request counts. PATH holds only `sh timeout curl sha256sum tar gzip`.
- **Checksum gates the extract.** `sha256sum -c - && tar xzf ...`, approved by the operator, costs 0 B of the 388 B user_data headroom. DD-R5 runs the joined line with good and bad checksums.

## Key Insight

When a test pins a config that another program parses (YAML that cloud-init reads, HCL that terraform renders), a source-text pin is a lexer race against every spelling the parser accepts. Pin structure on the real parser's output of the real render. Keep source rows only as a cheap floor, and say so in the contract. The review rule for hand lexers (`risk-tier-and-fix-rounds.md`: confine the file to the subset the lexer models) is the fallback when no parser can be run. When one can, use it at the first sibling round, not the third.

## Session Errors

1. **Plan-phase suite cap:** `cloud-init-inngest-provision-unit` was not fully run (100 s cap); vector-pii-scrub fails identically on main (missing env var). Recovery: CI required `test` check made the gate (operator, "ci-is-the-gate"). **Prevention:** none new; the vector-pii-scrub failure is pre-existing on main and has no tracking issue yet.
2. **Plan deferred the checksum/extract join, and `-m 60` re-triggered the partial-archive path.** Recovery: the panel found it, and the operator approved the join. **Prevention:** when a plan adds a timeout or abort to a download under `set +e`, trace what the next line does with a partial file before deferring the gate.
3. **Three fix rounds on a source-level pin, each finding a new P2 escape.** Recovery: the class fix was to pin the PyYAML-parsed render. **Prevention:** proposed bullet for `plugins/soleur/skills/work/references/work-test-harness-sharp-edges.md` (pin parsed configs on the parser's output from the first round). Not applied in PR #13292: the operator's brief limited its code diff to the template and its test, so the bullet is left for the next PR that touches that reference. Its text, as drafted:

   > **When a test pins a config another program parses (cloud-init YAML, a terraform-rendered template), pin structure on that parser's output of the real render, raw strings, from the first round; keep source-text rows only as a cheap floor.** A source pin is a lexer race against every spelling the parser accepts. **Why:** #12742/PR #13292 — three fix rounds and an escalated panel each found a new escape (extra lines, earlier-item shell state, whitespace after a `\` continuation, NBSP, `${"\n"}` via a stripped comment) until the rows loaded the `terraform console` render with PyYAML. See this learning.
4. **Escalated panel found NBSP and `${"\n"}`-via-stripped-comment.** Same class as 3. **Prevention:** same as 3.
5. **Mutation-script anchors matched more than once.** Recovery: narrower unique anchors and `assert s.count(a) == 1` in every splice. **Prevention:** keep the count-1 assert in every replace helper.
6. **The rewrite guard refused every case because the fixture root lives under /tmp.** Recovery: the `abs` guard now removes the fixture paths before checking for `/`. **Prevention:** run each guard against the control case before writing the refusal rows.
7. **DD-R2 false positive on `ExecStart=/usr/bin/doppler run`.** Recovery: a lookahead exemption; narrowing it is tracked in #13315. **Prevention:** run a new scan regex over the real rendered file before asserting zero hits.
8. **Self-test name collision (`x` vs `x.tgz`).** Recovery: each case runs in its own directory. **Prevention:** one directory per self-test case.
9. **Rendered pin failed on two-space continuation indentation that `strip()` had hidden.** Recovery: the pinned text now carries the real indentation. **Prevention:** compare raw strings from the parse and never `strip()` before an exact pin.
10. **Hooks blocked a heredoc with `rm`, a `git commit` through a variable, and `gh issue create` without a milestone.** Recovery: script files, a literal `cd`, and `--milestone`. **Prevention:** already hook-enforced.
11. **The unkept-promise stop hook fired.** Recovery: each turn ends with "Paused:" or "Blocked:". **Prevention:** already hook-enforced.
12. **Four context compactions.** Recovery: summaries plus session-state. **Prevention:** a fresh session at the next phase boundary (resume prompt).

## Related

- #10431: shared Doppler install step (tar owner, `/tmp` path, marker detail, success-marker gate).
- #12440: the sibling templates' Doppler downloads.
- #13315: three deferred P3s on the DD block.
- `knowledge-base/project/learnings/2026-11-18-the-guard-lexer-kept-desyncing-until-the-guarded-file-was-confined-to-the-subset-it-models.md`
- `knowledge-base/project/learnings/2026-07-06-cloud-init-user-data-cap-bake-bodies-and-set-e-scope-fix-ungates-security-checks.md`
