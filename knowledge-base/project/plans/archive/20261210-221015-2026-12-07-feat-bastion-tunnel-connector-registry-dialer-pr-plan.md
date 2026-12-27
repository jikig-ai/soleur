---
title: "Connector and registry PR: the bastion becomes a second cloudflared connector for deploy., ssh. and registry."
date: 2026-12-07
slug: feat-bastion-tunnel-connector-registry-dialer-pr
branch: feat-12867-connector-registry-pr
issue: 12867
---

# Connector and registry PR: the bastion becomes a second tunnel connector

## Overview

This is the last dialer PR of step 3 of the web-1 retirement (#12867, epic #9421, ADR-327). It moves the
`tunnel_connector` role from a single web host to a set of one or two holders, and adds the bastion as the
second holder of the one Cloudflare tunnel that serves `deploy.`, `ssh.` and `registry.`. A web host keeps
a live connector before and during any replace.

By ADR-327's order this PR comes after the jump PR, which is planned and built by another session
(draft #13671; its plan splits the jump PR into J-log, J-a, J-b and J-c). This plan builds on J-a's
role map. Implementation is gated on that role map reaching `main`. This session writes the plan only.

## Research Insights

### Premise Validation (Phase 0.6, read 2026-12-07)

- #12867, #9421, #12008, #13489, #13504, #12871 are open. #13113 is closed and #13154 is merged, so template PR A
  and the heartbeat chain are done. #13116 (host-key rotation route), #13117 (lost-state recovery) and #12880 (git-data
  SSH allowlist) are open and owned elsewhere.
- PR B is merged, and its replace ran today (run 47843776211, server 179411088, READY 14:51:41Z, sshd trail and
  heartbeat green; recorded at #12867 issuecomment-7486110320).
- Collision pre-check: draft PR #13671 (branch `feat-feat-12867-jump-pr`) names #12867. It is the jump PR's J-log, owned
  by another session. The owner assigned the jump PR to that session (2026-12-07). This plan does not plan or edit it;
  it reads that plan's role-map ruling (F1: one holder value plus one name-to-address map that includes `bastion`; J-a shipped the holder as
  `local.jump_holder`, a local, by the CTO's 2026-12-08 D2 ruling).
- **Stale premise in ADR-327's 2026-12-07 amendment.** The Connector PR bullet asks for "each connection's `origin_ip`
  matched to one `tunnel_connector_holders` holder's public IPv4". Cloudflare returns `origin_ip` null on both live
  entries (`scripts/tunnel-connector-census.sh`, comment above `describe_connectors`, verified live). The check is
  not assertable as written and is re-ruled below.
- ADR-327's "seven weekdays" condition is not met yet: no Tuesday execution in the window (base-check comment
  #12867 issuecomment-7485584232). The earliest merge of a jump or connector PR is after executions on 2026-12-08.

### Property List (Phase 0.6b)

1. Both `deploy.`, `ssh.` and `registry.` keep answering while either connector host is replaced (a live second
   connector before and during any replace).
2. Requests that Cloudflare routes to the bastion's connector reach the same origins as those routed to the web
   host's connector.
3. The bastion's connector can reach those three origins and nothing else on the private network.
4. The tunnel token on the bastion is recorded in the encryption-posture ledger with its exposure.
5. An operator can tell, without SSH, which live connector belongs to which holder and whether the count matches the
   committed holders.
6. The bastion never becomes the only connector in this PR family (ADR-327 "Sole path").
7. Recorded architecture (ADR-114, ADR-327, C4) matches the connector set after the change.

### Cut List (Phase 0.6b)

- A second Cloudflare tunnel for the bastion → buys property 1 → already bought by one tunnel with many connectors
  (ADR-114); cut.
- Traffic steering to one connector for the check → buys property 2 → no mechanism exists in one tunnel; replaced by
  an on-host origin probe before registration (ruling F6).

### Relevant files (base `7e4e97d854`)

- Web host connector: token rendered into user_data (`apps/web-platform/infra/server.tf`, `tunnel_token =`), gate
  `web_tunnel_connector = each.value.tunnel_connector`; `cloud-init.yml` installs a pinned cloudflared `.deb` from
  github.com releases with a sha256 check, then `cloudflared service install <token>` (root), then
  `soleur-wait-ready service cloudflared cloudflared_ready`.
- `tunnel.tf` ingress: `deploy.` → `http://<web-1 private ip>:9000` (literal `var.web_hosts["web-1"]`), `ssh.` →
  `ssh://<jump host>:22`, `registry.` → `tcp://${local.registry_endpoint}` (10.0.1.30:5000, `zot-registry.tf`),
  then a 404 catch-all. Rules are origin-relative (ADR-114 I2).
- Bastion: `bastion.tf` `bastion_ssh_source_ip = one([... if h.tunnel_connector])` and a one-holder precondition; no
  `tunnel_token` input; `hcloud_firewall.bastion` has zero rules; `bastion-cloud-init.yml` nft output chain is
  `policy drop`, DNS to 185.12.64.1/.2:53 is allowed, the sshd input row admits one source; `bastion-egress.sh`
  allowlists names for tcp/443 only, resolved to public IPv4 sets every 5 minutes; `lib/bastion-lint.py` requires
  every output accept to be qualified by destination or uid. The bastion ignores only `ssh_keys` changes, so any
  user_data input change is a bastion replace, and the bastion is outside the per-merge `-target` set.
- Single-holder consumers that must change: `variables.tf` (`tunnel_connector` field, web-2 literal, `== 1`
  validation); `lib/bastion-lint.py` (`derived_jump`, single-source rule); `bastion-jump-inputs.lock`;
  `bastion.test.sh` (JUMP rows, exact `one(...)` line); `tests/bastion-jump-locals.tftest.hcl`
  (`reject_two_connectors`); `lb-weight-gate.test.sh`; `web-hosts-generic.test.sh`;
  `cloud-init-inngest-bootstrap.test.sh`; `kernel-currency.test.sh`; `web-ghcr-deny.test.sh`; `nic-wait-gate.test.sh`.
- Census: `scripts/tunnel-connector-census.sh` returns `multi_connector` for two live connectors, and
  `.github/workflows/scheduled-inngest-health.yml` pages on it; `infra/scripts/verify-tunnel-ingress-origin.sh` has a
  census path that treats `ok|multi_connector` as connected.
- Registry: zot runs on its own `hcloud_server.registry` at 10.0.1.30:5000 (plain HTTP, private net). Web hosts pull
  over the private net; CI reaches it through `cloudflared access tcp --hostname registry.` in
  `.github/actions/cf-tunnel-registry-bridge/action.yml`.
- Cloudflared egress: no existing allow rows for tcp/udp 7844 anywhere. Cloudflare documents outbound TCP and UDP
  7844 to `region1.v2.argotunnel.com` (198.41.192.0/24) and `region2.v2.argotunnel.com` (198.41.200.0/24), and a
  QUIC TXT lookup of `cfd-features.argotunnel.com` (fetched 2026-12-07,
  <https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/configure-tunnels/tunnel-with-firewall/>).
- user_data: the bastion stored 25,648 B on 2026-12-05 against the 32,768 B cap; the early-warning
  `BASTION_GZIP_BUDGET = 26_100` (`plugins/soleur/test/cloud-init-user-data-size.test.ts`) leaves about 450 B, and
  J-log adds more.
- Stale docs: ADR-114 "web-2 still runs no connector" (2026-09-29 amendment) and its standing census enforcement
  ("whenever the live connector count leaves 1"); ADR-327 Decision "through the bastion's connector"; `model.c4`
  says "ONE connector" in one element and "two live in prod" in another.

### Institutional learnings applied

- `security-issues/2026-10-27-cloudflared-emudhra-connector-migration-not-in-place-patch.md`: moving a connector is a
  flip of a create-time gate plus a version floor, never an in-place host edit.
- `2026-07-03-cloud-init-32kb-cap-bake-and-extract-not-compress.md` and
  `best-practices/2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`: measure the stored
  render; move bodies out of user_data rather than compress.
- `test-failures/2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md`:
  list every file rendered into the bastion's user_data as a replace carrier.
- `2026-11-08-a-merge-that-edits-registry-cloud-init-auto-replaces-the-registry-host-and-the-plan-checked-only-the-apply-workflow.md`:
  enumerate every workflow whose `on.push.paths` matches the edited files before claiming a merge changes nothing live.
- `security-issues/2026-06-14-nft-injection-via-unvalidated-config-reject-whole-file.md`: validate every resolved
  egress entry and reject the whole set on one bad line.
- `bug-fixes/2026-06-29-egress-residual-is-intended-drop-identify-anycast-by-exact-ip-not-default-cert.md`: admit
  Cloudflare tunnel endpoints by exact resolved address, never whole Cloudflare ranges. F3 records a dissent for the
  two tunnel-only /24s on 7844.
- `security-issues/2026-09-30-isolating-a-secret-onto-a-host-is-bounded-by-every-channel-that-can-change-the-host.md`:
  the token on the bastion is only as isolated as every channel that can change the bastion.
- `best-practices/2026-07-17-pure-fail-closed-on-in-place-rebootstrap-downs-live-service.md`: verify a boot gate on
  every path that runs it, not only on a fresh host.
- `2026-11-17-a-split-pr-cannot-ship-a-boot-armed-heartbeat-before-its-replace-route.md`: a boot-armed signal lands
  with its replace route.

### Corrections from the CTO's checks

- The 26,100 B bracket is a model bracket and the model reads 24,604 B, so about 1.5 KB of model headroom remains.
  Stored bytes are 26,132 B with B against the 32,768 B cap (6,636 B left).
- The two argotunnel names resolve to ten addresses each, inside 198.41.192.0/24 and 198.41.200.0/24. The cloudflared
  release URL on github.com redirects (302) to `release-assets.githubusercontent.com`, a shared CDN host.
- cloudflared generates a new connector id on every process start, readable locally from `/diag/tunnel` on its
  metrics port.

## Rulings this plan follows

All Ruled by CTO agent, 2026-12-07, in this session. The plan-review panel (seven reviewers) found 14 defects; the CTO
re-ruled them the same day (R1 to R14), and the text below is the re-ruled form.

- **F1 Split: two PRs, C-a and C-b.**
  - **C-a (no-op):** `variable "tunnel_connector_holders"`, the census model, the replace guard and the connector
    code, rendered off.
  - **C-b (flip):** `tunnel_connector_holders = ["web-2", "bastion"]`. Nothing changes live until a bastion replace
    boots the connector.
  - **Reversal:** a revert PR of C-b plus a bastion replace, prepared only when needed. ADR-327 names the connector PR's
    fallback as "the non-bastion connector", so no drain PR is pre-staged (R7).
  - **Render rule:** every new connector line sits between column-0 lines `%{ if bastion_tunnel_connector ~}` and
    `%{ endif ~}`, and no existing script's bytes change. A standing test proves the connector-off render equals the
    template with those blocks stripped. C-a's PR body carries a one-time base-versus-head diff of the off render, which
    is empty. C-a then qualifies for ADR-327's "No re-read" exemption and needs no replace (R4).
  - **Prose blocks (Ruled by CTO agent, 2026-12-10).** The only other template edit is prose blocks: whole runs of
    comment lines outside the connector blocks, never line 1 and never on a line beside a raw-script slot, each between
    column-0 `%{ if !bastion_tunnel_connector ~}` and `%{ endif ~}`. The off render keeps them and the on render drops
    them. The standing test strips the connector blocks and deletes only the prose directive lines. The off-render diff
    against main stays empty. A follow-up after C-b's after-read moves the prose into a sidecar doc (an off-render-only
    change, no replace).
- **F2 Token location.** The bastion uses the same tunnel token, rendered into its user_data the way the web hosts
  get it; there is no second tunnel (ADR-114).
  - On the host it lives in a root-owned file, mode 0640, group `cloudflared`, written with `defer: true` because
    `write_files` runs before users exist. A systemd `EnvironmentFile=` passes it as `TUNNEL_TOKEN`.
  - It never appears on a command line, where `ps` could read it. A test asserts it never reaches `_emit` or a stage
    detail.
  - The ledger row `bastion.baked_credentials_on_host` gains the token.
- **F3 cloudflared identity and rows (R1).** A repo-owned unit `soleur-cloudflared.service` replaces `cloudflared
  service install`. It runs `User=cloudflared` with `--no-autoupdate`, `--grace-period 30s`, `TimeoutStopSec=45`,
  `Restart=on-failure`, `RestartSec=10`, `StartLimitIntervalSec=0`, and no update timer. Restarts back off
  (`RestartSteps=`, `RestartMaxDelaySec=`), so a connector that cannot register does not retry every 10 s for ever
  (#13894 review, ruling D).
  - The output rows are static lines in the baseline `bastion-nftables.conf`, inside the connector block, so every
    5-minute egress swap carries them: `meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport
    7844 accept`, the same for udp, and the origin rows (F10, F15). There is no resolver, no set and no refresh.
  - Dissent, against `2026-06-29-egress-residual-...`: that learning forbids whole Cloudflare ranges on shared anycast
    tcp/443. These two /24s serve only tunnels, on 7844, and every row binds to one uid.
  - `bastion-lint.py`'s private-destination refusal admits exactly the uid-`cloudflared` rows listed in
    `bastion-connector-origins.lock`, as a set.
- **F4 Install source (R1, R8).** A runcmd item between `kernel_settle` and `egress_load` fetches the pinned `.deb`,
  checks its sha256 and installs it as root, as the web hosts do. Outbound traffic is unfiltered before `egress_load`,
  and `apt_update` already uses that window. There is no download set and no download user.
  - The bastion carries its own `.deb` literal pair. `cloudflared-pin-staleness.test.sh` gains a parity row: the
    `cloud-init.yml` pair equals the bastion template pair equals the provenance sidecar's `.deb` row.
  - The bump procedure in `cloudflared.provenance.md` names the bastion replace: while the bastion is a holder, a bump
    reaches it only through one. Until then the census's version check flags a bastion connector below the floor.
- **F5 Identity attribution (re-rules the 2026-12-07 amendment's `origin_ip` clause).**
  - The bastion reads its connector id from `/diag/tunnel` and sends Sentry stage `tunnel_connector
    connector_id=<id>`, from an `ExecStartPost=` hook on every start and from a daily timer (R6).
  - The web host's connector is identified by elimination.
  - Phase 0 checks, read-only, that the pinned tag's `/diag/tunnel` field is the same id the connections API returns
    as `.id` (R9). The after-read row "bastion id live" is the real proof.
    > **Superseded 2026-12-10 (F5 client_id ruling, #12867):** the field Phase 0 compares is `conns[].client_id`, the
    > field the census and the F8 guard match on.
- **F6 Isolation, stated as a decomposition (R2).** One tunnel has no traffic steering, so the check has three parts:
  1. Before the unit is enabled, the boot probes each origin under the `cloudflared` uid. A failure sends warning
     `tunnel_connector_<stage>` and leaves `soleur-cloudflared` stopped and disabled. It never makes the boot
     not-ready, so the bastion's readiness does not depend on the registry or web-1.
  2. The after-read sees the bastion's sent id live.
  3. CI dials of `deploy.`, `ssh.` and `registry.` pass, 10 runs each, with both connectors live (R10).

  A static test asserts that every holder × origin pair is admitted.
- **F7 Census model (R3, R14).** Expected = the committed holders count, read from a lock line
  `tunnel_connector_holders <n>` that a tftest row holds equal to `length(var.tunnel_connector_holders)`.
  - `classify_connector_census <code> <body> [expected=1]` keeps its two-field output.
  - ok iff live == expected; `multi_connector` iff live > expected; new `under_expected` iff 0 < live < expected,
    which pages; `zero_connectors` is unchanged.
  - Between C-b's merge and its activation, `under_expected` opens one deduplicated issue, closed by the activation.
  - The census makes no Sentry or Hetzner read. `verify-tunnel-ingress-origin.sh` passes no expected value, and
    `under_expected` joins its `ok|multi_connector` arm.
  - Residual: the census counts only, so a stray connector plus a dead bastion connector reads `ok`. The after-read
    and F8 match by id.
- **F8 Replace guard (R6).** It lives in the existing `tests/scripts/lib/bastion-host-replace-gate.sh`, so every route
  that replaces the bastion inherits it, and the web-host replace job of `apply-web-platform-infra.yml` calls it too.
  - It reads the census plus the bastion's latest sent id (48 h lookback, current server only), with the
    `SENTRY_ACTIONS_RO_TOKEN` both routes already hold.
  - **Id source (#13894 review, ruling A, plumbing b).** The id is sent to an infra-only Sentry project,
    `bastion-identity`, never to the web-platform project. `apps/web-platform/infra/sentry/connector-identity.tf`
    creates the project and its key, applied by `apply-sentry-infra.yml`, and outputs the DSN as `sensitive`. The main root reads
    it through a `terraform_remote_state` counted on `"bastion"` being a holder; it is never `nonsensitive()`-ed and is
    used only inside the connector block. A precondition on `hcloud_server.bastion` refuses an absent DSN, the
    web-platform DSN, or a DSN on another host. The connector's warnings still go to the web-platform DSN.
  - **Event time and staleness.** The guard judges the live connector's `run_at` against the send's event time: a
    bastion target whose sent id is not live passes only when the live connector started before that send; otherwise
    IDENTITY STALE refuses. A full events page reads as unread and refuses.
  - **Inert only at lock 1.** The guard is inert only while the holders lock reads 1 and no bastion id is known.
  - **Every saved-plan apply (ruling E).** `bastion_connector_guard_plan <saved-plan>` runs on the code line directly
    before each `ci_key_rotation_bound` of every saved-plan apply in the web-platform root: the per-merge applies, the
    web-host and bastion replaces, bastion create, `cf-lb-overlay.yml` and `apply-deploy-pipeline-fix.yml`. It runs
    `terraform show -json` on the exact plan applied, reads nothing when no bastion or web server is deleted, reads the
    census once otherwise, and judges each deleted host. A plan deleting two or more holder candidates while any
    connector is live refuses (MULTIPLE HOLDER DELETES). This is stricter than the ruling, which asked only that each
    host be judged. `[ack-destroy]` does not bypass it. The C2 sweep in `test-jump-holder-gate.sh` refuses an apply
    without the guard.
  - **Not covered, filed.** An operator-local apply (#13914) and the bastion-boot-verify poweroff (#13915).
  - It is active only when the bastion's id is known or 2 or more connectors are live.
  - It refuses only when the target's connector is the sole live connector. Zero live connectors passes. A census or
    Sentry read failure refuses. Recovery (`expected_bastion_server_id=none`) is exempt.
  - Residual: an unknown id counts the bastion as having no connector, which fails open only on a double fault. After
    ruling A's identity project and the staleness refusal, it narrows to a bastion connector live and silent for 48 h.
- **F9 Drain (R2).** No watchdog. A shared-origin failure hits both connectors, so stopping one helps nobody, and after
  F3 the bastion's rows never change after boot. The drain is a revert of C-b plus a bastion replace.
- **F10 `deploy.` origin.** C-a moves the three origins into named locals in `tunnel.tf` with the tunnel config
  unchanged, and the plan shows the before and after. Per-web-host `deploy-<key>.` hostnames (ADR-327 Decision) are out
  of scope. The rows derive from the locals, except `ssh.`, which is the web-1 drain target (F15).
  - A precondition on `cloudflare_zero_trust_tunnel_cloudflared_config.web` refuses a `deploy.` or `registry.` origin
    that moves while `"bastion"` is a holder (#13894 review, ruling H). It sits on the tunnel config only: a bastion-side
    twin reads `local.tunnel_origin_deploy`, which fails once web-1 leaves `var.web_hosts`.
- **F11 Sole path (R5).** Holders are exactly one `var.web_hosts` key plus an optional `"bastion"`.
  `bastion_ssh_source_ip` becomes `one([for k in holders : k if k != "bastion"])`'s address and stays a single address.
- **F12 user_data budget.** Re-base the model bracket on the corrected numbers. The stored-bytes cap precondition
  stays the gate. The connector-on render fits the cap because the prose blocks drop out of it (measured 33,848 B
  stored before them, 1,080 B over). `bastion.test.sh`'s BUDGET section gains a FAIL row: connector-on stored bytes
  <= 32,768. J-b is bound by the smaller off-render headroom (about 1,350 B).
- **F13 ADR form.** A new ADR-327 addendum, "2026-12-07 (#12867 connector PR)", adopting until C-b's activation
  replace passes its after-read. It carries only the amendments that change ADR text:
  - the identity clause (F5);
  - the after-read placement: the Connector PR bullet's two-connector read moves from "at its merge" to the after-read
    that follows C-b's activation replace;
  - the B addendum's key `from=` gaining 10.0.1.70 while the bastion is a holder (F16);
  - ADR-327 Decision "through the bastion's connector" becoming "through the tunnel's connectors".

  ADR-114's I1, its "web-2 still runs no connector" line and its census enforcement line are amended too. `model.c4`'s
  "ONE connector" and "two live in prod" are reconciled.
- **F14 Order versus the jump PR.** C-a waits for J-a on `main`, since it needs the gate library and the map.
  - C-b's activation replace cannot run while the bastion holds the jump, because DR-1 refuses it. If J-b is live, J-c
    merges first.
  - The activation sequence ends at the after-read. Moving the jump back belongs to the jump plan, with its own
    stacked drain PR (RC3).
  - The earlier boot-gate dissent is withdrawn: after F6, the jump no longer depends on the connector.
- **F15 The `ssh.` origin across jump moves (R12).** The cloudflared output row for `ssh.` admits only web-1's private
  address on tcp/22, and only while `web-1` is a key in `var.web_hosts`.
  - When the bastion holds the jump, `ssh.` reaches 10.0.1.70:22 through loopback, already accepted by `iif "lo"
    accept` and `oif "lo" accept` ahead of every other row. The PR names this loopback path.
  - `local.bastion_connector_origins` names no jump holder: its `ssh.` row is `local.jump_role_private_ips["web-1"]`
    on tcp/22, present only while `web-1` is a `var.web_hosts` key, and never reads `local.jump_holder` or
    `local.jump_holder_private_ip`. A jump move therefore never changes the bastion's rows and never needs a bastion
    replace. The holder is a local with no override channel (J-a, D2 ruling), so the proof is: `bastion.test.sh`
    refuses a `bastion_connector_origins` assignment that names `jump_holder`; rows in
    `tests/bastion-jump-locals.tftest.hcl` assert the origins equal `bastion-connector-origins.lock` for the committed
    holder; and `bastion-origins-holder-swap.test.sh` copies the module to a sandbox, rewrites the one committed
    `jump_holder` line to `bastion` and to `web-2` (each read back through `jump_holder_committed`), and runs
    `terraform test` there with the fixture rows under `tests/fixtures/holder-swap/`.
  - The holder rule is a `precondition` on both `cloudflare_zero_trust_tunnel_cloudflared_config.web` (what a jump move
    applies) and `hcloud_server.bastion` (what the activation replace applies). The origins precondition (F10) is on the
    tunnel config only:
    `!contains(var.tunnel_connector_holders, "bastion") || contains(["web-1", "bastion"], local.jump_holder)`.
    It is not a variable validation: on Terraform 1.10.5 a validation does not fire under a `-target` that does not
    reach the variable, and both routes are targeted plans. No validation references another object, so
    `required_version` stays `>= 1.7`. (Ruled by CTO agent, 2026-12-09.)
  - Step 7 (#12871) must move both the `deploy.` origin and the jump drain target off web-1 before it removes web-1.
    A comment on #12871 records this.
- **F16 sshd source.** Loopback dials carry 10.0.1.70 as their source. Key `from=` gains 10.0.1.70 inside the
  connector block; without it every dial through the bastion's connector fails authentication. The nft input row is
  unchanged. The rehearsal shows a loopback self-dial passing `from=`.
- **F17 Graceful stop (R13).** C-a adds `shutdown_before_deletion = true` to `hcloud_server.bastion`. With the unit's
  30 s grace, in-flight streams on the bastion's connector end within 30 s on a replace, and new requests go to web-2's
  connector. Not verified: that a destroy honours the prior state's value, and how long Hetzner waits for the ACPI
  shutdown. The first drain replace shows both.
  > **Superseded 2026-12-10 (#13894 review, ruling G):** `shutdown_before_deletion` moves to C-b's plan. C-a does not
  > set it; the destroy-honours-prior-state question is C-b's to verify.

## Review-input lines (#12867 comment 7314752658)

Every line is TAKEN, REFUSED or N/A by name. All rulings: Ruled by CTO agent, 2026-12-07.

| Label | Line (short) | PR | Disposition | Ruling |
| --- | --- | --- | --- | --- |
| RUN-NOTE | a run can start between a planned move's merge and its apply | C-b | TAKE-adapted | Adding a connector drops nothing. A bastion replace while it holds a connector stops cloudflared with a 30 s grace (F17); new requests go to web-2's connector. The drain replace waits out in-flight `registry.` and `deploy.` runs (Row O). |
| DRAIN-1 | a move back to the bastion needs ready boot-verify and `up`; the replace arm refuses while the bastion holds the jump | — | N/A | The jump PR owns it. F8 is the connector analog, and F14 handles DR-1. |
| A-1..A-3 | template PR A obligations | — | N/A | Done (#13157, #13154 merged, #13113 closed). |
| BB-1 | `main`'s deploy and latest push-apply green, SSH stage included | C-a, C-b | TAKE | Read at each merge. |
| BB-2, BB-3 | the #13154 chain; AC13 | — | N/A | Done. |
| BB-4 | #13154 → #13116 → #13117; `paused=false status=up` re-read at each dialer merge | C-a, C-b | TAKE-adapted | The monitor is read at each merge. #13116's route inherits F8 through the gate library. |
| BB-5 | #12880 allowlist derived from web hosts plus the bastion | — | N/A | cloudflared on the bastion does not dial git-data. |
| BB-6 | the re-read with the four reopen conditions | C-b | TAKE | The 2026-12-07 amendment's conditions are re-read at C-b's merge (`## Measurement`). |
| B-src | B: inbound tcp/22 only from the connector's private address | — | N/A | F11 keeps one web-host holder, so the input row is unchanged. Only key `from=` gains 10.0.1.70 (F16). |
| B-other | B's other invariants (sshd vs ruleset, unprivileged account, host-key proof, lint narrowing) | — | N/A | Merged and live. The F3 lint narrowing follows B's pattern. |
| AB-1 | root egress Cloudflare-wide is an assumption that permits no wider row | C-a | TAKE | No root row is widened. The 7844 and origin rows bind to uid `cloudflared` (F3). The install runs before the egress filter loads, as `apt_update` does (F4). |
| AB-2 | measure user_data against 32,768 B and state the headroom in the PR body | C-a, C-b | TAKE | F12: stored bytes with the connector rendered on, measured in C-a's rehearsal. |
| EP | ledger store row and connector edges; the plan rules where the tunnel token lives | C-a, C-b | TAKE | F2. The ledger row and C4 edges land in C-b, the PR that makes the text true. |
| J-1..J-7 | jump PR lines | — | N/A | The other session's plan. |
| J-8 | `verify-tunnel-ingress-origin.sh` | C-a | TAKE-adapted | `under_expected` joins its `ok|multi_connector` arm, with no new reads (F7). Its `ssh.` expectation is J-a's. |
| CR-1 | a live second connector on a web host before and during any replace | C-a | TAKE | F8, F17. |
| CR-2 | amend ADR-114 I1 and "web-2 still runs no connector", ADR-327 "through the bastion's connector", and the connector census | C-a, C-b | TAKE | F13, F7. |
| CR-3 | every connector host reaches all three origins; on the bastion, the connector's output rows open only those | C-a | TAKE | F3, F6, F15. |
| UF-a..d | the jump flip's user-facing check | C-b | TAKE-adapted | C-b's after-read is UF-a plus the F6 dials. A failed read means a revert of C-b and a replace. |
| OWN | owner-only acts | all | TAKE, widened | Each merge of C-a and C-b; the activation replace; a J-c merge if needed; any revert and drain replace; any power-off. |
| Row O | merge exclusion against in-flight runs | C-b | TAKE-adapted | It binds the acts that remove a connector (the drain replace, and any bastion replace while it holds a connector), not the merges. |
| Row R | root egress; the push-apply SSH stage | C-a | TAKE / N/A | The AB-1 part is taken; the SSH stage belongs to the jump PR. |
| Rows K, P, Q, S | B; user-facing check; #12880; host key | — | N/A | Owned by B, the jump PR and #12880. |
| Row T | the obligations are a floor | all | TAKE | The rest of row T is N/A. |

## Measurement

C-a takes ADR-327's "No re-read" exemption: its plan leaves `jump_holder`, `tunnel_connector_holders` and every CI SSH
destination unchanged, and its diff changes no byte of the bastion's off render. Guard 1 and the one-time diff prove the
second half.

C-b changes `tunnel_connector_holders`, so it needs the "Jump PR, and connector and registry PR" conditions of the
2026-12-07 amendment, re-read at its merge with the method of #12867 issuecomment-7477175772:

- the base check;
- executions on at least 7 distinct UTC days covering all seven weekdays;
- one archive episode in the window that ended within 4 h (ADR-327 2026-12-07 amendment, Base check: every red logs "with the archive probe failing").

As of 2026-12-07 (issuecomment-7485584232), the window holds 417 concluded executions with 8 gate-red, and no Tuesday.
A revert of C-b is a reversal and needs the base check only.

## Hypotheses

The tunnel and SSH keywords make the network-outage checklist apply. This plan diagnoses no outage, so the checklist's
L3-to-L7 order is applied to the design's failure modes instead:

1. **L3, egress.** The output chain drops cloudflared's 7844 traffic or the origin traffic. The rows are static lines
   in the baseline (F3), tested by the lint (Guard 3) and in the rehearsal, which runs an egress swap and dials again.
2. **L3, DNS.** The QUIC TXT lookup of `cfd-features.argotunnel.com` goes to the already-allowed resolvers
   185.12.64.1/.2:53. If it fails, cloudflared falls back to HTTP/2 over tcp/7844, which the rows admit.
3. **L4, sshd.** `from=` lacks 10.0.1.70, and dials through the bastion's connector fail authentication (F16). The
   rehearsal shows a loopback self-dial passing.
4. **L7, Cloudflare.** The tunnel token is revoked or the tunnel is replaced, and the connector fails to register.
   The web connector fails the same way. Out of scope: ADR-114's census pages on zero connectors.

## Technical Approach

### C-a: the role set and the connector code, rendered off

**Terraform** (`variables.tf`, `server.tf`, `tunnel.tf`, `bastion.tf`, `main.tf`):

- `variable "tunnel_connector_holders"`: `set(string)`, default `["web-2"]`. Its validation is self-contained: every
  element matches `^(bastion|web-[0-9]+)$` and exactly one element is not `"bastion"` (F11). Membership in
  `var.web_hosts` and the F15 holder rule are preconditions on `cloudflare_zero_trust_tunnel_cloudflared_config.web`
  and `hcloud_server.bastion`. `required_version` is unchanged (`>= 1.7`).
- The `tunnel_connector` bool field and its `== 1` validation are removed. In `server.tf`, `web_tunnel_connector`
  becomes `contains(var.tunnel_connector_holders, each.key)`.
- `tunnel.tf`: `local.tunnel_origin_deploy`, `local.tunnel_origin_ssh` (`"ssh://${local.jump_holder_private_ip}:22"`,
  which J-a already renders; C-a only names it) and `local.tunnel_origin_registry` replace the inline expressions.
  `tunnel-origin-relative-ingress.test.sh` pins the rendered config unchanged. The F11 and F15 preconditions sit on
  `cloudflare_zero_trust_tunnel_cloudflared_config.web`.
- `bastion.tf`:
  - `bastion_ssh_source_ip` reads the one non-bastion holder (F11); its rendered value is unchanged.
  - `bastion_tunnel_connector = contains(var.tunnel_connector_holders, "bastion")`.
  - `local.bastion_connector_origins`, the three uid-bound origin rows, holder-free (F10, F15).
  - New template inputs, used only inside the connector blocks: the tunnel token, the origin rows, the `.deb` version
    and sha256, the `from=` addition. `tpl_inputs` and `WANT` in `bastion.test.sh` gain them.
  - The four-script precondition accepts `bastion-connector.sh` as a fifth only when the connector is on.
  - `shutdown_before_deletion = true` (F17).
  - The one-holder precondition becomes the F11 shape plus the F15 holder rule.

**Bastion template** (`bastion-cloud-init.yml`; all new content between column-0 directive lines):

- `users:` gains the `cloudflared` system user.
- write_files: the token file (`defer: true`, root, 0640, group `cloudflared`); `soleur-cloudflared.service` (F3, with
  `ExecStartPost=` the id sender); `bastion-connector.sh` (install, probe and id modes); `bastion-connector-id.timer`
  (daily).
- nft baseline rows (F3): 7844 tcp and udp to the two /24s, and the origin rows, all uid `cloudflared`.
- runcmd:
  1. `cloudflared_install`, between `kernel_settle` and `egress_load`: fetch, sha256 check, `dpkg -i` (F4).
  2. After `egress_load`: `tunnel_origin_probe` (each origin under the `cloudflared` uid); on failure, a warning and
     stop (F6).
  3. `tunnel_connector`: enable and start the unit, which sends the id on start.

  A separate `CONNECTOR_STAGE_ORDER` in `bastion-lint.py` is checked only when the block is rendered.
- sshd: the jump account's key `from=` gains 10.0.1.70 inside the block (F16).

**Template checks** (`bastion.test.sh`, `lib/bastion-lint.py`):

- `no_directive` is narrowed to balanced, unnested column-0 lines `%{ if bastion_tunnel_connector ~}` and
  `%{ endif ~}`, never next to a raw-script slot.
- The lint's private-destination refusal admits exactly the uid-`cloudflared` rows in
  `bastion-connector-origins.lock`, as a set, and requires every 7844 row to bind to uid `cloudflared` and the two
  /24s.

**Locks:** `bastion-connector-origins.lock` (new) records the origins; a tftest row holds it equal to the local for the
committed holder, and `bastion-origins-holder-swap.test.sh` holds it equal with the holder rewritten to `bastion` (F15). `tunnel-connector-holders.lock` (new) records the holders count for the census
(F7).

**Census** (`scripts/tunnel-connector-census.sh`, `.github/workflows/scheduled-inngest-health.yml`,
`apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh`):

- `classify_connector_census <code> <body> [expected=1]`, as F7. Both `read -r` call sites keep two fields.
- The workflow passes the lock's count and pages `under_expected` through the existing route.
- The issue title becomes "census != expected". The `multi_connector`, `zero_connectors` and new `under_expected`
  remediation texts list the holders, tell the reader to compare against the bastion's sent id, and never make a token
  rotation the first step (R11). The below-floor text is fixed too.

**Guard (F8)** in `tests/scripts/lib/bastion-host-replace-gate.sh`, called from `bastion-host-replace.yml` and the
web-host replace job of `apply-web-platform-infra.yml`.

**After-read dials (F6):** `ssh.` through J-a's `jump-dial-probe.yml`; `registry.` through `registry-zot-inventory.yml`;
`deploy.` through `canary-status.yml` (its authenticated, read-only `/hooks/deploy-status` GET through the tunnel),
dispatched one at a time on main. A `deploy.` run passes only if it concludes `success` and its log has a line beginning
`sandbox_canary={`; a 200 without that field counts as a failure. `jump-dial-probe.yml` gains no input (Ruled by CTO
agent, 2026-12-10: a `target=deploy` input would need the deploy-channel credentials, a second job and new baseline
rows, all duplicating `canary-status.yml`).

**Rehearsal** (`bastion-runcmd-rehearsal.test.sh`, row `C1` in wave 3; Ruled by CTO agent, 2026-12-10): the stored
connector-on render on the minimal image, with `github.com` pointed at an unroutable address so the release fetch
fails, a shell stub at `/usr/bin/cloudflared` (a labelled divergence), and no origin reachable. It asserts:

- the stages in order: the `tunnel_connector_install` warning, `egress_load` passed, the `tunnel_origin_probe` warning,
  `fresh_boot_ready` exactly once;
- `soleur-cloudflared.service` inactive and not enabled;
- after an egress swap, the uid-`cloudflared` 7844 and origin rows still present;
- the token file `root:cloudflared` 0640 and readable as the `cloudflared` uid (`defer: true`);
- the stub token in no Sentry stub body, no Logs stub body and no journal line;
- a loopback ssh as `soleur-jump` to 10.0.1.70:22 accepted from 10.0.1.70 (`from=`).

Not proven in rehearsal (stubs would test only a stub): a real cloudflared start, the id sender on a real start, the
`/diag` id. These are proven by C-b's after-read (census `ok 2` with the bastion's sent id) and by
`bastion-connector.test.sh`'s fake-command rows.

### C-b: the flip

One line: `tunnel_connector_holders = ["web-2", "bastion"]`, plus the holders lock line. The PR also carries:

- the ADR-327 addendum's status;
- the ledger rows (`bastion.baked_credentials_on_host` gains the tunnel token; a new in-transit row for bastion
  cloudflared → Cloudflare edge);
- the C4 edges;
- the model-bracket re-base (F12).

Merging changes nothing live; the bastion picks up the connector only at its activation replace. From the merge until
the activation, the census reads `under_expected 1` and keeps one deduplicated issue open.

### Activation sequence (after C-b merges)

Each act is the owner's typed go.

0. J-b2 has run (CTO ruling R10, coordinator session "Web-1 retirement step 3"): C-b's activation never runs before it.
   The `bastion-identity` Sentry project and key exist (`apply-sentry-infra.yml` on `main` after C-a), so the main
   root's remote-state read returns a DSN; without one, the `hcloud_server.bastion` precondition refuses the plan.
1. If J-b is live (the bastion holds the jump), merge J-c and confirm the live tunnel config names web-1 for `ssh.`.
2. Run a `plan_only` bastion replace from `main`, then the real one.
3. Boot-verify READY, and stages `tunnel_origin_probe` and `tunnel_connector` passed. A connector warning here means a
   revert of C-b and a replace.
4. The after-read:
   - census `ok 2`, with the bastion's sent id among the live ids;
   - `paused=false status=up`;
   - the F6 dials, 10 runs each (`deploy.` by the pass rule of the After-read paragraph).

   A failure means a revert of C-b and a replace. Moving the jump back is the jump plan's step (F14).

## Implementation Phases

### Phase 0 (read-only, before C-a)

- Read J-a on `main`: the gate library's function names, the map, DR-1, `jump-dial-probe.yml`. Adjust this plan's names.
  Done 2026-12-09 against `5071817a34`: holder `local.jump_holder` (a local, D2), map `local.jump_role_private_ips`,
  address `local.jump_holder_private_ip`, gate library `tests/scripts/lib/jump-holder-gate.sh` (`jump_holder_verdict`,
  `ci_key_rotation_gate`, `ci_key_rotation_bound`), DR-1 `bastion_replace_jump_refusal` in
  `tests/scripts/lib/bastion-host-replace-gate.sh`, `jump-dial-probe.yml` with no inputs. F15 re-ruled for the local.
- Read the pinned cloudflared tag's source for the `/diag/tunnel` id field and the connections API docs for `.id`
  (F5).
- Confirm `SENTRY_ACTIONS_RO_TOKEN` reaches both replace routes with a known-granted control read.

### C-a (own branch, after J-a reaches `main`)

1. RED tests first:
   - Guard 1 (off render equals the stripped template), the narrowed `no_directive`, the template-input pins;
   - Guard 2 (census model), with the existing two-argument rows unchanged;
   - Guard 3 (rows and lint, the origins lock);
   - Guard 4 (the replace guard);
   - the F11 and F15 rows in `tests/bastion-jump-locals.tftest.hcl`: `reject_two_connectors` becomes
     `reject_two_web_holders`; `reject_bastion_alone`; `reject_bad_element` (validation); `reject_unknown_web_key`
     (expect_failures on both preconditions); `accept_web2_and_bastion`; the origins-lock row for the committed holder;
   - `bastion-origins-holder-swap.test.sh` (RED first): holder `bastion` -> `accept_web2_and_bastion` passes and the
     origins equal the lock; holder `web-2` -> holders `{web-2, bastion}` fails both preconditions, holders `{web-2}`
     passes; a missing terraform binary or a sandbox reader result other than the rewritten value is a FAIL, never a
     skip;
   - the static row in `bastion.test.sh`: the `bastion_connector_origins` assignment names no `jump_holder`;
   - the `.deb` parity row in `cloudflared-pin-staleness.test.sh`;
   - rehearsal row `C1` (RED once against a render with the second `from=` removed);
   - the connector-on BUDGET row (RED at 33,848 B before the prose blocks); `no_directive` admits the prose opener only
     around comment-only runs, with mutants for a non-comment line inside, line 1 inside, nesting, and a directive
     beside a raw slot.
2. GREEN: the Terraform, template, `bastion-connector.sh`, lint, locks, census, workflow text, guard and dial changes.
3. Sweep the single-holder consumers listed in `## Research Insights` to the set shape.
4. `run-registered-suites.sh` in full, run detached, with its exit-code file read. Measure the connector-on stored
   user_data bytes (AB-2) and record them in the PR body, with the one-time off-render diff.
5. Docs: the ADR-327 addendum (adopting); ADR-114 amendments; the `bastion-host.md` connector section (stages,
   after-read, drain); the `web-host-replace.md` guard note; the `cloudflared.provenance.md` bump step; a comment on
   #12871 (F15).
6. Draft PR with `Ref #12867`. Its first body line: "Merging fires apply-web-platform-infra.yml (push-apply; the bastion
   is outside `-target` and its off render is byte-identical), web-platform-release.yml, infra-validation.yml and
   registry-host-replace-dispatch.yml (its render-diff gate reads no input this PR changes). No host changes."

### C-b (after C-a merges)

The one-line flip, the lock line, the ledger rows, the C4 edges, the ADR status line, and the model bracket. Its first
body line names the same four workflows and "No host changes until the activation replace". It merges only under
`## Measurement` and the Operator Holds.

## Files to Edit

C-a unless marked.

- `apps/web-platform/infra/variables.tf`: the holders variable (self-contained validation), the field and validation
  removal, the web-2 literal.
- `apps/web-platform/infra/server.tf`: `web_tunnel_connector` from the set.
- `apps/web-platform/infra/tunnel.tf`: three origin locals; the F11 and F15 preconditions on
  `cloudflare_zero_trust_tunnel_cloudflared_config.web`.
- `apps/web-platform/infra/bastion.tf`: the connector flag, inputs and origins local, the fifth-script precondition,
  `shutdown_before_deletion`, the F11 precondition with the F15 holder rule.
- `apps/web-platform/infra/bastion-cloud-init.yml`: the connector blocks (users, write_files, nft rows, runcmd, `from=`).
- `apps/web-platform/infra/lib/bastion-lint.py`: the origin-lock rule, the 7844 rule, `CONNECTOR_STAGE_ORDER`.
- `apps/web-platform/infra/bastion.test.sh`: `no_directive`, `tpl_inputs`/`WANT`, Guard 1, the connector-on render rows,
  the holder-free origins static row.
- `apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh`: the connector-on fixture.
- `apps/web-platform/infra/tests/bastion-jump-locals.tftest.hcl`: the F11, F15 (committed holder) and holders-lock rows.
- `apps/web-platform/infra/cloudflared-pin-staleness.test.sh`: the `.deb` parity row.
- `apps/web-platform/infra/cloudflared.provenance.md`: the bump step for the bastion.
- `apps/web-platform/infra/lb-weight-gate.test.sh`, `web-hosts-generic.test.sh`,
  `cloud-init-inngest-bootstrap.test.sh`, `kernel-currency.test.sh`, `web-ghcr-deny.test.sh`, `nic-wait-gate.test.sh`:
  the set shape.
- `apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh`: the rendered config is unchanged with the locals.
- `apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh` and
  `apps/web-platform/infra/verify-tunnel-ingress-origin-infradir.test.sh`: the `under_expected` arm.
- `scripts/tunnel-connector-census.sh` and `scripts/tunnel-connector-census.test.sh`: the F7 model.
- `.github/workflows/scheduled-inngest-health.yml`: the expected count, `under_expected` paging, the title and the
  remediation texts.
- `tests/scripts/lib/bastion-host-replace-gate.sh` (and its test): the F8 guard.
- `.github/workflows/bastion-host-replace.yml` and `.github/workflows/apply-web-platform-infra.yml` (web-host replace
  job): the guard call.
- `plugins/soleur/test/cloud-init-user-data-size.test.ts` (C-b): the model bracket.
- `scripts/encryption-posture-ledger.json` (C-b): the token row and the edge row.
- `knowledge-base/engineering/architecture/decisions/ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md`: the
  addendum (C-a), its status (C-b).
- `knowledge-base/engineering/architecture/decisions/ADR-114-one-tunnel-many-connectors-ingress-must-be-origin-relative.md`:
  I1, the stale line, the census line.
- `knowledge-base/engineering/architecture/diagrams/model.c4` (C-b): the connector elements and edges.
- `knowledge-base/engineering/operations/runbooks/bastion-host.md` and `web-host-replace.md`: the connector section and
  the guard.

## Files to Create

- `apps/web-platform/infra/bastion-connector.sh`: install, probe and id modes.
- `apps/web-platform/infra/bastion-connector.test.sh`: unit tests for the modes and token absence.
- `apps/web-platform/infra/bastion-connector-origins.lock`: the derived origins.
- `apps/web-platform/infra/tunnel-connector-holders.lock`: the holders count.
- `apps/web-platform/infra/bastion-origins-holder-swap.test.sh`: the sandboxed holder-swap `terraform test` (F15).
- `apps/web-platform/infra/tests/fixtures/holder-swap/holder-bastion.tftest.hcl` and `holder-web2.tftest.hcl`: copied
  into the sandbox's `tests/` only, so the repo's plain `terraform test` never runs them.

## Open Code-Review Overlap

1 open scope-out touches these files: #2197 (billing `SubscriptionStatus` type, which names `server.tf`).
Disposition: acknowledge. It concerns the billing comments in `server.tf`, not the connector gate this plan edits.

## User-Brand Impact

**If this lands broken, the user experiences:** a share of `deploy.`, `ssh.` and `registry.` requests failing with 502.
These are CI deploys, operator tooling and image pulls for host replaces, not user-facing pages. A broken census model
can page falsely or stay silent on a lost connector. A broken F8 guard can let a replace take down the only live
connector, which delays deploys until the replaced host is back.

**If this leaks, the user's data is exposed via:** the tunnel token on a second host. Anyone holding it can run a
connector that receives a share of `deploy.`, `ssh.` and `registry.` requests, including the CI key's SSH sessions to
the jump and image pushes or pulls. The token is already on web-2; the bastion doubles the hosts that hold it.
A stray connector does not always page: while the bastion's connector is dead, a stray plus web-2's reads `ok 2`,
because the census counts only (the F7 residual). The after-read and the F8 guard match by id; the census does not
(#13894 review, user-impact Finding 4).

- **Brand-survival threshold:** single-user incident.

CPO sign-off: carried from #12867's B and jump PR plans (same threshold, same path). `user-impact-reviewer` runs at
review.

## Observability

```yaml
liveness_signal:
  what: Sentry host event stage=tunnel_connector with connector_id=<id> from soleur-bastion, and census verdict ok <live> against the committed holders count
  cadence: at every cloudflared start and once a day; the census runs on scheduled-inngest-health's schedule
  alert_target: the existing census paging route (under_expected, multi_connector, zero_connectors)
  configured_in: apps/web-platform/infra/bastion-cloud-init.yml, apps/web-platform/infra/bastion-connector.sh, .github/workflows/scheduled-inngest-health.yml
error_reporting:
  destination: Sentry host events (stages cloudflared_install, tunnel_origin_probe, tunnel_connector) and warnings tunnel_connector_<stage>
  fail_loud: a connector stage failure sends a warning and leaves the unit stopped; the census then reads under_expected and pages
failure_modes:
  - mode: an origin unreachable from the bastion at boot
    detection: warning tunnel_connector_tunnel_origin_probe; census under_expected
    alert_route: the census paging route; the replace run's boot events
  - mode: the bastion connector dies after boot
    detection: systemd restarts it every 10 s; if it stays down, census under_expected
    alert_route: the census paging route
  - mode: the web connector lost while the bastion one is live
    detection: census under_expected (live 1, expected 2)
    alert_route: the census paging route
  - mode: a stray connector run with a leaked token
    detection: census multi_connector, or at the after-read an id that is neither the bastion's nor the web host's;
      not while the bastion's connector is dead, when the census reads ok 2 (F7 residual)
    alert_route: the census paging route
logs:
  where: Sentry host events (soleur-bastion) and the census workflow log
  retention: Sentry 90 days; GitHub Actions logs 90 days
discoverability_test:
  command: bash scripts/tunnel-connector-census.test.sh
  expected_output: "PASS"
```

## Infrastructure (IaC)

### Terraform changes

- Files: `variables.tf`, `main.tf`, `server.tf`, `tunnel.tf`, `bastion.tf`.
- No new provider. No new secret: the tunnel token is the existing
  `cloudflare_zero_trust_tunnel_cloudflared.web.tunnel_token`, also rendered into the bastion's user_data when the
  bastion is a holder. The guard uses `SENTRY_ACTIONS_RO_TOKEN`, already held by both replace routes.

### Apply path

(b) replace:

- C-a: the push-apply plan shows no change (web hosts ignore user_data; the tunnel config is unchanged; the bastion
  is outside `-target` and its off render is byte-identical). `shutdown_before_deletion` reaches state at the next
  bastion replace.
- C-b's activation reaches the host only through the bastion-host-replace route: a `plan_only` run, then the real
  run, each on the owner's typed go.
- Downtime: the activation adds a connector and drops nothing. A later replace of a connector holder costs at most a
  30 s grace on in-flight streams (F17).

### Host fan-out

None: the bastion has no `terraform_data` SSH provisioner, and the web hosts' `web_tunnel_connector` is create-time
only.

### Distinctness / drift safeguards

- The bastion's `ignore_changes = [ssh_keys]` means a user_data change is a replace through its route, never the
  per-merge apply.
- The stored-bytes precondition fails the plan before any destroy.
- Guard 1 pins the off render.

### Vendor-tier reality check

- Cloudflare tunnels allow many connectors per tunnel on the current plan (ADR-114; replicas run today).
- Sentry host events add three per boot and one a day.

## Encryption Posture

```yaml
at_rest:
  - store: the tunnel token on the bastion (user_data held by Hetzner, the token file on the host, Terraform state)
    mechanism: plaintext-exception
    evidence: scripts/encryption-posture-ledger.json bastion.baked_credentials_on_host (row amended in C-b); the same token already sits in web-2's user_data and in tfstate (R2 backend, encrypted bucket)
    defends_against: other local users reading it (root-owned 0640 file, group cloudflared, never on a command line)
    does_not_defend: Hetzner-side or project-API readers of user_data; root on the bastion; a tfstate reader
    disclosed_as: ledger row text and the C-b PR body
    live_verification: after activation, bastion-connector.test.sh's token-absence rows and the boot events carry no token; the ledger lint passes
in_transit:
  - connection: bastion cloudflared -> Cloudflare edge (198.41.192.0/24, 198.41.200.0/24, 7844 tcp/udp)
    tls: TLS 1.3 (QUIC or HTTP/2, cloudflared's own)
    cert_verification: on
    does_not_defend: Cloudflare as a party; a token holder running a rogue connector
    disclosed_as: ledger in-transit row (C-b)
  - connection: bastion cloudflared -> origins (deploy. http to web-1:9000, ssh. tcp/22, registry. http to 10.0.1.30:5000)
    tls: none on the private network for deploy. and registry. (as from web-2 today); ssh. is SSH
    cert_verification: off
    does_not_defend: a reader on the Hetzner private network
    disclosed_as: the existing web-2 connector rows, extended to the bastion
exception:
  justification: the token must be readable by the connector process at boot; Cloudflare tunnels have no per-connector credential; deploy. and registry. origins are plain HTTP on the private network today for the web connector too
  tracking_issue: "#12867"
  reevaluate_when: the step that retires web-1 (#12871) or a Cloudflare per-connector credential becomes available
  expires_on: 2027-06-30
```

## Task Design

Detection fires: C-a adds a host timer and changes a scheduled workflow's verdict model.

```yaml
tasks:
  - task: bastion-connector-id
    trigger: systemd timer, daily, and ExecStartPost on every cloudflared start; only when the bastion is a holder
    services: reads /diag/tunnel on 127.0.0.1; sends Sentry stage tunnel_connector connector_id=<id>
    next: the F8 guard and the after-read read the latest id (48 h lookback)
    human_reentry: none needed; a missing id makes the guard count the bastion as having no connector
    dedupe: one event per start and per day
    source_dedupe: not a ticket source
  - task: connector census (existing, scheduled-inngest-health.yml)
    trigger: the workflow's existing schedule
    services: Cloudflare tunnel connections API (read)
    next: existing paging issue route, with the new under_expected verdict
    human_reentry: the existing census issue
    dedupe: the existing issue dedupe of the census step
    source_dedupe: unchanged
```

## Guard Contract

### Guard 1 — the connector-off render is the template without its connector blocks

**Property.** For every holders value without `"bastion"`, the bastion's rendered user_data equals the template with
every `%{ if bastion_tunnel_connector ~}` … `%{ endif ~}` block removed, rendered with the same inputs.

**Assembly.** `render_stored()` in `bastion.test.sh`, the producer the existing size and lint rows already use. A sweep
row asserts exactly one `templatefile(` feeds `hcloud_server.bastion.user_data`.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | move one connector nft row outside the block | the off-render compare |
| 2 | put a connector line in an existing raw script | the off-render compare (the stripped template still carries it) and `no_directive`'s raw-slot rule |
| 3 | nest one block inside another | `no_directive`'s balanced, unnested rule |
| 4 | a directive not at column 0 | `no_directive` |
| 5 | the dispatch: the strip removes zero blocks while the template carries some | the "blocks stripped == blocks present" floor |

**Harness rows.** Must-PASS: the real template with two blocks. The one-time base-versus-head diff lives in C-a's PR
body, not in the suite.

### Guard 2 — the census verdict counts against the committed holders

**Property.** The verdict is `ok` only when live equals the committed holders count. With no expected argument, the
output is today's two fields.

**Assembly.** `classify_connector_census` in `scripts/tunnel-connector-census.sh`. Callers: the census workflow step and
`verify-tunnel-ingress-origin.sh`; a sweep row lists them, and the F8 guard is the third.

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | `ok` when live >= expected | the 3-live/2-expected fixture |
| 2 | ignore the expected argument | the 1-live/2-expected fixture (`under_expected`) |
| 3 | the workflow passes a hard-coded 1 | the lock-to-workflow row |
| 4 | the dispatch: classify prints nothing | the "0 verdicts from N fixtures" check |
| 5 | a first connector with conns, then a second with zero conns | the second is not counted live |

**Harness rows.** The existing rows "ok 1" and "multi_connector 2" pass unchanged. Remove the jq stub: the suite fails.

### Guard 3 — the bastion connector's rows open only the locked origins and the edge

**Property.** Every output accept that admits a private destination is a uid-`cloudflared` row whose set equals
`bastion-connector-origins.lock`, or an existing B jump row. Every 7844 row binds to uid `cloudflared` and the two /24s.

**Assembly.** `lib/bastion-lint.py egress` over the connector-on render, the single parser of the nft block;
`bastion.test.sh` runs it on both renders. A rule form the lint does not parse (`insert rule`, block syntax, named
sets) passes unread today; #13913 makes it refuse (#13894 review, ruling F).

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | drop the uid from an origin row | the uid-binding rule |
| 2 | add 10.0.1.20:22 as an extra origin row | the lock set-equality rule |
| 3 | bind 7844 to root | the 7844 uid rule |
| 4 | widen a /24 to a /16 | the 7844 destination rule |
| 5 | a compliant origin row, then a duplicate with a wider port range | the lock set-equality rule |
| 6 | derive the bastion's `ssh.` origin row from `local.jump_holder` / `local.jump_holder_private_ip` | the static row in `bastion.test.sh` and `bastion-origins-holder-swap.test.sh` with the holder rewritten to `bastion` |

**Harness rows.** Must-PASS: a render with web-1 absent from `var.web_hosts`, where the lock and the rows both drop the
web-1 rows.

### Guard 4 — no replace removes the only live connector

**Property.** No route destroys a host whose connector is the sole live connector, recovery excepted. Zero live
connectors passes; an unreadable census or Sentry read refuses.

**Assembly.** `tests/scripts/lib/bastion-host-replace-gate.sh`: `bastion_connector_guard_live` in the plan step of both
replace routes, and `bastion_connector_guard_plan` on the exact saved plan before every apply in the web-platform root
(#13894 review, ruling E). A plan deleting two or more holder candidates while any connector is live refuses (MULTIPLE
HOLDER DELETES). Sweeps: the route sweep in `test-bastion-host-replace-gate.sh` requires the live call in every job
that replaces `hcloud_server.bastion` or a web host; the C2 sweep in `test-jump-holder-gate.sh` requires the plan guard
on the code line before each `ci_key_rotation_bound`, and refuses an apply without a saved plan, `|| true`,
`continue-on-error` and `if: always()`. Composite actions are scanned; other roots are excluded by an explicit list, and
an unknown root fails. Executed rows run the per-merge job's guard line (no delete: zero reads, no `CF_API_TOKEN`) and
the web-host replace block with a stubbed web-2 delete (exits non-zero before the apply).

**Mutation matrix.**

| # | Mutation | Must go RED |
| --- | --- | --- |
| 1 | treat `census_unavailable` as pass | the unreadable-census fixture |
| 2 | key the guard on the committed holders | the "C-b merged, bastion not yet live, web-2 replace" fixture passes, and the "holders back to one, bastion still live" fixture refuses |
| 3 | refuse at zero live | the zero-live fixture |
| 4 | a new workflow that replaces a web host without the call | the sweep |
| 5 | exempt any `expected_bastion_server_id` value | the recovery-only exemption row |
| 6 | drop the plan guard before one saved-plan apply | the C2 sweep (`C2-real-noguard`) |
| 7 | judge each deleted host alone, with no multiple-delete refusal | the two-delete fixture (`F8-P`) |

**Harness rows.** Must-PASS: today's shape (one live connector, no bastion id), where the guard is inert.

## Architecture Decision (ADR/C4)

### ADR

The ADR-327 addendum "2026-12-07 (#12867 connector PR)" (F13), adopting until C-b's after-read passes. ADR-114's I1 now
reads that connectors are the holders in `tunnel_connector_holders`, every one reaching all three origins. The
2026-09-29 line "web-2 still runs no connector" is marked stale, and the census enforcement line says "whenever the live
count leaves the committed holders count".

### C4 views

Container view, `model.c4`:

- The bastion gains an edge to Cloudflare Tunnel ("connector, 7844").
- Its edges to the three origins are added: the deploy webhook on web-1, the jump target, and the registry.
- The tunnel element's "ONE connector" description is reconciled with "two live in prod".

Checked against all three `.c4` files: no new external actor. `c4-count-parity` is re-run.

### Sequencing

The addendum is written in C-a and takes effect at C-b's after-read.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F1 to F17, the review-input dispositions, and re-rulings R1 to R14 after a seven-reviewer
plan-review panel (this session).

No product, legal, marketing, sales, finance, operations or support implication: no user-facing surface, no new
processing of personal data (the token is an infrastructure credential), no new vendor.

## Operator Holds

ADR-327's Owner-only clause makes each production act below a typed go naming its exact command. A single delegation on
#12867 would cut these to one answer; that loosens the clause and is the owner's decision.

- Hold: C-a merges only after J-a is on `main` and Phase 0 has re-read its names
- Hold: each merge only after main's latest push-apply and web-platform deploy are green with the SSH stage, and `paused=false status=up`
- Hold: Operator-authorizes: the merge of C-a (one typed go naming `gh pr merge <C-a PR> --squash`)
- Hold: C-b's activation runs only after J-b2 (CTO ruling R10)
- Hold: C-b merges only with `## Measurement` holding (base check, seven weekdays, archive episode)
- Hold: Operator-authorizes: the merge of C-b (one typed go naming that exact command)
- Hold: Operator-authorizes: if the bastion holds the jump, the J-c merge before activation (one typed go)
- Hold: Operator-authorizes: the activation `plan_only` bastion replace, then the real one (one typed go each, naming the exact command)
- Hold: Operator-authorizes: if the after-read fails, the revert of C-b and its `plan_only` and real drain replace (one typed go each)
  Gate: no-inflight-run cf-tunnel-registry-bridge callers and deploy dispatches before the drain replace

## Class R Checks

- Unverified: `/diag/tunnel`'s id equals the connections API `.id` on cloudflared 2026.10.4 — read-only source check in
  Phase 0; proven at the after-read.
- Checked by rehearsal row C1 (C-a): a loopback self-dial to 10.0.1.70:22 passes the jump account's `from=` (F16).
- Checked: connector-on stored bytes 33,848 B (RED) before the prose blocks; the after value is in C-a's PR body.
- Checked by rehearsal row C1 (C-a): `write_files` with `defer: true` makes the token file readable by `cloudflared`.
- Unverified: a destroy honours `shutdown_before_deletion` from prior state, and the ACPI wait — the first drain
  replace.
- Unverified: J-a's final function, map and dial-workflow names — Phase 0.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
| --- | --- | --- | --- |
| 1 | "Shall we move forward on the remaining PRs in the meantime?" | this plan (connector and registry PR) | mapped |
| 2 | "we can leave the jump PR to the other session" | Overview, Premise Validation | mapped |
| 3 | the four dialer PRs, "each takes or refuses every line of the #12867 input comment with a CTO ruling" (resume prompt) | `## Review-input lines` | mapped |
| 4 | "CI key target" (resume prompt, fourth dialer PR) | — | descoped — justification: a CI dial change takes the jump PR's conditions and dials through the jump (ADR-327 2026-12-07 amendment); it is planned after J-a lands, in its own plan. Superseded 2026-12-10: discharged by J-b2 (Ruled by CTO agent, 2026-12-10); no fourth dialer PR; web-1's remaining CI destinations go to step 7 (#12871) |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
| --- | --- | --- |
| C-a, C-b | ask 1 | asked (CTO ruling F1) |
| census model, guard | "a live second connector on a web host before and during any replace" (review input CR-1) | asked |
| ADR-327 addendum, ADR-114 amendments | "It amends ADR-114 I1 ..." (CR-2) | asked |
| ledger and C4 rows | "Every PR updates in its own diff" (review input EP) | asked |
| daily id timer | — | inferred — justification: R6, keeps the F8 guard's id inside Sentry's lookback |
| `shutdown_before_deletion` | — | inferred — justification: R13, makes CR-1's "during any replace" true for in-flight streams |

### Split Assessment

- Subsystems touched (C-a): 4 roots (apps/web-platform, scripts, tests, .github, plus knowledge-base). Planned files:
  about 32. Estimated changed lines: about 900 after the review cuts.
- Thresholds: 4 or more subsystem roots, more than 25 planned files, or more than 800 estimated lines.
- Recommendation: the series is already split in two. C-a stays one PR because its parts are coupled: the render,
  census and guard rows must land with the set shape, or the single-holder tests red. If review finds C-a too large,
  split the census model (Guard 2, the workflow text) into its own PR ahead of the rest; it is independent and
  behaviour-neutral.

## Acceptance Criteria

### Plan (this session)

- [ ] This plan and `knowledge-base/project/specs/feat-12867-connector-registry-pr/tasks.md` committed and pushed on
  `feat-12867-connector-registry-pr`.
- [ ] The ruling on the `origin_ip` clause (F5) recorded on #12867, so the jump session and the owner see that the
  2026-12-07 amendment's identity clause is re-ruled.

### C-a (after J-a merges)

- [ ] Guards 1 to 4: each mutation row seen red once, recorded in the PR body.
- [ ] `bash scripts/tunnel-connector-census.test.sh`, `bash apps/web-platform/infra/bastion-connector.test.sh` and
  `bash apps/web-platform/infra/bastion.test.sh` print PASS. Rehearsal row C1 passes; the job's wall time is in the PR
  body.
- [ ] `run-registered-suites.sh` exits 0, run detached, with its exit-code file read.
- [ ] The push-apply plan on the PR shows no resource change. The one-time off-render diff is empty.
- [ ] The connector-on stored user_data bytes are below 32,768, with headroom stated in the PR body. The connector-on
  BUDGET row passes; it was RED once at 33,848 B, recorded in the PR body.
- [ ] The ADR-327 addendum, ADR-114 amendments and runbooks are in the diff. C4 tests and `c4-count-parity` pass.

### C-b activation (owner-gated)

- [ ] Boot-verify READY with stages `tunnel_origin_probe` and `tunnel_connector` passed.
- [ ] Census `ok 2`, with the bastion's sent id among the live ids.
- [ ] The F6 dials pass, 10 runs each. `paused=false status=up`.
- [ ] Recorded on #12867.

## Test Scenarios

- Holders `["web-2"]`, any `jump_holder`: the off render equals the stripped template.
- Holders `["bastion"]` fails validation; so do `["web-1", "web-2"]` and `["web-2", "web-1", "bastion"]` (F11).
  Holders `["web-2", "bastion"]` with the committed holder rewritten to `web-2` (in the holder-swap sandbox) fails
  both F15 preconditions (F15).
- The census returns `ok 1` today; `under_expected 1` with expected 2 between C-b's merge and its activation;
  `ok 2` after it; `multi_connector 3` with expected 2.
- The boot probe with one origin stopped leaves the unit stopped, sends one warning, and the boot is ready (C1: every
  origin absent).
- An egress swap in the rehearsal keeps the 7844 and origin rows.
- No token in any emitted line or argv in the unit test; no token in any emitted line in the rehearsal (argv is covered
  by the unit test and the static ExecStart row).
- A loopback self-dial to 10.0.1.70:22 as the jump account passes `from=` (C1).
- The F8 guard refuses a web-2 replace when the bastion's id is known but not live and web-2 is the sole live
  connector; refuses on an unreadable census; passes at zero live; passes a recovery.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, holds only placeholder text, or omits the threshold fails
  `deepen-plan` Phase 4.6.
- C-a's no-replace claim rests on the off render. Any edit to an existing script rendered into the bastion's
  user_data breaks it, even a comment. Put every connector change in new files or inside the blocks.
- The baseline begins `flush ruleset` and every egress swap reloads it. A row or set loaded at runtime outside the
  baseline disappears within 5 minutes; that is why F3's rows are static.
- The activation replace cannot run while the bastion holds the jump (DR-1). Plan the jump drain before activation.
- The connector id changes on every cloudflared start. Anything that attributes by id reads the latest one sent.
