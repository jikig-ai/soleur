---
title: "Composite /proc/self/environ deny-lists must permit prior infra-credentials exports and !-leading GHA if: expressions must be wrapped"
date: 2026-12-14
category: best-practices
tags: [github-actions, doppler, security, yaml, testing, g1b, 10582]
module: .github/actions/cf-tunnel-ssh-bridge
---

# Composite /proc/self/environ deny-lists must permit prior infra-credentials exports and !-leading GHA if: expressions must be wrapped

## Context

During the 3-seat pre-merge review of G1b (`#10582`) PR-B (`.github/actions/cf-tunnel-ssh-bridge/action.yml` and 6 caller workflows), both the User-Impact and Security seats caught a deterministic P1 outage that passed the 78/78 local harness, and YAML validation caught an unquoted `!`-leading job `if:` expression before census tests ran.

## Root Causes

1. **Missing exact-case `DOPPLER_TOKEN_TF` in `/proc/self/environ` allow-list:** `.github/actions/infra-credentials/action.yml` unconditionally exports `DOPPLER_TOKEN_TF` to `$GITHUB_ENV` (either the withheld stand-in `dp.pt.tierAplaceholderNotARealToken0000000000` or the real token). Hardening a downstream composite action (`cf-tunnel-ssh-bridge`) with a `DOPPLER_*` deny-list that allowed only `DOPPLER_TOKEN|DOPPLER_PROJECT|DOPPLER_CONFIG` deterministically aborted all 4 live jobs that invoke `infra-credentials` before the bridge. Local unit harnesses started with a clean `env` lacking `DOPPLER_TOKEN_TF`, hiding the interaction.
2. **Unquoted `!`-leading YAML `if:` expression:** Writing `if: !inputs.dry_run || inputs.clean_stray || inputs.rollback` in `.github/workflows/workspaces-luks-cutover.yml` caused YAML parsers to treat `!inputs.dry_run` as a YAML tag and the following `|` as a block-scalar indicator (`ScannerError`).

## Prevention

- Any composite action enforcing a `/proc/self/environ` `DOPPLER_*` deny-list MUST include exact-case `DOPPLER_TOKEN_TF` in its allow-list (matching `infra-credentials/action.yml` and `mint-infra-app-token/action.yml`), set `unset TMOUT LANGUAGE; export LC_ALL=C` before case-folding `${_k^^}`, and include BOTH a positive regression test (`DOPPLER_TOKEN_TF` present -> PASS) and a negative exact-case test (`doppler_token_tf` -> REFUSED).
- Always wrap GitHub Actions `if:` expressions that begin with `!` in `${{ ... }}` and run `yaml.safe_load` across `.github/workflows/*.y*ml` and `.github/actions/**/action.y*ml` immediately after editing workflows.
