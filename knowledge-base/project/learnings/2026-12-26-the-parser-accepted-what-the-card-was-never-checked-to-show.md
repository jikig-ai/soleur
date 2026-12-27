---
title: "The parser accepted members that no test tied to the card, and two of my corrected sentences were wrong again"
date: 2026-12-26
category: security-issues
module: credential-broker
tags: [approval-card, untrusted-text, completeness-test, typescript-satisfies, sentry, review-guards, prose-claims]
related_issues: [13872, 11637, 13618, 13946, 14455]
related_prs: [14747]
---

# Learning: The parser accepted members that no test tied to the card

## Problem

The credential broker's approval card showed only a fingerprint of a GitHub write. An Owner approved a pull request or a comment
without seeing its text, which an agent wrote.

## Solution

- The exact body text is a required part of the stored, hashed action. It is accepted only when `sha256(utf8(body))` equals the
  `body_sha256` that the hop enforces, so the text on the card and the bytes that go out cannot differ.
- A parser with a closed member table per endpoint (`server/approval/vend-rest-body.ts`) decides what the card can show whole.
  Anything else (over 64 KiB, not plain UTF-8 JSON, an unknown or repeated member) is refused with no card.
- The card draws text only. Invisible and direction-changing characters appear as codes, and the size line sits outside the box,
  where the text cannot imitate it.
- A pending card whose content is missing has no Approve button and reports itself once.

## Key Insight

- **"Shows everything" is a relation between two lists, so a test needs both.** The first completeness test changed each member
  of its own fixture and saw the card change. Three review seats found the gap: a member added to the parser alone was accepted,
  hashed and never shown, with every test green. Now the member table is typed from `VendRestBody`, the renderer takes every
  field out and ends in `unshown satisfies Record<string, never>`, and the test reads the parser's own member names. A new member
  fails the build until the card shows it.
- **`unshown satisfies Record<string, never>` guards one branch, not the function.** It stood in the pull request branch while the
  comment above the table claimed it for both. Put it in each branch of a union.
- **A comment that gives a reason is a claim about the code.** `isStorable` refuses U+0000 and unpaired surrogates. My first
  correction dropped the `jsonb` reason, which other callers need. My second said the card "cannot show" them, but the card draws
  U+0000 as a code. Each time I had answered the reviewer's sentence and not read the function it described.
- **A fix after the verification pass costs a full panel, also for three sentences.** Check each changed sentence against the
  code before the verification pass, when a correction is still free.

## Session Errors

1. **A live-database test case missed the new required input** (`bodyBytes`), and only CI could tell. Recovery: passed the
   fixture's byte count. **Prevention:** `bodyBytes` is optional in the type and required
   at run time for kind `rest`, so the type checker is silent. For such an input, grep every caller, including suites that cannot
   run on this host.
2. **A Markdown lint error in the DPIA memo reached CI.** Recovery: fixed. **Prevention:** lint every changed Markdown file
   before the push; done for each later commit.
3. **The first mutant run measured nothing**: the sandbox had no `node_modules`, so every row was red for the wrong reason.
   Recovery: linked the modules and required a green control first. **Prevention:** no row counts before the unmutated control is
   green in the same sandbox.
4. **The guard battery stopped at its control on a loaded host.** Recovery: recorded the run as void and repeated it later (26 of
   26 killed). **Prevention:** a halt at the control is "not measured", never a pass; run long batteries when the load is low.
5. **A script put a new test block between a comment and the test it explains.** Two seats found it. Recovery: moved it.
   **Prevention:** anchor an insertion on the comment above a block, not on the block's first line.
6. **Two corrected sentences were wrong again**, and the last one cost a nine-seat round. This also happened on #14460 the same
   day. Recovery: read the function, then wrote both reasons. **Prevention:** proposal on #14455 for the fix-round reference.
7. **The formatter and linter gate hit my 280 s limit** (exit 124). Recovery: repeated it in the background with more time.
   **Prevention:** exit 124 is "not measured"; the web app's lint alone needs several minutes on a shared host.
8. **A PR comment was refused because three commits were not pushed.** Recovery: secret scan, push, then the comment.
   **Prevention:** hook-enforced; push the review trailers before the evidence comment.
9. **A session restart ended one review seat before it reported.** Recovery: resumed it with its context, and it reported.
   **Prevention:** none needed; resume a lost seat, do not start a new one.

## Related

- [An acknowledgement belongs to one erase, and my corrected sentence was wrong again](2026-12-26-an-acknowledgement-belongs-to-one-erase-and-my-corrected-sentence-was-wrong-again.md)
- [The last answer hid what the card already knew](2026-12-24-the-last-answer-hid-what-the-card-already-knew-and-the-replay-stopped-at-the-reducer.md)
- ADR-309, ADR-325 (addenda of 2026-12-26)
