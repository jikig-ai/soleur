---
title: A required-CI content skip needs a finite consumer proof, not census theater
date: 2026-12-02
category: workflow-patterns
tags: [ci, mutation-testing, required-checks, fail-closed, static-analysis, sandboxing]
module: CI
component: development_workflow
problem_type: workflow_issue
symptoms:
  - review repeatedly disproved the markdown-only mutation skip proof
  - mutation sandbox paths could reach checkout markdown
resolution_type: workflow_improvement
root_cause: missing_workflow_step
severity: high
---

# A required-CI content skip needs a finite consumer proof, not census theater (#12717)

## Problem

The markdown-only skip for `test-webplat-mutations` was correct in intent but its first
negative proof was weaker than the authority it protected. The batteries initially had
checkout-backed path portals or copied too much repository context, and the first census
read as a proof while missing ordinary channels: extension-based markdown discovery,
runtime import loaders, glob enumeration, side-effect imports, shell root-copy spellings,
and composite/multiline filesystem reads hidden behind fixture-shaped adjudications.

The important correction was not “write a larger regex forever.” It was to separate two
proof obligations:

1. **Path hygiene:** the sandbox must not contain or link to classifier-allowlisted
   checkout markdown, and every sandbox symlink must resolve inside the sandbox.
2. **Finite consumer proof:** the exact current mutation judges and their import closure
   must fail closed on ordinary host-reach channels, with shape-pinned adjudications for
   fixture-only markdown.

A binding ruling then kept the boundary proportionate: complete interprocedural dataflow
or OS confinement is not required for this CI quality gate. Deliberate string obfuscation
and multi-hop helper laundering are an explicitly accepted residual because mutation tests
are not adversarial sandboxes and a markdown-only diff cannot introduce the hostile
consumer. That acceptance is void if a concrete current consumer escape is found.

## Solution

The landed shape constant-folds non-PR events to full execution, uses the base-ref
classifier only for pull requests, validates exact Boolean output, and gates every costly
step with run-on-unknown `!= 'false'`. The mutation sandboxes copy the app and narrow
plugin trees, hardlink-copy `node_modules` with a real byte-copy fallback, scan symlinks,
and refuse live root markdown or `knowledge-base` entries. The census now follows ordinary
runtime edges, fails closed on opaque/nonliteral loaders and glob enumeration, detects
host-shaped absolute/parent markdown literals even before use, scans shell copy/link
channels across continuations and loops, and makes fixture adjudications operation-first.

## Key Insight

A skip inside a required check is itself part of the required-check contract. “A scan exists”
is not evidence; the scan must enumerate the population it claims to cover, fail closed on
unknown members, and carry positive controls for the exact bypass shapes it claims to reject.
When perfect static proof is disproportionate, make the accepted residual explicit and binding
instead of letting the word “census” imply a formal proof it does not provide.

## Session Errors

1. **Error:** a shell quoting mistake made one probe exit with `unexpected EOF`.
   **Prevention:** use Python for multi-pattern repository scans instead of nested shell quoting.
2. **Error:** broad affected-test probes hung under host contention and could have been mistaken for green.
   **Prevention:** treat timeouts as unmeasured, rerun the narrow authoritative selection/consumer suites deliberately, and record the distinction.
3. **Error:** two regex edits were malformed and raised Python syntax/pattern errors.
   **Prevention:** run the census self-test immediately after every lexer edit; never batch unexecuted regex changes.
4. **Error:** the first host-escape literal rule false-positive-fired on prompt prose.
   **Prevention:** positive controls are not enough; add nearby prose negative controls and respect the string/template mask before broadening a security regex.
5. **Error:** the first proof required repeated review rounds because it was written as a heuristic but presented as a proof.
   **Prevention:** state the proof class up front (formal, finite-consumer, heuristic) and have a technical ruling before relying on it for required-check authority.
6. **Error:** full local mutation batteries were too expensive to use as the iteration signal.
   **Prevention:** use representative control rows locally and reserve full-battery execution for the authoritative ready CI run, while saying so explicitly.

## Prevention

For future required-check content skips, copy this checklist: base-sourced judge; non-PR
full authority; exact output validation; run-on-unknown gates; explicit skip record;
finite consumer census; sandbox path hygiene; positive and negative controls for each
fail-closed channel; and a binding ruling for any accepted static-analysis residual.

## Tags

ci, mutation-testing, required-checks, fail-closed, static-analysis, sandboxing
