---
title: My fixtures were all pretty-printed, so a minified package.json read as ok
date: 2026-11-27
category: logic-errors
module: mastra privacy preflight (plugins/soleur/skills/mastra/scripts/privacy-check.sh)
tags: [shell, awk, json, fixtures, privacy, mutation-testing, session-error]
issues: []
---

# Learning: a line-based reader of a structured file needs a one-line fixture, or its all-clear is a guess

## Problem

`privacy-check.sh` finds package scripts that run the mastra CLI with telemetry on. It found the
`"scripts"` object with an awk range: start on the line after `"scripts": {`, stop at a line that
starts with `}`. Every test fixture was pretty-printed, and a 22-row mutation battery killed every
mutant, so the guard looked complete.

An inline QA run on a minified `package.json` (`{"scripts":{"dev":"mastra dev"}}`, all on one line)
printed `mastra-privacy: ok`. The range never opened, because the opening line was also the last line.
The script is a privacy preflight, so this was a false all-clear, not just a missed case.

The mutation battery could not catch it. Mutations test the code paths the fixtures reach. They say
nothing about input shapes no fixture has.

A second session error, from the same run: a `git commit` that read its message from stdin, with the
message on the following lines but no heredoc, hung waiting for input, and the shell then read the
message lines as commands. A syntax error stopped it before any harm. Commit
messages now go through a file: `git commit --file <path> < /dev/null`.

## Solution

The extractor is now a small quote-aware tokenizer in awk. It walks characters from `"scripts": {`,
tracks strings and escapes, splits on unquoted commas and stops at the unquoted closing brace. The
same code handles pretty-printed and minified files. A brace or comma inside a command string
(`"echo ${X}, done"`) stays inside its entry. A new test case pins the minified shape and checks that a
`mastra` command outside the scripts object is not read. It passes under gawk, mawk and BWK awk.

## Key Insight

When a script reads a structured format (JSON, YAML, TOML) line by line, list the layouts the format
allows: pretty-printed, minified, CRLF, trailing comma. Give each layout a fixture before you trust a
clean result. A mutation battery shows that the tests cover the code. Only the fixtures show that they
cover the inputs.
