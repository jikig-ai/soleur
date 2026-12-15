---
title: "keyward-host review converged only when the bad state became unrepresentable"
date: 2026-12-10
category: workflow-issues
module: keyward-host, review, census
tags: [keyward, review, fix-round, census, go-embed, reproducible-build, rulings, deferral]
issue: 13762
pr: 13884
---

# Learning: keyward-host review converged only when the bad state became unrepresentable

## Problem

PR #13884 (keyward slice B-1a) shipped a Go "census" test that checks the host binary cannot change its own trust inputs. It also added a pending-file lifecycle for the enroll R. Review took seven rounds: a 13-seat panel, two targeted rounds, a verification pass, an escalated 12-seat panel, another targeted round and a final verification pass.

The census rounds repeated one pattern. A rule policed one way of writing to a seam, and the next seat found another way:

- an alias of a `[]byte` seam;
- a reader function that wrote through its parameter;
- an `inspectRecipient("…")` call with a literal;
- a `//go:embed` line separated from its var by a blank line;
- a shell `go()` function that rewrote build.sh's flags past a text pin.

The pending-file rounds also brought two seat dissents against CTO rulings R-1 and R-9. By then the cap of two CTO spawns was spent.

## Solution

The rounds stopped when each rule was replaced by a check whose input cannot express the bad state:

- **Immutable seams.** The embedded recipient and the roots became Go `string` values, so no alias can write through them. `inspectRecipient` takes a string, and the census allows exactly one argument: `recipientSlot`.
- **The real tool reads the embed set.** Embed patterns come from `go/build` (`EmbedPatternPos`), not from AST doc-comment attachment. The census requires exactly `{recipient.txt}` in main and `{roots.pem}` in wire.
- **The artifact, not the script.** build.test.sh rebuilds the binary with its own fixed `go build` command and requires the same sha256 as build.sh's output. The build is reproducible, so any rewriting of build.sh's arguments shows up as different bytes. The text pin stays as a pre-filter.
- **Allowlists over the whole family.** File-system writes are allowlisted per package (an unused entry fails), and each third-party package's import set is pinned exactly.

The two dissents were settled without amending the rulings, by making the code do what the rulings say:

- R-9's "enrolled → keep" became Rule E: an enrolled pending with an intact R is never deleted, and a bad label, recipient or host key on it refuses and keeps the file.
- R-1's delete-under-swap property was restored on the harden-failure path by a prefix-only read that never reaches R.

Both were recorded as RV-7 implementation notes. A table row would have failed the technical-ruling gate without a real CTO ruling.

The final verification pass returned 0 P1/P2 and 4 P3. Any fix after a verification pass reopens the full panel, and the trend across the last three rounds, as the lead counted seat reports (no commit trailer records it), was 4 P2, then 2 P2, then 0 P2. So the P3s went to one tracking issue (#13942) tied to the next PR that edits the same package (B-2, #13890). That convergence covers the code range only: the docs-only fix rounds at ship (9df263152b, 5188f1346a) found more P2s, in this learning and in the content calendar's founder-post claim, which first contradicted ADR-341's residuals and then was true only after slice C (count corrected 2026-12-14, #13942 CQA-V2: an earlier wording said two, both in the content calendar).

## Key Insight

When a guard's findings keep arriving as sibling shapes, stop adding rules. Change the representation so the bad state cannot be written: an immutable type, the real tool's own enumeration, or the output artifact. When seats dissent from a ruling and no ruling spawn is left, make the code satisfy the ruling's text instead of reinterpreting it. When the verification pass leaves only P3s and the severity trend is clearly falling, defer them to the next PR that touches the files, with the trend as evidence.

## Session Errors

1. **`gh issue create` was refused four times by the filing hook.** Two refusals were for a missing `Mandated-By:` line (forwarded from the work phase; one was on the #13895 filing), one for a `$F` body-file variable, and one for a missing User-Impact/Mandated-By line. Recovery: wrote the body with the Write tool to a literal scratchpad path and added `User-Impact:` and `Mandated-By: wg-when-deferring-a-capability-create-a` on their own lines. **Prevention:** before any `gh issue create`, write the body with Write to a literal absolute path that already carries `Mandated-By:` (or `--label meta/machinery`), and pass that literal path.
2. **`reflect` import missing in census_test.go.** A string-based import check skipped it because `"reflect"` appeared in a deny list. **Prevention:** check imports with `go vet`/`gofmt -l` or a compile, never by grepping the file for the name.
3. **The scan gate refused on `scripts/test-all.sh:0 unscannable-timeout-high-load`, twice.** Disclosed per its `next:` rule. **Prevention:** none needed; the disclose path is the designed exit on a loaded host.
4. **`pkill -f` was blocked by a hook.** Recovery: TaskStop. **Prevention:** stop background work with TaskStop or a captured PID.
5. **`deploy-script-tests (2/4)` failed on `luks-monitor-install.test.sh` rc=124 on two heads.** The file is not in this PR. **Prevention:** tracked in #13349 and #13796; read the failing suite name before treating the leg as this PR's red.
6. **CodeQL `go/allocation-size-overflow` in `encodePending`, and the first oversize test row was off by one.** Recovery: bounded each part at `maxPendingPart`, and tested with `maxPendingPart+1`. **Prevention:** bound every allocation sized from decoded or caller-supplied lengths, and make the oversize row exceed the bound, not equal it.
7. **Parallel fix agents collided on a fixed scratch name (`mut.py`).** **Prevention:** the fix-agent common brief carries the seat rule from risk-tier-and-fix-rounds.md: seat-unique scratch names.
8. **An unquoted heredoc (`<<EOF`) ran its backtick spans as commands** (`draft: …` and a script path) and blanked parts of the verify brief. Recovery: rewrote the affected lines with a quoted Python heredoc and checked the result. **Prevention:** quote the heredoc delimiter (`<<'EOF'`) whenever the body contains backticks, and put variable values in with `printf`/`sed` after writing.
9. **A `cd` left the Bash cwd in the bare repo root.** **Prevention:** start every command with `cd <worktree> &&`.
10. **The lead committed 25f76a133c while targeted-round seats were still reading the live tree.** Seats reported a moving HEAD, and one sandbox allocation was refused by the unpushed-commit guard. **Prevention:** risk-tier-and-fix-rounds.md already says the lead does not edit the live tree during a round; queue lead fixes until every seat has returned.
11. **The RV-5 row in decision-challenges.md already failed the technical-ruling gate (`bad-ruling-shape`) at HEAD.** A later docs agent found it. **Prevention:** run `technical-ruling-gate.sh --branch` after every edit to decision-challenges.md, not only at ship.
12. **`gh api …/logs` refused output containing terminal escapes.** **Prevention:** pass `--allow-escape-sequences` and strip escapes with `sed`.
13. **`test-all.sh --affected` was killed for low memory (forwarded).** **Prevention:** the operator's `ci-is-the-gate` constraint; run Go packages one at a time with `-p 1` locally.

## Tags
category: workflow-issues
module: keyward-host
