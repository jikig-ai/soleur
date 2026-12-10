---
title: Review scan gate refuses every scan when one custom semgrep rule fails to parse
date: 2026-11-30
category: workflow-patterns
tags: [review, semgrep, scan-gate, custom-rules, yaml, policy-check, self-test]
symptoms: [review-scan-gate.sh prints "refuse engine=semgrep rules=0" on a branch that did not touch the rules, the same gate passed on an earlier commit of the same branch]
module: System
component: tooling
problem_type: workflow_issue
resolution_type: code_fix
root_cause: tool_version_drift
severity: medium
---

# Review scan gate refuses every scan when one custom semgrep rule fails to parse

## What happened

On the ai-elements branch, `plugins/soleur/skills/review/scripts/review-scan-gate.sh` passed at
one commit (`ok engine=semgrep files=4 rules=219 findings=4`) and refused a few days later on
the next commit (`refuse engine=semgrep files=4 rules=0 findings=0`). Neither the branch nor
origin/main had changed the rules file.

Running semgrep by hand showed the cause. The rule `soleur.tls-cert-verification-defeated` in
`review/references/semgrep-custom-rules.yaml` declares `languages: [typescript, javascript, bash,
python]`, and semgrep 1.187.0 rejects its object-literal pattern `{rejectUnauthorized: false, ...}`
for Bash ("Invalid pattern for Bash"). A single rule parse error makes semgrep exit 2 on a
target with no findings. The gate treats exit 2 as "scan did not run" and refuses with rules=0.

## How to tell it apart from a real gate failure

Run the same semgrep configs by hand on the changed sources and read the JSON `errors` array. A
`Rule parse error` naming a rule your diff does not touch is this case, not a defect in your diff.
The manual run still prints `Ran N rules on M files: K findings`. Quote that as the receipt and
say the gate itself refused.

## Fix (applied in #13241, PR #13888)

The rule was split: the AST patterns stay in `soleur.tls-cert-verification-defeated` under
`languages: [typescript, javascript]`, and the `pattern-regex` text patterns moved to
`soleur.tls-cert-verification-defeated-text`, a regex-only rule that loads for every language it
lists. A `semgrep --validate` test would not have caught this: on semgrep 1.188.0 it reports the
broken file valid. `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` enforces a stricter policy
instead (hermetic, runs in CI): a rule holding any code pattern names only javascript/typescript.
It also runs a real scan of one fixture per language where semgrep is installed. semgrep is not
pinned and CI does not install it, so a future version that rejects a different shape still
surfaces first as a gate refusal (#10082).

## The check of a config file must read it the way its consumer does (PR #13888)

The first version of that CI check was an awk line scanner over the YAML. Review defeated it
three times. Each defeat was valid YAML that semgrep reads differently, and each reproduced the
exact #13241 whole-config failure while the CI check stayed green:

- **Round 1:** block-style or split `languages:` lists, `languages:` before `id:`, the `match:`
  syntax.
- **Round 2:** a quoted multi-line `message:` whose continuation lines looked like
  `languages: [javascript]` or `- id:`, `c#` in a flow list (read as a comment), and quoted or
  flow-mapping arm keys.
- **Round 3, against a PyYAML rewrite:**
  - taint-mode bare strings that carry no `pattern*` key;
  - duplicate keys, where PyYAML silently keeps the last one and semgrep refuses the file;
  - nested `language:` under `metavariable-pattern`;
  - an unquoted `{k: v, ...}` pattern, which parses as a mapping, not a string.

What finally held:

1. **Parse with a real parser configured like the consumer.** That means a PyYAML loader that
   refuses duplicate and merge keys, because semgrep does.
2. **Classify by a closed set, not an open denylist.** Every value in a matcher position is
   code unless its key is a known regex key or a known non-code key. "Keys that look like
   `pattern*`" was an open set, and every new syntax walked past it.
3. **Test the checker itself.** Built-in bad files each have to produce their exact offender
   token. Before this, the checker only ever ran on the real file, which passes. Any edit that
   blinded it stayed green.

When a check stands in for a tool that CI does not run, its blind spots are invisible until
the real tool hits them. So mutate the *input language* (quoting, flow vs block, duplicate
keys, alternative syntaxes), not only the values, and keep a few of those mutants as
permanent self-tests.

## Also learned

Run the gate from the worktree copy (`bash plugins/soleur/skills/review/scripts/review-scan-gate.sh
<changed files>`). The gate resolves its repo root from its own location, so the
`CLAUDE_PLUGIN_ROOT` copy scans the main checkout, not the worktree. It also takes the changed
files as arguments: with none it prints `skip engine=none files=0`, which looks like a pass.

## Session Errors

1. **semgrep-core segfault (-11) on every file.** The cause was a finite soft stack limit, not a broken install. Recovery: `ulimit -S -s unlimited`, which the scan gate already applies; the test copies the gate's fallback. Prevention: covered by review-scan-gate.sh; any direct semgrep run copies the same ulimit line.
2. **The scan gate refused with rules=0** because of this rule (#13241). Recovery: fixed by the rule split in PR #13888. Prevention: semgrep-custom-rules.test.sh Part 1 in CI.
3. **A merge attempt was refused by the review-evidence hook** before review ran. Recovery: ran the review. Prevention: hook-enforced already.
4. **The Write tool refused because the file had not been read in this context** (after compaction). Recovery: read it, then write. Prevention: hr-always-read-a-file-before-editing-it, hook-enforced.
5. **The affected-suite gate overran the 600 s Bash timeout**, moved to the background, then refused its webplat arm (no apps/web-platform node_modules in the worktree). `test-all.sh --print-selection` was killed by a 120 s timeout. Recovery: ran the directly affected suites (guard-vacuity-floor, the new test) by hand. Prevention: install the web-platform deps in a new worktree before running the affected gate, or start it with run_in_background from the outset.
6. **The fix commit reintroduced the class it fixed.** The awk check was defeated three review rounds running (see above). Recovery: PyYAML, closed-set classification, self-tests. Prevention: this learning, plus the review skill's "a fix commit is the least-audited surface" rule; mutate the input language, not only the values.
7. **An unmeasured causal claim in a comment** ("these patterns are invalid Python"). A seat measured that the patterns fail only for Bash. The PR body also overstated "refused on every PR". Recovery: comments and body corrected to the measured behaviour. Prevention: compound's inherited-framing check; name the falsifying command for every causal sentence the diff adds.
8. **Mutation-loop bookkeeping errors.** `$?` was read after a `$(basename …)` substitution and reported the wrong rc. Checker mutants copied outside the repo resolved RULES against the copy's location and died with "rules file not found". `git rev-parse --short A B` printed "Needed a single revision". Recovery: captured rc first, passed RULES explicitly, checked each ref separately. Prevention: in mutation loops, `r=$(…); rc=$?` on the same line before any other substitution, and always pass the input path explicitly.
9. **Review seats could not run semgrep.** The seat credential-strip prefix sets `HOME=/dev/null/soleur-seat`, which hides a `pip --user` install. One seat reported "could not run"; another worked around it with `PYTHONPATH=~/.local/lib/python3.X/site-packages`. Recovery: the seat brief named the workaround. Prevention: when a seat must run a user-site tool, brief the PYTHONPATH workaround up front; the prefix is deliberate (ADR-339).
