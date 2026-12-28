---
title: A false premise in a shared brief reaches every reviewer at once
date: 2026-12-28
category: workflow-patterns
module: brainstorm
issue: 14893
related: [12668]
---

# Learning: a false premise in a shared brief reaches every reviewer at once

## Problem

Six reviewers of #14893 got one shared list of "verified facts". Two were wrong:

- It said the `approval-queue` flag was off in production, so no customer relied on the approval cards. The flag was on for every
  production workspace. "Default off" came from ADR-309's decision text, not from a flag read.
- It said that no merge route exists in a conversation. That was checked against the tool list and the credential broker's
  allowlist. In sessions without the broker, the agent's shell also gets a GitHub token with write access (#12668).

The owner made the first design choice on the second claim.

## Solution

One reviewer found a dated addendum in the same ADR that contradicted the flag claim. A live read with `soleur:flag-list` settled
it in seconds. The CTO's second pass found the shell token. The owner was told, and the affected rulings were redone.

## Key Insight

A shared brief removes the independence that several reviewers are meant to give: they all start from the same error. Two kinds of
claim need their own check before the brief goes out.

1. **"X is off" or "nobody uses it".** An ADR's decision text says how something was planned. Read the live flag.
2. **"The agent cannot do X".** List every route to the act: platform tools, the broker or proxy, and any credential in the shell.
   A tool list answers only the first.

Label a claim "verified" only with the command that verified it.

## Session Errors

- **The brief stated a wrong production flag state.** Recovery: live flag read, corrections sent, rulings redone. **Prevention:**
  read live flag state before the fan-out.
- **The owner was told the agent cannot merge.** Recovery: corrected before the later decisions. **Prevention:** check the shell
  credential route too.
- **The brief cited `gdpr-policy.md` for GitHub writes; that sentence is about the CRM store.** Recovery: two reviewers caught it.
  **Prevention:** read the section heading above a grep hit before citing it.
- **The first CI count included workflows that run only on `main`.** Recovery: parsed the triggers and branch filters.
  **Prevention:** parse workflow triggers as YAML; do not match event names as text.
- **Two failed commands (missing scratch folder, wrong relative path).** Recovery: created the folder, used absolute paths.
  **Prevention:** none needed; one-off.
- **The Markdown linter matched no files under `knowledge-base/`.** Recovery: none; the documents were not linted.
  **Prevention:** read "No matching files found" as "not checked", not as a pass.

## Tags

category: workflow-patterns
module: brainstorm
