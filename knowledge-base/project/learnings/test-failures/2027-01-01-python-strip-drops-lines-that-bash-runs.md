---
title: Python's strip drops lines that bash runs
date: 2027-01-01
category: test-failures
module: plugins/soleur/test/scheduled-egress-injector-watch.test.sh
issue: 14995
pr: 15082
tags: [workflow-guard, sentry-monitor, mutation-test, unicode, locale]
---

# Learning: Python's strip drops lines that bash runs

## Problem

The watch suite compares the parsed workflow with one expected document. Before it compares a `run:` block it removes blank lines and
comments. It did that with Python's `strip()`; an earlier version also used `splitlines()`. Both know more characters than bash does:

- `"\u00a0# x".strip()` is `"# x"`, so the checker took the line for a comment. To bash only a space or a tab is blank there, so it
  runs the line as a command.
- `"a\u2028# b".splitlines()` gives two lines, the second a comment. To bash it is one line.

Through the strips, a changed workflow could hold an extra command that the check did not show. The split was right already; its row
keeps it so.

## Solution

Use what bash uses: split at `"\n"`, strip `" \t"`. Four rows hold it, one for each of the three strips and one for the split, and each
row is the only one that turns red when its own strip or split is put back.

## Key Insight

A checker that removes "what does not matter" decides what the reader never sees. Take the definition from the program that runs the
file, not from the language the checker is written in. The same mistake was made with `[[:space:]]` in
`knowledge-base/project/learnings/2026-10-26-a-guard-must-strip-what-the-render-strips-and-pin-every-surface-it-claims.md`.

A second one, about the alert: a route that is added to a monitor while the monitor is red sends no email for that failure. So read
the monitor right before the merge, and read the live alert after the apply.

## Session Errors

- **The checker's strips were wider than bash's.** Recovery: `" \t"` and `"\n"`, four rows. **Prevention:** see Key Insight; the four
  rows stay in the suite.
- **The first U+00A0 row tested other text.** Under `LC_ALL=C` bash writes `$'\u00a0'` as the six characters `\u00A0`. Recovery: give
  the bytes, `$'\302\240'`. **Prevention:** in a fixture, write a character outside ASCII as bytes, and look at the fixture with `od -c`.
- **The mute check in the runbook gave an error page to `jq`.** Recovery: `curl -f` prints the HTTP error and passes
  nothing on. Without `pipefail` the pipeline still ends with code 0. **Prevention:** use `curl -f` in every command that pipes an
  API answer on, and read an empty answer as "not measured".
- **The routing probe began to name the injector's runbook and was not on the reviewed list.** The ship step's token sweep found it. Recovery: the list
  has the file, with a check that it names no image. **Prevention:** the token sweep already covers it.
- **The local test run waited behind another session's lock.** Recovery: the suites that the change touches were run directly, and CI
  runs the rest. **Prevention:** none needed; the lock works as intended.

## Tags

category: test-failures
module: egress injector watch
