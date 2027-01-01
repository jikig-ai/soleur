// Rendered-`user_data` size guard for the Hetzner web + git-data hosts (#5921).
//
// Hetzner caps cloud-init `user_data` at 32,768 bytes. Before this guard the web host's
// rendered `user_data` was ~282 KB (~8.6x over) because server.tf inlined 22 scripts +
// hooks.json as base64 into the templatefile map. The fix bakes those (plus the journald
// drop-in) into the app image and extracts them at boot, and moves the install ceremony into
// a baked `soleur-host-bootstrap.sh`. This test models the rendered size from the SAME inputs
// terraform uses (template text + base64-of-file sources) and fails if the WEB host exceeds
// the sub-cap budget. It also structurally asserts the extraction contract (AC3/AC4/AC5/AC6/
// AC8) across the cloud-init launcher AND the baked bootstrap, and the Dockerfile<->server.tf
// baked-set parity.
//
// NOT byte-exact: base64 of variable-length secrets is modeled with fixed placeholders, so
// AC11's live `terraform plan` remains the byte-exact source of truth. This test catches the
// gross re-inlining regression class (a script/hooks/config blob re-entering user_data),
// which is what balloons the size past the cap.
//
// git-data (#5927, resolved): the git-data host is a NO-DOCKER host, so #5921's bake-and-extract
// mechanism does not apply. After #5918 (LUKS/transport/remove/provision) its RAW user_data is
// ~41.7 KB — OVER the Hetzner cap. The fix wraps the whole render in Terraform's base64gzip()
// (git-data.tf), which cloud-init auto-decompresses; the base64gzip OUTPUT (~21.9 KB) is what
// Hetzner stores against the cap — UNDER it with ~10 KB headroom. This test now models that
// base64gzip'd size and asserts it stays under a sub-cap budget. CRITICAL: the gzip model reads
// the REAL script bytes for the 5 base64encode(file()) args — gzipping the "x".repeat(N)
// placeholder render collapses ~1000:1 and would make the budget non-discriminating (a re-inlined
// script would gzip to near-nothing and never trip it).

import { test, expect, describe } from "bun:test";
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { gzipSync } from "node:zlib";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";

const REPO_ROOT = join(import.meta.dir, "..", "..", "..");
const INFRA = join(REPO_ROOT, "apps", "web-platform", "infra");
const DOCKERFILE = join(REPO_ROOT, "apps", "web-platform", "Dockerfile");

// Hetzner hard cap; we enforce a sub-cap budget on WEB so a partial re-inlining still fails
// CI with headroom (measured web ~30,800 B as of #6055 — organic growth from ~29,256 B plus the
// char-device sweep sudoers grant). The budget stays ~1,268 B under the hard cap, so a re-inlining
// regression (KB-scale — the failure mode this guards) still trips it. NOTE: web user_data uses
// the #5921 bake-and-extract approach (not git-data's base64gzip); as it keeps growing toward the
// cap, a future base64gzip wrap (like #5927 did for git-data) will be needed — track before the
// next multi-KB cloud-init addition.
const HETZNER_CAP = 32_768;
// Web host base64gzip'd budget (#6090). server.tf wraps the web render in base64gzip() (the
// git-data #5927 precedent, ADR-080 amended for the web host) because the RAW render reached the
// old 31,500 B sub-cap organically and #6090's fresh-boot observability additions (readiness
// gates + emit call-sites that must live IN cloud-init, post-install) pushed it over. We model the
// base64gzip OUTPUT (what Hetzner stores against the cap). Was ~15,064 B / 18,000 B budget. Two
// legitimate arcs grew it: #6090's fresh-boot observability (readiness gates, per-stage emit
// call-sites, the ghcr_login baked-cred + hardened doppler fallback) and #6122's registry-migration
// inline logic (the seed-block zot login + /run/soleur-image-ref resolution + the inngest IREF — all
// MUST live in cloud-init since the seed pull runs pre-bootstrap, so a baked helper can't cover it).
// Merged render ~19.3 KB. Re-baselined to 21,500 B (#6090 recurrence, §1A): the deploy-path
// auth_denied fix adds a fail-open Doppler re-fetch+retry to the seed-block ghcr_login on a
// baked-login FAILURE (not only EMPTY). Like the original ghcr_login baked-cred fallback, this
// MUST live inline in cloud-init (the seed pull runs pre-bootstrap, so a baked helper can't cover
// it), so baking-instead-of-inline is not available here — the sanctioned path is a modest
// re-baseline. Measured render ~21.06 KB; 21,500 B keeps a KB-scale re-inlining tripwire (a
// re-inlined ~1.5+ KB blob trips it) and ~11 KB below HETZNER_CAP. When this climbs further,
// prefer baking new host logic over inline cloud-init (the #5921 pattern) before raising again.
// FLOOR is non-vacuity: a broken model gzipping near-nothing fails loudly. #5921's bake-and-extract
// is RETAINED underneath — base64gzip is layered on top, not a reversal.
// #6396: +~140 B modest re-baseline (21,500 → 21,800). The Vector-shipper BODIES are baked into
// soleur-host-bootstrap.sh (0 user_data, #5921 pattern); the irreducible inline cost is the
// terminal-block boot-emit trap + the ungated `soleur-vector-install` call site + per-host
// SOLEUR_HOST_NAME injection — necessary call-sites, not a re-inlined blob. Comments trimmed first.
// #6425: +100 B modest re-baseline (21,800 → 21,900). Measured 21,716 → 21,784 (+68 B) for the
// col-0 `%{ if web_tunnel_connector ~}` / `%{ endif ~}` connector gate + its one-line pointer
// comment. This is the one addition the "prefer baking over inline" guidance above CANNOT absorb:
// a templatefile directive is evaluated at RENDER time by terraform, so it is irreducibly inline —
// baking it into soleur-host-bootstrap.sh would move it to boot time, after the token is already
// in user_data, defeating the gate's security half. Full rationale lives in server.tf (not
// byte-budgeted); cloud-init.yml carries only a pointer. Comments trimmed first (an earlier draft
// cost +516 B). At 21,800 the headroom was 16 B — below the noise floor of any future edit, which
// would have made the NEXT infra change fail CI for no defect. 21,900 keeps the guard's actual
// purpose intact: a KB-scale re-inlining (~1.5+ KB, the failure mode this exists to catch) still
// trips it, and it stays ~10.9 KB below HETZNER_CAP.
// #6594: +400 B modest re-baseline (21,900 → 22,300). Measured 21,836 → 22,044 (+208 B) for the
// fail2ban `ignoreip = ... 10.0.1.0/24` grant (+60 B) plus its one-line pointer comment (+148 B).
// The grant is a REQUIRED consequence of pinning the tunnel ingress, not an independent addition:
// once `ssh.` resolves to web-1's private IP, a peer connector proxies in from a real source
// address instead of 127.0.0.1, so fail2ban's default loopback ignore no longer covers the CI
// login path — see server.tf's fail2ban_tuning block for the full rationale (a lockout there is
// noVNC-only recovery). "Prefer baking over inline" CANNOT absorb it: fail2ban is reloaded at the
// package-audit stage, BEFORE Docker, so its drop-in cannot come from the post-Docker image
// extraction (server.tf's keep-inline note) — the #5921 treatment that moved journald out is
// structurally unavailable here. Rationale prose was moved to server.tf (free) and only the
// pointer kept, per #6425's precedent. 21,900 would have left 4 B of headroom — the same
// below-the-noise-floor trap #6425 called out at 16 B. 22,300 keeps the guard's purpose intact:
// a KB-scale re-inlining (~1.5+ KB) still trips it, and it stays ~10.2 KB below HETZNER_CAP.
// #6604: on top of #6594's 22,300 baseline, +~150 B for two irreducibly-inline additions the
// "prefer baking over inline" guidance CANNOT absorb: (a) the /mnt/data mount pinned by-id + fstab
// `nofail` + fstab-dedupe guard (the glob binds the wrong device once the LUKS volume attaches —
// MUST be in the runcmd mount, not a baked helper), and (b) the baked-DSN write to
// /etc/default/luks-monitor (the luks-monitor units source it; MUST be written at cloud-init time so
// a Doppler-down boot still pages — DP-9). Merged render measured ~22,256; 22,450 keeps the KB-scale
// re-inlining tripwire (a ~1.5 KB blob → ~23.7 KB trips it) and stays ~10.3 KB below HETZNER_CAP.
// #6459: on top of #6604's 22,450 baseline, +~250 B for the fresh-boot readiness marker's
// irreducibly-inline CALL-SITE. The helper BODY (soleur-fresh-boot-ready, incl. its Doppler token
// fetch) is baked into soleur-host-bootstrap.sh → 0 user_data (#5921 pattern applied). What CANNOT
// be baked is the invocation itself: the marker must run as the LAST runcmd item (AFTER Vector, so
// vector= is truthful) and receives BETTERSTACK_INGEST_URL='${betterstack_ingest_url}' — a
// templatefile splice evaluated at RENDER time (single source of truth = local.betterstack_logs_ingest_url;
// baking a hardcoded copy would re-duplicate the URL constant). Comments trimmed first (2 lines).
// Measured render ~22,564; 22,700 keeps the KB-scale re-inlining tripwire (a ~1.5 KB blob still
// trips it) and stays ~10 KB below HETZNER_CAP.
// #6459 Phase 2.2 part 2: on top of the 22,700 baseline, +~470 B for the 3 web-host probes'
// (#6438/#6548) irreducibly-inline env-writer INVOCATION. The BULK — the env-file-writing logic for
// all 3 /etc/default/web-<probe> files — is baked into web-probe-envwrite.sh (0 user_data, #5921
// pattern applied). What CANNOT be baked is the invocation: it splices the per-host read-scoped
// web_probes token + EXPECTED_IP + endpoints (SOLEUR_WEB_PROBES_TOKEN='${web_probes_token}' …),
// all templatefile values evaluated at RENDER time — a baked helper cannot carry a per-host TF
// secret. Same irreducibly-inline class as the webhook-deploy printf above (and, until #8036 1d
// deleted it, the ghcr_login baked-cred).
// Measured render ~23,168; 23,700 keeps the KB-scale re-inlining tripwire (a ~1.5 KB blob → ~24.7 KB
// still trips it) and stays ~9.1 KB below HETZNER_CAP. When this climbs further, prefer a
// base64gzip-is-already-applied render audit before raising again (headroom to the hard cap is ample;
// the sub-cap budget is the re-inlining tripwire, not a capacity limit).
// #7095: on top of the 23,700 baseline, +~690 B for the re-deliverable Doppler credential's
// irreducibly-inline boot write. The host-side BULK is not in user_data at all — the credential is
// normally delivered by the infra-config webhook channel (0 user_data). What CANNOT be baked is
// the FRESH-HOST write: a host born before the first webhook push would otherwise carry units
// pointing at a credential file that does not exist, and the value spliced here
// ('${soleur_doppler_token_env_b64}') is a templatefile value evaluated at RENDER time from
// local.webhook_doppler_token_env — a baked helper cannot carry a per-host TF secret. Same
// irreducibly-inline class as the webhook-deploy printf above (and the ghcr_login baked-cred was,
// until #8036 1d deleted it).
//
// TRIMMED FIRST, and this is most of the story: the first draft cost +5,116 B because
// soleur-doppler-token.tmpl carried a ~3.8 KB prose header, and that file is injected VERBATIM
// into user_data. Moving the rationale into server.tf (free) and cutting the cloud-init comment
// block to 3 lines took it to +692 B — an 87% reduction — leaving only the 2 runcmd items, a
// 3-line comment and the base64 of a ~200 B env file. Prose in a .tmpl that rides in user_data is
// NOT free; prose in .tf is. Same move as #6425/#6594.
//
// This raise also fixed a hole that made the guard blind to exactly this addition: modeledLen had
// a fail-loud arm for base64encode(file(...)) but none for base64encode(local....), so the new
// local fell through to DEFAULT_REF_LEN and a 5,352-byte blob was scored as 80 bytes. The budget
// was not "passing" before — it was not measuring. A class guard now throws on any unmodeled
// base64encode(local....).
//
// Measured render 24,320; 24,500 keeps the KB-scale re-inlining tripwire (a ~1.5 KB blob → ~25.8 KB
// still trips it) and stays ~8.3 KB below HETZNER_CAP.
//
// #7695 raise: +56 B, from digest-binding the two `soleur-inngest-bootstrap` pin sites in
// cloud-init.yml. They were TAG-ONLY, which left an internal-registry supply-chain hole open; each
// `@sha256:<64 hex>` costs 71 source bytes and ~28 B gzipped. This is the opposite of the class the
// budget guards — it is a bounded, one-time, security-motivated addition, not a re-inlined blob —
// and a ~1.5 KB blob still trips the raised value at ~26.2 KB.
//
// SET FROM THE CI MEASUREMENT (24,556), NOT THE LOCAL ONE (24,524). The two differ by 32 B — gzip
// output is not byte-identical across zlib builds — and the local figure is the LOWER of the two,
// so a budget derived from it reds in CI on the very next run. Re-derive from a CI failure line,
// never from a local run, whenever this is raised again.
// Measured render 24,556 (CI); 24,740 kept ~184 B of headroom, the same margin the 24,500 raise
// used, and stayed ~8.0 KB below HETZNER_CAP.
//
// #8036 1d LOWER (PR #8708): deleting every host-side GHCR leg (the GHCR read-cred bake, the
// seed-block ghcr_login + GHCR pull arm, the app_ghcr_* emits, the colocated /v2/ probe and
// inngest_ghcr_fallback arm, the three `|| echo '${image_name}'` fallbacks) shrank the render
// 24,204 → 23,360 B (local, merge-base f2aa5b1bee vs this branch), and a budget left at 24,740 would
// let a ~1.3 KB re-inlined blob back in unnoticed — the exact class this tripwire exists for. Measured 23,360 locally (after the colocated pull gained
// its `timeout 180`); the CI figure is taken as local + 32 B (the zlib delta recorded above, local
// is the LOWER one), so ~23,392. 23,580 restores the same ~184 B headroom over that and stays
// ~9.2 KB below HETZNER_CAP. If CI reds on the first run, re-derive from its failure line.
//
// #8609 (Phase 0.1) — NOT raised. The credential file gained one conditional line carrying a 60-char
// service token, modeled with real entropy (GITHUB_APP_TOKEN_FIXTURE). Measured locally
// 2026-09-30: 23,352 B with the token empty -> 23,504 B with it set (+152 B), under 23,580 by 76 B
// (~44 B after the recorded +32 B CI zlib delta). After merging #9169 (budget -> 23,800 below) the
// token render measured 23,740 B (~28 B of CI headroom), so the plan's fallback was applied: the
// two comment lines of soleur-doppler-token.tmpl moved into server.tf. Measured 23,436 B locally
// (~23,468 CI), ~330 B under 23,800.
// #9169 RAISE: the ghcr.io hosts-file deny (a byte copy of the registry's runcmd entry, as runcmd[1])
// took the local render to 23,584 B, 4 B over. Same derivation as the lower above: CI ~= local + 32
// = ~23,616; 23,800 restores ~184 B of headroom and stays ~9.0 KB below HETZNER_CAP. If CI reds,
// re-derive from its failure line.
// #9534: +300 B modest re-baseline (23,800 → 24,100). Measured 23,908 B local for the
// egress-gateway runcmd call-site, the SOLEUR_EGRESS_REAPER env flag and the token-dir mount
// on the web container — boot-time call-sites (the bootstrap script body is baked, #5921
// pattern), so irreducibly inline. Comments trimmed first. ~8.7 KB below HETZNER_CAP.
// #9639: +400 B modest re-baseline (24,100 → 24,500). The egress-enforce-probe rc-capture
// restructure (real exit code into the stage detail file + explicit boot-emit before
// poweroff -f) is boot-time runcmd logic — irreducibly inline. Comments trimmed first
// (render 24,364 → 24,268 local); CI ≈ local + 32 → ~24,300; 24,500 restores ~200 B of
// headroom and stays ~8.2 KB below HETZNER_CAP.
// #12167 PR-G: +500 B modest re-baseline (24,500 -> 25,000). The host sysctl net.ipv4.ip_nonlocal_bind=1
// (/etc/sysctl.d/99-soleur-nonlocal-bind.conf write_files entry + its first-boot `sysctl -p` runcmd) must be
// IRREDUCIBLY inline: it is a 2-line boot-time kernel setting that has to exist before docker.service starts
// the container publishing on the not-yet-leased private NIC, so it cannot ride the baked-script seed
// (installed later, by soleur-host-bootstrap.sh). Comments trimmed first (the in-file comment is one line;
// the YAML explanation lives in the paragraph here, not in cloud-init.yml). Measured 24,752 B local without the
// one-line in-file comment (the baseline was under the 24,500 budget; the comment adds a few tens of bytes), so
// ~24,790 with it; CI ~= local + 32 -> ~24,820; 25,000 leaves ~180 B of headroom (the same margin the earlier
// raises used) and stays ~7.7 KB below HETZNER_CAP, so a ~1.5 KB re-inlined blob still trips it.
// #12008 (ADR-326): +400 B modest re-baseline (25,000 -> 25,400). The kernel-settle runcmd item (one reboot
// onto the kernel the bounded apt line just installed, before any item unsafe to re-run) plus the one package
// token and the dpkg repair on that line. IRREDUCIBLY inline: it runs right after STAGE=apt_install, before the
// baked bootstrap is seeded, so it cannot ride that script. Comments trimmed first (the in-file comment is one
// short line; the explanation lives in ADR-326). Measured 25,192 B local; CI ~= local + 32 -> ~25,224; 25,400
// leaves ~176 B of headroom (the same margin the earlier raises used) and stays ~7.3 KB below HETZNER_CAP.
// #13771 (Epic #13780 Wave 1.4, ADR-343): +300 B modest re-baseline (25,400 -> 25,700). The single-line
// hybrid-PQ-first `KexAlgorithms` directive in /etc/ssh/sshd_config.d/01-hardening.conf (zero extra prose
// comments) must live inline in cloud-init write_files so sshd boots hardened before any post-Docker step.
// Measured 25,468 B local; CI ~= local + 32 -> ~25,500; 25,700 leaves ~200 B of headroom (matching the
// #12008/#12167 margin) and stays ~7.0 KB below HETZNER_CAP so a ~1.5 KB re-inlining still trips it.
// #14081 PR 1 (Epic #13780, ADR-346): +200 B modest re-baseline (25,700 -> 25,900). Adds the irreducibly-inline
// 0600 /etc/default/webhook-tls-doppler write (modeled with real-entropy 60-char WEBHOOK_TLS_TOKEN_FIXTURE) +
// `/usr/local/bin/soleur-webhook-tls-activate || exit 1` call-site (activator body baked in soleur-host-bootstrap.sh,
// 0 user_data bytes; zero inline comments). Measured 25,628 B local (+132 B vs 25,496 B on origin/main);
// CI ~= local + 32 -> ~25,660 B; 25,900 leaves ~240 B of CI headroom and stays >6.8 KB below HETZNER_CAP so a
// ~1.5 KB re-inlining still trips it.
const WEB_GZIP_BUDGET = 25_900;
const WEB_GZIP_FLOOR = 10_000;
// git-data base64gzip'd budget (#5927). Measured base64gzip output ~21,929 B; the 28,000 B
// budget leaves ~6 KB headroom over that — loose enough for Go(terraform)-vs-node(zlib) header/
// level differences + CI jitter, tight enough to catch a re-inlined script re-ballooning the raw
// payload. The FLOOR (10,000 B) is non-vacuity: the modeled render must gzip to something real,
// so a broken model that gzips near-nothing (e.g. accidentally x-run placeholders) fails loudly.
// (#7264) RETUNED for the STRIPPED render. These bracketed the unstripped document until
// the template strip landed, so they measured a payload no host receives.
//
// TWO DIFFERENT NUMBERS, deliberately. terraform's own base64gzip of the real render is
// the authoritative gate (git-data-userdata-budget.sh). THIS model computes a smaller
// figure, because it approximates variable-length values from SECRET_LENGTHS rather than
// substituting real secrets — the same systematic gap the registry arm carries. So the
// bracket is set against the MODEL's output, not against the artifact's, and 3,000 is
// non-vacuity (a model that stopped substituting content, or a strip that ate the payload,
// gzips to near-nothing and reds here).
//
// (#8211) RE-BASELINED 9,000 -> 10,500, and the paragraph above corrected. It said the model
// computes 6,040 B and that 9,000 kept a "~1.5x re-inlining tripwire". Both were stale:
// measured 2026-09-23, origin/main computes 8,784 B, so the tripwire had eroded to 216 B —
// 2.4% — by organic growth that no PR re-baselined. A tripwire nobody re-measures stops being
// one, and the next PR to add a line would have paid for everyone's drift.
//
// This PR's git-data boot verification (the plaintext read-only check, the residue counts, the
// fence-on-mapper assertion, the store marker and the erasure self-probe) adds 312 B, to
// 9,096 B. It is inline-mandatory: the checks gate whether the host may serve its store at
// all, so they run in the bootstrap before anything else, and no baked helper can cover a
// check whose whole job is to run at boot. Baking-instead-of-inline is therefore unavailable
// here, and the sanctioned path is a modest re-baseline (the #6090 §1A precedent above).
//
// 10,500 restores a real tripwire: ~1.4 KB of headroom over the measured 9,096, so a
// re-inlined KB-scale blob — the failure mode this guards — still reds. Re-measure BOTH
// numbers when this next moves; quoting a figure without re-deriving it is what produced the
// stale paragraph above.
//
// (#6780, 2026-10-13) RE-BASELINED 10,500 -> 31,000 and FLOOR 3,000 -> 20,000, and the
// "measured 9,096" figure above exposed as wrong: the model's `${name}` regex never
// matched the template's `${indent(6, name)}` interpolations, so every indent-delivered
// payload — git-data's ENTIRE baked script set, ~20 KB gzipped — was substituted as a
// ~35-byte literal. 9,096 measured a render with the scripts missing; the honest model
// reads 29,800 and the byte-authoritative terraform render (git-data-userdata-budget.sh)
// reads 30,744 stored / 2,024 headroom. The same blind spot let git-data grow from
// ~9 KB real to ~30.7 KB real with no arm objecting. TEMPLATE_VAR_RE now expands the
// indent() form, and the FLOOR is raised to 20,000 specifically so that a regression
// re-blinding the embed (model would fall back to ~9 KB) reds instead of greens.
// (#13771, 2026-12-11) Hybrid-PQ KexAlgorithms in 01-hardening.conf + sshd -T check: model reads
// 30,120 B and git-data-userdata-budget.sh reads 31,068 B stored / 1,700 B headroom (fits inside 31,000).
const GIT_DATA_BUDGET = 31_000;
const GIT_DATA_FLOOR = 20_000;
// (#7278) registry base64gzip'd budget. THE REGISTRY HAD NO ARM HERE AT ALL until #7278, and
// that absence is the whole finding: `hcloud_server.registry` has rendered
// `base64gzip(templatefile("cloud-init-registry.yml", …))` since #6122 with no comment strip and
// no size guard, and it crossed the cap silently — 34,628 B against Hetzner's 32,768 B, i.e.
// 1,860 B OVER, before this issue added a single byte. That figure is terraform's OWN base64gzip;
// `gzip -9` on the raw file reads 34,320 and is FORBIDDEN as a measurement here
// (git-data-userdata-budget.sh:19-22 — it overstates headroom). The model below necessarily
// differs by a few hundred bytes (node zlib vs Go zlib), which is why callers assert a BUDGET and
// never equality. Every registry provisioning event
// (the `registry-luks-recut` this lever needs for activation included) fails at the Hetzner API
// in that state, which is why this guard lands ahead of the lever itself.
//
// zot-registry.tf now strips whole-line rationale comments at render time (ADR-152's
// git-data precedent, `local.registry_rationale_strip`), taking the render to ~9 KB. The BUDGET
// keeps the KB-scale re-inlining tripwire; the FLOOR is non-vacuity — a model that stopped
// substituting real values, or a strip that ate the entire payload, gzips to near-nothing and
// fails loudly here rather than at a dark host.
// (#7695) The inngest pair, and the arm that DID NOT EXIST when it was needed: `000fa471`
// (#7778, 2026-09-04) took the inngest render ~8 KB past the cap and it shipped. Nothing caught
// it for four days because the merge apply of apply-web-platform-infra.yml is an explicit
// `-target=` allow-list containing NO `hcloud_server.*` — so terraform never planned the resource
// and never submitted the payload to Hetzner, which is the only thing that validates it. (An
// earlier revision of this comment blamed the absence of `ignore_changes = [user_data]`. That is
// backwards: absent `ignore_changes` is what makes a user_data change visible to the plan, so
// adding it would have been quieter, not louder.) The first dispatched replace destroyed the host
// and could not recreate it.
//
// The BUDGET below brackets a render this model measures at ~10.5 KB. The byte-authoritative
// figure is 10,892 B stored / 21,876 B headroom, from
// `apps/web-platform/infra/inngest-userdata-budget.sh` — which renders through terraform's own
// base64gzip rather than node zlib, and is the number to trust when the two disagree.
// (#7695) grok-dogfood. Surfaced by the WALKER arm at the bottom of this file on its first run:
// this host renders `base64gzip(templatefile(..., {}))` and had NO byte measurement of any kind,
// neither a budget script nor an arm here — the fourth base64gzip'd host, uncovered for the same
// reason inngest was, which is that coverage was added per-incident and never as a class.
//
// Its var map is EMPTY, so unlike every other host here the model needs no stubs and is
// byte-exact rather than an upper bound. Template is ~3.4 kB raw, so the stored payload is ~1 kB;
// the floor is set below that and the budget well under the cap. This host is `count`-gated
// (local.grok_dogfood_enabled) and usually absent from the plan — which is exactly why a size
// defect here would sit unnoticed until someone enabled it.
// (#8714 5.3b-iii, ADR-185 amendment 2026-09-28) 20_000 -> 21_000. The registry host now carries the
// zot boot-image fetch-and-verify step; measured 20,408 B stored (terraform base64gzip,
// registry-userdata-budget.sh), so this leaves 592 B of slack (a ~1.5 KB re-inlining still trips it)
// and ~11.8 KB below HETZNER_CAP. The 8,000 B headroom POLICY is unchanged; above 24,767 is a policy
// change needing its own ADR.
// (#7270, ADR-185 addendum 2026-09-28) the zot liveness feeder's per-boot counters and five
// liveness_* fields on SOLEUR_ZOT_DISK fit without raising the constant: measured 20,932 B stored,
// leaving 68 B of slack at the time.
// (#9373, 2026-10-10) 21_000 -> 21_600. Classifying the zot upload error line on the parsed `func`
// field (one jq field, one read variable, a tri-state is_cap_exempt and its call-site restructure)
// measures 21,012 B stored by registry-userdata-budget.sh (was 20,944 B; +68 B), which sits over the
// old constant. 600 B of slack, the #8714 precedent; ~11.7 KB remains below HETZNER_CAP and the
// 8,000 B headroom POLICY (24,767 B ceiling) is unchanged. This node-zlib model can differ from
// terraform's base64gzip by a few hundred bytes, so the figure above is the authority and CI's
// registry-userdata-budget job is the check.
// (#13777, 2026-12-26) 21_600 -> 22_800. Adding ML-KEM-first hybrid-PQ KexAlgorithms to
// /etc/ssh/sshd_config.d/01-hardening.conf, sshd -t + ssh.service reload, explicit cron package,
// Before=var-lib-zot.mount, and fail-closed blkid/isLuks/mkfs guards measures 22,380 B stored by
// registry-userdata-budget.sh (10,388 B headroom under HETZNER_CAP). Keeps 420 B of slack per the
// #8714/#9373 precedent while preserving the 8,000 B headroom POLICY (24,767 B cap; 1,967 B runway
// remains before any structural shrink is required).
const REGISTRY_GZIP_BUDGET = 22_800;
const REGISTRY_GZIP_FLOOR = 4_000;
const GROK_DOGFOOD_GZIP_BUDGET = 8_000;
const GROK_DOGFOOD_GZIP_FLOOR = 500;
// (#13157) The bastion's whole render is stored base64gzip'd (bastion.tf). The byte authority is
// terraform's own base64gzip; this node-zlib model is the terraform-free arm the #7695 walker below
// requires, and the cap itself is enforced by bastion.tf's precondition (ADR-327 keeps the #13157 figures).
// (#13414) The three bastion scripts are raw text now: bastion.test.sh's BUDGET line measured 20,208 B stored
// (terraform 1.10.5, fixture inputs, 2026-12-04; was 26,508 B in the same fixture shape, and the minted-URL
// render was 26,512 B), and this model reads 19,356 B. The bracket is an early warning, not the cap: model
// +1.5 KB / -2 KB. Re-encoding the egress script as base64 models 23,172 B (over), and dropping its slot
// 15,716 B (under).
// (#12867 PR B) The proof script (raw), the gate drop-in, 02-jump.conf, the jump key, pin and gate env files and the
// ssh_hostkey/ssh_listen stages: bastion.test.sh's BUDGET line measured 25,648 B stored (terraform 1.17.2, fixture
// inputs, 2026-12-05; 7,120 B under the cap), and this model reads 24,604 B. Re-based on the same rule: model +1.5 KB / -2 KB.
// (#12867 J-log) The jump login log (bastion-jump-log.sh raw, its service and timer, the nft log row and the
// jump_log_timer stage): bastion.test.sh's BUDGET line measured 31,528 B stored (terraform 1.17.2, fixture inputs,
// 2026-12-07; 1,240 B under the cap), and this model reads 30,300 B. Re-based on the same rule: model +1.5 KB / -2 KB.
// (#12867 C-a) The connector blocks: the model now evaluates `%{ if [!]bastion_tunnel_connector ~}` (it measured both
// arms' bodies before, 32,416 B). The off render reads 30,188 B in this model against bastion.test.sh's 31,412 B
// stored (terraform), inside the bracket, so the bracket stands; the on render reads 25,820 B (27,256 B stored).
// (#13771, 2026-12-11) Hybrid-PQ KexAlgorithms in 01-hardening.conf + bastion_kex_proof in bastion-hostkey-proof.sh
// sit inside the same 31,800 B bracket.
const BASTION_GZIP_BUDGET = 31_800;
const BASTION_GZIP_FLOOR = 28_300;
// #8562 (2026-09-28): 18_000 -> 20_000. The first-boot provision path moved out of runcmd into a
// latched, retrying systemd unit (a ~200-line write_files script + .service + .timer), which this
// model measures at 18,072 B. The byte-authoritative terraform measurement is 18,396 B stored /
// 14,372 B headroom under the 32,768 B cap (inngest-userdata-budget.sh, the CI gate). This is the
// early-warning bracket, not the cap: it keeps ~1.6 KB of warning margin, the same margin the
// 18_000 bracket left over the pre-#8562 16,400 B, and matches REGISTRY_GZIP_BUDGET.
// #10217 (2026-10-13): +2,500 B modest re-baseline (20,000 -> 22,500). Modeled ~19.9 KB -> 21,132
// (+~1.3 KB) for the attach-race fix's irreducibly-inline code: the reopen script's new
// ensure_mount (atomic fstab install + kernel-served-layer pop loop + named fail classes),
// wait_dev's timeout-wrapped probes and post-settle re-probe in BOTH readers, the
// reopen_pointer_lost evidence refusal, and the backing_is noop check. The mechanism itself, not
// prose — the reopened script ships in user_data because it exists to heal a first-boot-aborted
// host, so nothing it contains can come from the store it mounts. 22,500 keeps ~1.4 KB warning
// margin over the model and stays ~10.2 KB below HETZNER_CAP; byte-authoritative terraform
// measures 21,520 B stored (inngest-userdata-budget.sh, the CI gate).
// #6780 (2026-10-13): +9,800 B re-baseline (22,500 -> 32,300) and FLOOR 4,000 -> 26,000.
// The #6780 config-refresh consumer (ADR-135 amendment) adds the refresh script inline,
// infra-config-install.sh + cosign-trusted-root.json as file()-backed `${indent(6, …)}`
// embeds (the b64 forms were measured ~4.5 kB heavier and overflowed), two systemd units,
// and the applied.version seed — modeled ~31.5 KB; byte-authoritative terraform measures
// 31,868 stored / 900 B headroom (inngest-userdata-budget.sh, the CI gate). The
// CAP-minus-8KB invariant the "stay discriminating" arm used to assert cannot hold any
// more — the consumer took ~10.3 KB of the old headroom — so it relaxes to a strict
// below-cap bracket with the real headroom recorded here. FLOOR 26,000 sits above the
// ~24,948 the model computes with the indent() embeds dropped (the re-blinding
// regression class; see the GIT_DATA_BUDGET rebaseline note), so a model that stops
// substituting the two file() payloads reds instead of greens.
const INNGEST_GZIP_BUDGET = 32_300;
const INNGEST_GZIP_FLOOR = 26_000;

const IMAGE_NAME = "ghcr.io/jikig-ai/soleur-web-platform:latest";
// Modeled byte lengths for render-time values that are NOT base64-of-a-file. base64-of-file
// args are computed exactly from disk; only these variable-length values are approximated.
const SECRET_LENGTHS: Record<string, number> = {
  image_name: IMAGE_NAME.length,
  tunnel_token: 220,
  webhook_deploy_secret: 64,
  // `doppler_token` is the SHARED web / registry / git-data length model (48): do not move it for one host.
  // The dedicated Inngest host's longer `dp.st.prd.` + 48-char-body stubs (58 B each) live in
  // INNGEST_SECRET_LENGTHS below, which only that host's render call uses.
  doppler_token: 48,
  doppler_flip_token: 58,
  resend_api_key: 40,
  ci_ssh_public_key_openssh: 120,
  git_transport_pubkey: 120,
  git_provision_pubkey: 120,
  git_remove_pubkey: 120,
  git_data_volume_id: 24,
  git_data_luks_volume_id: 24,
};
// The dedicated Inngest host's override of the shared table: BOTH of its Doppler tokens are stubbed at
// `dp.st.prd.` (10) + a 48-char body = 58 B in inngest-userdata-budget.sh. This table is a LENGTH model
// ("x".repeat(n) gzips to almost nothing), so it cannot resolve entropy; the byte-and-entropy gate is
// that script. A test below pins this to the script's stub total so the two cannot drift.
const INNGEST_SECRET_LENGTHS: Record<string, number> = { ...SECRET_LENGTHS, doppler_token: 58 };
// The .tf sources modeledLen resolves a bare `local.<x>` against, to decide whether that local is
// blob-backed (large) or a short scalar. Read lazily at first use so module init order cannot bite.
const BLOB_SCAN_TF: string[] = ["server.tf", "zot-registry.tf", "inngest-host.tf", "git-data.tf"]
  .map((f) => {
    try {
      return readFileSync(join(INFRA, f), "utf8");
    } catch {
      return "";
    }
  })
  .filter(Boolean);

const DEFAULT_REF_LEN = 80;

function b64len(bytes: number): number {
  return 4 * Math.ceil(bytes / 3); // terraform base64encode: padded, no line breaks — exact.
}

// (#7025, R7) The git-data render moved out of git-data.tf and into
// modules/git-data-userdata/main.tf, which BOTH the production root and the rung-2 rehearsal
// root call. From two levels down, its template reference is
// `templatefile("${path.module}/../../cloud-init-git-data.yml", {` — so the anchor must
// tolerate a `../` prefix run.
//
// Matched with a REGEX carrying an explicit `(?:\.\./)*` rather than by loosening the string
// search to an `indexOf` on the basename: a substring match on `cloud-init-git-data.yml", {`
// would also hit any OTHER templatefile call naming the same file, and silently parse the
// wrong map. Callers keep passing the INFRA-relative basename; the prefix is a property of
// where the caller's .tf sits, not of which template it renders.
function extractTemplatefileMap(tfSrc: string, cloudInitFile: string): string {
  const anchorRe = new RegExp(
    `templatefile\\("\\$\\{path\\.module\\}/(?:\\.\\./)*${cloudInitFile.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}",\\s*\\{`,
  );
  const m = anchorRe.exec(tfSrc);
  if (m === null) throw new Error(`templatefile anchor for ${cloudInitFile} not found`);
  const start = m.index;
  let i = start + m[0].length;
  let depth = 1;
  const bodyStart = i;
  for (; i < tfSrc.length && depth > 0; i++) {
    if (tfSrc[i] === "{") depth++;
    else if (tfSrc[i] === "}") depth--;
  }
  return tfSrc.slice(bodyStart, i - 1);
}

function parseVarMap(mapBody: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const raw of mapBody.split("\n")) {
    const line = raw.trim();
    if (!line || line.startsWith("#")) continue;
    const m = /^([a-zA-Z0-9_]+)\s*=\s*(.+?)\s*$/.exec(line);
    if (m) out[m[1]] = m[2];
  }
  return out;
}

// #7095 — render soleur-doppler-token.tmpl the way terraform does, with modeled values. The
// file is small but NOT negligible: it rides in user_data verbatim, and modeling it as an
// 80-byte DEFAULT_REF_LEN scored a multi-KB blob as 80 bytes — the exact silent under-count
// the base64encode(file()) guard above exists to prevent, reached through a different shape.
//
// #8609 — the template gained ONE conditional line (GITHUB_APP_DOPPLER_TOKEN, the web host's read
// token for the isolated soleur-github-app project), rendered only when the Tier-B variable is set.
// The budget arms model the WORST case the host will actually boot with: a real-entropy 60-char
// `dp.st.prd.<50 random>` service token. Entropy matters here for the reason recorded at
// web_colocate_inngest in variables.tf (an x-run placeholder gzips ~1000:1 and would under-count),
// so the value is 50 base62 characters derived from sha512 — deterministic across runs, random-
// shaped to gzip. Split across concatenation so no contiguous token-shaped literal sits in source.
// Phase 0.1 measurement (#8609 plan): see the web budget arm below for the recorded numbers.
function makeDopplerTokenFixture(seed: string): string {
  const b62 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
  const bytes = createHash("sha512").update(seed).digest();
  let s = "";
  for (let i = 0; i < 50; i++) s += b62[bytes[i] % 62];
  return "dp." + "st." + "prd." + s;
}

const GITHUB_APP_TOKEN_FIXTURE: string = makeDopplerTokenFixture("soleur-8609-budget-fixture");

// Deterministic high-entropy 60-char Doppler service token model for webhook_tls_token (#14081 PR 1, CTO R3).
const WEBHOOK_TLS_TOKEN_FIXTURE: string = makeDopplerTokenFixture("soleur-14081-webhook-tls-budget-fixture");
const WEBHOOK_TLS_TOKEN_EXPR = /^doppler_service_token\.webhook_tls_web\.key$/;
function webhookTlsTokenModel(name: string, expr: string): string | null {
  if (name !== "webhook_tls_token" && !expr.includes("doppler_service_token.webhook_tls_web")) return null;
  if (name !== "webhook_tls_token" || !WEBHOOK_TLS_TOKEN_EXPR.test(expr)) {
    throw new Error(`unmodeled webhook_tls_token expression for ${name}: ${expr}`);
  }
  return WEBHOOK_TLS_TOKEN_FIXTURE;
}

// (#13782 D4) The bastion connector's webhook TLS trust anchor, base64encode(tls_self_signed_cert.webhook_tls.cert_pem):
// public, but high-entropy (a DER certificate base64'd twice), so an x-run would gzip ~1000:1 and read as headroom.
// 908 chars is the base64 of a 680 B PEM of webhook-tls.tf's shape (P-256, O/CN subject, two IP SANs, 10 y),
// measured 2026-12-13; the bytes are base64 of sha512-chained digests, deterministic across runs.
const WEBHOOK_TLS_CA_B64_LEN = 908;
const WEBHOOK_TLS_CA_B64_FIXTURE: string = (() => {
  const parts: Buffer[] = [];
  let h = createHash("sha512").update("soleur-13782-webhook-tls-ca-fixture").digest();
  while (Buffer.concat(parts).length * 4 < WEBHOOK_TLS_CA_B64_LEN * 3 + 3) {
    parts.push(h);
    h = createHash("sha512").update(h).digest();
  }
  return Buffer.concat(parts).toString("base64").slice(0, WEBHOOK_TLS_CA_B64_LEN);
})();
const WEBHOOK_TLS_CA_EXPR = /^local\.bastion_tunnel_connector \? base64encode\(tls_self_signed_cert\.webhook_tls\.cert_pem\) : ""$/;
function webhookTlsCaModel(name: string, expr: string): string | null {
  if (name !== "bastion_webhook_tls_ca_b64") return null;
  if (!WEBHOOK_TLS_CA_EXPR.test(expr)) throw new Error(`unmodeled bastion_webhook_tls_ca_b64 expression: ${expr}`);
  return WEBHOOK_TLS_CA_B64_FIXTURE;
}

// Terraform's `%{ if v != "" ~}` BODY `%{ endif ~}` with the `~` strip markers, for the one
// directive shape the template uses. Anything else is refused: a second directive the model does
// not evaluate would leave its literal `%{` text in the render and silently mis-measure it.
const TMPL_IF_RE = /%\{ if ([a-zA-Z0-9_]+) != "" ~\}\n([\s\S]*?)%\{ endif ~\}\n?/g;
function evalTmplIfs(tmpl: string, strVals: Record<string, string>): string {
  const out = tmpl.replace(TMPL_IF_RE, (_w, n: string, body: string) => {
    if (!(n in strVals)) throw new Error(`template directive references unmodeled var ${n}`);
    return strVals[n] !== "" ? body : "";
  });
  if (out.includes("%{")) throw new Error("template carries an unmodeled %{ directive");
  return out;
}

// (#12867 C-a) The bastion template's boolean blocks: `%{ if NAME ~}` / `%{ if !NAME ~}` ... `%{ endif ~}`, each
// directive alone on a column-0 line (bastion.test.sh's no_directive pins that shape), unnested. `~}` eats the rest
// of its own line, so a block renders as its body lines or as nothing. Anything else is refused, as evalTmplIfs does:
// an unevaluated directive would leave its text (and both arms' bodies) in the render and mis-measure it.
const TMPL_BOOL_RE = /^%\{ if (!?)([a-z0-9_]+) ~\}\n([\s\S]*?)^%\{ endif ~\}\n/gm;
function evalTmplBools(tmpl: string, vals: Record<string, boolean>): { out: string; blocks: number } {
  let blocks = 0;
  const out = tmpl.replace(TMPL_BOOL_RE, (_w, neg: string, n: string, body: string) => {
    if (!(n in vals)) throw new Error(`template directive references unmodeled bool ${n}`);
    if (body.includes("%{")) throw new Error(`template nests a directive inside the ${n} block`);
    blocks++;
    return vals[n] !== (neg === "!") ? body : "";
  });
  if (out.includes("%{")) throw new Error("template carries an unmodeled %{ directive");
  return { out, blocks };
}

function renderDopplerTokenEnv(githubAppToken: string = GITHUB_APP_TOKEN_FIXTURE): string {
  const tmpl = evalTmplIfs(readFileSync(join(INFRA, "soleur-doppler-token.tmpl"), "utf8"), {
    github_app_doppler_token: githubAppToken,
  });
  const vals: Record<string, number> = {
    doppler_token: SECRET_LENGTHS.doppler_token,
    // Sentry DSN components: host, numeric project id, 32-hex public key. Fixed modeled widths —
    // their exact bytes are unknown at test time and they total ~60 B, well under the noise floor.
    sentry_ingest_domain: 40,
    sentry_project_id: 8,
    sentry_public_key: 32,
  };
  return tmpl.replace(/\$\{([a-zA-Z0-9_]+)\}/g, (_w, n: string) => {
    if (n === "github_app_doppler_token") return githubAppToken;
    if (!(n in vals)) {
      throw new Error(`soleur-doppler-token.tmpl references unmodeled var \${${n}}`);
    }
    return "x".repeat(vals[n]);
  });
}

function modeledLen(
  name: string,
  expr: string,
  tfSrc: string,
  lengths: Record<string, number> = SECRET_LENGTHS,
): number {
  const fileMatch = /^base64encode\(file\("\$\{path\.module\}\/([^"]+)"\)\)$/.exec(expr);
  if (fileMatch) return b64len(readFileSync(join(INFRA, fileMatch[1])).byteLength);
  // Guard: any other base64encode(file(...)) shape must be recognized, else the model would
  // silently under-count a large blob and mask a re-inlining regression.
  if (/base64encode\(file\(/.test(expr)) {
    throw new Error(`unrecognized base64encode(file()) for ${name}: ${expr}`);
  }
  // #6780 — file()-backed vars (`file(...)` / `replace(file(), local.<strip>, "")`) land
  // real file text via the `${indent(6, …)}` idiom — resolve them through the shared
  // helper rather than a bare-file x-run, which gzips ~1000:1 and reads as headroom.
  const fileBacked = resolveFileBackedValue(expr, tfSrc, name);
  if (fileBacked !== null) return Buffer.byteLength(fileBacked, "utf8");
  if (/^base64encode\(local\.hooks_json\)$/.test(expr)) {
    const tmpl = readFileSync(join(INFRA, "hooks.json.tmpl"), "utf8");
    const rendered = tmpl.replace(
      /\$\{jsonencode\(webhook_deploy_secret\)\}/g,
      JSON.stringify("x".repeat(SECRET_LENGTHS.webhook_deploy_secret)),
    );
    return b64len(Buffer.byteLength(rendered, "utf8"));
  }
  if (/^base64encode\(local\.webhook_doppler_token_env\)$/.test(expr)) {
    return b64len(Buffer.byteLength(renderDopplerTokenEnv(), "utf8"));
  }
  const caModel = webhookTlsCaModel(name, expr);
  if (caModel !== null) return caModel.length;
  const tokModel = webhookTlsTokenModel(name, expr);
  if (tokModel !== null) return tokModel.length;
  // #7095 — CLASS guard, not just an instance. The base64encode(file(...)) shape above has had a
  // fail-loud arm since #5927; base64encode(local....) did not, so a new local fell through to
  // DEFAULT_REF_LEN and was scored at 80 bytes regardless of its real size. Any local-backed
  // blob must be modeled explicitly or fail here — silently under-counting is what masks a
  // re-inlining regression, and it is worse than a red test because it reads as headroom.
  if (/base64encode\(local\./.test(expr)) {
    throw new Error(`unmodeled base64encode(local....) for ${name}: ${expr} — add an explicit branch; DEFAULT_REF_LEN would under-count it`);
  }
  if (/^sha256\(/.test(expr)) return 64;
  if (name in lengths) return lengths[name];

  // #7695 — WIDEN THE CLASS GUARD FROM `base64encode(...)` TO ANY FILE- OR LOCAL-BACKED BLOB.
  // The two guards above are shaped around `base64encode(`, so a BARE `file("...")` or a bare
  // `local.<something_large>` fell straight through to DEFAULT_REF_LEN. Measured during review:
  // re-inlining a 92,228-byte script as a bare `file(...)` scored 80 bytes and left all three
  // inngest arms GREEN while the real payload went ~3x the Hetzner cap. That is the same
  // under-count the `base64encode(local....)` comment above describes, reached through a shape
  // its regex does not name — and it "reads as headroom", which is the dangerous direction.
  //
  // A bare `var.*` is deliberately NOT covered: every var is unbounded at plan time, so there is
  // nothing to model, and SECRET_LENGTHS/DEFAULT_REF_LEN is the standing approximation for them.
  // The residual is recorded rather than papered over — the terraform-side
  // `lifecycle.precondition` on hcloud_server.inngest is what actually weighs the real value.
  if (/(^|[^a-zA-Z0-9_])file\(/.test(expr)) {
    throw new Error(
      `unmodeled file()-backed value for ${name}: ${expr} — add an explicit branch; ` +
        `DEFAULT_REF_LEN (${DEFAULT_REF_LEN} B) would under-count it and read as headroom`,
    );
  }
  // A bare `local.<x>` is refused ONLY when that local is BLOB-BACKED, i.e. its own definition
  // reads a file. A blanket refusal is wrong and was measured so: `local.registry_endpoint`,
  // `local.zot_pull_user` and `local.git_data_doppler_sha256` are short scalars that
  // DEFAULT_REF_LEN approximates correctly, and refusing them reds three unrelated host arms.
  // The hazard is size, not indirection — so resolve the local and ask whether it can be large.
  const localMatch = /(?:^|[^a-zA-Z0-9_])local\.([a-zA-Z0-9_]+)/.exec(expr);
  if (localMatch) {
    const localName = localMatch[1];
    const defRe = new RegExp(`^\\s*${localName}\\s*=\\s*(.+)$`, "m");
    for (const tf of BLOB_SCAN_TF) {
      const def = defRe.exec(stripHclLineComments(tf));
      if (def && /(^|[^a-zA-Z0-9_])(file|templatefile)\(/.test(def[1])) {
        throw new Error(
          `unmodeled blob-backed local for ${name}: local.${localName} = ${def[1].trim()} — ` +
            `add an explicit branch; DEFAULT_REF_LEN (${DEFAULT_REF_LEN} B) would under-count it`,
        );
      }
    }
  }
  return DEFAULT_REF_LEN;
}

// `${indent(N, name)}` — terraform's idiom for landing a multi-line file() var inside a
// YAML block scalar (the template writes `      ${indent(6, name)}` under `content: |`;
// terraform's indent() prepends spaces to lines 2..n and line 1 inherits the literal
// indentation already in front of the interpolation). The model must expand it — leaving
// it literal would drop the embedded file's ~27 kB from the measurement entirely, the
// exact silent under-count this file exists to catch (#6780).
const TEMPLATE_VAR_RE = /\$\{(?:indent\((\d+),\s*)?([a-zA-Z0-9_]+)\s*\)?\}/g;

function applyTemplateVars(
  cloudInitFile: string,
  s: string,
  resolve: (name: string) => string,
): string {
  return s.replace(TEMPLATE_VAR_RE, (_whole, indentN, name) => {
    const v = resolve(name);
    if (indentN === undefined) return v;
    const pad = " ".repeat(parseInt(indentN, 10));
    return v
      .split("\n")
      .map((l, i) => (i === 0 ? l : pad + l))
      .join("\n");
  });
}

// #6780 — file()-backed map vars land their real text in the template. Two sanctioned
// shapes, both single-source (git-data's `${indent(6, …)}` convention):
//   file("${path.module}/X")                                   — verbatim text
//   replace(file("${path.module}/X"), local.<strip>, "")        — comment-stripped text
// (Any `${path.module}/../` prefix is normalized away — every payload file lives in
// INFRA; the throw-guards below still refuse any OTHER file()-backed shape.)
function resolveFileBackedValue(
  expr: string,
  tfSrc: string,
  errLabel: string,
): string | null {
  const stripMatch =
    /^replace\(file\("\$\{path\.module\}\/((?:\.\.\/)*)([^"]+)"\),\s*local\.([a-z0-9_]+),\s*""\)$/.exec(
      expr,
    );
  if (stripMatch) {
    const re = extractStripRegex(tfSrc, stripMatch[3], `${errLabel} (var strip local)`);
    return readFileSync(join(INFRA, stripMatch[2]), "utf8").replace(re, "");
  }
  const rawMatch = /^file\("\$\{path\.module\}\/((?:\.\.\/)*)([^"]+)"\)$/.exec(expr);
  if (rawMatch) return readFileSync(join(INFRA, rawMatch[2]), "utf8");
  return null;
}

// The REAL string value terraform would substitute for a templatefile var — needed for the
// gzip model (git-data / #5927). For base64encode(file()) args this is the ACTUAL base64 of the
// script on disk (its byte content, NOT an "x".repeat placeholder — placeholders compress
// ~1000:1 and would make the gzip budget non-discriminating). Small variable-length secrets/ids
// stay as fixed-length "x".repeat placeholders: at ~600 B total they don't move the budget, and
// their exact byte content is unknown at test time anyway.
function modeledValue(
  name: string,
  expr: string,
  tfSrc: string,
  lengths: Record<string, number> = SECRET_LENGTHS,
): string {
  const fileMatch = /^base64encode\(file\("\$\{path\.module\}\/([^"]+)"\)\)$/.exec(expr);
  if (fileMatch) return readFileSync(join(INFRA, fileMatch[1])).toString("base64");
  if (/base64encode\(file\(/.test(expr)) {
    throw new Error(`unrecognized base64encode(file()) for ${name}: ${expr}`);
  }
  // #6780 — bare `file("${path.module}/x")` and `replace(file(...), local.<strip>, "")`
  // vars land real file text via the `${indent(6, …)}` template idiom (git-data's whole
  // payload set, and the config-refresh consumer's two payloads). Real bytes, or the
  // payload the host never receives is what gets measured.
  const fileBacked = resolveFileBackedValue(expr, tfSrc, name);
  if (fileBacked !== null) return fileBacked;
  // #7095 — the ACTUAL base64 of the rendered env file, not an x-run. x-runs compress ~1000:1,
  // so an x-run stand-in here would make the base64gzip budget non-discriminating for this arg
  // — the same reason the file() branch above substitutes real bytes.
  if (/^base64encode\(local\.webhook_doppler_token_env\)$/.test(expr)) {
    return Buffer.from(renderDopplerTokenEnv(), "utf8").toString("base64");
  }
  const caModel = webhookTlsCaModel(name, expr);
  if (caModel !== null) return caModel;
  const tokModel = webhookTlsTokenModel(name, expr);
  if (tokModel !== null) return tokModel;
  return "x".repeat(modeledLen(name, expr, tfSrc, lengths));
}

// Model the base64gzip() OUTPUT length — what Hetzner stores against the 32,768 cap for git-data
// (#5927). Renders the cloud-init template with REAL script content (via modeledValue), gzips at
// level 9 (matching terraform's base64gzip), and base64-encodes. NOT byte-exact vs terraform's Go
// zlib (different header/level), so callers assert a BUDGET, never equality (#5887's terraform
// plan is the byte-exact truth).
function renderedGzipB64Len(cloudInitFile: string, tfSrc: string): number {
  const map = parseVarMap(extractTemplatefileMap(tfSrc, cloudInitFile));
  const src = readFileSync(join(INFRA, cloudInitFile), "utf8");
  const ESC = "__SOLEUR_ESC__";
  let s = src.split("$${").join(ESC);
  s = applyTemplateVars(cloudInitFile, s, (name) => {
    if (!(name in map)) {
      throw new Error(`${cloudInitFile} references un-provided template var \${${name}}`);
    }
    return modeledValue(name, map[name], tfSrc);
  });
  s = s.split(ESC).join("${");
  return gzipSync(Buffer.from(s, "utf8"), { level: 9 }).toString("base64").length;
}

// (#7278) THE STRIP EXPRESSION IS EXTRACTED FROM zot-registry.tf, NEVER RESTATED HERE.
//
// git-data solved the same problem with a hand-mirrored second copy plus a dedicated parity
// suite (git-data-render-strip-parity.test.sh) whose entire job is to keep the two equal —
// because a model that strips differently than production measures a payload production never
// boots, and it measures it GREEN. Extracting the one canonical copy makes that divergence
// unexpressible instead of merely policed, so there is no second copy and no parity suite to
// forget to run.
//
// The pattern text is shared verbatim between HCL and JS: `\t` and `\n` are escape sequences with
// identical meaning to HCL(→Go RE2) and to `new RegExp`.
//
// THE ONE PLACE THE TWO ENGINES GENUINELY DIVERGE, and it is not cosmetic. An earlier version of
// this comment claimed the shared bytes made divergence "unexpressible"; that was an overclaim.
// JS's `m` flag treats U+2028, U+2029 and a lone CR as line starts; Go RE2's `(?m)` recognises
// ONLY `\n`. Measured:
//
//   input "A\u2028# rationale\nB\n"
//     JS "gm"  → "A\u2028B\n"                  (line stripped)
//     Go "(?m)" → "A\u2028# rationale\nB\n"    (unchanged)
//
// The consequence runs in the dangerous direction: the model would strip a line production KEEPS,
// under-measuring the payload — a green cap assertion over an over-cap render, which is the exact
// failure this arm exists to prevent. So the `m` flag is NOT used; `^` is rewritten to an explicit
// `\n`-only line anchor, and `assertNoExoticLineBreaks` below makes the residual unreachable.
function toNewlineOnlyMultiline(body: string): string {
  if (!body.startsWith("^")) {
    throw new Error(`registry strip must be line-anchored, got: ${body}`);
  }
  return `(?:^|(?<=\\n))${body.slice(1)}`;
}

// Go's `(?m)` sees only `\n`, so any CR / U+2028 / U+2029 in the template is a byte on which the
// model and production could disagree. Zero occurrences today; asserted so it stays that way
// rather than being rediscovered as a silent under-measurement.
function assertNoExoticLineBreaks(src: string, label: string): void {
  const exotic = [...src.matchAll(/[\r\u2028\u2029]/g)].map((m) => m.index);
  if (exotic.length > 0) {
    throw new Error(
      `${label} contains ${exotic.length} CR/U+2028/U+2029 byte(s) at offsets ${exotic
        .slice(0, 5)
        .join(",")} — JS and Go RE2 disagree on these as line starts`,
    );
  }
}
// (#7278) HCL comment removal, so an assertion about the RENDER cannot be satisfied by the prose
// ABOVE or BESIDE it. `local.registry_rationale_strip`'s own rationale block names `replace(...)`
// in English, so a bare grep for the call would match the comment explaining the guard rather
// than the guard — the recurring "the comment I wrote to explain it satisfied it" class.
//
// (#7968) Widened from line-leading `#`/`//` only to the three HCL comment forms: line-leading,
// TRAILING (`x = 1 # why`), and `/* block */`. Measured on this branch: with only the line-leading
// form stripped, `stripIsApplied` returned `true` for a render whose live `replace()` had been
// commented out with `/* */`, and for an inline literal carrying `# was local.x_rationale_strip`
// as a trailing note — the #7965 fail-open through the two comment syntaxes the old stripper did
// not see. The scanner is STRING-AWARE and LINE-SCOPED: the strip expression itself contains a
// `#` inside a quoted string, so `#` and `//` open a comment only outside `"…"`, and quote parity
// resets on every line (HCL strings never span lines; a heredoc line with an odd quote count can
// therefore mis-see only its own line). A `/*` outside a string opens a block that runs until
// `*/` — possibly across lines — which is loud rather than silent when a heredoc carries a bare
// glob: the extractor then throws `not found`, never mis-captures.
function stripHclLineComments(src: string): string {
  const out: string[] = [];
  let inBlock = false;
  for (const line of src.split("\n")) {
    if (!inBlock && /^[ \t]*(#|\/\/)/.test(line)) continue;
    let kept = "";
    let inStr = false;
    for (let i = 0; i < line.length; i++) {
      const c = line[i];
      if (inBlock) {
        if (c === "*" && line[i + 1] === "/") {
          inBlock = false;
          i++;
        }
        continue;
      }
      if (inStr) {
        if (c === "\\") {
          kept += c + (line[i + 1] ?? "");
          i++;
          continue;
        }
        if (c === '"') inStr = false;
        kept += c;
        continue;
      }
      if (c === '"') {
        inStr = true;
        kept += c;
        continue;
      }
      if (c === "#" || (c === "/" && line[i + 1] === "/")) break;
      if (c === "/" && line[i + 1] === "*") {
        inBlock = true;
        i++;
        continue;
      }
      kept += c;
    }
    out.push(kept.replace(/[ \t]+$/, ""));
  }
  return out.join("\n");
}

// The HCL string body of a strip local, backslash-pair aware. Kept as a LITERAL (not a template
// string) so the pattern reads as it did in the three per-host copies it replaced.
const STRIP_LITERAL_RE = /\s*=\s*"((?:[^"\\]|\\.)*)"/;

// `localName` is interpolated into two `new RegExp` sources below; a wrapper passing anything but
// a bare HCL identifier would change the pattern's meaning silently, so refuse it loudly.
function assertLocalName(localName: string): void {
  if (!/^[a-z0-9_]+$/.test(localName)) {
    throw new Error(`localName must be a bare lowercase HCL identifier, got: ${localName}`);
  }
}

// (#7968) Reads `local.<localName> = "/(?m).../"` out of COMMENT-STRIPPED `.tf` source and returns
// the JS model of that terraform regex. Every base64gzip'd host reaches its strip through THIS
// function, so the two things each per-host copy had to remember are structural instead:
//
//   * comments stripped FIRST, and the match required to be UNIQUE. A non-global `.exec` returns
//     the FIRST occurrence, so a `#`-commented historical note carrying the good expression would
//     shadow a live local carrying a boot-bricking one — the extractor would read the comment, the
//     host would boot the local, and the suite would be green. Demonstrated: that exact mutation
//     survived the first version of these tests (#7278). The third copy — the inngest pair, in
//     #7965's FIRST commit, caught in review before merge — read the raw source; mutation-verified
//     there (#7968): unwire `replace()`, orphan the local, leave one comment naming the chain, and
//     a green suite certified a 42,360 B tree against the 32,768 B cap. No merged copy ever read
//     raw source; the class is that a fourth copy could.
//   * REFUSE an HCL-escaped literal rather than mis-parse it. The captured string is never
//     HCL-unescaped, so `\\+` means a LITERAL `+` to Go RE2 (what production strips with) and
//     one-or-more-backslashes to `new RegExp` (what this model strips with) — the model then
//     measures a document production never ships, and no arm can see it because every arm tests
//     the model's own regex. Measured divergence on such a mutation: 24 bytes / 2 lines. Refusing
//     is correct rather than unescaping: no live body has a legitimate need for `\\`, so a `\\` is
//     a signal the two engines have diverged. Universal now (was inngest-only): the engines
//     disagree for ANY host.
//
// The pattern is left-anchored on the local name so `y_<localName>` cannot satisfy `<localName>`
// (no live file carries such a suffix-sibling today — `main.tf`'s `git_data_rationale_strip` is
// not one, since `template` is infixed — so the lookbehind is defensive; A3 pins the shape).
function extractStripRegex(tfSrc: string, localName: string, fileLabel: string): RegExp {
  assertLocalName(localName);
  const src = stripHclLineComments(tfSrc);
  const all = [
    ...src.matchAll(new RegExp(`(?<![A-Za-z0-9_-])${localName}${STRIP_LITERAL_RE.source}`, "g")),
  ];
  if (all.length === 0) {
    throw new Error(`local.${localName} not found in ${fileLabel}`);
  }
  if (all.length > 1) {
    throw new Error(
      `local.${localName} must be declared exactly once in ${fileLabel}, found ${all.length}`,
    );
  }
  let body = all[0][1];
  if (!body.startsWith("/") || !body.endsWith("/")) {
    throw new Error(`${localName} must be a slash-delimited terraform regex literal, got: ${body}`);
  }
  body = body.slice(1, -1);
  if (!body.startsWith("(?m)")) {
    throw new Error(`${localName} must be multiline-anchored ((?m)), got: ${body}`);
  }
  if (body.includes("\\\\")) {
    throw new Error(
      `${localName} contains an HCL backslash escape (${body}); Go RE2 and JS RegExp do not agree ` +
        `on it, so the model would measure a payload production never ships`,
    );
  }
  // `g` only — never `m`. See toNewlineOnlyMultiline for why.
  return new RegExp(toNewlineOnlyMultiline(body.slice("(?m)".length)), "g");
}

// (#7968) Is the strip ACTUALLY WIRED INTO the render, or does the local merely exist?
//
// This is the difference between a guard that certifies PLACEMENT and one that certifies
// BEHAVIOUR. Extracting the expression (above) proves the model and production agree on WHAT the
// strip is; it says nothing about whether the render applies it. Deleting the `replace(...)`
// wrapper and leaving the local orphaned is a one-edit revert that terraform accepts silently —
// an unused local is not an error — and it puts the payload back over the Hetzner cap. Measured:
// with that wrapper removed and only the extraction-based tests in place, the suite stayed fully
// GREEN while the rendered payload returned to 34,628 B.
//
// So each size arm derives its input from THIS predicate rather than assuming the strip is
// applied: unwire the strip and the modelled payload is the un-stripped one, which exceeds the
// cap and reds the cap assertion. The guard fails for the reason the host would.
//
// Three properties, each closing a mutation that survived an earlier per-host copy:
//   * comment-STRIPPED first — the raw-source form passed with the wrapper dropped and one
//     comment naming the local left inside the map (M3; the #7965 fail-open);
//   * requires the local to be the SECOND ARGUMENT of a `replace(` call inside the anchor's
//     balanced span — a mere MENTION inside the span was satisfiable by passing the local as a
//     templatefile VAR (`strip_pattern = local.inngest_rationale_strip`) with real code rather
//     than a comment, so comment-stripping alone would not have closed it (M14; the per-host
//     copies checked mention-in-span only); a mention in some LATER or EARLIER resource, in the
//     replacement (third) argument, or inside a quoted string cannot satisfy it either;
//   * requires the anchor to be UNIQUE — a non-global `.exec` takes the FIRST match, so a decoy
//     resource or a second local earlier in the file certified something other than this host
//     (M4b). Zero anchors → `false` (unwired — the size arm then models the unstripped payload
//     and reds at the cap). More than one → THROW with the count: an ambiguous input is a test
//     defect, not an unwired strip, and must not surface as a misleading cap failure.
//
// `anchorRe` must be /g (matchAll throws otherwise). The anchor's FIRST `(` opens the span the
// `replace(` is looked for in, so it must belong to the OUTERMOST call (`base64gzip(` /
// `replace(`) — an anchor that starts INSIDE the render (`templatefile\(`) bounds a span with no
// `replace(` and returns `false`, fail-closed. `chain` is every further link the render must take
// to reach the resource (inngest hoists the render into locals); either link broken = unstripped
// payload. The span walk and the argument split are string-aware: a `(`, `)` or `,` inside a
// quoted templatefile value (`"( umask 0137 && …"` exists in server.tf) must not move either.
function stripIsApplied(
  tfSrc: string,
  anchorRe: RegExp,
  localName: string,
  chain: readonly RegExp[] = [],
): boolean {
  assertLocalName(localName);
  const src = stripHclLineComments(tfSrc);
  const anchors = [...src.matchAll(anchorRe)];
  if (anchors.length === 0) return false;
  if (anchors.length > 1) {
    throw new Error(
      `${anchorRe.source} (the anchor for local.${localName}) must match exactly once, found ${anchors.length}`,
    );
  }
  const start = anchors[0].index!;
  const open = src.indexOf("(", start);
  const end = balancedCloseParen(src, open);
  if (end === -1) return false;
  // The region is anchor-start..span-end, so the anchor's own `replace(` token is inside it.
  const region = src.slice(start, end + 1);
  const rep = /replace\s*\(/.exec(region);
  if (rep === null) return false;
  const repOpen = rep.index + rep[0].length - 1;
  const repEnd = balancedCloseParen(region, repOpen);
  if (repEnd === -1) return false;
  const args = splitTopLevelArgs(region.slice(repOpen + 1, repEnd));
  if (args[1] !== `local.${localName}`) return false;
  return chain.every((re) => re.test(src));
}

// Index of the `)` closing the `(` at `open`, or -1. Parens inside `"…"` do not count. Quote
// state is LINE-SCOPED, like the comment stripper's: HCL strings never span lines, so a heredoc
// line with an odd quote count can mis-see only its own line, never swallow the rest of the span.
function balancedCloseParen(text: string, open: number): number {
  let depth = 0;
  let inStr = false;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (c === "\n") {
      inStr = false;
      continue;
    }
    if (inStr) {
      if (c === "\\") i++;
      else if (c === '"') inStr = false;
      continue;
    }
    if (c === '"') inStr = true;
    else if (c === "(") depth++;
    else if (c === ")" && --depth === 0) return i;
  }
  return -1;
}

// Splits a call's argument text at depth-0 commas (parens/braces/brackets and `"…"` respected),
// trimming each argument, so `replace(templatefile(…, { a = "b,c" }), local.x, "")` yields three.
function splitTopLevelArgs(argText: string): string[] {
  const args: string[] = [];
  let depth = 0;
  let inStr = false;
  let cur = "";
  for (let i = 0; i < argText.length; i++) {
    const c = argText[i];
    if (c === "\n") inStr = false; // line-scoped, as in balancedCloseParen
    if (inStr) {
      if (c === "\\") {
        cur += c + (argText[i + 1] ?? "");
        i++;
        continue;
      }
      if (c === '"') inStr = false;
      cur += c;
      continue;
    }
    if (c === '"') inStr = true;
    else if (c === "(" || c === "{" || c === "[") depth++;
    else if (c === ")" || c === "}" || c === "]") depth--;
    else if (c === "," && depth === 0) {
      args.push(cur.trim());
      cur = "";
      continue;
    }
    cur += c;
  }
  if (cur.trim() !== "") args.push(cur.trim());
  return args;
}

// The per-host wrappers. Each carries ONLY constants. Three of today's five base64gzip'd hosts
// strip their render (web and grok-dogfood ship an unstripped `base64gzip(templatefile(…))` and
// are modelled without a strip); a fourth STRIPPED host adds two wrapper lines here, never a
// fourth body, and the `render-time strip locals` arm below refuses a `.tf` that wires a strip
// this file has no wrapper for. The walker arm separately requires a budget script or a
// `<HOST>_GZIP_BUDGET` constant for every gzip'd host.
//
// Anchor contract: see `stripIsApplied` — the first `(` in each anchor is the OUTERMOST call
// (`base64gzip(` for the registry, `replace(` for the other two).
//
// (#7264) git-data: the render lives in the module both roots call, not in a root, and is
// assigned to `rendered` rather than `user_data` (the roots wrap
// `base64gzip(module.git_data_userdata.rendered)`), so its anchor differs from the registry's.
// Its local is `git_data_template_rationale_strip`, distinct from the payload-only
// `git_data_rationale_strip` — ADR-152 forbids sharing them.
//
// (#7695) inngest: the render is hoisted into local.inngest_user_data_plain / _b64gz so
// `lifecycle.precondition` can weigh it (a precondition cannot reference `self`), so the anchor is
// the locals chain and `chain` carries the two links from there to the resource.
const registryStripRegex = (tf: string) => extractStripRegex(tf, "registry_rationale_strip", "zot-registry.tf");
const inngestStripRegex = (tf: string) => extractStripRegex(tf, "inngest_rationale_strip", "inngest-host.tf");
const gitDataStripRegex = (tf: string) => extractStripRegex(tf, "git_data_template_rationale_strip", "the git-data render module");

const registryStripIsApplied = (tf: string) =>
  stripIsApplied(tf, /user_data\s*=\s*base64gzip\(\s*replace\(\s*templatefile\(/g, "registry_rationale_strip");
const gitDataStripIsApplied = (tf: string) =>
  stripIsApplied(tf, /rendered\s*=\s*replace\(\s*templatefile\(/g, "git_data_template_rationale_strip");
const inngestStripIsApplied = (tf: string) =>
  stripIsApplied(tf, /inngest_user_data_plain\s*=\s*replace\(\s*templatefile\(/g, "inngest_rationale_strip", [
    /inngest_user_data_b64gz\s*=\s*base64gzip\(\s*local\.inngest_user_data_plain\s*\)/,
    /user_data\s*=\s*local\.inngest_user_data_b64gz/,
  ]);

// The registry render is `base64gzip(replace(templatefile(...), local.registry_rationale_strip, ""))`
// — render FIRST, then strip, then gzip. Modeled in that exact order: stripping before
// substitution would measure a different payload than terraform produces, and the substituted
// values (ids, digests, tokens) are single-line scalars that the line-anchored strip cannot touch.
//
// `strip` is nullable BY DESIGN: pass null to model the un-stripped payload, which is what the
// caller does when `registryStripIsApplied` is false.
function renderedGzipB64LenStripped(
  cloudInitFile: string,
  tfSrc: string,
  strip: RegExp | null,
  lengths: Record<string, number> = SECRET_LENGTHS,
  bools: Record<string, boolean> | null = null,
): number {
  const map = parseVarMap(extractTemplatefileMap(tfSrc, cloudInitFile));
  let src = readFileSync(join(INFRA, cloudInitFile), "utf8");
  if (bools !== null) src = evalTmplBools(src, bools).out;
  const ESC = "__SOLEUR_ESC__";
  let s = src.split("$${").join(ESC);
  s = applyTemplateVars(cloudInitFile, s, (name) => {
    if (!(name in map)) {
      throw new Error(`${cloudInitFile} references un-provided template var \${${name}}`);
    }
    return modeledValue(name, map[name], tfSrc, lengths);
  });
  s = s.split(ESC).join("${");
  // EXPLICIT null check. `s.replace(null, "")` coerces the argument to the STRING "null" and
  // deletes its first occurrence — so the un-stripped path silently corrupted any template
  // containing that word. It worked only by accident of no such template existing. The grok
  // arm is the first caller to pass null against a template this file does not otherwise
  // strip, so make the contract real rather than lucky.
  if (strip !== null) s = s.replace(strip, "");
  return gzipSync(Buffer.from(s, "utf8"), { level: 9 }).toString("base64").length;
}

const serverTf = readFileSync(join(INFRA, "server.tf"), "utf8");
// (#7025, R7) The git-data templatefile map lives in the shared module both roots call, not
// in git-data.tf. Read it from there — git-data.tf now holds only the `module` block, so
// pointing this at the old path throws "templatefile anchor not found" rather than silently
// measuring nothing.
const gitDataTf = readFileSync(
  join(INFRA, "modules", "git-data-userdata", "main.tf"),
  "utf8",
);
const registryTf = readFileSync(join(INFRA, "zot-registry.tf"), "utf8");
const inngestTf = readFileSync(join(INFRA, "inngest-host.tf"), "utf8");
const grokDogfoodTf = readFileSync(join(INFRA, "grok-dogfood.tf"), "utf8");
const bastionTf = readFileSync(join(INFRA, "bastion.tf"), "utf8");
const cloudInit = readFileSync(join(INFRA, "cloud-init.yml"), "utf8");
const bootstrap = readFileSync(join(INFRA, "soleur-host-bootstrap.sh"), "utf8");
const dockerfile = readFileSync(DOCKERFILE, "utf8");
const dockerignore = readFileSync(join(REPO_ROOT, "apps", "web-platform", ".dockerignore"), "utf8");

// #8609 AC2/AC3 — the runtime App key's read-token line in /etc/default/soleur-doppler-token.
describe("#8609 GITHUB_APP_DOPPLER_TOKEN line (soleur-doppler-token.tmpl)", () => {
  const blockRe = /%\{ if github_app_doppler_token != "" ~\}\n[^\n]*\n%\{ endif ~\}\n?/;

  test("AC2: an EMPTY token renders the file byte-identical to the template without the conditional block", () => {
    const tmpl = readFileSync(join(INFRA, "soleur-doppler-token.tmpl"), "utf8");
    expect(blockRe.test(tmpl)).toBe(true); // precondition: the block exists in the one shape modeled
    const stripped = tmpl.replace(blockRe, "");
    const renderStripped = stripped.replace(/\$\{(doppler_token|sentry_ingest_domain|sentry_project_id|sentry_public_key)\}/g,
      (_w, n: string) => "x".repeat(n === "doppler_token" ? SECRET_LENGTHS.doppler_token : n === "sentry_ingest_domain" ? 40 : n === "sentry_project_id" ? 8 : 32));
    const empty = renderDopplerTokenEnv("");
    expect(empty).toBe(renderStripped);
    expect(empty).not.toContain("GITHUB_APP_DOPPLER_TOKEN");
    expect(empty.endsWith("\n") && !empty.endsWith("\n\n")).toBe(true); // `~` ate the directive newlines
  });

  test("AC3: a set token renders exactly one GITHUB_APP_DOPPLER_TOKEN= line, newline-terminated", () => {
    const set = renderDopplerTokenEnv(GITHUB_APP_TOKEN_FIXTURE);
    expect(GITHUB_APP_TOKEN_FIXTURE.length).toBe(60);
    expect(set.split("\n").filter((l) => l.startsWith("GITHUB_APP_DOPPLER_TOKEN=")).length).toBe(1);
    expect(set).toContain(`\nGITHUB_APP_DOPPLER_TOKEN=${GITHUB_APP_TOKEN_FIXTURE}\n`);
    expect(set.endsWith("\n") && !set.endsWith("\n\n")).toBe(true);
    expect(set.startsWith(renderDopplerTokenEnv(""))).toBe(true); // additive: nothing else moved
  });

  test("AC2: the variable reaches web user_data ONLY through soleur_doppler_token_env_b64", () => {
    // With the render unchanged at empty (above), user_data can then differ from main's only in
    // inputs whose SOURCES changed (host_scripts_content_hash when a baked script changes).
    const map = parseVarMap(extractTemplatefileMap(serverTf, "cloud-init.yml"));
    const direct = Object.entries(map).filter(([, e]) => /github_app_runtime_doppler_token/.test(e));
    const viaRender = Object.entries(map).filter(([, e]) => /local\.webhook_doppler_token_env\b/.test(e));
    expect(direct).toEqual([]);
    expect(viaRender.map(([k]) => k)).toEqual(["soleur_doppler_token_env_b64"]);
  });

  // The Terraform end of the wire (test-design F6). Both ends were pinned (the template line above,
  // ci-deploy.sh's reader in Guard 7) but not the map entry between them: `= ""` in place of the
  // variable left every suite green while the host never received the line. Two renders of the one
  // template exist: the DELIVERED one (user_data + the push environment) must pass the variable,
  // and the KEYLESS one (the deploy_pipeline_fix trigger, census row G6o) must pass "" and be
  // otherwise identical, so the trigger hashes exactly "the delivered file minus the key line".
  function localTmplMap(localName: string): Record<string, string> {
    const re = new RegExp(`^[ \\t]*${localName}[ \\t]*=[ \\t]*templatefile\\("\\$\\{path\\.module\\}/soleur-doppler-token\\.tmpl",\\s*\\{`, "m");
    const m = re.exec(serverTf);
    if (m === null) throw new Error(`local.${localName} = templatefile(".../soleur-doppler-token.tmpl", {...}) not found`);
    let i = m.index + m[0].length;
    const start = i;
    for (let depth = 1; i < serverTf.length && depth > 0; i++) {
      if (serverTf[i] === "{") depth++;
      else if (serverTf[i] === "}") depth--;
    }
    return parseVarMap(serverTf.slice(start, i - 1));
  }

  test("F6: the DELIVERED render passes var.github_app_runtime_doppler_token under the template's own directive name", () => {
    const tmpl = readFileSync(join(INFRA, "soleur-doppler-token.tmpl"), "utf8");
    const directive = /%\{ if ([a-zA-Z0-9_]+) != "" ~\}/.exec(tmpl);
    expect(directive?.[1]).toBe("github_app_doppler_token");
    expect(localTmplMap("webhook_doppler_token_env")[directive![1]]).toBe("var.github_app_runtime_doppler_token");
    expect(serverTf).toMatch(/^\s*SOLEUR_DOPPLER_TOKEN_B64\s*=\s*base64encode\(local\.webhook_doppler_token_env\)\s*$/m);
  });

  test("F6: the KEYLESS render passes \"\" and is otherwise the delivered render, key for key", () => {
    const delivered = localTmplMap("webhook_doppler_token_env");
    const keyless = localTmplMap("webhook_doppler_token_env_keyless");
    expect(keyless.github_app_doppler_token).toBe('""');
    const { github_app_doppler_token: _d, ...restDelivered } = delivered;
    const { github_app_doppler_token: _k, ...restKeyless } = keyless;
    expect(Object.keys(restDelivered).length).toBeGreaterThanOrEqual(4);
    expect(restKeyless).toEqual(restDelivered);
  });
});

describe("rendered user_data size (Hetzner 32,768 B cap)", () => {
  test("#14081 PR 1: webhook_tls_token model pins high-entropy 60-char fixture and fails closed on expression drift", () => {
    expect(WEBHOOK_TLS_TOKEN_FIXTURE.length).toBe(60);
    expect(WEBHOOK_TLS_TOKEN_FIXTURE).not.toBe(GITHUB_APP_TOKEN_FIXTURE);
    const map = parseVarMap(extractTemplatefileMap(serverTf, "cloud-init.yml"));
    expect(map.webhook_tls_token).toBe("doppler_service_token.webhook_tls_web.key");
    expect(webhookTlsTokenModel("webhook_tls_token", map.webhook_tls_token)).toBe(WEBHOOK_TLS_TOKEN_FIXTURE);
    expect(modeledValue("webhook_tls_token", map.webhook_tls_token, serverTf)).toBe(WEBHOOK_TLS_TOKEN_FIXTURE);
    expect(() => webhookTlsTokenModel("webhook_tls_token", "var.drifted_token")).toThrow(/unmodeled webhook_tls_token/);
    expect(() => webhookTlsTokenModel("other_key", "doppler_service_token.webhook_tls_web.key")).toThrow(/unmodeled webhook_tls_token/);
  });
  test("web host base64gzip'd user_data is under the sub-cap budget (#6090)", () => {
    // server.tf wraps the web render in base64gzip() (#6090, git-data #5927 precedent). Model the
    // base64gzip OUTPUT (the string Hetzner stores against the cap) with REAL keep-inline content.
    const size = renderedGzipB64Len("cloud-init.yml", serverTf);
    expect(size).toBeLessThan(HETZNER_CAP);
    expect(size).toBeLessThan(WEB_GZIP_BUDGET);
    expect(size).toBeGreaterThan(WEB_GZIP_FLOOR); // non-vacuity
  });

  test("git-data host base64gzip'd user_data is under the sub-cap budget (#5927)", () => {
    // git-data is a no-docker host: #5921's bake-and-extract does not apply. Post-#5918 its RAW
    // render is ~41.7 KB (over cap), so git-data.tf wraps it in base64gzip(). We model the
    // base64gzip OUTPUT (the string Hetzner stores against the cap) with REAL script content.
    // (#7264) STRIPPED, like the registry arm. The template is now comment-stripped at render
    // time, so modelling the raw document measured a payload no host receives — the budget
    // bracketed ~28 KB against an actual stored 12,588 B.
    const gdApplied = gitDataStripIsApplied(gitDataTf);
    const size = renderedGzipB64LenStripped(
      "cloud-init-git-data.yml",
      gitDataTf,
      gdApplied ? gitDataStripRegex(gitDataTf) : null,
    );
    expect(size).toBeLessThan(HETZNER_CAP);
    expect(size).toBeLessThan(GIT_DATA_BUDGET);
    expect(size).toBeGreaterThan(GIT_DATA_FLOOR); // non-vacuity: model must gzip real content
  });

  test("git-data user_data applies the template strip through the shared local (#7264)", () => {
    // The same two one-edit reverts the registry arm pins, on the host whose user_data is
    // ForceNew: drop the `replace()` wrapper (terraform accepts an orphaned local, and
    // fmt/validate are blind to it), or keep `replace()` with an INLINE literal so the local
    // becomes decoration. The plausible inline expression is the PAYLOAD one, which deletes
    // `#cloud-config` and boots the host dark.
    expect(gitDataStripIsApplied(gitDataTf)).toBe(true);
  });

  test("git-data template strip preserves #cloud-config (#7968)", () => {
    // Mirror of the registry and inngest arms. main.tf declares TWO strip locals side by side —
    // `git_data_rationale_strip` (payload: eats every `#` line but `#!`, so it eats `#cloud-config`)
    // and `git_data_template_rationale_strip` (template: keeps it). With the wrappers reduced to
    // one-token constants, pointing the git-data extractor at the sibling local models a strip
    // that boot-bricks the host, and the budget arm cannot see it (the size stays in range).
    // Measured on this branch: that wrapper drift left the suite fully green until this arm.
    const strip = gitDataStripRegex(gitDataTf);
    const src = readFileSync(join(INFRA, "cloud-init-git-data.yml"), "utf8");
    expect(src.startsWith("#cloud-config\n")).toBe(true); // precondition, not an assumption
    expect(src.replace(strip, "").startsWith("#cloud-config\n")).toBe(true);
  });

  test("registry host base64gzip'd user_data is under the Hetzner cap (#7278)", () => {
    // Pre-#7278 this rendered 34,628 B (terraform's own base64gzip) against a 32,768 B cap, so EVERY registry provisioning
    // event failed at the Hetzner API — including the `registry-luks-recut` that is this lever's
    // only activation vehicle. There was no arm here to catch it.
    //
    // The strip is applied to the model ONLY if the render actually applies it. Unwiring the
    // `replace()` wrapper therefore reds THIS assertion at the cap, exactly as the host would
    // fail — rather than leaving a green suite measuring a payload production never produces.
    const applied = registryStripIsApplied(registryTf);
    const size = renderedGzipB64LenStripped(
      "cloud-init-registry.yml",
      registryTf,
      applied ? registryStripRegex(registryTf) : null,
    );
    expect(size).toBeLessThan(HETZNER_CAP);
    expect(size).toBeLessThan(REGISTRY_GZIP_BUDGET);
    expect(size).toBeGreaterThan(REGISTRY_GZIP_FLOOR); // non-vacuity
  });

  test("registry user_data applies the strip through the shared local (#7278)", () => {
    // Two one-edit reverts this pins, both of which left the earlier version of this suite fully
    // green while the payload went back over the cap:
    //   - drop the `replace()` wrapper, orphaning the local (terraform accepts an unused local;
    //     nothing in CI runs tflint, and fmt/validate are blind to it);
    //   - keep `replace()` but pass an INLINE literal, leaving the local as decoration for this
    //     test to read. That is the likely real edit — "inline the regex, drop the indirection" —
    //     and the expression an engineer would most plausibly reach for is git-data's, which
    //     deletes `#cloud-config`.
    expect(registryStripIsApplied(registryTf)).toBe(true);
  });

  test("inngest host base64gzip'd user_data is under the Hetzner cap (#7695)", () => {
    // THE ARM THAT DID NOT EXIST. On 2026-09-08 an `inngest-host-replace` dispatch destroyed
    // hcloud_server.inngest and then failed to recreate it:
    //   Error: invalid input in field 'user_data' [Length must be between 0 and 32768]
    // The destroy-guard and the stock preflight both PASSED — they grade the plan's SHAPE and the
    // DC's stock; neither weighs the payload. This is the same defect the registry arm below
    // records for #7278, on a host that never received the same guard.
    //
    // The strip is modelled ONLY if the render applies it, so unwiring the `replace()` reds this
    // at the cap exactly as the host would fail.
    const applied = inngestStripIsApplied(inngestTf);
    const size = renderedGzipB64LenStripped(
      "cloud-init-inngest.yml",
      inngestTf,
      applied ? inngestStripRegex(inngestTf) : null,
      INNGEST_SECRET_LENGTHS,
    );
    expect(size).toBeLessThan(HETZNER_CAP);
    expect(size).toBeLessThan(INNGEST_GZIP_BUDGET);
    expect(size).toBeGreaterThan(INNGEST_GZIP_FLOOR); // non-vacuity
  });

  test("inngest user_data applies the strip through the shared local (#7695)", () => {
    // Pins the same two one-edit reverts the registry arm pins: drop the `replace()` wrapper and
    // orphan the local, or keep `replace()` with an INLINE literal and leave the local as
    // decoration. Either leaves the payload unstripped and the host un-creatable.
    expect(inngestStripIsApplied(inngestTf)).toBe(true);
  });

  test("inngest user_data is unstripped when the first chain link bypasses the render (#7968)", () => {
    // The chain has two links and the fixture arms below break each in isolation; this is the
    // real-tree direction: re-render `_b64gz` straight from `templatefile()` (strip bypassed)
    // and the predicate must say so. Measured on this branch: with `chain.every` weakened to
    // `chain.slice(1).every`, or the wrapper's first link dropped, the pristine suite stayed
    // 57/57 while this exact revert modelled a stripped payload the host never boots.
    const link1 = /inngest_user_data_b64gz\s*=\s*base64gzip\(\s*local\.inngest_user_data_plain\s*\)/;
    expect(link1.test(stripHclLineComments(inngestTf))).toBe(true); // precondition
    const bypassed = inngestTf.replace(
      link1,
      'inngest_user_data_b64gz = base64gzip(templatefile("cloud-init-inngest.yml", {}))',
    );
    expect(bypassed).not.toBe(inngestTf);
    expect(inngestStripIsApplied(bypassed)).toBe(false);
  });

  test("inngest strip preserves #cloud-config and eats no YAML (#7695)", () => {
    // `#cloud-config` IS the document — a strip that eats it boots the host dark, which is the
    // one failure this whole mechanism must not introduce while fixing a size problem. The regex
    // requires `#` + space/tab, so the header (no space) survives. Asserted, not assumed.
    const re = inngestStripRegex(inngestTf);
    const src = readFileSync(join(INFRA, "cloud-init-inngest.yml"), "utf8");
    // PRECONDITION, not an assumption -- and `startsWith`, not `.trim()`. A `.trim()` comparison
    // passes an INDENTED `  #cloud-config`, which survives the strip (no space after `#`) and
    // which cloud-init does not recognise: the apply succeeds, the host boots, and none of the
    // payload runs. Mirrors the registry arm.
    expect(src.startsWith("#cloud-config\n")).toBe(true);
    const out = src.replace(re, "");
    expect(out.startsWith("#cloud-config\n")).toBe(true);

    // MULTISET, not a Set. `cloud-init-inngest.yml` carries five byte-identical
    // `      #!/usr/bin/env bash` lines, so a Set-difference stays empty when a regression eats
    // four of the five -- the surviving copy keeps the membership true. Counting closes it.
    const count = (lines: string[]): Map<string, number> => {
      const m = new Map<string, number>();
      for (const l of lines) m.set(l, (m.get(l) ?? 0) + 1);
      return m;
    };
    const before = count(src.split("\n"));
    const after = count(out.split("\n"));
    const eatenNonComments: string[] = [];
    for (const [line, n] of before) {
      if ((after.get(line) ?? 0) < n && !/^[ \t]*#([ \t]|$)/.test(line)) eatenNonComments.push(line);
    }
    expect(eatenNonComments).toEqual([]);
  });

  test("registry strip removes ONLY comments — no YAML content is eaten (#7278)", () => {
    // The far side of the fixture set. Every other assertion here checks the strip is gentle
    // enough (`#cloud-config` lives, shebangs live); none checked it is not too AGGRESSIVE beyond
    // those two tokens. An expression that also ate `^[ \t]*- ` list items deleted 32
    // runcmd/packages/write_files entries — the host boots a valid `#cloud-config` with every
    // shebang intact and does essentially nothing — and passed every other test here, because the
    // FLOOR only catches near-total annihilation, not targeted content loss.
    const strip = registryStripRegex(registryTf);
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    const stripped = src.replace(strip, "");

    const listItems = (s: string) => (s.match(/^[ \t]*- /gm) ?? []).length;
    expect(listItems(src)).toBeGreaterThan(20); // non-vacuity: there ARE items to lose
    expect(listItems(stripped)).toBe(listItems(src));

    // Load-bearing anchors: the LUKS open path, the zot launch, and the boot credential-isolation
    // self-check must all survive verbatim.
    for (const anchor of ["cryptsetup", "docker run", "n_admitted", "findmnt"]) {
      expect(src).toContain(anchor); // non-vacuity
      expect(stripped).toContain(anchor);
    }

    // Every surviving line is either unchanged or was a comment: the stripped output must be a
    // subsequence of the original's non-comment lines.
    const nonComment = src.split("\n").filter((l) => !/^[ \t]*#([ \t]|$)/.test(l));
    expect(stripped.split("\n")).toEqual(nonComment);
  });

  test("registry: #cloud-config is the ONLY separator-less comment line (#7278)", () => {
    // zot-registry.tf asserts this in prose as the reason the separator rule is safe, and nothing
    // verified it. A future `#TODO: …` (no space after `#`) would survive the strip and be
    // invisible to the comment counters, which use the same separator-requiring regex — so the
    // claim licensing the whole design would quietly stop being true.
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    const separatorless = (src.match(/^[ \t]*#[^ \t!\n][^\n]*$/gm) ?? []).filter(
      (l) => l.trim() !== "#cloud-config",
    );
    expect(separatorless).toEqual([]);
  });

  test("registry size constants stay discriminating (#7278)", () => {
    // M5: budget and floor are self-referential — loosening them to the hard cap and 1 removes
    // both the re-inlining tripwire and the non-vacuity arm with nothing objecting. Pin them to a
    // range that keeps each doing its job.
    expect(REGISTRY_GZIP_BUDGET).toBeLessThan(HETZNER_CAP - 8_000); // real headroom, not the cap
    expect(REGISTRY_GZIP_FLOOR).toBeGreaterThan(2_000); // a gutted payload must not clear it
    expect(REGISTRY_GZIP_FLOOR).toBeLessThan(REGISTRY_GZIP_BUDGET);
  });

  test("registry strip preserves #cloud-config — the silent boot-brick guard (#7278)", () => {
    // THE reason the git-data strip cannot be ported verbatim. ADR-152's expression preserves
    // `#!` and nothing else, so it eats `#cloud-config` — and cloud-init identifies a payload by
    // that first line. Losing it does not fail the apply: Hetzner accepts the user_data, the host
    // boots, and cloud-init simply never recognises the config, so NOTHING in it runs. The volume
    // is never unlocked, zot never starts, and the failure presents as a silent dark host — the
    // exact indistinguishable-from-success class this repo has been bitten by before.
    //
    // Asserted on the REAL template through the REAL extracted expression, so a future edit to
    // either the strip or line 1 has to come through this test.
    const strip = registryStripRegex(registryTf);
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    expect(src.startsWith("#cloud-config\n")).toBe(true); // precondition, not an assumption
    const stripped = src.replace(strip, "");
    expect(stripped.startsWith("#cloud-config\n")).toBe(true);
  });

  test("registry template carries no byte JS and Go RE2 disagree on (#7278)", () => {
    // The residual of the `m`-flag divergence documented at toNewlineOnlyMultiline. The model is
    // now anchored to `\n` explicitly, so this is belt-and-braces — but it is what makes the
    // divergence UNREACHABLE rather than merely handled, and it fails loudly with offsets if a
    // future edit pastes in a CR or a Unicode line separator.
    assertNoExoticLineBreaks(
      readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8"),
      "cloud-init-registry.yml",
    );
    // Non-vacuity: the detector must actually fire on the bytes it names.
    expect(() => assertNoExoticLineBreaks("a\u2028b", "fixture")).toThrow(/U\+2028/);
    expect(() => assertNoExoticLineBreaks("a\rb", "fixture")).toThrow(/CR/);
  });

  test("registry strip preserves every shebang and still removes rationale (#7278)", () => {
    // A lost `#!` is the other silent-divergence shape: the kernel falls back to sh (dash on
    // 24.04) rather than raising ENOEXEC, so a bash-ism degrades quietly instead of failing.
    const strip = registryStripRegex(registryTf);
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    const shebangs = (src.match(/^[ \t]*#!.*$/gm) ?? []).length;
    expect(shebangs).toBeGreaterThan(0); // non-vacuity: there ARE shebangs to preserve
    const stripped = src.replace(strip, "");
    expect((stripped.match(/^[ \t]*#!.*$/gm) ?? []).length).toBe(shebangs);

    // ...and the strip is not a no-op. Without this, an expression that matched nothing would
    // satisfy both preservation assertions above while leaving the payload over the cap.
    const commentsBefore = (src.match(/^[ \t]*#([ \t][^\n]*)?$/gm) ?? []).length;
    expect(commentsBefore).toBeGreaterThan(100);
    expect((stripped.match(/^[ \t]*#([ \t][^\n]*)?$/gm) ?? []).length).toBe(0);
  });

  test("git-data gzip model reads REAL script content, not x-run placeholders (guards R2)", () => {
    // R2: the base64gzip budget above only discriminates if modeledValue substitutes the ACTUAL
    // base64 of each base64encode(file()) script. If modeledValue regressed to "x".repeat(N), the
    // whole render would gzip ~4x smaller (real ~21.9 KB vs placeholder ~5.2 KB) and drop below
    // GIT_DATA_FLOOR — so the budget test would fail loudly. Guard that property at the source by
    // asserting modeledValue itself: a real file arg must yield the file's true base64, never an
    // x-run stand-in. (Testing modeledValue directly avoids the trap where injecting content
    // through a bypass path proves nothing about modeledValue.)
    const fileArg = 'base64encode(file("${path.module}/git-data-bootstrap.sh"))';
    const real = modeledValue("git_data_bootstrap_b64", fileArg, gitDataTf);
    expect(real).toBe(readFileSync(join(INFRA, "git-data-bootstrap.sh")).toString("base64"));
    expect(real).not.toMatch(/^x+$/); // NOT the placeholder the non-file path would produce
    expect(real.length).toBeGreaterThan(1_000); // a real script's base64 is substantial, not ~600 B of noise
  });

  // ---------------------------------------------------------------------------------------
  // (#7695) The three registry-parity arms the inngest pair shipped without. Each one exists
  // because its registry twin was written in response to a MEASURED defect (#7278/#7299), and
  // an arm set that covers one host and not its identical sibling is how the sibling becomes
  // the next incident — which is precisely what happened here.
  // ---------------------------------------------------------------------------------------

  test("inngest template carries no byte JS and Go RE2 disagree on (#7695)", () => {
    // The docblock at toNewlineOnlyMultiline says the JS/Go-RE2 `m`-flag divergence residual is
    // "made unreachable" by this assertion. That was true of the registry, which has the arm, and
    // FALSE of inngest, which did not — so the sentence licensing the model's fidelity covered
    // only half the hosts it was written above. The divergence direction is the dangerous one:
    // JS `^` also matches after U+2028/U+2029, Go RE2 does not, so the MODEL would strip a line
    // production KEEPS and under-measure an over-cap render to green.
    assertNoExoticLineBreaks(
      readFileSync(join(INFRA, "cloud-init-inngest.yml"), "utf8"),
      "cloud-init-inngest.yml",
    );
    // Non-vacuity: the detector must actually fire on the bytes it names.
    expect(() => assertNoExoticLineBreaks("a\u2028b", "fixture")).toThrow(/U\+2028/);
    expect(() => assertNoExoticLineBreaks("a\rb", "fixture")).toThrow(/CR/);
  });

  test("inngest strip preserves every shebang and still removes rationale (#7695)", () => {
    // A lost `#!` is the silent-divergence shape with no error of its own: the kernel falls back
    // to sh (dash on 24.04) rather than raising ENOEXEC, so a bash-ism degrades quietly.
    const strip = inngestStripRegex(inngestTf);
    const src = readFileSync(join(INFRA, "cloud-init-inngest.yml"), "utf8");
    const shebangs = (src.match(/^[ \t]*#!.*$/gm) ?? []).length;
    expect(shebangs).toBeGreaterThan(0); // non-vacuity: there ARE shebangs to preserve
    const stripped = src.replace(strip, "");
    expect((stripped.match(/^[ \t]*#!.*$/gm) ?? []).length).toBe(shebangs);

    // ...and the strip is not a no-op. Without this, an expression matching nothing would satisfy
    // the preservation assertion above while leaving the payload over the cap — the exact tree
    // that stranded this host on 2026-09-08.
    const commentsBefore = (src.match(/^[ \t]*#([ \t][^\n]*)?$/gm) ?? []).length;
    expect(commentsBefore).toBeGreaterThan(100);
    expect((stripped.match(/^[ \t]*#([ \t][^\n]*)?$/gm) ?? []).length).toBe(0);
  });

  test("inngest size constants stay discriminating (#7695)", () => {
    // Budget and floor are self-referential — loosening them to the hard cap and 1 removes both
    // the re-inlining tripwire and the non-vacuity arm with nothing objecting.
    // #6780 — the 8 KB cap-margin is no longer satisfiable: the config-refresh consumer
    // brings the byte-authoritative stored size to 31,848 B (920 B headroom). What the
    // bracket must still guarantee: the budget stays strictly below the cap by enough that
    // a regressing model or a grown payload reds HERE before the hard cap assertion, and
    // above the model's current 31,488 so it does not false-fire on the shipped tree.
    expect(INNGEST_GZIP_BUDGET).toBeLessThan(HETZNER_CAP - 400); // strict under-cap bracket
    expect(INNGEST_GZIP_FLOOR).toBeGreaterThan(2_000); // a gutted payload must not clear it
    // #6780 — the floor must ALSO sit above what the model computes with the indent()
    // file() embeds dropped (~24,948): that is the regression class the earlier
    // `${name}`-only substitution had silently for years on git-data, and a floor under
    // it would green a blinded model.
    expect(INNGEST_GZIP_FLOOR).toBeGreaterThan(25_000);
    expect(INNGEST_GZIP_FLOOR).toBeLessThan(INNGEST_GZIP_BUDGET);
  });

  test("grok-dogfood host base64gzip'd user_data is under the Hetzner cap (#7695)", () => {
    // No strip on this host: the template is small enough that the comment strip buys nothing,
    // and adding one would be a fourth copy of a helper trio already flagged for extraction. The
    // measurement is what matters — an unmeasured host is how this PR's outage happened.
    const size = renderedGzipB64LenStripped("cloud-init-grok-dogfood.yml", grokDogfoodTf, null);
    expect(size).toBeLessThan(HETZNER_CAP);
    expect(size).toBeLessThan(GROK_DOGFOOD_GZIP_BUDGET);
    expect(size).toBeGreaterThan(GROK_DOGFOOD_GZIP_FLOOR); // non-vacuity
  });

  test("bastion host base64gzip'd user_data is under the Hetzner cap (#13157)", () => {
    // (#12867 C-a) The connector-off render, the one C-a ships and the revert/drain path after C-b.
    const size = renderedGzipB64LenStripped("bastion-cloud-init.yml", bastionTf, null, SECRET_LENGTHS, {
      bastion_tunnel_connector: false,
    });
    expect(size).toBeLessThan(HETZNER_CAP);
    const rebase =
      "early-warning bracket, not the cap: re-base from this test's received model value: budget = model + 1.5 KB, floor = model - 2 KB (bastion.test.sh's BUDGET line is the terraform figure, ~1 KB higher, and checks the cap)";
    expect(size, rebase).toBeLessThan(BASTION_GZIP_BUDGET);
    expect(size, rebase).toBeGreaterThan(BASTION_GZIP_FLOOR); // non-vacuity
  });

  // (#12867 C-a) The connector-on render (C-b's flip) against the cap, and the block evaluation's own floor: every
  // `%{ if` line in the template is one evaluated block, so a directive shape the model skipped cannot shrink or
  // inflate either render silently.
  test("bastion connector-on render is under the Hetzner cap, and every connector block is evaluated (#12867)", () => {
    const tmpl = readFileSync(join(INFRA, "bastion-cloud-init.yml"), "utf8");
    const ifs = (tmpl.match(/^%\{ if /gm) ?? []).length;
    expect(ifs).toBeGreaterThan(0);
    expect(evalTmplBools(tmpl, { bastion_tunnel_connector: false }).blocks).toBe(ifs);
    const on = renderedGzipB64LenStripped("bastion-cloud-init.yml", bastionTf, null, SECRET_LENGTHS, {
      bastion_tunnel_connector: true,
    });
    expect(on).toBeLessThan(HETZNER_CAP);
    expect(on).toBeGreaterThan(BASTION_GZIP_FLOOR - 6_000); // non-vacuity: the on render drops the prose blocks
  });

  // (#13782 D4) The connector-on render carries the webhook TLS trust anchor. Modeled as high-entropy base64 of the real
  // CA's length, never an x-run; bastion.tf's expression is pinned so a reshaped input cannot fall back to DEFAULT_REF_LEN.
  test("bastion_webhook_tls_ca_b64 is modeled as a high-entropy CA of the real length (#13782)", () => {
    const m = /^\s*bastion_webhook_tls_ca_b64\s*=\s*(.+?)\s*$/m.exec(bastionTf);
    expect(m).not.toBeNull();
    const v = modeledValue("bastion_webhook_tls_ca_b64", m![1], bastionTf);
    expect(v).toBe(WEBHOOK_TLS_CA_B64_FIXTURE);
    expect(v.length).toBe(WEBHOOK_TLS_CA_B64_LEN);
    expect(gzipSync(Buffer.from(v)).length).toBeGreaterThan(WEBHOOK_TLS_CA_B64_LEN * 0.7); // incompressible, not an x-run
    expect(() => modeledValue("bastion_webhook_tls_ca_b64", "base64encode(var.other)", bastionTf)).toThrow(/unmodeled/);
  });

  // ---------------------------------------------------------------------------------------
  // (#7695) THE WALKER. Every arm above is hand-written per host, which is why the inngest host
  // went four days over the cap with nothing objecting: nobody had written its arms yet, and
  // no gate could notice the absence. Three separate hosts have now each acquired a byte gate
  // in response to their own incident (git-data #5927, registry #7282/#7299, inngest #7695) —
  // three instances of one class, closed three times, never once as a class.
  //
  // This arm derives the host set from the .tf sources instead: every `hcloud_server` whose
  // user_data is base64gzip'd must have a COMMITTED byte measurement, either a
  // `<host>-userdata-budget.sh` beside it or a modeled arm in this file. A fourth host added
  // without either fails HERE, at the moment it is added, rather than at its first replace.
  // ---------------------------------------------------------------------------------------
  test("every base64gzip'd host has a committed byte measurement (#7695)", () => {
    const tfFiles = readdirSync(INFRA).filter((f) => f.endsWith(".tf"));

    // Resolve `user_data = <expr>` per hcloud_server, following a one-hop `local.<x>` indirection
    // (the inngest host hoists its render into locals so lifecycle.precondition can weigh it).
    const gzipped: string[] = [];
    for (const f of tfFiles) {
      const src = stripHclLineComments(readFileSync(join(INFRA, f), "utf8"));
      const localDefs = new Map<string, string>();
      for (const m of src.matchAll(/^\s*([a-z0-9_]+)\s*=\s*(.+)$/gm)) localDefs.set(m[1], m[2]);

      for (const m of src.matchAll(
        /resource\s+"hcloud_server"\s+"([a-z0-9_]+)"\s*\{([\s\S]*?)\n\}/g,
      )) {
        const [, name, body] = m;
        const ud = /^\s*user_data\s*=\s*(.+)$/m.exec(body);
        if (!ud) continue;
        let expr = ud[1];
        const hop = /^local\.([a-z0-9_]+)\s*$/.exec(expr.trim());
        if (hop) expr = localDefs.get(hop[1]) ?? expr;
        if (/base64gzip\(/.test(expr)) gzipped.push(name);
      }
    }

    // Non-vacuity: the walker must actually find hosts. A regex that silently matched nothing
    // would make this arm pass on a repo with zero coverage — the failure shape it exists to
    // catch, one level up.
    expect(gzipped.length).toBeGreaterThanOrEqual(4);
    expect(gzipped).toContain("inngest");
    expect(gzipped).toContain("registry");

    const scripts = new Set(readdirSync(INFRA).filter((f) => f.endsWith("-userdata-budget.sh")));
    const thisFile = readFileSync(join(import.meta.dir, "cloud-init-user-data-size.test.ts"), "utf8");

    const uncovered = gzipped.filter((name) => {
      const slug = name.replace(/_/g, "-");
      if (scripts.has(`${slug}-userdata-budget.sh`)) return false;
      // A modeled arm counts: the web host is measured here (WEB_GZIP_BUDGET) and has no script.
      return !new RegExp(`^const ${name.toUpperCase()}_GZIP_BUDGET\\s*=`, "m").test(thisFile);
    });

    expect(uncovered).toEqual([]);
  });

  test("every render-time strip local wired into a replace(templatefile()) has a wrapper pair (#7968)", () => {
    // The wrapper convention is otherwise prose: a fourth host could wire `local.<x>_rationale_strip`
    // into its render and model its size with a literal (or with `null`), never touching the
    // shared helpers. This walks every `.tf` under infra/ (modules included), finds each
    // `replace(templatefile(…), local.<strip>, …)` by the same string-aware argument split the
    // predicate uses, and requires this file to name that local in BOTH wrappers.
    const tfFiles = (readdirSync(INFRA, { recursive: true }) as string[]).filter((f) =>
      f.endsWith(".tf"),
    );
    const wired: string[] = [];
    for (const f of tfFiles) {
      const src = stripHclLineComments(readFileSync(join(INFRA, f), "utf8"));
      for (const m of src.matchAll(/replace\s*\(/g)) {
        const open = m.index! + m[0].length - 1;
        const end = balancedCloseParen(src, open);
        // An unbalanceable call is a test defect, never a host with no strip: a `continue` here
        // would silently exempt a fourth host from the wrapper requirement.
        if (end === -1) throw new Error(`${f}: replace( at offset ${open} never balances`);
        const args = splitTopLevelArgs(src.slice(open + 1, end));
        if (!/^\s*templatefile\s*\(/.test(args[0] ?? "")) continue;
        const local = /^local\.([a-z0-9_]+_rationale_strip)$/.exec(args[1] ?? "");
        if (local) wired.push(`${f}:${local[1]}`);
      }
    }
    // Non-vacuity: the three stripped hosts must be found, or the walk is reading nothing.
    expect(wired.length).toBeGreaterThanOrEqual(3);
    expect(wired).toContain("zot-registry.tf:registry_rationale_strip");

    const thisFile = readFileSync(join(import.meta.dir, "cloud-init-user-data-size.test.ts"), "utf8");
    const uncovered = wired.filter((entry) => {
      const local = entry.slice(entry.indexOf(":") + 1);
      const extractor = thisFile.includes(`extractStripRegex(tf, "${local}"`);
      const predicate = new RegExp(`stripIsApplied\\(tf, /[^\\n]*/g, "${local}"`).test(thisFile);
      return !(extractor && predicate);
    });
    expect(uncovered).toEqual([]);
  });
});

describe("server.tf keep/remove contract (AC3/AC5/AC6)", () => {
  const webMap = extractTemplatefileMap(serverTf, "cloud-init.yml");

  test("fail2ban keep-inline b64 arg is still present", () => {
    expect(webMap).toContain("fail2ban_sshd_local_b64");
  });
  test("journald b64 arg is removed (now baked, #5921)", () => {
    expect(webMap).not.toContain("journald_soleur_conf_b64");
  });
  test("only the primary webhook_deploy_secret is retained for birth (rotation freeze)", () => {
    expect(webMap).toContain("webhook_deploy_secret");
    expect(webMap).not.toContain("webhook_deploy_secret_next");
  });
  test("hooks_json_b64 is removed from the web templatefile map (AC6)", () => {
    expect(webMap).not.toContain("hooks_json_b64");
  });
  test("host_scripts_content_hash render var is added (AC5)", () => {
    expect(webMap).toContain("host_scripts_content_hash");
    expect(serverTf).toMatch(/host_scripts_content_hash\s*=\s*sha256\(/);
    expect(serverTf).toMatch(/local\.host_script_files/);
  });
  test("the externalized script args are gone from the web templatefile map", () => {
    for (const gone of [
      "ci_deploy_script_b64",
      "disk_monitor_script_b64",
      "infra_config_apply_script_b64",
      "cron_egress_nftables_script_b64",
      "cron_egress_postapply_assert_b64",
    ]) {
      expect(webMap).not.toContain(gone);
    }
  });
});

describe("cloud-init launcher contract (AC4/AC5/AC8)", () => {
  const BEGIN = "# BEGIN host-script extraction (#5921)";
  const END = "# END host-script extraction (#5921)";
  const block = (() => {
    const a = cloudInit.indexOf(BEGIN);
    const b = cloudInit.indexOf(END);
    return a !== -1 && b !== -1 ? cloudInit.slice(a, b) : "";
  })();

  test("launcher block exists and is delimited", () => {
    expect(cloudInit).toContain(BEGIN);
    expect(cloudInit).toContain(END);
  });
  test("the extraction docker pull has NO `|| true` (AC4d)", () => {
    // #8651: the pull is bounded `timeout 180 docker pull "$REF"` attempts instead of an
    // `until docker pull` loop. #8036 1d deleted the login-gated GHCR leg, so the zot pull is the
    // ONLY pull. The property is unchanged — a pull that never succeeded must abort the item — so
    // pin BOTH the pull form and the fail-closed exit that consumes its outcome.
    expect(block).toMatch(/timeout 180 docker pull "\$REF"/);
    expect(block.match(/timeout 180 docker pull "\$REF"/g)).toHaveLength(1);
    expect(block).not.toMatch(/docker pull[^\n]*\|\|\s*true/);
    // …and the arm exits ONLY after writing the zot-leg fatal detail (a bare `exit 0`/`trap - EXIT`
    // substitution would stop runcmd silently: no fatal, no app). No GHCR leg field (#8036 1d).
    expect(block).toMatch(/if \[ \$OK = 0 \]; then\n[^\n]*\n\s*printf 'nic=%s:%s %s pull_err: %s' "\$NIC" "\$W" "\$Z" "\$T" > \/run\/soleur-stage-detail\n\s*exit 1\n/);
    expect(block).not.toMatch(/ghcr=\[|ghcr_login=/);
  });
  test("combined content-hash is verified before the baked installer runs (AC5)", () => {
    // Anchor on the actual hash-COMPARE line and the actual RUN line (both mention the
    // bootstrap/hash in header comments too, so use the load-bearing statements).
    const verifyIdx = block.indexOf('"$HOST_SCRIPTS_HASH"');
    const runIdx = block.lastIndexOf("soleur-host-bootstrap.sh");
    expect(verifyIdx).toBeGreaterThan(-1);
    expect(runIdx).toBeGreaterThan(-1);
    expect(verifyIdx).toBeLessThan(runIdx);
    // The install ceremony lives in the baked script, not inline (keeps user_data small).
    expect(block).not.toMatch(/install -D/);
  });
  test("pre-verify failures emit a discriminating Sentry signal (AC9)", () => {
    expect(block).toMatch(/sentry/i);
    expect(block).toContain("stage");
  });
  test("terminal docker run is gated on the fail-closed sentinel (AC8)", () => {
    expect(cloudInit).toMatch(/test -f \/run\/soleur-hostscripts\.ok \|\|/);
    expect(cloudInit).toMatch(/poweroff -f/);
  });
  // #6462 AC1 — the fresh-boot registry beacon must sit BEFORE `IMAGE_REF="$REF"`.
  //
  // RESTATED BY #8036 1d. Until 1d the beacon was a two-branch discriminator (`REF == IMAGE_REF`
  // iff GHCR served → app_ghcr_served; else app_zot), and its position before the reassign was
  // the whole feature. 1d deleted the GHCR arm: a boot that reaches the beacon was served by zot,
  // so the beacon is the unconditional `app_zot` info emit and `app_ghcr_served` is RESIDUAL-ZERO
  // (AC1b/AC1c below). The position still matters: `_emit` reads $IMAGE_REF for its image_ref tag
  // and `: > /run/soleur-stage-detail` clears the detail the beacon ships, both before the
  // reassign; and the success detail (`zot_login=ok …`) is what web-fresh-boot-zot-8651.sh grades.
  //
  // THE -1 GUARDS ARE LOAD-BEARING, NOT CEREMONY. indexOf returns -1 on a miss and -1 is
  // less than every real offset, so `servedIdx < refIdx` ALONE passes on a tree with no
  // beacon in it at all — a typo'd stage, a renamed stage, or the line never being written
  // all satisfy it. (Verified: on the pre-beacon tree this assert returned -1 < 31470 =>
  // true.) This mirrors the AC5 idiom above IN FULL — both toBeGreaterThan(-1) legs, then
  // the ordering — not just its last line. Existence is ALSO pinned independently in
  // sentry-zot-mirror-fallback-alert-op-contract.test.ts so neither AC vacuously carries
  // the other.
  //
  // ANCHOR ON THE CALL FORM, NOT THE BARE TOKEN: the rationale comment above the emit names
  // `app_ghcr_served`, so `indexOf("app_ghcr_served")` would return the COMMENT's offset
  // (which sits above the anchor) and pass even with the code line below `IMAGE_REF="$REF"`
  // — the exact failure this test exists to catch. Prose cannot produce the call form.
  //
  // ACCEPTED WART, documented here because cloud-init.yml is byte-budgeted and this file is
  // NOT (the emit carries only a one-line pointer): `_emit` builds its `image_ref` tag from
  // `$IMAGE_REF`, still the GHCR ref at the insertion point (the reassign is the next line).
  // So the `app_zot` beacon reports `image_ref: ghcr.io/…` — the wrong registry on the event
  // asserting zot served it. Deliberately NOT fixed:
  //   - Gate-harmless: `image_ref` appears in zot-soak-6122.sh only inside comments (:26,
  //     :40), never in a query — the soak reads `stage` alone.
  //   - The real pulls are unaffected: :642/:660/:780 read /run/soleur-image-ref, which the
  //     line above the beacon populates with the correct served ref.
  //   - The fix (a temp var) is affordable on bytes now, but lands in the boot path, where a
  //     malformed line means NO HOST BOOTS. Not worth that risk for a cosmetic tag nothing
  //     queries. Do not "fix" this on noticing the headroom.
  // BOTH operands must be comment-proof, not just the left one. An earlier draft anchored
  // the right operand on the bare literal `IMAGE_REF="$REF"` and the beacon's own rationale
  // comment quotes that assignment — so indexOf resolved it to the COMMENT (which sits
  // ABOVE the beacon) and the test failed with servedIdx > refIdx even though the code was
  // correctly ordered. Same defect class as the left operand, mirrored. Anchor on
  // `^\s*…$` via .search(): a comment line begins with `#`, so it can never satisfy it.
  test("the fresh-boot registry beacon precedes the IMAGE_REF reassignment (#6462 AC1)", () => {
    const zotIdx = block.search(/^\s*_emit "app image served by zot" "app_zot" info$/m);
    const refIdx = block.search(/^\s*IMAGE_REF="\$REF"$/m);
    expect(zotIdx).toBeGreaterThan(-1);
    expect(refIdx).toBeGreaterThan(-1);
    expect(zotIdx).toBeLessThan(refIdx);
  });
  // #6462 AC1b — AC1's anchor is defeated the moment a comment quotes the emit call
  // verbatim (indexOf would silently return the comment's offset). Make that self-enforcing
  // rather than asking four paragraphs of prose not to do it.
  // #6462 AC1c — pin WHICH REGISTRY EACH BRANCH REPORTS, not just where the line sits.
  //
  // AC1/AC1b pin the beacon's POSITION and the uniqueness of its anchors. Neither pins its
  // SEMANTICS, and mutation testing proved the gap is real: inverting the discriminator
  // (`=` → `!=`) passed ALL 39 tests across both files. That mutation is a FALSE-PASS ROUTE
  // on the gate authorizing an irreversible PAT revoke — on an all-GHCR fleet it reports
  // app_zot>0 / app_ghcr_served=0, so the denominator looks satisfied and the FAIL set stays
  // silent, and only the independent MIN_SAMPLE arm still objects.
  //
  // The direction is the whole feature. After the pull loop:
  //   REF == IMAGE_REF  ⟺  GHCR served it (the probe missed, OR the zot→GHCR flip reassigned
  //                        REF="$IMAGE_REF")  → app_ghcr_served, `warning`, a FAIL signal
  //   REF != IMAGE_REF  ⟺  zot served it (the zot branch prefixed "$ZURL/") → app_zot, `info`,
  //                        the DENOMINATOR
  // Pin the literal so `=`↔`!=` and a branch swap both go red.
  //
  // RESTATED BY #8036 1d as residual-zero: there is no GHCR branch left to map. The direction
  // property survives as "the only beacon names zot and is unconditional" — no `if`, no
  // `app_ghcr_served`, no `app_ghcr_fallback`, on any code line of the whole template (the
  // colocated block included), so a restored GHCR arm cannot report itself under either name.
  test("the beacon maps each branch to the RIGHT registry (#6462 AC1c — direction, not position)", () => {
    const codeLines = cloudInit.split("\n").filter((l) => !/^\s*#/.test(l));
    expect(codeLines.filter((l) => /app_ghcr_(served|fallback)/.test(l))).toEqual([]);
    expect(codeLines.filter((l) => /_emit "app image served by zot" "app_zot" info/.test(l))).toEqual([
      '    _emit "app image served by zot" "app_zot" info',
    ]);
  });
  test("each beacon call form appears exactly once, so AC1's anchor stays unambiguous (#6462 AC1b)", () => {
    expect(block.match(/"app_ghcr_served" warning/g)).toBeNull();
    expect(block.match(/"app_zot" info/g)).toHaveLength(1);
    // The right operand too: exactly one line-anchored reassignment, so AC1's .search()
    // cannot silently pick a different one if the boot path ever grows a second.
    expect(block.match(/^\s*IMAGE_REF="\$REF"$/gm)).toHaveLength(1);
  });
  test("cloud-init no longer references the externalized write_files vars", () => {
    for (const gone of [
      "ci_deploy_script_b64",
      "hooks_json_b64",
      "cron_egress_firewall_service_b64",
      "infra_config_install_script_b64",
      "journald_soleur_conf_b64",
    ]) {
      expect(cloudInit).not.toContain(`\${${gone}}`);
    }
  });
});

describe("baked bootstrap installer contract (AC4/AC5/AC6/AC8/AC9)", () => {
  test("installs with authoritative modes, never a preserve-mode copy (AC4e)", () => {
    expect(bootstrap).toMatch(/install -D -m 0755/);
    expect(bootstrap).toMatch(/install -D -m 0644/);
    expect(bootstrap).not.toMatch(/cp -a|cp -p|docker cp[^\n]*\/usr\/local\/bin/);
  });
  test("per-file assertions incl. the sudo-NOPASSWD escalation helper mode (AC4f)", () => {
    expect(bootstrap).toMatch(/test -x .*infra-config-install/);
    expect(bootstrap).toMatch(/stat -c %a \/usr\/local\/bin\/infra-config-install/);
    expect(bootstrap).toContain("755");
  });
  test("hooks.json secret is injected via literal jsonencode-equivalent (AC6)", () => {
    expect(bootstrap).toContain("${jsonencode(webhook_deploy_secret)}");
    expect(bootstrap).not.toContain("${jsonencode(webhook_deploy_secret_next)}");
    expect(bootstrap).toMatch(/json\.dumps\(secret\)/);
    expect(bootstrap).toContain("active = False");
    expect(bootstrap).toMatch(/grep -q infra-config-status/);
  });
  test("sentinel is written LAST (AC8)", () => {
    const sentIdx = bootstrap.indexOf(": > /run/soleur-hostscripts.ok");
    expect(sentIdx).toBeGreaterThan(-1);
    // nothing but a trailing newline after the sentinel write
    expect(bootstrap.slice(sentIdx).trim()).toBe(": > /run/soleur-hostscripts.ok");
  });
  test("failure trap emits a discriminating Sentry event (AC9)", () => {
    expect(bootstrap).toMatch(/sentry/i);
    expect(bootstrap).toMatch(/"stage":"%s"/);
    expect(bootstrap).toMatch(/trap emit_fail EXIT/);
  });
  test("installs + kernel-loads the container-sandbox profiles on-host (#6629 fresh-host delivery leg)", () => {
    // The delivery-leg the RCA is about: a fresh host must receive BOTH profiles at the
    // exact paths the terminal docker run's --security-opt reads, AND kernel-load apparmor
    // ("applied != loaded" — apparmor=soleur-bwrap fails container-create otherwise). Without
    // these assertions a "clean up the #6629 block" refactor could delete the install+assert
    // lines together and ship a silently-unenforced fresh host (all placement/parity/count
    // tests stay green). Pins install -> path, the load, and the fail-closed presence gate.
    expect(bootstrap).toMatch(
      /install -D -m 0644[^\n]*seccomp-bwrap\.json[^\n]*\/etc\/docker\/seccomp-profiles\/soleur-bwrap\.json/,
    );
    expect(bootstrap).toMatch(
      /install -D -m 0644[^\n]*apparmor-soleur-bwrap\.profile[^\n]*\/etc\/apparmor\.d\/soleur-bwrap/,
    );
    expect(bootstrap).toMatch(/apparmor_parser -r \/etc\/apparmor\.d\/soleur-bwrap/);
    // fail-closed presence + kernel-load asserts (run before the sentinel write)
    expect(bootstrap).toMatch(/test -f \/etc\/docker\/seccomp-profiles\/soleur-bwrap\.json/);
    expect(bootstrap).toMatch(/test -f \/etc\/apparmor\.d\/soleur-bwrap/);
    expect(bootstrap).toMatch(/aa-status[^\n]*grep -cE '\^\[\[:space:\]\]\+soleur-bwrap\$' >\/dev\/null/);
  });
});

describe("Dockerfile <-> server.tf baked-set parity (AC2)", () => {
  // Parser is parameterized on the source text so the comment-hazard fixture below can
  // exercise the SAME code path the real server.tf goes through (a fixture that tested a
  // reimplementation would prove nothing about this parser).
  function parseHostScriptFiles(src: string): string[] {
    const defMatch = /host_script_files\s*=\s*\[([\s\S]*?)\]/.exec(src);
    // Strip whole-line `#` comments BEFORE the quoted-string match. The real block carries
    // ~10 interleaved comment lines; none contains a double-quoted string TODAY, but one
    // future comment reading `# ... installs "vector.toml" ...` would silently inject a
    // phantom entry into the parsed set — a wrong answer with no diagnostic. Anchored on
    // `^\s*#`, which is HCL comment syntax and cannot appear inside a list element.
    const body = (defMatch?.[1] ?? "")
      .split("\n")
      .filter((line) => !/^\s*#/.test(line))
      .join("\n");
    // NOTE: duplicates are deliberately PRESERVED here (map-then-sort, not a Set) so the
    // duplicate-entry assertion below has something to detect.
    return [...body.matchAll(/"([^"]+)"/g)].map((x) => x[1]).sort();
  }
  function serverTfBakedSet(): string[] {
    return parseHostScriptFiles(serverTf);
  }
  function dockerfileBakedSet(): string[] {
    // Match ONLY the multi-line COPY that ends in /opt/soleur/host-scripts/ (the `\`
    // continuation distinguishes it from the single-line sandbox-canary COPY above it).
    const copyMatch = /COPY --from=builder\s*\\\n([\s\S]*?)\/opt\/soleur\/host-scripts\//.exec(
      dockerfile,
    );
    const body = copyMatch?.[1] ?? "";
    return [...body.matchAll(/\/app\/infra\/([^\s\\]+)/g)].map((x) => x[1]).sort();
  }

  // Everything AFTER the host-scripts COPY, truncated at the next stage boundary. The
  // runner is the last stage today, so this is COPY-to-EOF; the `^FROM` cut keeps the
  // region correct if a stage is ever appended.
  function dockerfileRunnerTailAfterBakedCopy(): string {
    const copy = /COPY --from=builder\s*\\\n[\s\S]*?\/opt\/soleur\/host-scripts\/[^\S\n]*\n/.exec(
      dockerfile,
    );
    if (!copy) throw new Error("host-scripts COPY not found in Dockerfile — parser is stale");
    const tail = dockerfile.slice(copy.index + copy[0].length);
    // NOTE: this truncates at the next stage, so instructions in an APPENDED stage are NOT
    // scanned. That is a known limitation, not a safety property — an earlier comment here
    // claimed the opposite. The appended-stage case is covered by the separate assertion
    // below that no stage after this COPY re-declares FROM on the runner.
    const nextStage = /^FROM\s/m.exec(tail);
    return nextStage ? tail.slice(0, nextStage.index) : tail;
  }

  // Logical mutating instructions (RUN/COPY/ADD) in a Dockerfile region, one per entry.
  //
  // COPY and ADD are included, not just RUN: a later `COPY --from=builder <x> /opt/soleur/
  // host-scripts/<x>` overwrites a baked file just as effectively as a `sed -i`, and is
  // arguably the likelier way an engineer would patch a script. It is also invisible to the
  // list-parity test above, because dockerfileBakedSet() matches ONLY the one multi-line
  // COPY — so the two LISTS still agree perfectly while the CONTENT has diverged. Measured
  // at review: a RUN-only candidate set let three distinct mutation shapes through green.
  function runInstructions(region: string): string[] {
    const src = region
      .split("\n")
      // Drop full-line `#` comments FIRST. A comment can never be an instruction, and
      // prose inside one must not be able to satisfy the instruction anchor below.
      .filter((line) => !/^\s*#/.test(line))
      .join("\n");
    // Fold `\` continuations so a multi-line RUN is ONE logical instruction (otherwise a
    // mutation hidden on a continuation line would never be seen by the anchor).
    return src
      .replace(/\\\n/g, " ")
      .split("\n")
      .map((line) => line.trim())
      // Anchor on the instruction keyword at line start — Dockerfile syntax a
      // comment or a prose mention of the word "RUN" structurally cannot produce.
      .filter((line) => /^(RUN|COPY|ADD)\s/.test(line));
  }

  test("both sides list the same files, incl. hooks.json.tmpl + bootstrap + journald", () => {
    const tf = serverTfBakedSet();
    const df = dockerfileBakedSet();
    expect(tf.length).toBeGreaterThan(0);
    expect(df).toEqual(tf);
    expect(tf).toContain("hooks.json.tmpl");
    expect(tf).toContain("soleur-host-bootstrap.sh");
    expect(tf).toContain("journald-soleur.conf");
  });
  test("the baked set is exactly 23 scripts + hooks.json.tmpl + journald + bootstrap + cosign-trusted-root + vector.toml + 2 sandbox profiles + 5 Phase-2.2-part-1 + 10 Phase-2.2-part-2 fresh-boot-parity files + 4 inngest consumer-probe files + 9 guest-side fresh-boot LUKS files + 5 egress-gateway files", () => {
    // +1 vs #5921's 25: cron-egress-enforce-probe.sh (fresh-host post-container egress
    // enforcement probe, #5933 item 3).
    // +1 (=27): cosign-trusted-root.json — pinned public trust material baked into the
    // HOST image (not the app image) + installed to /etc/soleur by the bootstrap (#6005,
    // ADR-087). A data file, not a script.
    // +1 (=28): vector.toml — the Vector shipper config baked for the ungated web-host
    // install (soleur-vector-install renders + installs it to /etc/vector/vector.toml, #6396).
    // A data file, not a script.
    // +2 (=30): seccomp-bwrap.json + apparmor-soleur-bwrap.profile — container-sandbox
    // security-control profiles baked for FRESH-host boot-time delivery + enforcement (#6629,
    // ADR-122). Previously SSH-provisioner-only, so a fresh host ran the tenant sandbox
    // unenforced. Data files, not scripts.
    // +5 (=35): orphan-reaper.sh + .service + .timer, 99-bwrap-userns.conf, bwrap-userns-sysctl.service
    // (#6459 Phase 2.2). The last SSH-provisioner-only host config (terraform_data.orphan_reaper_install
    // + the sysctl half of docker_seccomp_config), now baked so a fresh cattle host (web-2) self-
    // configures them. The SSH provisioners are RETAINED for web-1 running-host rotation until Phase 5;
    // the baked unit bodies are byte-identical to those heredocs (drift-guarded in fresh-boot-parity.test.sh).
    // +10 (=45): the 3 web-host probes (#6438/#6548 — private-NIC guard, zot-consumer, git-data) —
    // web-{private-nic-guard,zot-consumer-probe,git-data-probe}.{sh,service,timer} + the baked
    // web-probe-envwrite.sh that writes their per-host /etc/default/web-<probe> env files on a fresh
    // cattle host (#6459 Phase 2.2 part 2). Previously SSH-provisioner-only (web-1), so a fresh host
    // came up with no probe units/scripts and no env files. The SSH provisioners are RETAINED for
    // web-1 running-host rotation until Phase 5; .service/.timer bodies are byte-identical across
    // both paths by construction (SSH path delivers the same repo files via `provisioner "file"`),
    // and env-file key-set parity is drift-guarded in fresh-boot-parity.test.sh §12.
    // +4 (=49): the inngest consumer probe (#7228) — inngest-consumer-probe.{sh,service,timer}
    // plus inngest-registry-probe.sh, which the consumer probe SOURCES for the shared registry
    // query rather than re-implementing it (so baking the probe without its peer would FATAL on
    // every tick). This probe is the CONSUMER-side detection for the twelve-day dark-bind outage:
    // it asserts from the web host that 10.0.1.40 actually SERVES its registry, which the
    // dedicated host's own heartbeat could not do. It runs on the web host, so it must ride the
    // web image — this assertion is what caught it being declared in server.tf and baked nowhere,
    // i.e. a detection mechanism that would have shipped undelivered and reported nothing.
    // +9 (=58): guest-side fresh-boot LUKS (#6931, ADR-263) — workspaces-luks-provision.sh (the format/open
    // provisioner cloud-init runs before anything writes under /mnt/data), the reopen family
    // (workspaces-luks-reopen.{sh,service,timer} + -failure.service) and the daily probe
    // (luks-monitor.{sh,service,timer} + workspaces-luks-emit.sh). A fresh host never receives web-1's SSH
    // installers, so without baking them a born web-2 mounts a plaintext volume and cannot survive a reboot.
    // +5 (=63): egress gateway (#9534) — squid.conf + auth-helper + shared deny
    // set + bootstrap, installed by soleur-host-bootstrap.sh and mounted :ro into
    // soleur-egress-gw; the forwarder rides the image for the PR-B dispatcher.
    // +4 (=67): the runtime Bash synthetic (#10455 b, ADR-079 addendum 2026-10-22) — web-bash-synthetic.{sh,service,timer} plus
    // sdk-bash-verdict.sh, the verdict mapping it shares with ci-deploy.sh (installed beside it, sourced not executed).
    // +3 (=70): the SOLEUR_HOST_KERNEL collector (#12007) — host-kernel-marker.{sh,service,timer}, plain (non-template) unit names.
    // +1 (=71): soleur-doppler-fetch.sh (#9294 PR-B, D-2) — the bulk prd env-file fetcher, split out of
    // the bootstrap heredoc so the bulk-read line lives in a file that names no deploy-channel credential.
    // +5 (=76): deploy.soleur.ai private-network webhook TLS 1.3 terminator & health timer (#13782, ADR-346) —
    // webhook-tls.conf.tmpl, soleur-webhook-tls.sh, soleur-webhook-tls.service, soleur-webhook-tls-health.{service,timer}.
    // +1 (=77): core-pattern-harden.sh (#13946 Gate B-3) — a fresh host must not pipe crash dumps either.
    expect(serverTfBakedSet().length).toBe(77);
  });

  // ASSERTION A (build-integrity). server.tf computes local.host_scripts_content_hash over
  // the on-disk repo tree at plan time; cloud-init recomputes it at boot over the files it
  // extracts FROM THE IMAGE. Any Dockerfile RUN that rewrites a baked file's CONTENT after
  // the COPY makes those two constructions disagree permanently — every fresh boot aborts,
  // and no list-parity test above can see it (the two LISTS still match perfectly).
  test("no RUN after the host-scripts COPY mutates the baked directory's content", () => {
    const runs = runInstructions(dockerfileRunnerTailAfterBakedCopy());
    // Non-vacuity floor: this region has RUN instructions today (chown, useradd, git
    // config). If the parser ever yields 0, the filter below is trivially satisfied and
    // this assertion silently stops guarding anything.
    expect(runs.length).toBeGreaterThan(0);

    // Candidates: any instruction naming the baked dir, or /opt/soleur which CONTAINS it
    // (a recursive op on the parent reaches the baked files just as directly).
    //
    // TAINT: selecting on the literal path alone is too narrow — `WORKDIR /opt/soleur/
    // host-scripts` followed by a path-relative `RUN sed -i ... soleur-host-bootstrap.sh`,
    // or `ENV SD=/opt/soleur` followed by `RUN sed -i ... $SD/host-scripts/...`, mutates
    // the same bytes without ever spelling the path on the mutating line. Both survived
    // green when measured at review. So if any WORKDIR/ENV in this region names the baked
    // path, every following instruction becomes a candidate and must justify itself.
    const region = dockerfileRunnerTailAfterBakedCopy();
    const tainted = /^\s*(WORKDIR|ENV)\s+[^\n]*\/opt\/soleur/m.test(region);
    const touching = tainted ? runs : runs.filter((r) => r.includes("/opt/soleur"));

    // ALLOW-LIST — ownership only, and only this exact form. `chown -R 1001:1001
    // /opt/soleur` is safe because it changes the owner uid/gid recorded in the layer's
    // metadata and NOTHING ELSE: file CONTENT is byte-identical before and after, so the
    // sha256-over-contents that both sides compute is unaffected. Anything else reaching
    // this path — `sed -i`, a `>` or `>>` redirect, `install`, `cp`, `truncate`, `chmod`
    // combined with a rewrite — alters content and MUST fail here.
    const OWNERSHIP_ONLY = /^RUN chown -R 1001:1001 \/opt\/soleur$/;
    expect(touching.filter((r) => !OWNERSHIP_ONLY.test(r))).toEqual([]);
    // The allow-list must stay LIVE: if the chown is renamed or removed, this trips so the
    // exemption is re-justified rather than silently covering nothing.
    expect(touching.filter((r) => OWNERSHIP_ONLY.test(r)).length).toBe(1);
  });

  // ASSERTION B (build-integrity). Terraform hashes the ENUMERATED list — sort() preserves
  // duplicates, so a repeated entry contributes its filesha256 twice. The boot side hashes
  // files FOUND ON DISK, where the duplicate collapses to one. The two hashes then disagree
  // permanently and every fresh host aborts at the pre-install verify. List parity above
  // cannot catch it: the Dockerfile COPY tolerates a repeated source path silently.
  test("host_script_files contains no duplicate entries", () => {
    const tf = serverTfBakedSet();
    const duplicates = [...new Set(tf.filter((f, i) => tf.indexOf(f) !== i))];
    expect(duplicates).toEqual([]);
  });

  // Parser hazard (Phase 1.2). Pins the `^\s*#` strip in parseHostScriptFiles: without it,
  // a future comment quoting a filename injects a phantom entry and every downstream
  // assertion in this describe silently reasons about a wrong set.
  test("a quoted filename inside a comment does not enter the parsed set", () => {
    const clean = `locals {
  host_script_files = [
    "alpha.sh",
    "beta.conf",
  ]
}`;
    const commented = `locals {
  host_script_files = [
    "alpha.sh",
    # the bootstrap also installs "phantom.toml" to /etc/soleur — prose, not an entry
    "beta.conf",
  ]
}`;
    expect(parseHostScriptFiles(clean)).toEqual(["alpha.sh", "beta.conf"]);
    expect(parseHostScriptFiles(commented)).toEqual(parseHostScriptFiles(clean));
    expect(parseHostScriptFiles(commented)).not.toContain("phantom.toml");
  });

  // #5922 release break: the Dockerfile bakes the host-scripts via
  // `COPY --from=builder /app/infra/<file>`, but `.dockerignore` excludes the
  // whole `infra/` dir from the builder-stage `COPY . .`. Every baked file must
  // be re-included with `!infra/<file>` or the runner COPY fails
  // ("/app/infra/<file>": not found) and the entire web-platform release build
  // breaks. This asserts the third leg of parity the AC2 test above did not cover.
  //
  // NOTE: this host-scripts-only re-include leg is now SUBSUMED by the generalized guard in
  // plugins/soleur/test/dockerfile-copy-dockerignore-parity.test.ts (which checks EVERY builder
  // COPY --from / RUN .sh src against every .dockerignore exclusion, not just the infra/ host-scripts
  // block). It is retained here as the AC2 parity trio. If you edit either parser, update both.
  function dockerignoreInfraReincludes(): Set<string> {
    const set = new Set<string>();
    for (const raw of dockerignore.split("\n")) {
      const m = /^!infra\/(\S+)\s*$/.exec(raw.trim());
      if (m) set.add(m[1]);
    }
    return set;
  }
  test("every baked host-script is re-included in .dockerignore (survives COPY . .)", () => {
    const reincludes = dockerignoreInfraReincludes();
    const missing = dockerfileBakedSet().filter((f) => !reincludes.has(f));
    expect(missing).toEqual([]);
  });
});

// (#7968) The two shared helpers above are the chokepoint every per-host wrapper delegates to.
// These arms drive them over SYNTHETIC `x_`-host HCL (a host name that exists nowhere under
// infra/, so no arm can pass by reading a real file). They exist because the real-tree arms
// cannot see the raw-source fail-open mutation-found inside #7965 (M3): with
// `stripHclLineComments` removed from every helper, the suite stayed 47/47 green against the real
// .tf files (measured 2026-09-18). A5 and A10 are the must-PASS controls; A6/A6b/A6c/A8/A9/A9b/A11
// are each ONE `.replace` on a control's string (A7 is the control concatenated with a renamed
// copy), so the diff from the passing shape is exactly the property under test. The sibling
// battery `cloud-init-strip-helpers-mutation.test.sh` reds these arms by mutating a copy of the
// helpers.
describe("shared strip helpers are structural (#7968)", () => {
  const X_LOCAL = "x_rationale_strip";
  // inngest-shaped: hoisted locals chain, render assigned to a local, resource reads the gz local.
  const X_INNGEST_SHAPE = `
locals {
  x_rationale_strip = "/(?m)^# .*$/"
}

locals {
  x_plain = replace(templatefile("cloud-init-x.yml", { a = "b" }), local.x_rationale_strip, "")
  x_b64gz = base64gzip(local.x_plain)
}

resource "hcloud_server" "x" {
  user_data = local.x_b64gz
}
`;
  const X_INNGEST_ANCHOR = /x_plain\s*=\s*replace\(\s*templatefile\(/g;
  const X_INNGEST_CHAIN = [
    /x_b64gz\s*=\s*base64gzip\(\s*local\.x_plain\s*\)/,
    /user_data\s*=\s*local\.x_b64gz/,
  ];
  const X_INNGEST_RENDER_LINE =
    '  x_plain = replace(templatefile("cloud-init-x.yml", { a = "b" }), local.x_rationale_strip, "")';
  // registry-shaped: the whole render inline on `user_data`, balanced from `base64gzip(`.
  const X_REGISTRY_SHAPE = `
locals {
  x_rationale_strip = "/(?m)^# .*$/"
}

resource "hcloud_server" "x" {
  user_data = base64gzip(replace(templatefile("cloud-init-x.yml", { a = "b" }), local.x_rationale_strip, ""))
}
`;
  const X_REGISTRY_ANCHOR = /user_data\s*=\s*base64gzip\(\s*replace\(\s*templatefile\(/g;

  // A1
  test("extractor ignores a commented decoy definition", () => {
    const src = `
locals {
  # historical: x_rationale_strip = "/(?m)^# decoy$/"
  x_rationale_strip = "/(?m)^# live$/"
}
`;
    const re = extractStripRegex(src, X_LOCAL, "x.tf");
    expect(re.source).toContain("live");
    expect(re.source).not.toContain("decoy");
  });

  // A1b — the same decoy as a TRAILING comment on an unrelated line
  test("extractor ignores a trailing-comment decoy definition", () => {
    const src = `
locals {
  other = 1 # historical: x_rationale_strip = "/(?m)^# decoy$/"
  x_rationale_strip = "/(?m)^# live$/"
}
`;
    const re = extractStripRegex(src, X_LOCAL, "x.tf");
    expect(re.source).toContain("live");
    expect(re.source).not.toContain("decoy");
  });

  // A2
  test("extractor refuses a duplicate live definition", () => {
    const src = `
locals {
  x_rationale_strip = "/(?m)^# one$/"
  x_rationale_strip = "/(?m)^# two$/"
}
`;
    expect(() => extractStripRegex(src, X_LOCAL, "x.tf")).toThrow(/exactly once/);
  });

  // A3
  test("extractor is left-anchored on the local name", () => {
    const src = `
locals {
  y_x_rationale_strip = "/(?m)^# y$/"
}
`;
    expect(() => extractStripRegex(src, X_LOCAL, "x.tf")).toThrow(/not found/);
  });

  // A4
  test("extractor refuses an HCL backslash escape", () => {
    const src = `
locals {
  x_rationale_strip = "/(?m)^\\\\+$/"
}
`;
    expect(() => extractStripRegex(src, X_LOCAL, "x.tf")).toThrow(/backslash/);
  });

  // A5 — must-PASS control for A6/A7/A8
  test("predicate accepts the canonical inngest-shaped chain", () => {
    expect(X_INNGEST_SHAPE).toContain(X_INNGEST_RENDER_LINE);
    expect(stripIsApplied(X_INNGEST_SHAPE, X_INNGEST_ANCHOR, X_LOCAL, X_INNGEST_CHAIN)).toBe(true);
  });

  // A6 — the #7965 fail-open
  test("predicate is not satisfied by a comment naming the chain", () => {
    const src = X_INNGEST_SHAPE.replace(
      X_INNGEST_RENDER_LINE,
      `  #${X_INNGEST_RENDER_LINE.trimStart()}\n  x_plain = templatefile("cloud-init-x.yml", { a = "b" })`,
    );
    expect(src).not.toBe(X_INNGEST_SHAPE);
    expect(stripIsApplied(src, X_INNGEST_ANCHOR, X_LOCAL, X_INNGEST_CHAIN)).toBe(false);
  });

  // A6b — the same fail-open through a `/* */` block comment
  test("predicate is not satisfied by a block-commented render", () => {
    const src = X_INNGEST_SHAPE.replace(
      X_INNGEST_RENDER_LINE,
      `  /*\n${X_INNGEST_RENDER_LINE}\n  */\n  x_plain = templatefile("cloud-init-x.yml", { a = "b" })`,
    );
    expect(src).not.toBe(X_INNGEST_SHAPE);
    expect(stripIsApplied(src, X_INNGEST_ANCHOR, X_LOCAL, X_INNGEST_CHAIN)).toBe(false);
  });

  // A6c — the same fail-open through a TRAILING comment beside an inline literal
  test("predicate is not satisfied by a trailing comment naming the local", () => {
    const src = X_REGISTRY_SHAPE.replace(
      'local.x_rationale_strip, ""))',
      '"/(?m)^# .*$/", "")) # was local.x_rationale_strip',
    );
    expect(src).not.toBe(X_REGISTRY_SHAPE);
    expect(stripIsApplied(src, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(false);
  });

  // A7
  test("predicate refuses a second anchor", () => {
    const src = X_INNGEST_SHAPE + X_INNGEST_SHAPE.replace('"hcloud_server" "x"', '"hcloud_server" "x2"');
    expect(src).not.toBe(X_INNGEST_SHAPE);
    expect(() => stripIsApplied(src, X_INNGEST_ANCHOR, X_LOCAL, X_INNGEST_CHAIN)).toThrow(
      /exactly once/,
    );
  });

  // A8 — one arm per link, so `chain.slice(1)`-style weakenings red
  test.each([
    ["first", "x_b64gz = base64gzip(local.x_plain)", 'x_b64gz = base64gzip(templatefile("cloud-init-x.yml", { a = "b" }))'],
    ["last", "user_data = local.x_b64gz", 'user_data = ""'],
  ])("predicate requires every chain link (%s)", (_which, from, to) => {
    const src = X_INNGEST_SHAPE.replace(from, to);
    expect(src).not.toBe(X_INNGEST_SHAPE);
    expect(stripIsApplied(src, X_INNGEST_ANCHOR, X_LOCAL, X_INNGEST_CHAIN)).toBe(false);
  });

  // A9
  test("predicate bounds the local to the balanced call", () => {
    const src =
      X_REGISTRY_SHAPE.replace("local.x_rationale_strip, \"\"", '"/(?m)^# .*$/", ""') +
      `
resource "null_resource" "later" {
  triggers = { s = local.x_rationale_strip }
}
`;
    expect(src).not.toBe(X_REGISTRY_SHAPE);
    expect(stripIsApplied(src, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(false);
  });

  // A9b — the bound holds on the EARLIER side too
  test("predicate bounds the local to the balanced call (mention before the anchor)", () => {
    const src =
      `
resource "null_resource" "earlier" {
  triggers = { s = local.x_rationale_strip }
}
` + X_REGISTRY_SHAPE.replace("local.x_rationale_strip, \"\"", '"/(?m)^# .*$/", ""');
    expect(src).not.toBe(X_REGISTRY_SHAPE);
    expect(stripIsApplied(src, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(false);
  });

  // A9c — the bound is the ANCHOR's own call: an earlier, unrelated replace() that does use the
  // local cannot certify a render that does not. (A9/A9b pin mentions; this pins a real call.)
  test("predicate bounds the local to the anchor's own replace() call", () => {
    const src =
      `
locals {
  unrelated = replace(templatefile("other.yml", { a = "b" }), local.x_rationale_strip, "")
}
` + X_REGISTRY_SHAPE.replace("local.x_rationale_strip, \"\"", '"/(?m)^# .*$/", ""');
    expect(src).not.toBe(X_REGISTRY_SHAPE);
    expect(stripIsApplied(src, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(false);
  });

  // A10 — must-PASS control for A9/A9b/A9c/A11
  test("predicate accepts the canonical registry-shaped render", () => {
    expect(stripIsApplied(X_REGISTRY_SHAPE, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(true);
  });

  // A11 — the M14 shape with the wrapper kept: the local is passed as a templatefile VAR and
  // `replace()` strips something else. A mention-in-span predicate returns true here.
  test.each([
    ["templatefile var", '{ a = "b" }), local.x_rationale_strip, ""', '{ a = "b", s = local.x_rationale_strip }), "/(?m)^# .*$/", ""'],
    ["third argument", 'local.x_rationale_strip, ""', '"ZZZ", local.x_rationale_strip'],
    ["quoted string", '{ a = "b" }), local.x_rationale_strip, ""', '{ a = "see local.x_rationale_strip, please" }), "/(?m)^# .*$/", ""'],
  ])("predicate requires the local as replace()'s second argument (%s)", (_which, from, to) => {
    const src = X_REGISTRY_SHAPE.replace(from, to);
    expect(src).not.toBe(X_REGISTRY_SHAPE);
    expect(stripIsApplied(src, X_REGISTRY_ANCHOR, X_LOCAL)).toBe(false);
  });

  // A12
  test("helpers refuse a localName that is not a bare identifier", () => {
    expect(() => extractStripRegex(X_REGISTRY_SHAPE, "x.rationale_strip", "x.tf")).toThrow(/identifier/);
    expect(() => stripIsApplied(X_REGISTRY_SHAPE, X_REGISTRY_ANCHOR, "x-rationale_strip")).toThrow(
      /identifier/,
    );
  });
});

// -----------------------------------------------------------------------------------------------
// Flip-token split (ADR-282 addendum 2026-10-30, #9927 item 4; CTO R7/R9 of the review round). The
// dedicated Inngest host now bakes TWO Doppler tokens into user_data (the read-only boot token and the
// read/write flip token). The budget script's stubs were length upper bounds but NOT entropy upper
// bounds (a repeated filler run gzips to almost nothing, a real token does not), so ALL FIVE secret
// stubs are hash-derived and the script gained a hard cap-headroom floor of 384 B. These arms keep
// that change from being vacuous. `--cap-only` is the replace job's form: it skips the floor only.
// -----------------------------------------------------------------------------------------------
describe("inngest-userdata-budget.sh: stub entropy and the cap-headroom floor (flip-token split)", () => {
  const BUDGET_SH = join(INFRA, "inngest-userdata-budget.sh");
  const budgetSrc = readFileSync(BUDGET_SH, "utf8");
  const hasTerraform = spawnSync("terraform", ["version"], { encoding: "utf8" }).status === 0;
  const FLOOR = 384;
  const runBudget = (args: string[], floorSeam: string | undefined) =>
    spawnSync("bash", [BUDGET_SH, ...args], {
      encoding: "utf8",
      env: { ...process.env, ...(floorSeam === undefined ? {} : { INNGEST_BUDGET_FLOOR_BYTES: floorSeam }) },
    });
  const lastJson = (stdout: string) => JSON.parse(stdout.trim().split("\n").pop() as string);

  // The stub declaration, as the script writes it: join(".", ["dp", "st", "prd", substr(..., 0, N)])
  const stubTotal = (varName: string): number => {
    const m = new RegExp(
      varName + String.raw`\s*=\s*join\("\.",\s*\["dp",\s*"st",\s*"prd",\s*substr\([^\n]*,\s*0,\s*(\d+)\)\]\)`,
    ).exec(budgetSrc);
    if (!m) throw new Error(`budget script has no hash-derived stub for ${varName}`);
    return "dp.st.prd.".length + Number(m[1]);
  };

  test("all five secret stubs are hash-derived (high-entropy), not repeated filler", () => {
    expect(stubTotal("doppler_token")).toBeGreaterThan(0);
    expect(stubTotal("doppler_flip_token")).toBeGreaterThan(0);
    // The three formerly-repeated stubs: each assignment line must derive from base64sha512 and no
    // repeated-filler run may survive anywhere in the script.
    for (const v of ["zot_pull_token", "betterstack_logs_token", "sentry_dsn"]) {
      const line = budgetSrc.split("\n").find((l) => new RegExp("^\\s*" + v + "\\s*=").test(l));
      expect(line).toBeDefined();
      expect(line).toContain("base64sha512(");
    }
    const tokenLines = budgetSrc.split("\n").filter((l) => new RegExp("^\\s*" + "dop" + "pler(_flip)?_token\\s*=").test(l));
    expect(tokenLines.length).toBe(2);
    expect(budgetSrc).not.toContain("STUBSTUB");
  });

  test("the five stub labels are DISTINCT (two secrets hashed from one label are byte-identical and gzip dedups the second)", () => {
    const code = budgetSrc.split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
    const labels = [...code.matchAll(/base64sha512\("([^"]+)"\)/g)].map((m) => m[1]);
    expect(labels.length).toBe(5);
    expect(new Set(labels).size).toBe(5);
    // the boot and flip token stubs in particular
    const label = (v: string) =>
      /base64sha512\("([^"]+)"\)/.exec(budgetSrc.split("\n").find((l) => new RegExp("^\\s*" + v + "\\s*=").test(l)) ?? "")?.[1];
    expect(label("doppler_token")).toBeDefined();
    expect(label("doppler_flip_token")).toBeDefined();
    expect(label("doppler_flip_token")).not.toBe(label("doppler_token"));
  });

  test("the stub lines keep their exact widths (zot 40, Better Stack 64, DSN key 32)", () => {
    const w = (v: string) => {
      const line = budgetSrc.split("\n").find((l) => new RegExp("^\\s*" + v + "\\s*=").test(l)) ?? "";
      return /,\s*0,\s*(\d+)\)/.exec(line)?.[1];
    };
    expect(w("zot_pull_token")).toBe("40");
    expect(w("betterstack_logs_token")).toBe("64");
    expect(w("sentry_dsn")).toBe("32");
  });

  test("INNGEST_SECRET_LENGTHS equals the script's stub total; the SHARED table stays 48 (the model cannot drift)", () => {
    expect(INNGEST_SECRET_LENGTHS.doppler_token).toBe(stubTotal("doppler_token"));
    expect(INNGEST_SECRET_LENGTHS.doppler_flip_token).toBe(stubTotal("doppler_flip_token"));
    expect(INNGEST_SECRET_LENGTHS.doppler_flip_token).toBe(INNGEST_SECRET_LENGTHS.doppler_token);
    // web / registry / git-data models keep the original shared value.
    expect(SECRET_LENGTHS.doppler_token).toBe(48);
  });

  test("INNGEST_GZIP_BUDGET is the TypeScript length model's budget, unchanged and NOT the script's number", () => {
    expect(INNGEST_GZIP_BUDGET).toBe(32_300);
  });

  test("the floor is ONE literal: FLOOR_MIN=384 defaults it, clamps the seam up, and the comparison is -lt", () => {
    // Comment-stripped: a comment that quotes one of these lines must not satisfy its pin.
    const code = budgetSrc.split("\n").filter((l) => !/^\s*#/.test(l)).join("\n");
    expect(code).toMatch(/^FLOOR_MIN=384$/m);
    expect(code).toContain('floor_bytes="${INNGEST_BUDGET_FLOOR_BYTES:-$FLOOR_MIN}"');
    expect(code).toContain('[ "$floor_bytes" -lt "$FLOOR_MIN" ] && floor_bytes="$FLOOR_MIN"');
    // seam hardening: digits only, 10+ characters fall back to the default, leading zeros stripped via 10#
    expect(code).toContain("''|*[!0-9]*|??????????*) floor_bytes=\"$FLOOR_MIN\" ;; esac");
    expect(code).toContain('floor_bytes=$(( 10#$floor_bytes ))');
    expect(code).toContain('if [ "$CAP_ONLY" -eq 0 ] && [ "$headroom" -lt "$floor_bytes" ]; then');
    // No second numeric floor literal anywhere in code (comments excluded).
    expect(code.match(/\b(384|512)\b/g)?.length ?? 0).toBe(1);
  });

  test.skipIf(!hasTerraform)(
    "the floor is live: a floor above the real headroom exits EXACTLY 1 with the floor message",
    () => {
      const r = runBudget([], "40000");
      // rc 2 (unmeasurable) is also non-zero and would let this row pass for the wrong reason.
      expect(r.status).toBe(1);
      expect(r.stderr).toContain("HEADROOM FLOOR");
      expect(r.stderr).not.toContain("OVER CAP");
    },
    120_000,
  );

  test.skipIf(!hasTerraform)(
    "must-PASS: at the default floor the real render exits 0 with at least 384 B of cap headroom",
    () => {
      const r = runBudget(["--json"], "");
      expect(r.status).toBe(0);
      const j = lastJson(r.stdout);
      expect(j.floor).toBe(FLOOR);
      expect(j.headroom).toBeGreaterThanOrEqual(FLOOR);
      // Bounded, not pinned (it drifts): a payload that collapsed to near nothing is the fail-open
      // direction a ceiling-only gate cannot see.
      expect(j.headroom).toBeLessThan(4_000);
      expect(j.stored_bytes).toBeLessThanOrEqual(HETZNER_CAP - FLOOR);
    },
    120_000,
  );

  test.skipIf(!hasTerraform)(
    "the seam can only RAISE the floor: 0, a lower number, and garbage all leave the effective floor at 384",
    () => {
      // 0384 and 08 carry leading zeros (the JSON floor must still be a valid integer: lastJson parses it);
      // the two long values must NEVER skip the floor (a 19+ digit value used to make `[` error and exit 0).
      for (const seam of ["0", "100", "abc", "-5", "0384", "08", "99999999999999999999", "9223372036854775808"]) {
        const r = runBudget(["--json"], seam);
        expect(r.status).toBe(0);
        expect(lastJson(r.stdout).floor).toBe(FLOOR);
      }
      // Raise to the measured headroom. A literal above it fails when the payload
      // grows while the 384 floor still holds. -lt means a floor equal to headroom exits 0.
      const measured = runBudget(["--json"], "");
      expect(measured.status).toBe(0);
      const headroom = lastJson(measured.stdout).headroom;
      expect(headroom).toBeGreaterThanOrEqual(FLOOR);
      const raised = runBudget(["--json"], String(headroom));
      expect(raised.status).toBe(0);
      expect(lastJson(raised.stdout).floor).toBe(headroom);
    },
    600_000,
  );

  test.skipIf(!hasTerraform)(
    "--cap-only skips ONLY the floor: exit 0 under a floor that would otherwise exit 1, floor still reported",
    () => {
      const r = runBudget(["--cap-only", "--json"], "40000");
      expect(r.status).toBe(0);
      expect(r.stderr).not.toContain("HEADROOM FLOOR");
      const j = lastJson(r.stdout);
      expect(j.headroom).toBeGreaterThan(0);
      expect(j.cap_only).toBe(1);
    },
    120_000,
  );

  // `--cap-only` exists to keep the over-cap (exit 1) and unmeasurable (exit 2) exits on the replace job,
  // so each is proven LIVE on an infra COPY (every file symlinked, one replaced). The script resolves its
  // inputs from its own directory, so no seam is needed. Mutating `[ "$CAP_ONLY" -eq 0 ] &&` in front of the
  // matching check turns the matching row red (proved in a sandbox in the PR record).
  const infraCopy = (replace: Record<string, string>) => {
    const dir = mkdtempSync(join(tmpdir(), "inngest-budget-copy-"));
    for (const f of readdirSync(INFRA)) {
      if (statSync(join(INFRA, f)).isFile()) symlinkSync(join(INFRA, f), join(dir, f));
    }
    for (const [name, text] of Object.entries(replace)) {
      rmSync(join(dir, name), { force: true });
      writeFileSync(join(dir, name), text);
    }
    return dir;
  };
  const runCopy = (dir: string, args: string[]) =>
    spawnSync("bash", [join(dir, "inngest-userdata-budget.sh"), ...args], { encoding: "utf8", env: process.env });

  test.skipIf(!hasTerraform)(
    "--cap-only keeps the OVER-CAP exit: a script copy with the cap lowered below the real size exits EXACTLY 1 with OVER CAP",
    () => {
      expect(budgetSrc).toMatch(/^cap=32768$/m);
      const lowered = budgetSrc.replace(/^cap=32768$/m, "cap=30000");
      expect(lowered).not.toBe(budgetSrc); // the mutation landed
      const dir = infraCopy({ "inngest-userdata-budget.sh": lowered });
      try {
        for (const args of [["--cap-only", "--json"], ["--json"]]) {
          const r = runCopy(dir, args);
          expect(r.status).toBe(1);
          expect(r.stderr).toContain("OVER CAP");
        }
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
    },
    240_000,
  );

  test.skipIf(!hasTerraform)(
    "--cap-only keeps the UNMEASURABLE exits (2): a tiny template trips the plausibility floor; a lost lifecycle.precondition trips the chain check",
    () => {
      const tiny = "#cloud-config\nruncmd:\n  - echo hi\n";
      const d1 = infraCopy({ "cloud-init-inngest.yml": tiny });
      const hostTf = readFileSync(join(INFRA, "inngest-host.tf"), "utf8");
      const noPrecond = hostTf.replace(
        /condition(\s*)=(\s*)length\(local\.inngest_user_data_b64gz\)/,
        "condition$1=$2true || length(local.inngest_user_data_b64gz)",
      );
      expect(noPrecond).not.toBe(hostTf); // the mutation landed
      const d2 = infraCopy({ "inngest-host.tf": noPrecond });
      try {
        const r1 = runCopy(d1, ["--cap-only", "--json"]);
        expect(r1.status).toBe(2);
        expect(r1.stderr).toContain("implausibly small");
        const r2 = runCopy(d2, ["--cap-only", "--json"]);
        expect(r2.status).toBe(2);
        expect(r2.stderr).toContain("lifecycle.precondition");
      } finally {
        rmSync(d1, { recursive: true, force: true });
        rmSync(d2, { recursive: true, force: true });
      }
    },
    240_000,
  );
});

// -----------------------------------------------------------------------------------------------
// Guard 1 (#13777, Epic #13780 Wave 3.1, ADR-343): All six Ubuntu 26.04 Hetzner cattle
// cloud-init templates (bastion-cloud-init.yml, cloud-init-git-data.yml,
// cloud-init-grok-dogfood.yml, cloud-init-inngest.yml, cloud-init-registry.yml, cloud-init.yml)
// must explicitly pin NIST FIPS 203 mlkem768x25519-sha256 first,
// sntrup761x25519-sha512@openssh.com second, and classical elliptic-curve fallback
// (curve25519-sha256) at the tail in /etc/ssh/sshd_config.d/01-hardening.conf for Terraform
// 1.10.5 Go crypto/ssh compatibility.
// -----------------------------------------------------------------------------------------------
describe("01-hardening.conf ML-KEM-first hybrid-PQ KexAlgorithms contract (#13777)", () => {
  const CANONICAL_SERVER_KEX =
    "mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521";
  const REQUIRED_PRIMARY_PQ = "mlkem768x25519-sha256";
  const REQUIRED_SECONDARY_PQ = "sntrup761x25519-sha512@openssh.com";
  const IN_SCOPE_TEMPLATES = readdirSync(INFRA)
    .filter((f) => f.includes("cloud-init") && f.endsWith(".yml"))
    .sort();

  interface HardeningKexExtract {
    foundEntry: boolean;
    entryCount: number;
    shadowingDropIns: string[];
    contentLines: string[];
    kexLines: string[];
  }

  // Deterministic YAML list-item extractor over cloud-init write_files: entries (never tripped by
  // Terraform %{ if ... } directives that break raw YAML parsers, handles arbitrary key order
  // within each list item including `content:` before `path:`, skips block-scalar bodies of
  // non-hardening entries so embedded `path:` lines never false-match, counts duplicate
  // `/etc/ssh/sshd_config.d/01-hardening.conf` entries, and flags any drop-in sorting before it).
  function extractHardeningKex(templateText: string): HardeningKexExtract {
    const lines = templateText.replace(/\r\n/g, "\n").split("\n");
    let inWriteFiles = false;
    let itemDashIndent = -1;
    let inItem = false;
    let itemPath: string | null = null;
    let itemContentLines: string[] = [];
    let collectingContent = false;
    let contentKeyIndent = -1;
    let blockIndent = -1;
    let foundEntry = false;
    let entryCount = 0;
    const shadowingDropIns: string[] = [];
    const contentLines: string[] = [];

    const flushItem = () => {
      if (!inItem) return;
      if (itemPath) {
        const m = /^\/etc\/ssh\/sshd_config\.d\/([^\s'"]+\.conf)$/.exec(itemPath);
        if (m) {
          const dropInBase = m[1];
          if (dropInBase === "01-hardening.conf") {
            entryCount++;
            foundEntry = true;
            contentLines.push(...itemContentLines);
          } else if (dropInBase < "01-hardening.conf") {
            // OpenSSH parses Include /etc/ssh/sshd_config.d/*.conf in C/ASCII lexicographic order
            // with first-match-wins: any *.conf sorting before "01-hardening.conf" shadows it.
            shadowingDropIns.push(itemPath);
          }
        }
      }
      inItem = false;
      itemPath = null;
      itemContentLines = [];
    };

    for (const line of lines) {
      if (!inWriteFiles) {
        if (/^write_files:\s*(?:#.*)?$/.test(line)) {
          inWriteFiles = true;
        }
        continue;
      }

      if (collectingContent) {
        if (line.trim() === "") {
          itemContentLines.push("");
          continue;
        }
        // Column-0 Terraform template directives (`%{ if ... ~}` / `%{ endif ~}`) can appear inside
        // block scalars (e.g. bastion-cloud-init.yml) and must not terminate block-scalar collection.
        if (/^[ \t]*%\{[^}]*\}[ \t]*$/.test(line)) {
          continue;
        }
        const indent = line.length - line.trimStart().length;
        if (indent <= contentKeyIndent) {
          collectingContent = false;
          blockIndent = -1;
          // Fall through so a subsequent key, `- ` item, or top-level section is parsed normally.
        } else {
          if (blockIndent === -1) blockIndent = indent;
          itemContentLines.push(line.slice(Math.min(blockIndent, indent)));
          continue;
        }
      }

      // Top-level key ends write_files:
      if (/^[A-Za-z0-9_]+:/.test(line)) {
        break;
      }

      const trimmed = line.trim();
      if (trimmed === "" || trimmed.startsWith("#")) {
        continue;
      }

      const dashMatch = /^(\s*)-(?:\s+(.*)|[ \t]*)$/.exec(line);
      if (dashMatch && (itemDashIndent === -1 || dashMatch[1].length <= itemDashIndent)) {
        flushItem();
        inItem = true;
        itemDashIndent = dashMatch[1].length;
      }

      if (!inItem) continue;

      const pathMatch =
        /^(\s*)(?:-\s+)?path:\s*['"]?([^\s'"#]+)['"]?\s*(?:#.*)?$/.exec(line);
      if (pathMatch) {
        itemPath = pathMatch[2];
        continue;
      }

      const contentMatch = /^(\s*)(?:-\s+)?content:\s*[|>][-+]?\s*(?:#.*)?$/.exec(line);
      if (contentMatch) {
        // Column of the `content:` key itself (e.g. 4 for both `  - content: |` and `    content: |`),
        // so sibling keys at the same column (`    path:`) terminate the block scalar cleanly.
        contentKeyIndent = line.indexOf("content:");
        blockIndent = -1;
        collectingContent = true;
      }
    }
    flushItem();

    const kexLines = contentLines.filter((l) =>
      /^[ \t]*KexAlgorithms(?:[ \t]*=[ \t]*|[ \t]+)\S/i.test(l),
    );
    return { foundEntry, entryCount, shadowingDropIns, contentLines, kexLines };
  }

  function checkHardeningKexContract(
    templates: ReadonlyArray<{ name: string; content: string }>,
  ): { ok: boolean; errors: string[] } {
    const errors: string[] = [];
    if (templates.length !== 6) {
      errors.push(`expected exactly 6 in-scope templates, got ${templates.length}`);
      return { ok: false, errors };
    }
    for (const t of templates) {
      const ex = extractHardeningKex(t.content);
      if (ex.shadowingDropIns.length > 0) {
        errors.push(
          `${t.name}: shadowing sshd drop-in(s) ahead of 01-hardening.conf: ${ex.shadowingDropIns.join(", ")}`,
        );
      }
      if (!ex.foundEntry || ex.entryCount === 0) {
        errors.push(`${t.name}: missing /etc/ssh/sshd_config.d/01-hardening.conf write_files entry`);
        continue;
      }
      if (ex.entryCount !== 1) {
        errors.push(
          `${t.name}: expected exactly 1 /etc/ssh/sshd_config.d/01-hardening.conf write_files entry, found ${ex.entryCount}`,
        );
        continue;
      }
      if (ex.kexLines.length !== 1) {
        errors.push(`${t.name}: expected exactly 1 KexAlgorithms directive, found ${ex.kexLines.length}`);
        continue;
      }
      const m = /^[ \t]*KexAlgorithms(?:[ \t]*=[ \t]*|[ \t]+)(.+)$/i.exec(ex.kexLines[0]);
      const rawVal = m ? m[1].trim() : "";
      if (!rawVal || /\s/.test(rawVal)) {
        errors.push(`${t.name}: invalid KexAlgorithms value [${rawVal}]`);
        continue;
      }
      const tokens = rawVal.split(",");
      if (tokens.some((tok) => tok.length === 0)) {
        errors.push(`${t.name}: empty token in KexAlgorithms [${rawVal}]`);
        continue;
      }
      if (tokens[0] !== REQUIRED_PRIMARY_PQ) {
        errors.push(`${t.name}: first KexAlgorithms token [${tokens[0] ?? "missing"}] must be ${REQUIRED_PRIMARY_PQ}`);
      }
      if (tokens[1] !== REQUIRED_SECONDARY_PQ) {
        errors.push(`${t.name}: second KexAlgorithms token [${tokens[1] ?? "missing"}] must be ${REQUIRED_SECONDARY_PQ}`);
      }
      const classicalIdx = tokens.indexOf("curve25519-sha256");
      if (classicalIdx < 2) {
        errors.push(`${t.name}: classical curve25519-sha256 fallback must appear after hybrid-PQ prefix`);
      }
    }
    return { ok: errors.length === 0, errors };
  }

  const realTemplates = IN_SCOPE_TEMPLATES.map((name) => ({
    name,
    content: readFileSync(join(INFRA, name), "utf8"),
  }));

  test("all six dynamically discovered server templates pin exact canonical ML-KEM-first KexAlgorithms", () => {
    expect(IN_SCOPE_TEMPLATES).toEqual([
      "bastion-cloud-init.yml",
      "cloud-init-git-data.yml",
      "cloud-init-grok-dogfood.yml",
      "cloud-init-inngest.yml",
      "cloud-init-registry.yml",
      "cloud-init.yml",
    ]);
    const res = checkHardeningKexContract(realTemplates);
    expect(res.errors).toEqual([]);
    expect(res.ok).toBe(true);
    for (const t of realTemplates) {
      const ex = extractHardeningKex(t.content);
      expect(ex.entryCount).toBe(1);
      expect(ex.shadowingDropIns).toEqual([]);
      expect(ex.kexLines).toEqual([`KexAlgorithms ${CANONICAL_SERVER_KEX}`]);
    }
  });

  test("mutation 1 (second-member check): removing or reordering KexAlgorithms in cloud-init-inngest.yml or cloud-init.yml fails while bastion stays compliant", () => {
    const inngestIdx = realTemplates.findIndex((t) => t.name === "cloud-init-inngest.yml");
    const webIdx = realTemplates.findIndex((t) => t.name === "cloud-init.yml");
    expect(inngestIdx).toBeGreaterThanOrEqual(0);
    expect(webIdx).toBeGreaterThanOrEqual(0);
    const removed = realTemplates.map((t) =>
      t.name === "cloud-init-inngest.yml"
        ? { ...t, content: t.content.replace(/^[ \t]*KexAlgorithms[ \t]+.*$/m, "") }
        : t,
    );
    expect(removed[inngestIdx]?.content).not.toBe(realTemplates[inngestIdx]?.content);
    expect(checkHardeningKexContract(removed).ok).toBe(false);

    const classicalFirst = realTemplates.map((t) =>
      t.name === "cloud-init.yml"
        ? {
            ...t,
            content: t.content.replace(
              /^([ \t]*KexAlgorithms[ \t]+).*$/m,
              "$1curve25519-sha256,mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com",
            ),
          }
        : t,
    );
    expect(classicalFirst[webIdx]?.content).not.toBe(realTemplates[webIdx]?.content);
    expect(checkHardeningKexContract(classicalFirst).ok).toBe(false);
  });

  test("mutation 2 (Wave-1 regression): sntrup761x25519-sha512@openssh.com ahead of mlkem768x25519-sha256 in cloud-init-git-data.yml fails", () => {
    const mutated = realTemplates.map((t) =>
      t.name === "cloud-init-git-data.yml"
        ? {
            ...t,
            content: t.content.replace(
              /^([ \t]*KexAlgorithms[ \t]+).*$/m,
              "$1sntrup761x25519-sha512@openssh.com,mlkem768x25519-sha256,curve25519-sha256",
            ),
          }
        : t,
    );
    const res = checkHardeningKexContract(mutated);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("first KexAlgorithms token");
  });

  test("mutation 3: stripping classical curve25519-sha256 fallback from cloud-init.yml fails", () => {
    const mutated = realTemplates.map((t) =>
      t.name === "cloud-init.yml"
        ? {
            ...t,
            content: t.content.replace(
              /^([ \t]*KexAlgorithms[ \t]+).*$/m,
              "$1mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,ecdh-sha2-nistp256",
            ),
          }
        : t,
    );
    const res = checkHardeningKexContract(mutated);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("curve25519-sha256");
  });

  test("mutation 4 (dispatch vacuity): empty template array fails with 0 checked", () => {
    const res = checkHardeningKexContract([]);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("got 0");
  });

  test("mutation 5 (harness anchor): comment-only # KexAlgorithms line fails anchored extraction", () => {
    const commentOnly = [
      "write_files:",
      "  - path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    content: |",
      "      PasswordAuthentication no",
      "      # KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256",
      "    owner: root:root",
    ].join("\n");
    const ex = extractHardeningKex(commentOnly);
    expect(ex.foundEntry).toBe(true);
    expect(ex.kexLines).toEqual([]);
    // Prove an unanchored regex would have falsely matched the same content lines.
    expect(ex.contentLines.some((l) => /KexAlgorithms[ \t]+\S/.test(l))).toBe(true);
    const res = checkHardeningKexContract([
      ...realTemplates.slice(0, 5),
      { name: "comment-only.yml", content: commentOnly },
    ]);
    expect(res.ok).toBe(false);
  });

  test("mutation 6 (non-canonical must-PASS): valid Ubuntu 26.04 ML-KEM-first + sntrup761 + EC subset passes across key orders and embedded non-hardening content", () => {
    const nonCanonical = [
      "write_files:",
      "  - path: /etc/motd",
      "    content: |",
      "%{ if true ~}",
      "      path: /etc/ssh/sshd_config.d/00-fake.conf",
      "%{ endif ~}",
      "  -",
      "    path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    content: |",
      "      PasswordAuthentication no",
      "      KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,ecdh-sha2-nistp256",
      "    owner: root:root",
    ].join("\n");
    const ownerFirst = [
      "write_files:",
      "  - owner: root:root",
      "    path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    content: |",
      "      KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,ecdh-sha2-nistp256",
    ].join("\n");
    const contentFirst = [
      "write_files:",
      "  - content: |",
      "      KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256,ecdh-sha2-nistp256",
      "    path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    owner: root:root",
    ].join("\n");
    const res = checkHardeningKexContract([
      { name: "t1.yml", content: nonCanonical },
      { name: "t2.yml", content: ownerFirst },
      { name: "t3.yml", content: contentFirst },
      { name: "t4.yml", content: nonCanonical },
      { name: "t5.yml", content: nonCanonical },
      { name: "t6.yml", content: nonCanonical },
    ]);
    expect(res.errors).toEqual([]);
    expect(res.ok).toBe(true);
  });

  test("mutation 7: omitting secondary sntrup761x25519-sha512@openssh.com token fails", () => {
    const missingSecond = realTemplates.map((t) =>
      t.name === "bastion-cloud-init.yml"
        ? {
            ...t,
            content: t.content.replace(
              /^([ \t]*KexAlgorithms[ \t]+).*$/m,
              "$1mlkem768x25519-sha256,curve25519-sha256",
            ),
          }
        : t,
    );
    const res = checkHardeningKexContract(missingSecond);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("sntrup761x25519-sha512@openssh.com");
  });

  test("mutation 8 (case/equals shadowing): prepended lowercase kexalgorithms=curve25519-sha256 fails", () => {
    const webIdx = realTemplates.findIndex((t) => t.name === "cloud-init.yml");
    expect(webIdx).toBeGreaterThanOrEqual(0);
    const shadowed = realTemplates.map((t) =>
      t.name === "cloud-init.yml"
        ? {
            ...t,
            content: t.content.replace(
              /^([ \t]*)(KexAlgorithms[ \t]+.*)$/m,
              "$1kexalgorithms=curve25519-sha256\n$1$2",
            ),
          }
        : t,
    );
    expect(shadowed[webIdx]?.content).not.toBe(realTemplates[webIdx]?.content);
    const res = checkHardeningKexContract(shadowed);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("found 2");
  });

  test("mutation 9 (duplicate write_files entry, including reordered YAML keys): second 01-hardening.conf entry fails", () => {
    const dupEntry = [
      "write_files:",
      "  - path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    content: |",
      `      KexAlgorithms ${CANONICAL_SERVER_KEX}`,
      "    owner: root:root",
      "  - owner: root:root",
      "    path: /etc/ssh/sshd_config.d/01-hardening.conf",
      "    content: |",
      "      KexAlgorithms curve25519-sha256",
    ].join("\n");
    const res = checkHardeningKexContract([
      ...realTemplates.slice(0, 5),
      { name: "dup.yml", content: dupEntry },
    ]);
    expect(res.ok).toBe(false);
    expect(res.errors.join("\n")).toContain("found 2");
  });

  test("mutation 10 (lexicographic shadowing): 00-kex.conf and 01-a.conf drop-ins ahead of 01-hardening.conf fail", () => {
    for (const badPath of [
      "/etc/ssh/sshd_config.d/00-kex.conf",
      "/etc/ssh/sshd_config.d/01-a.conf",
    ]) {
      const withShadow = [
        "write_files:",
        "  - owner: root:root",
        `    path: ${badPath}`,
        "    content: |",
        "      KexAlgorithms curve25519-sha256",
        "  - path: /etc/ssh/sshd_config.d/01-hardening.conf",
        "    content: |",
        `      KexAlgorithms ${CANONICAL_SERVER_KEX}`,
        "    owner: root:root",
      ].join("\n");
      const res = checkHardeningKexContract([
        ...realTemplates.slice(0, 5),
        { name: "shadow.yml", content: withShadow },
      ]);
      expect(res.ok).toBe(false);
      expect(res.errors.join("\n")).toContain(badPath);
    }
  });
});

describe("registry host Ubuntu 26.04 image and sshd reload contract (#13777)", () => {
  // window-assembly: sliceTopLevelYamlSection — slices a single top-level cloud-init YAML key (`packages:`, `write_files:`, `runcmd:`) up to the next column-0 key across the full rendered template.
  function sliceTopLevelYamlSection(templateText: string, key: string): string[] | null {
    const lines = templateText.replace(/\r\n/g, "\n").split("\n");
    const prefix = `${key}:`;
    const startIdx = lines.findIndex((l) => {
      if (!l.startsWith(prefix)) return false;
      const rest = l.slice(prefix.length).trim();
      return rest === "" || rest.startsWith("#");
    });
    if (startIdx === -1) return null;
    const out: string[] = [];
    for (let i = startIdx + 1; i < lines.length; i++) {
      if (/^[A-Za-z0-9_]+:/.test(lines[i])) break;
      out.push(lines[i]);
    }
    return out;
  }

  // window-assembly: extractWriteFileUnitSection — slices the exact INI `[Section]` block of the named `write_files:` systemd unit entry, bounded by item dash indentation and `[NextSection]` headers.
  function extractWriteFileUnitSection(
    templateText: string,
    targetPath: string,
    sectionName: string,
  ): string[] | null {
    const writeLines = sliceTopLevelYamlSection(templateText, "write_files");
    if (!writeLines) return null;
    const startIdx = writeLines.findIndex((l) => {
      const m = /^[ \t]*-[ \t]+path:[ \t]*['"]?([^\s'"#]+)['"]?\s*(?:#.*)?$/.exec(l);
      return m?.[1] === targetPath;
    });
    if (startIdx === -1) return null;
    let contentIdx = -1;
    for (let i = startIdx + 1; i < writeLines.length; i++) {
      if (/^[ \t]*-[ \t]+/.test(writeLines[i])) break;
      if (/^[ \t]+content:\s*\|/.test(writeLines[i])) {
        contentIdx = i;
        break;
      }
    }
    if (contentIdx === -1) return null;
    const contentKeyIndent = writeLines[contentIdx].indexOf("content:");
    const unitBody: string[] = [];
    for (let i = contentIdx + 1; i < writeLines.length; i++) {
      const line = writeLines[i];
      if (line.trim() === "") {
        unitBody.push("");
        continue;
      }
      const indent = line.length - line.trimStart().length;
      if (indent <= contentKeyIndent) break;
      unitBody.push(line.trim());
    }
    const secStart = unitBody.indexOf(`[${sectionName}]`);
    if (secStart === -1) return null;
    const secLines: string[] = [];
    for (let i = secStart + 1; i < unitBody.length; i++) {
      if (/^\[.+\]$/.test(unitBody[i])) break;
      secLines.push(unitBody[i]);
    }
    return secLines;
  }

  function checkRegistrySshReload(templateText: string): { ok: boolean; errors: string[] } {
    const errors: string[] = [];
    const runcmdLines = sliceTopLevelYamlSection(templateText, "runcmd");
    if (!runcmdLines) {
      return { ok: false, errors: ["missing runcmd: section"] };
    }
    const codeLines = runcmdLines.filter((l) => !/^[ \t]*#/.test(l));
    const hasHardenedReload = codeLines.some((l) =>
      /^[ \t]*-[ \t]+mkdir -p \/run\/sshd && \/usr\/sbin\/sshd -t && systemctl restart ssh\s*$/.test(l),
    );
    const hasLegacySshdRestart = codeLines.some((l) =>
      /\bsystemctl[ \t]+restart[ \t]+sshd\b/.test(l),
    );
    if (!hasHardenedReload) {
      errors.push("missing hardened sshd reload (`mkdir -p /run/sshd && /usr/sbin/sshd -t && systemctl restart ssh`) in runcmd");
    }
    if (hasLegacySshdRestart) {
      errors.push("found legacy `systemctl restart sshd` in runcmd (Ubuntu unit is ssh.service)");
    }
    return { ok: errors.length === 0, errors };
  }

  function checkRegistryCronAndMountOrdering(templateText: string): { ok: boolean; errors: string[] } {
    const errors: string[] = [];
    const pkgLines = sliceTopLevelYamlSection(templateText, "packages");
    if (!pkgLines || !pkgLines.some((l) => /^[ \t]*-[ \t]+cron(?:[ \t]+#.*)?$/.test(l))) {
      errors.push("missing `- cron` entry inside packages: block");
    }
    const unitLines = extractWriteFileUnitSection(
      templateText,
      "/etc/systemd/system/registry-luks-open.service",
      "Unit",
    );
    if (
      !unitLines ||
      !unitLines.some((l) => /^Before=(?:[^#\n]*[ \t])?var-lib-zot\.mount(?=[ \t]*(?:#|$))/.test(l))
    ) {
      errors.push("missing token-bounded `Before=...var-lib-zot.mount` inside registry-luks-open.service [Unit]");
    }
    return { ok: errors.length === 0, errors };
  }

  test("zot-registry.tf pins hcloud_server.registry image to ubuntu-26.04 (#13777)", () => {
    const r = spawnSync(
      "python3",
      [
        join(INFRA, "lib", "hcl-server-image.py"),
        "--resource",
        "registry",
        "--file",
        join(INFRA, "zot-registry.tf"),
        "--check-dir",
        INFRA,
      ],
      { encoding: "utf8" },
    );
    expect(r.error).toBeUndefined();
    expect({ status: r.status, stderr: r.stderr.trim() }).toEqual({ status: 0, stderr: "" });
    expect(r.stdout.trim()).toBe("ubuntu-26.04");
  });

  test("cloud-init-registry.yml validates sshd config and restarts ssh.service (not sshd.service)", () => {
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    const res = checkRegistrySshReload(src);
    expect(res.errors).toEqual([]);
    expect(res.ok).toBe(true);

    // Mutant 1: reverting to `systemctl restart sshd` trips legacy-restart error.
    const reverted = src.replace(
      "mkdir -p /run/sshd && /usr/sbin/sshd -t && systemctl restart ssh",
      "systemctl restart sshd",
    );
    expect(reverted).not.toBe(src);
    const mutRes1 = checkRegistrySshReload(reverted);
    expect(mutRes1.ok).toBe(false);
    expect(mutRes1.errors.join("\n")).toContain("systemctl restart sshd");

    // Mutant 2: dropping `sshd -t` (bare `systemctl restart ssh`) independently trips missing hardened reload.
    const bareSsh = src.replace(
      "mkdir -p /run/sshd && /usr/sbin/sshd -t && systemctl restart ssh",
      "systemctl restart ssh",
    );
    expect(bareSsh).not.toBe(src);
    const mutRes2 = checkRegistrySshReload(bareSsh);
    expect(mutRes2.ok).toBe(false);
    expect(mutRes2.errors.join("\n")).toContain("missing hardened sshd reload");
  });

  test("cloud-init-registry.yml pins cron in packages: and orders registry-luks-open.service [Unit] before var-lib-zot.mount", () => {
    const src = readFileSync(join(INFRA, "cloud-init-registry.yml"), "utf8");
    const res = checkRegistryCronAndMountOrdering(src);
    expect(res.errors).toEqual([]);
    expect(res.ok).toBe(true);

    // Mutant 1: removing `- cron` from packages: while placing an uncommented `- cron` in runcmd: must fail.
    const noCronPkg = src.replace(/^[ \t]*-[ \t]+cron(?:[ \t]+#.*)?$/m, "") + "\n  - cron\n";
    expect(noCronPkg).not.toBe(src);
    expect(checkRegistryCronAndMountOrdering(noCronPkg).ok).toBe(false);

    // Mutant 2: commenting out or suffix-mangling var-lib-zot.mount must fail.
    for (const badLine of [
      "Before=docker.service # var-lib-zot.mount",
      "Before=var-lib-zot.mount.bak",
      "Before=not-var-lib-zot.mount",
    ]) {
      const mutated = src.replace("Before=var-lib-zot.mount", badLine);
      expect(mutated).not.toBe(src);
      expect(checkRegistryCronAndMountOrdering(mutated).ok).toBe(false);
    }

    // Mutant 3: moving Before=var-lib-zot.mount into registry-luks-open.service's own [Service] section must fail.
    const misplacedUnitDirective = src.replace(
      "      Before=var-lib-zot.mount\n\n      [Service]\n",
      "\n      [Service]\n      Before=var-lib-zot.mount\n",
    );
    expect(misplacedUnitDirective).not.toBe(src);
    expect(checkRegistryCronAndMountOrdering(misplacedUnitDirective).ok).toBe(false);
  });
});
