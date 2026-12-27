---
title: "Non-IaC bind-mounted LUKS ledger rows, one-hop fixture path isolation, and JS regex/mapper token boundaries"
date: 2026-12-08
category: security
module: encryption-posture-linter
tags: [luks, encryption-posture, static-analysis, test-fixtures, regex-lexer, affected-paths]
related_issues: ["#13365"]
related_prs: ["#13704"]
---

# Learning: Non-IaC bind-mounted LUKS ledger rows, one-hop fixture path isolation, and JS regex/mapper token boundaries

## Problem

While converting `web_host.container_writable_layer` from `plaintext-exception` to `mechanism: "luks"` in `scripts/encryption-posture-ledger.json` and hardening `scripts/lint-encryption-posture.py` (PR `#13704`, `#13365` docs PR-C), three distinct pitfalls surfaced:

1. **Representing non-IaC bind-mounted LUKS surfaces without weakening IaC device-binding invariants (`WC-25` / `MB-L5`):** Terraform `hcloud_volume.*` LUKS rows require a direct `device_binding` block tying the volume's Terraform resource to a host `cryptsetup` format/open chain. A non-IaC runtime surface (`web_host.container_writable_layer`) has no `hcloud_volume.*` resource of its own — it inherits LUKS by bind-mounting container paths onto already-verified LUKS volumes (`hcloud_volume.workspaces_luks` and `hcloud_volume.workspaces`). Relaxing `device_binding` globally to accommodate it would have weakened `WC-25` / `MB-L5` for every Terraform-backed volume.
2. **Literal production paths inside test fixtures leaking into one-hop KB consumer scans:** `scripts/test-affected-kb-consumers.test.sh` performs a one-hop static scan of files referenced by test scripts to assert that every KB artifact referenced by those scripts maps back to a tested surface. Writing literal paths like `"apps/web-platform/infra/ci-deploy.sh"` inside `scripts/lint-encryption-posture.test.sh`'s fixture generators caused the scanner to follow the production `ci-deploy.sh` and inherit unrelated KB references from it.
3. **Naive comment strippers and substring mapper checks failing on JS/TS regex literals and prefix collisions:**
   - A JS/TS comment stripper that skips only string and template literals mis-parses `//` or `/*` inside regex literals (e.g., `/https?:\/\//`, `/\/\*foo/`), blanking live code that follows a regex literal and creating false failures or bypasses.
   - Substring checks like `f"/dev/mapper/{mapper}" in view` silently pass on prefix collisions such as `/dev/mapper/workspaces_old` or `/dev/mapper/workspaces.bak`, and loose `-v` regexes can match named Docker volumes (`-v worktrees_vol:...`) instead of host bind mounts.

## Solution

1. **Sibling `bind_mounted_onto` contract for `non_iac_stores` only (`MB-B1`..`MB-B5`):** Keep `device_binding` mandatory and untouched on all IaC `hcloud_volume.*` LUKS rows (`WC-25` / `MB-L5`). Introduce a mutually exclusive `bind_mounted_onto` object barred on IaC `store_classes` / `tf_inventory` rows (`MB-B1`) and validated fail-closed: backing `stores` must resolve to verified `mechanism: "luks"` rows (`MB-B2`), every `mount_points` file must carry comment-stripped `-v` host bind-mount flags (requiring a `/` or `$` host-path prefix, rejecting named volumes) for every declared container path (`MB-B3`), every `mount_points` file must pin the exact mapper device (`MB-B4`), and every `enforced_by` anchor must appear in comment-stripped code (`MB-B5`).
2. **Compose synthetic fixture paths in test generators:** Build fixture repo paths via variables (e.g., `infra = "apps/web-platform/infra"` and `f"{infra}/ci-deploy.sh"`, or `$INFRA/ci-deploy.sh`) instead of literal production repo-relative strings so `test-affected-kb-consumers.test.sh`'s static one-hop scanner does not falsely link synthetic fixtures to unrelated production script references.
3. **Tokenize JS/TS regex literals and bound mapper tokens:** Track `regex_allowed` state in `_scan_js_code` with `_skip_js_regex` (respecting `\` escapes and `[...]` character classes) so `js_comment_view` never mistakes `/` inside regex literals for comment delimiters, and match mapper devices with an explicit boundary regex `rf"/dev/mapper/{re.escape(mapper)}(?![\w.-])"` alongside confined path resolution (`_resolve_confined_path`, rejecting NUL bytes, symlinks, and traversal).

## Key Insight

- **Add a strict sibling schema for non-IaC inheritance rather than loosening an IaC invariant:** Mutually exclusive, class-gated contracts (`bind_mounted_onto` vs `device_binding`) preserve existing mutation-tested guarantees (`WC-25` / `MB-L5`) with zero blast radius.
- **Keep synthetic test fixture paths decoupled from production path literals** whenever CI runs static one-hop consumer scanners over test files.
- **Static security linters need real lexical boundaries:** Both JS/TS comment stripping (regex literals) and device-path assertions (`(?![\w.-])`, host-path prefix checks) fail open or mis-parse if written as naive substring or comment-only scans.
