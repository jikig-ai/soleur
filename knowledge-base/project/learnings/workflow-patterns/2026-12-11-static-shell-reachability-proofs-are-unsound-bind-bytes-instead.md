---
title: Static shell reachability proofs are unsound — bind production text byte-for-byte instead
date: 2026-12-11
category: ci-cd
tags: [workflow-patterns, extraction-tests, shell-static-analysis, review-fix-rounds]
---

# Learning: no static shell reachability oracle is sound — use byte-identity binding

## Problem

The canonical-parity suite extracts the bot composite action's YAML-embedded shell parser and executes it, to prove the tested parser semantics are the production semantics. Round 1 replaced a hand-rolled shell control-flow scanner with a `bash -n` complete-prefix oracle plus a `CHECK_NAMES` seam-write invariant. Round-2 adversarial review then broke BOTH mechanisms in independent ways, and the repair lesson generalizes.

## What broke and why

1. **The `bash -n` prefix oracle is unsound in both directions of shell grammar.**
   - *Heredoc cemetery*: `bash -n` exits **0** for an unterminated heredoc, printing only a stderr warning. A parser demoted to heredoc content (`cat <<'X' ... parser ...`) is unreachable in production yet passed the oracle. Checking stderr catches this one shape —
   - *Continuation glue* — but not this one: `true \` before `export LC_ALL=C` makes the production shell execute `true` with the anchor line as arguments. The glued text is valid shell, so no syntax oracle can ever see it. The logical error: "complete prefix" is necessary for a top-level boundary but not sufficient — the implication only runs one way.
2. **Line-shaped write invariants miss line-shaped evasions.** A regex for `^\s*CHECK_NAMES(\+?=|\[)` misses same-line writes (`true; CHECK_NAMES+=(...)`), continuation-split writes (`CHECK_NAMES\` newline `+=(...)`), and every indirect write channel (`eval`, `declare`, `printf -v`, namerefs). Enumerating shell's write forms is the same losing game as enumerating its control flow.

## Solution: byte-identity binding

Extract the run scalar with a real YAML parser (PyYAML — correct block-scalar semantics by construction) and byte-compare the ENTIRE shell text against a checked-in golden fixture. Behavioral fixtures then execute spans derived from the byte-verified text. The binding is content-agnostic: wrappers, glue, seam writes, and shapes not yet invented all fail the comparison, because none of them can preserve the bytes. Parser semantics stay pinned by the behavioral fixtures, so regenerating the golden alongside a parser weakening cannot smuggle the weakening through. Cost: every legitimate run-block edit requires a mechanical golden regeneration — a feature, since the diff surfaces exactly the security-critical text for review.

## Key Insight

Do not prove properties of shell text statically — shell's grammar composition (heredocs, continuations, quoting, substitution) defeats every incomplete model of it, and bash's own parser only answers syntax questions, not reachability questions. Either bind the exact bytes (cheap, sound) or execute the whole reconstructed shell behaviorally with stubbed commands (expensive, sound). Anything in between is a false sense of certification.

Adjacent lessons from the same rounds:

- **Line-oriented YAML scanning is equally unsound in the other direction.** Folded/plain/quoted multiline scalars, chomping and indentation indicators, anchors/aliases, and CRLF normalization all defeated a regex scanner — including non-adversarial spellings like `run: >2`. Parse YAML with a YAML parser; reconstruct shell tokens with a real tokenizer. Note `shlex` posix is quadratic on long inputs (10KB in 15ms, 1MB in 59s — a CI denial-of-service surface) and mishandles continuations; a 60-line single-pass state machine is linear and verifiable by differential testing.
- **A `grep -q` as the last stage of a pipeline is a pipefail race** (SC2337 is a real finding, not noise): grep exits on first match, SIGPIPEs the upstream producer into nonzero, and the whole pipeline reads as no-match. Feed grep through process substitution so only grep's status counts.
- **Test failure paths are emit boundaries too.** An assertion helper that prints the raw haystack on mismatch re-emits the exact hostile bytes the suite is trying to keep out of CI logs — precisely when the sanitizer under test has regressed. Compare byte-exact, render sanitized. And test the sanitizer directly: a fully green suite never executes failure-path code.
- **A fixture must be a possible input.** A literal CR inside a YAML block scalar is not hostile input, it is an impossible input — every conforming YAML parser treats CR as a line break, so the byte can never reach shell text that way. The honest positive control uses the YAML double-quoted `\r` escape, which genuinely carries the byte; the literal shape is a fail-closed pin instead.
- **Anti-vacuity floors must move in the same commit as the rows they protect**, and a floor derived from runtime enumeration (tracked-dir census) must be recomputed, not carried. Two independent reviewers counting 253 against a floor of 249 means the floor was four deleted-rows away from useless.
- **`|| true` on a command whose exit status is part of the contract certifies partial output.** Capture `rc` explicitly (`out=$(cmd) || rc=$?`) and assert rc alongside output shape.

Round-3 lessons (same review arc, one layer deeper):

- **Text-level evidence is forgeable; only token-level evidence is honest.** A completeness check that greps raw shell text for `-f name=x` counts comments, heredoc bodies, echo string data, and dead code as coverage. Evidence must be reconstructed argv collected only from command segments that are themselves the posting invocation — and the comparison should be exact (base64-encoded equality), not regex-escaped grep, which both over-matches and under-matches (the quoted-pair form `-f "name=x"` is one argv word and genuine coverage).
- **Redirections are lexical shell, not noise.** `gh 2>/dev/null pr create` really invokes `gh pr create` — redirection operators, fd digits, and target words never reach argv, so a tokenizer that leaves them in the stream false-skips. fd digits count only when glued and all-digit (`echo 2>x` redirects; `echo 2 >x` passes `2` as an argument — spacing is semantics).
- **Continuation deletion is a tokenization concern, not a preprocessing concern.** Deleting `\\`-newline before lexing glues a trailing-backslash COMMENT into the next line — but bash ends comments at the physical newline, so the preprocessing manufactured false-skips out of thin air. Handle continuations in the lexer state machine where comment recognition naturally precedes them.
- **YAML 1.1 vs 1.2 scalar typing is a parser differential with execution consequences.** `run: yes` is a bool to PyYAML (1.1) but a string — an executed step — to the runner's 1.2 core schema. Censuses must count keys, not types.
- **Template evaluation is an execution boundary.** CI platforms evaluate `${{ }}` expressions in run blocks before invoking the shell, so byte-pinning the unevaluated scalar certifies text production never executes. Either forbid expressions in pinned blocks or stop claiming byte identity.
- **Absence-inference exemptions are fail-open.** "No inline posting detected, therefore the composite must provide coverage" exempts everything, including nothing-at-all. Positive detection of the exemption basis (a `uses:` step) with exact-path matching, plus exact-basename documented exemptions for legitimate exceptions, is the smallest honest shape.
- **`python3 -` puts the working directory on sys.path** — in CI that is the checkout root, so a committed `yaml.py` shadows PyYAML and controls the parse. Strip cwd entries before importing third-party modules in security-relevant scanners.
- **Alias amplification is a parser-layer denial of service**: PyYAML resolves aliases by reference but downstream consumers pay per reference — 26KB physical became 10MB logical. Budget total extracted input, fail closed.

## Tags

category: workflow-patterns
module: required-checks-canonical-parity
symptoms: extraction-proof-gaps, scanner-evasion, floor-staleness

## Round-4 addendum: validation is unsound; containment is enforceable

The deepest lesson of the arc, generalized: when a static scan validates that
dangerous capability is used CORRECTLY (posting the right check names, with
the right cardinality, to the right endpoint), the validation inherits every
layer of semantic undecidability — name resolution (shell functions, PATH,
tool-specific alias config), runtime values (loop variables, env inheritance),
and API semantics (cardinality, method determination, typed flags). Each layer
is individually patchable and the composition never converges. Round 3 of the
review loop produced twelve such findings in a single pass.

Containment inverts the problem into the tractable direction: instead of
proving capability is used correctly, prove capability does not EXIST outside
pinned machinery. Detection-only scanning is sound where validation is not,
because over-detection fails safe (a false red is noise resolved by exemption)
while the validation direction's errors were all fail-open. The enabling
corpus check before committing to containment: verify no legitimate user of
the forbidden pattern exists (here: zero hand-rolled inline posters — the
composite action is the sanctioned path by design), or the contraction costs
legitimate use cases and is the wrong call.

Two corollaries that paid off immediately:

- **Exemptions must bind content, not names.** A basename exemption is a
  bearer instrument: any content placed in the exempted filename inherits it.
  sha256-pinning the exempted file bytes makes every edit force re-review —
  the correct cadence for a policy exception.
- **Capability analysis must include every door to the same object graph.**
  `gh api graphql` mutations reach createCheckRun/createPullRequest through
  a different endpoint than the REST paths the first containment draft
  covered. Enumerating the API surface (REST creation endpoints, status/
  check fabrication endpoints, graphql mutations, curl equivalents) is part
  of the containment design, not an afterthought.
