---
title: A wiring test that reads text is beaten by every spelling the parser accepts
date: 2026-12-08
category: test-failures
module: tests/scripts/test-host-image-coherence-preflight.sh
tags: [review, mutation-testing, github-actions, terraform, templatefile, yaml]
issues: ["#13134", "#13708", "#13737"]
---

# Learning: a wiring test that reads text is beaten by every spelling the parser accepts

## Problem

PR #13708 removed the v0.415.0 zot recovery shim (#13134) and rewrote two source-assertion cases that pin how a
web host boots: T7 checks that the boot hash is the image-independent tree hash (`server.tf` + `cloud-init.yml`),
and T9 checks that both dispatch jobs boot the digest the preflight verified (`apply-web-platform-infra.yml`).

The first versions read the files as lines and matched regexes. Every review round found a new way to re-open the
removed exception that the regexes accepted, and each fix closed one spelling:

- YAML: `'if': false`, `if : false`, `'continue-on-error': true`, `shell: true {0}`, a step-level `env:` key, a
  PINNED rewrite through `printf '%s=%s'`, `PINNED<<EOF` or `declare`, `BASH_ENV`, an apply that drops `tfplan`.
- Terraform template: a `%{ if }` directive at line start, then mid-line, then on a `#` comment line; a `${...}`
  ternary that defines a bash `exit()` override; a new template variable whose value server.tf computes; a
  `/* */` block comment around the hash definition.

It took five fix rounds, an escalated six-seat class panel and two verification seats. The last two fixes each
introduced a fresh instance of the class they closed: the `%{` check skipped comment lines (which `templatefile()`
renders), and a count message used `r'\\bGOT='` inside an f-string, which matched a literal backslash and needs
Python 3.12.

## Solution

Read the structure the consumer reads, and close the lists:

- T9 parses the workflow with `python3 -I` + `yaml.safe_load`; sibling workflow suites under `tests/scripts/` already
  used `yaml.safe_load`, a few of them with `-I`. Per job: a closed
  step list from pin to apply; an exact key set, env and run block for the preflight; an allowlist for every run
  line naming PINNED; one `GITHUB_ENV` write after the pin; a denylist of env keys at workflow, job and step level;
  and every `terraform plan|apply` line in the job, joined over backslash continuations, equal to the two reviewed
  lines.
- T7 treats **every** line of the cloud-init extraction block as template code, comments included: no `%{`, and
  `${...}` only for the nine variable names the block uses today. It also tokenizes every line of the whole file
  the way Terraform's lexer does: `$${` and `%%{` are escapes, and every other `${` / `%{` must be a bare `${name}`
  or one of `%{ if name ~}`, `%{ else ~}`, `%{ endif ~}`, closed on its line; the block must sit at directive depth 0.
  A first fix counted `%{ if|for }` keywords and missed a directive split over two lines, a comment before the
  keyword, and a `${"" /*` ... `*/}` comment or heredoc spanning the block; each one rendered a user_data with no
  boot check. A closed token set covers all of them. Measured with `terraform console` rendering each mutant.
  The verify lines must also sit between BEGIN and END: "present once in the file" let them move under a false
  `%{ if }` or into an `%{ else ~}` branch outside the markers, which rendered BEGIN with no boot check.
  cloud-init.yml has three readers in a row (templatefile, YAML, sh), and the escalated panel found a gap at
  each layer T7 did not model: a `x_disabled:` key before BEGIN moved the item out of `runcmd`, and a U+2028
  inside a comment line, which `splitlines()` breaks on and sh does not, hid the verify lines. T7 now renders
  the closed subset in Python (checked against `terraform console`), parses the result with `yaml.safe_load`,
  splits on newlines only and refuses other separators, and self-tests that path against known-bad edits.
  The verification seat then found a fourth reader: cloud-init runs Jinja first when line 1 is `## template: jinja`,
  so T7 pins line 1 to `#cloud-config`. A string-aware `/*` check added as a cleanup was beaten by `${"#"}` in a
  string and was reverted to the plain substring check.
- Each header names what it does not guard (another `.tf` render site, a third web-host job, deliberate
  obfuscation such as a split literal or a PATH shim, the values passed for the block's other template variables,
  shell control flow around the verify lines, inside the block or outside it, shell that rebinds SEED or GOT
  other than by `NAME=`, and if-valuations other than all-true and all-false), tracked in #13737.

A 59-mutant battery (every survivor any seat reported) went RED with the control 9/9; origin/main's shim tree is
RED on T7-T9.

## Key Insight

When a test pins wiring in a file another program interprets, the test's reader must be at least as permissive as
that program, or every spelling the program accepts and the test does not is a bypass. Parse YAML as YAML; treat a
Terraform template as a template (it renders `#` lines); then assert closed lists (allowed keys, allowed variables,
allowed lines), never a denylist of spellings found so far. A denylist grows by one per review round; a closed list
fails on the first new spelling.

For the mutation battery itself: rerun the unmutated control every round (a new check reddened the control twice:
`re.match` matched `PINNED_REF`, and `terraform` matched inside `prd_terraform`). Build only valid inputs (a
duplicate YAML key is resolved by the parser and "survives" falsely). Target a mutant at a named job, not the first
occurrence in the file.

## Session Errors

1. **terraform init under /tmp hit EDQUOT** (forwarded from plan). Recovery: re-ran under `$HOME/.cache`. **Prevention:** keep terraform scratch under `$HOME/.cache`, not the shared `/tmp` quota.
2. **plan-sharp-edges.md too large to read whole** (forwarded). Recovery: targeted grep. **Prevention:** none needed; grep by topic.
3. **deepen Phase 4.7 rejected the first observability probe** (forwarded). Recovery: a literal `git grep -c`. **Prevention:** write probes as literal commands from the start.
4. **technical-ruling-gate failed 6 rows on shape** (forwarded). Recovery: rewrote to the ruling shape. **Prevention:** keep mechanical review findings out of the rulings table.
5. **T7/T9 pinned text shapes, so each review round found a new spelling** (5 fix rounds, escalation, 2 verifications). Recovery: parsed YAML, every template line checked, closed lists. **Prevention:** the plan sharp edge routed from this learning: a wiring test reads the format its consumer reads and asserts closed lists.
6. **Battery construction slips** (paren typo, regex missing `@`, comment lines counted, duplicate `-var` on one line, the V7 SEED redirect). Recovery: fixed each and re-ran. **Prevention:** the control runs every round.
7. **Mutants landed in the wrong job** (R6, E11). Recovery: replace inside the named job's slice. **Prevention:** target mutants by job, never first occurrence.
8. **V6 built an invalid workflow** (a duplicate `env:` key), so it survived falsely. Recovery: added the key inside the existing `env:`. **Prevention:** mutants must be inputs the consumer accepts.
9. **A prefix regex matched `PINNED_REF`**, so the control went RED. Recovery: `re.fullmatch`. **Prevention:** anchor key matches with fullmatch.
10. **The `terraform` substring in `prd_terraform`** made the control go RED. Recovery: word-boundary search. **Prevention:** search tool names with `\b`.
11. **A count message used `\\b` inside an f-string's braces**, so it matched a literal backslash, printed `found []`, and needed Python 3.12. It shipped in 66121f4110. Recovery: compute outside the f-string. **Prevention:** never put a regex literal inside f-string braces; test a failure message by forcing the failure.
12. **The issue-filing hook rejected a /tmp body file and a body without a consequence line.** Recovery: body in `.soleur-gate/` plus `Mandated-By:`. **Prevention:** write issue bodies in the worktree with a `Mandated-By:` line.
13. **The secret scan came back INCOMPLETE because of EDQUOT on /tmp.** Recovery: deleted this session's scratch dirs and re-ran (CLEAN). **Prevention:** delete review sandboxes as each seat finishes.
14. **`rm -rf` of the protected `almain` checkout was blocked.** Recovery: left it. **Prevention:** none; the guard is correct.
15. **lint-orphan-test-suites timed out (rc 124).** Recovery: no verdict claimed; CI covers it. **Prevention:** none; report it as not measured.
16. **The affected gate returned rc 6 (budget-deferred).** Recovery: recorded, not claimed as a pass. **Prevention:** none.
17. **Two verification seats stopped without writing their report.** Recovery: resumed each with SendMessage. **Prevention:** briefs say to write the report first and run everything in the foreground.
18. **The push runs on 9e3eac9b4c sat stuck in "queued" after the Actions outage.** Recovery: read later main shas. **Prevention:** none; an environment event.

## Tags

category: test-failures
module: tests/scripts/test-host-image-coherence-preflight.sh
