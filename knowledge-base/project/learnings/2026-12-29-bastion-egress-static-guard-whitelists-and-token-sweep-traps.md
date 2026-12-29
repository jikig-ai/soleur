---
title: "Bastion egress static guard exact whitelists, dash pipe truncation, and provenance token-sweep traps"
date: 2026-12-29
category: infra-hardening
module: apps/web-platform/infra
issue: "#14823"
pr: "#14925"
---

# Learning: Bastion egress static guard exact whitelists, dash pipe truncation, and provenance token-sweep traps

## Problem

While adding conditional `api.cftunnel.com:443` egress for `skuid cloudflared` (`soleur_egress_cf_bootstrap`, `TUN-11732`) and bumping `cloudflared` from `2026.12.0` to `2026.12.2` across 17 pin sites, three subtle defect classes surfaced across multi-agent review and fix rounds:

1. **Regex/prefix static smuggling guards invite sibling bypasses:** Initial `bastion-lint.py` guards checked line prefixes (`^add (table|chain|set|rule) ...`) and verb blacklists rather than exact structural whitelists, leaving semicolon chaining, inline rules inside `add chain { ... }`, extra `BATCH="..."` statements, `ALLOW+=`, and broad `nft=%s` substring exemptions open.
2. **POSIX `/bin/sh` (`dash`) failure-arm telemetry traps:** Appending `skip_cf=` after `systemctl enable --now ... > $D 2>&1` exceeded `_emit`'s `head -c 200` budget behind ~270–455 B of `Created symlink` boilerplate; piping `timeout 10 journalctl ... | head -c 60 || _cf_s=unread` made `|| _cf_s=unread` dead code under `dash` (no `pipefail`); and querying only `_SYSTEMD_UNIT=bastion-egress.service` missed `bastion-egress-refresh.service` triggered by `bastion-egress.timer`. Also, changing `|| _emit ...` to `|| { ... }` broke the paired enable-line regex in `tests/scripts/test-bastion-host-replace-gate.sh` (`F8-T1`).
3. **Cross-file token-sweep trap on provenance documentation:** Adding a test file's literal name (carrying a guarded image token) into `apps/web-platform/infra/cloudflared.provenance.md` tripped that test's repo-wide Guard 3 token-sweep allowlist (`scripts/token-sweep-registry.tsv`), turning a doc-only P3 fix into a CI RED failure.

## Solution

1. **Replace prefix/blacklist checks with exact structural whitelists:** In `apps/web-platform/infra/lib/bastion-lint.py`, pinned `add chain` to an exact `fullmatch`, pinned the `BATCH="..."` literal line-by-line via `PINNED_BATCH_BODY`, pinned `ALLOW` to a single `ALLOW='` assignment, pinned `RUNCMD_NFT_ALLOWED` to the exact four legitimate `runcmd` lines (covering `/etc/nftables.conf` too), and documented the accidental-regression threat model and deliberate-obfuscation static-reader residual.
2. **Match `KM_ARM`/`_egress_why` failure-arm structure and paired tests:** Overwrote `$D` with compact `timeout 10 systemctl show -p Result -p ExecMainStatus soleur-cloudflared.service`, separated `timeout 10 journalctl -b -u bastion-egress.service -u bastion-egress-refresh.service` from the pipe via `&& ... || _cf_s=unread`, used `[ -n "$_cf_s" ] || _cf_s=none` (avoiding `${...}` Terraform `templatefile()` expressions), and updated both `bastion.test.sh` (`tok_ok`, `cf_reads`) and `tests/scripts/test-bastion-host-replace-gate.sh` (`id_timer_check`, `F8-T1-M17`, `F8-T1-M21`) in lockstep.
3. **Use discovery commands instead of guarded filenames in provenance prose:** Documented `git grep -n 'cloudflared-version' apps/web-platform/test/` in `apps/web-platform/infra/cloudflared.provenance.md` and ran `token-sweep-preflight.sh` before finishing fix rounds.

## Key Insight

- When a static linter guards a small, repo-owned template (`bastion-nftables.conf`, `bastion-egress.sh` `BATCH`), exact line-by-line whitelists close entire sibling families in one round, whereas prefix/blacklist rules inevitably leak the next grammar variant.
- Any edit to a cloud-init `systemctl enable --now` line or provenance doc must check paired test suites (`test-bastion-host-replace-gate.sh` and `scripts/token-sweep-registry.tsv`) before committing.

## Session Errors

1. **`lint-shell-capture-exit.py` false positives on multiline test fixture:** Initial `CF-H` mutant anchored on `'set -euo pipefail'` put `set -euo pipefail` at column 0 inside a single-quoted string in `bastion.test.sh`, triggering 11 false-positive findings. — Recovery: Re-anchored on `'ENV_FILE='`. — **Prevention:** Avoid placing `set -euo pipefail` at column 0 inside multiline single-quoted strings in non-`set -e` shell test suites.
2. **Markdownlint MD012 in `ADR-327`:** Trailing double blank line at EOF failed `markdownlint-cli2`. — Recovery: Removed extra blank line. — **Prevention:** Run `markdownlint-cli2` on every edited markdown file before committing.
3. **Missed sibling enable-line pin and `$D` truncation / `dash` pipe bug in `tunnel_connector_start`:** Changing `|| _emit ...` to `|| { ... }` broke `tests/scripts/test-bastion-host-replace-gate.sh` (`F8-T1`/`F8-T1-M17`), left `skip_cf=` truncated past `_emit`'s 200 B cap, left `|| _cf_s=unread` dead under `dash`, and queried only `bastion-egress.service` without `bastion-egress-refresh.service`. — Recovery: Overwrote `$D` with `systemctl show`, separated `journalctl` with `&& ... || _cf_s=unread` over both egress units, and updated both `bastion.test.sh` and `test-bastion-host-replace-gate.sh` with RED mutants. — **Prevention:** Grep `tests/scripts/` whenever changing a `runcmd` `systemctl enable` line, and always mirror `_egress_why`'s separated-status pattern under `/bin/sh`.
4. **Terraform `templatefile()` rejected `${_cf_s:-none}` in `bastion-cloud-init.yml`:** Shell parameter expansion `${...}` was parsed as an undeclared Terraform template variable. — Recovery: Replaced with `[ -n "$_cf_s" ] || _cf_s=none`. — **Prevention:** Never write bare `${...}` shell expansions inside Terraform `templatefile()` `.yml` templates; rely on `bastion.test.sh` `script bytes` and `templatefile-bare-dollar-guard.test.sh`.
5. **Prefix/blacklist smuggling gaps in `bastion-lint.py`:** First pass left `;` chaining, inline `add chain { ... }` rules, `BATCH="..."` smuggling, `ALLOW+=`, and `nft=%s` substring exemptions open across two review passes. — Recovery: Replaced with exact whitelists (`PINNED_BATCH_BODY`, `RUNCMD_NFT_ALLOWED`, exact `add chain` fullmatch, single `ALLOW='`) and added `CF-8..CF-21`. — **Prevention:** Default to exact closed whitelists for fixed repo-owned template blocks rather than regex blacklists (already recorded in `risk-tier-and-fix-rounds.md`).
6. **`shellcheck SC2094` on `tr -d '\0' < "$ENV_FILE" | cmp -s - "$ENV_FILE"`:** Pipeline reading `$ENV_FILE` on both sides tripped SC2094 in `review-scan-gate.sh`. — Recovery: Replaced with `wc -c` vs `tr -d '\0' | wc -c` byte-length comparison. — **Prevention:** Run `shellcheck` directly on edited shell scripts before committing.
7. **Provenance prose tripped mirror-image pin test Guard 3 (`ipp-image-scope`):** Naming the mirror test file verbatim in `cloudflared.provenance.md` introduced a repo-wide guarded token outside its reviewed allowlist. — Recovery: Replaced with `git grep -n 'cloudflared-version' apps/web-platform/test/` and verified 520/520 pass. — **Prevention:** Run `token-sweep-preflight.sh` after doc/provenance edits too, not only code edits.
8. **Non-unique `mutate()` anchor `'ips=""'` on `CF-19`:** Matched `beat_ips=""`, `logs_ips=""`, and `cf_ips=""` in `bastion-egress.sh`. — Recovery: Anchored on two lines (`ips=""\nbeat_ips=""`). — **Prevention:** Verify `mutate()` anchors are unique substrings across the target file.
9. **Stray untracked file `24` in worktree root:** Accidentally left behind during command inspection. — Recovery: Deleted before merge sync. — **Prevention:** Check `git status --short` before every commit and handoff.

## Tags

category: infra-hardening
module: apps/web-platform/infra
