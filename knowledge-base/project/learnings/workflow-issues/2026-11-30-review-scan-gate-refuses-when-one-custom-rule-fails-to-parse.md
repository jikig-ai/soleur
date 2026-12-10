---
title: Review scan gate refuses every scan when one custom semgrep rule fails to parse
date: 2026-11-30
category: workflow-patterns
tags: [review, semgrep, scan-gate, custom-rules]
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
broken file valid. `plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` checks
instead that no rule with a code-pattern arm lists a non-JS/TS language (hermetic, runs in CI),
and runs a real scan of one fixture per language where semgrep is installed. semgrep is not
pinned and CI does not install it, so a future version that rejects a different shape still
surfaces first as a gate refusal (#10082).

## Also learned

Run the gate from the worktree copy (`bash plugins/soleur/skills/review/scripts/review-scan-gate.sh
<changed files>`). The gate resolves its repo root from its own location, so the
`CLAUDE_PLUGIN_ROOT` copy scans the main checkout, not the worktree. It also takes the changed
files as arguments: with none it prints `skip engine=none files=0`, which looks like a pass.
