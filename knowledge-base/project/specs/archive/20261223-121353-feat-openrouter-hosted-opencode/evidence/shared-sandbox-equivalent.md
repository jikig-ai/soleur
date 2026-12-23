---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
packages: [W12, W13]
status: stage2-prc-static-and-unit-closures-verified-exact-image-runtime-pending
created: 2026-12-22
updated: 2026-12-22
---

# W12/W13 Shared Sandbox Equivalent & Gap Closure Record

> **Honest Qualification Boundary:** Stage-2 PR C closes the source-level launcher, offline env, sibling-container Dockerfile, single-UDS bind-mount, and broker-plugin bundle gaps (`G1`, `G3`, `G4`, `G6`) with unit/closure verification. **Exact-image runtime execution (`docker exec` against a built runner image with live `bwrap` + kernel AppArmor/seccomp) and live host AppArmor profile rollout (`apparmor-soleur-bwrap.profile`, which feeds a `server.tf` `triggers_replace` hash and is intentionally untouched in PR C to guarantee zero live-host mutation) remain `PENDING` for PR D / exact-image qualification.** Any unfixable same-UID or Bash-tool-in-namespace defect discovered during exact-image runtime execution escalates immediately to `D7` (full `#9773`).

## Measured Gap Status (`G1`–`G7` from `w12-exact-image-gap-census.md`)

| Gap ID | PR C Closure Implemented | Verification Anchor | Exact-Image Runtime Status |
|---|---|---|---|
| **G1** | Single-level minimal-allowlist `buildOpencodeBwrapArgs()` in `server/opencode-launcher.ts` (`--unshare-user --unshare-pid --unshare-net --die-with-parent --cap-drop ALL`, Debian 13 merged-`/usr` symlinks, zero `/app`, `/home/soleur`, or `tenantBase` mount) | `test/opencode-usage-provenance.test.ts` (PASS) | Pending built-image `docker exec` |
| **G2** | Minimal-allowlist mount namespace + `--unshare-pid` + `--tmpfs /proc` excludes sibling tenant paths and parent `/proc` by construction | `test/opencode-usage-provenance.test.ts` (PASS) | Pending 2-tenant built-image probe |
| **G3** | `Dockerfile` adds UID `1002:1002` `soleur-broker`, copies supervisor/sidecar (`0:0`/`0555`) and pinned plugin + `.sha256` (`0:0`/`0444`); `buildOpencodeBwrapArgs()` binds ONLY the single per-attempt UDS `a-<attemptId>-<rand>.sock` | `test/opencode-broker-bundles.test.ts`, `test/opencode-broker-sidecar.test.ts`, `test/c4-likec4-version-pin.test.ts` (PASS) | Pending built-image `SO_PEERCRED` probe |
| **G4** | `buildOpencodeEnvironment()` sets `OPENCODE_DISABLE_MODELS_FETCH=1`, excludes `OPENCODE_MODELS_URL`, and pairs with `--unshare-net` | `test/opencode-usage-provenance.test.ts` (PASS) | Pending built-image network-unreachable probe |
| **G5** | Synthetic builder/broker/plugin/lifecycle gauntlet suites verified; exact-image `docker exec` runner queued for built-image qualification | `test/opencode-credential-gauntlet.test.ts`, `test/opencode-broker-*.test.ts` (PASS) | Pending built-image 10-dimension matrix |
| **G6** | Single-level bwrap enforced (zero double-nesting) | `test/opencode-usage-provenance.test.ts` (PASS) | Pending built-image nested-userns `EPERM` probe |
| **G7** | Phase-1 non-shell tool boundary retained (`opencode-model-config.ts` denies unapproved plugins/tools); `apparmor-soleur-bwrap.profile` `deny ptrace` deferred out of PR C because `server.tf:3034` hashes it into a live-host `triggers_replace` provisioner | `test/opencode-model-config.test.ts` (PASS) | Pending built-image `ptrace`/`process_vm_readv` seccomp+AppArmor rollout |
