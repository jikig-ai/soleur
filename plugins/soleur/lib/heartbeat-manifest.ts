// The heartbeat arming manifest (#6242 Audit Matrix Deliverable A; extracted from
// heartbeat-reprovision-parity.test.ts for #6537).
//
// A heartbeat's "what feeds this?" answer used to live in a code COMMENT. #6537: the registry's
// said a probe cron had shipped; it had never been written, and the monitor sat inert for 9 days.
// A comment cannot fail CI, so `feeder` below is EXECUTABLE — every arming claim is a file plus a
// syntactic construct the parity test greps on every run. See ADR-117 for the decision, the
// rejected alternatives, and the states this does NOT cover.

/** How a heartbeat's ping is armed — keyed on the MONITORED HOST'S REMEDIATION (CTO, #6242). */
export type Arming =
  | "dedicated-host-boot"
  | "web-host-cron"
  | "app-emit"
  | "external-probe";

/**
 * What actually emits the ping.
 *
 * `cron`/`timer` carry EVIDENCE: a file, and the **arming construct** within it — the line that
 * actually causes the feeder to run (`systemctl enable --now <unit>`, a `- path: /etc/cron.d/<x>`
 * drop-in). Deliberately NOT the unit's bare name: `inngest-heartbeat.timer` appears three times
 * in its bootstrap script, and one of them is a comment — so a bare-name check stays green after
 * the arming line is deleted, i.e. prose alone would satisfy the guard built to kill prose.
 * Matching runs against a COMMENT-STRIPPED view for the same reason.
 *
 * A `cron` row may instead name a WORKFLOW (`.github/workflows/<x>.yml`) and the `bash scripts/<x>.sh`
 * line that runs the verifier (ADR-117 amendment 2026-10-11): `checkFeeders` then also requires a
 * `schedule:` trigger or a `WATCHDOG_DISPATCH_TABLE` row, and that the script exists.
 *
 * `none` is the honest declaration that nothing pings this heartbeat yet. It is not a loophole: it
 * costs a `tracking_issue`, and the guard asserts the heartbeat has no feeder by EITHER delivery
 * route this repo uses (see `feederDeliveryProbes`).
 */
export type Feeder =
  | {
      kind: "cron" | "timer";
      /** `file` is repo-root-relative; `pattern` is matched as a FIXED string (grep -F). */
      evidence: { file: string; pattern: string };
    }
  | {
      kind: "none";
      /**
       * The Doppler secret holding this heartbeat's ping URL, or null if none is provisioned.
       * When non-null the guard asserts it has zero DEREFERENCING consumers.
       */
      url_secret: string | null;
      /** The issue that owns building the feeder — or deleting the heartbeat. */
      tracking_issue: number;
    };

export interface ManifestEntry {
  /** The resource name (betteruptime_heartbeat.<name>). */
  name: string;
  arming: Arming;
  /** DECLARED paused value; asserted equal to the value parsed from the .tf source. */
  paused: boolean;
  /** What pings it. Executable — see the Feeder docstring. */
  feeder: Feeder;
  /**
   * Required IFF arming === "dedicated-host-boot". `choice` is the apply_target option; `server`
   * is the `hcloud_server.<host>` the job -replaces.
   */
  replace_target?: { choice: string; server: string };
  /** Required for every entry whose arming is NOT dedicated-host-boot. */
  exempt_reason?: string;
  /**
   * Declares that this heartbeat's arming is DELIBERATELY deferred (created paused in Better Stack,
   * to be armed out-of-band later — ADR-117 "FED-but-inert", a legal state at merge). When set, the
   * nightly live-reconcile (#6549 item 2) does NOT raise the `fed-but-paused` alert for this row: a
   * paused-yet-fed monitor is EXPECTED during the owner's deferred-arming window. It costs an owning
   * issue — the honest-declaration idiom mirrors `feeder:{kind:"none", tracking_issue}`. Remove it
   * (at cutover/arming) and a still-paused fed monitor fires for real. It does NOT suppress the
   * `absent-live` alert — a declared-but-not-applied monitor is still surfaced.
   *
   * `expires` (OPTIONAL, ISO date `YYYY-MM-DD`, UTC) bounds the exemption (#11631): on or after that
   * day the row is treated as NOT exempt and the nightly reconcile raises `fed-but-paused` naming the
   * expiry and `tracking_issue`, so an unarmed dead-man cannot sit unarmed forever. A malformed value
   * fails closed (alarms). Without `expires` the exemption has no deadline (the pre-#11631 behaviour).
   */
  arming_pending?: { tracking_issue: number; expires?: string };
}

/**
 * Regexes that detect a feeder for `<name>`, one per delivery route this repo actually uses.
 * An unfed (`kind:"none"`) row must match NEITHER. Both are needed:
 *
 *  - **deref**: the feeder reads the URL from a Doppler secret (`$INNGEST_HEARTBEAT_URL` in
 *    inngest-bootstrap.sh — the live, armed precedent). Anchored on the DEREFERENCE, never the
 *    bare name: a bare-name grep also matches the secret's own `name = "..."` definition and
 *    plain prose, so it reports feeders that do not exist — the very fiction being replaced.
 *  - **bake**: the feeder gets the URL baked in via `templatefile` (`liveness_heartbeat_url =
 *    betteruptime_heartbeat.registry_prd.url`), dereferencing nothing. This is the route #6537
 *    itself introduced, so a deref-only guard would be blind to the exact shape this repo now
 *    treats as canonical. `value = ...` is excluded: that is a doppler_secret/output DEFINITION,
 *    not a delivery into a template.
 */
export function feederDeliveryProbes(name: string, urlSecret: string | null): RegExp[] {
  const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const probes: RegExp[] = [
    new RegExp(`^\\s*(?!value\\s*=)[A-Za-z0-9_]+\\s*=\\s*betteruptime_heartbeat\\.${esc(name)}\\.url`, "m"),
  ];
  if (urlSecret) probes.push(new RegExp(`\\$\\{?${esc(urlSecret)}\\}?`));
  return probes;
}

// One row per heartbeat. Adding a heartbeat to the .tf files WITHOUT adding a row here FAILS the
// discovered⊆manifest assertion.
export const MANIFEST: ManifestEntry[] = [
  {
    name: "github_webhook_sig_failures",
    arming: "app-emit",
    paused: true,
    // Its source comment claimed the webhook route "deliberately pings" this. Nothing does.
    feeder: { kind: "none", url_secret: null, tracking_issue: 6549 },
    exempt_reason:
      "app/container would emit the ping; remediation is a container ci-deploy, not a dedicated-host reprovision. count=0 under the free tier (betterstack_paid_tier=false), so it is not provisioned live.",
  },
  {
    name: "github_api_429_sustained",
    arming: "app-emit",
    paused: true,
    // Structurally the same unfed shape as its sibling above, at a different cadence (900/120 vs
    // 300/60) — and it never carried the false ping claim; that sat on only one of the two.
    feeder: { kind: "none", url_secret: null, tracking_issue: 6549 },
    exempt_reason:
      "app/container would emit the ping; remediation is a container ci-deploy, not a dedicated-host reprovision. count=0 under the free tier (betterstack_paid_tier=false), so it is not provisioned live.",
  },
  {
    name: "workspaces_luks",
    // #6604 — the daily /workspaces LUKS at-rest probe heartbeat. Two pushers feed it:
    //   1. luks-monitor.timer on web-1, delivered and armed by terraform_data.luks_monitor_install
    //      (workspaces-luks.tf) in the per-merge SSH apply (#8706). Until #8706 the only installer
    //      was the cutover script's tail, which no real cutover reached, so this pusher never ran
    //      (ADR-119 addendum 2026-09-27; ADR-117 amendment 2026-09-27).
    //      Terraform is the PRIMARY installer. The cutover tail still installs the same files, so it
    //      stays a redundant second installer for a future re-cut.
    //   2. The daily workspaces-luks-verify.yml job, which ships its own copy of luks-monitor.sh.
    // The shared beat cannot tell them apart. The runtime proof that pusher 1 runs is
    // betteruptime_heartbeat.luks_monitor_host_timer (uptime-alerts.tf, #11631) once armed - it is born
    // paused, so until the owner unpauses it NO paging dead-man covers this pusher. It is an archive-fed
    // heartbeat that replaced the retired once-a-day logs alert.
    // web-1 is cx33-unrebuildable and never re-runs cloud-init, so there is NO host-replace path:
    // web-host-cron, NOT dedicated-host-boot, and the replace_target requirement does not fire.
    arming: "web-host-cron",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/workspaces-luks.tf",
        pattern: "systemctl enable --now luks-monitor.timer",
      },
    },
    // No `arming_pending`: it is ARMED. This row carried `arming_pending: { tracking_issue: 6604 }`
    // while the monitor waited for the cutover's first measured beat. The beat has pushed since
    // 2026-08-04 (runbook workspaces-luks-cutover-6604.md, "Failure signals"), and a read-only
    // GET /api/v2/heartbeats/478794 on 2026-09-27 (#8706) read soleur-workspaces-luks-prd
    // `paused:false status:up`. Removal follows OBSERVED arming, not #6604 closing (the
    // inngest_consumer precedent), so the live reconcile's `fed-but-paused` alarm is re-armed for
    // this row: a pause from here on is a real finding. `paused: true` above is SOURCE state only.
    exempt_reason:
      "web-host-resident feeder (luks-monitor.timer on web-1) delivered and armed by the SSH terraform_data provisioner (terraform_data.luks_monitor_install, #8706) as the PRIMARY installer; the cutover script's tail still installs the same files as a redundant second installer for a future re-cut, and web-1 cloud-init boot is NOT a path — web-1 is cx33-unrebuildable and never re-runs cloud-init, so there is NO <host>-host-replace path. The second pusher is the workspaces-luks-verify.yml job; the runtime proof that the host timer fires is betteruptime_heartbeat.luks_monitor_host_timer (#11631), fed from the Logs archive by scripts/deadman-heartbeat-feeder.sh. Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "git_data_prd",
    arming: "web-host-cron",
    paused: true,
    // #5274 PR C (#6548) SHIPPED the web-host probe — so this row is FLIPPED from the former
    // {kind:"none", tracking_issue:6548} to a fed timer. The forcing function #6537 lacked fired
    // exactly as designed: shipping web-git-data-probe.sh (which dereferences GIT_DATA_HEARTBEAT_URL)
    // reddened the "still unfed by BOTH routes" tripwire, forcing this reconciliation. The feeder is
    // the SSH-provisioner-delivered timer (terraform_data.git_data_probe_install in server.tf).
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/server.tf",
        pattern: "systemctl enable --now web-git-data-probe.timer",
      },
    },
    exempt_reason:
      "web-host-resident feeder (web-git-data-probe.timer on web-1), delivered by the SSH terraform_data provisioner — NOT a git-data cloud-init cron. Reprovisioning git-data would not arm it; its remediation is web-host ci-deploy/provision. (git-data-host-replace exists for immutable-redeploy compliance, not to arm this heartbeat.)",
  },
  {
    name: "web_zot_consumer",
    // #6438 §1 — the zot CONSUMER-perspective serviceability probe. web-host-cron (NOT dedicated-
    // host-boot): web-1 is cx33-unrebuildable and never re-runs cloud-init, so the feeder is
    // delivered by an SSH terraform_data provisioner — there is NO <host>-host-replace path, and
    // ADR-103's replace_target requirement correctly does not fire (mirrors workspaces_luks/
    // git_data_prd). for_each var.web_hosts, so the discovered resource name is web_zot_consumer.
    arming: "web-host-cron",
    // paused in source (ignore_changes=[paused]); the apply-workflow arm gate PATCHes it live after
    // a measured beat (ADR-117 automated). Source stays paused, so this stays true (mirrors
    // inngest_prd/registry_prd: source paused, live unpaused after a one-time measured PATCH).
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/server.tf",
        pattern: "systemctl enable --now web-zot-consumer-probe.timer",
      },
    },
    exempt_reason:
      "web-host-resident feeder (web-zot-consumer-probe.timer on web-1) delivered by the SSH terraform_data provisioner (terraform_data.zot_consumer_probe_install), NOT web-1 cloud-init boot — web-1 is cx33-unrebuildable and never re-runs cloud-init, so there is NO <host>-host-replace path. Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "web_nic_guard",
    // #6438 §3 — the private-NIC self-report's dedicated liveness beat (pinged every healthy guard
    // run so the SOLEUR_PRIVATE_NIC emitter is observable-when-healthy). Same web-host-cron/SSH-
    // provisioner delivery + arming shape as web_zot_consumer above; PERMANENT and independent of
    // the zot beat (distinct failure domain — folding would re-introduce OR-masking).
    arming: "web-host-cron",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/server.tf",
        pattern: "systemctl enable --now web-private-nic-guard.timer",
      },
    },
    exempt_reason:
      "web-host-resident feeder (web-private-nic-guard.timer on web-1) delivered by the SSH terraform_data provisioner (terraform_data.private_nic_guard_install), NOT web-1 cloud-init boot — web-1 is cx33-unrebuildable. No <host>-host-replace path, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "web_bash_synthetic",
    // #10455 b (ADR-079 addendum 2026-10-22) — the runtime Bash synthetic's liveness beat, one per host (for_each var.web_hosts).
    // Pinged ONLY on a verified pass of one real wrapped Bash call in the RUNNING web container, so a sandbox that breaks between
    // deploys (the 2026-10-06..16 outage, #10445) stops the beat. Same web-host-cron / SSH-provisioner delivery and measured-beat
    // arming shape as web_nic_guard, with its own URL and its own failure domain (folding would re-introduce OR-masking). Period
    // 900 s / grace 1800 s: a skipped run (deploy lock, restart, memory skip) must not page; a verified FAIL pages at once via /fail.
    arming: "web-host-cron",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/server.tf",
        pattern: "systemctl enable --now web-bash-synthetic.timer",
      },
    },
    exempt_reason:
      "web-host-resident feeder (web-bash-synthetic.timer on web-1 and web-2) delivered by the SSH terraform_data provisioners (terraform_data.web_bash_synthetic_install / _web2) and by cloud-init + soleur-host-bootstrap.sh on a fresh host, NOT a dedicated-host boot. There is no <host>-host-replace path to re-arm it; arm-heartbeats.sh arms each host's beat with a literal arm_one call after the first measured ping.",
  },
  {
    name: "inngest_consumer",
    // #7228 — the inngest CONSUMER-perspective serviceability beat. web-host-cron, not
    // dedicated-host-boot, and that is the entire point of the design: its feeder runs on web-1
    // and reads 10.0.1.40:8288 over the private net, so it detects a dark dedicated host WITHOUT
    // depending on that host's bootstrap having run and WITHOUT a host replace. web-1 is
    // cx33-unrebuildable and never re-runs cloud-init, so delivery is the SSH terraform_data
    // provisioner and ADR-103's replace_target requirement correctly does not fire (mirrors
    // web_zot_consumer / git_data_prd / workspaces_luks).
    arming: "web-host-cron",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/server.tf",
        pattern: "systemctl enable --now inngest-consumer-probe.timer",
      },
    },
    // No `arming_pending`: it is ARMED. This row carried `arming_pending: { tracking_issue: 7462 }`
    // while the dedicated inngest host had not bound :8288 (the probe correctly suppressed every
    // beat), and its removal was to follow OBSERVED arming, not #7462 closing. Observed 2026-09-15
    // (#7884 review, read-only GET /api/v2/heartbeats): soleur-inngest-consumer-prd id 482259
    // `paused:false status:up`, with #7462 CLOSED 2026-08-20. So the twice-daily live reconcile's
    // `fed-but-paused` alarm is re-armed for this row: a pause from here on is a real finding.
    exempt_reason:
      "web-host-resident feeder (inngest-consumer-probe.timer on web-1) delivered by the SSH terraform_data provisioner (terraform_data.inngest_consumer_probe_install), NOT cloud-init boot on either host. It monitors the dedicated inngest host from the consumer side precisely so that arming it never requires an inngest-host-replace, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "inngest_prd",
    arming: "dedicated-host-boot",
    // Source says paused=true; LIVE is paused=false / up (self-pulled from /api/v2/heartbeats).
    // That divergence is the proof that source is not live: Terraform never sets paused=false, and
    // ignore_changes=[paused] means it never reverts one. It was armed out-of-band once its feeder
    // existed — exactly the step registry_prd never got.
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/inngest-bootstrap.sh",
        pattern: "systemctl enable --now inngest-heartbeat.timer",
      },
    },
    replace_target: { choice: "inngest-host-replace", server: "hcloud_server.inngest" },
  },
  {
    name: "registry_prd",
    // #6537: was `web-host-cron` + an exempt_reason citing an unshipped probe cron — the
    // classification was the bug's hiding place. It is armed by the registry's OWN cloud-init now,
    // so it is dedicated-host-boot, which makes ADR-103's replace_target requirement fire. That is
    // intended: cloud-init is per-instance, so the feeder reaches the host only on a fresh boot.
    arming: "dedicated-host-boot",
    // Stays paused in source; live arming is a one-time API PATCH after a real beat is measured.
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/cloud-init-registry.yml",
        pattern: "systemctl enable --now zot-liveness-heartbeat.timer",
      },
    },
    replace_target: { choice: "registry-host-replace", server: "hcloud_server.registry" },
  },
  {
    name: "git_data_host_prd",
    // #9438: the git-data HOST's own recurring liveness beat (git-data-liveness.timer), distinct
    // from git_data_prd above, which is fed by a web-host cron and proves only that some web host
    // can open a TCP connection to the port. Armed by the host's OWN cloud-init, so it is
    // dedicated-host-boot, which makes ADR-103's replace_target requirement fire: cloud-init is
    // per-instance, so the feeder reaches the host only on a fresh boot (git-data-host-replace).
    arming: "dedicated-host-boot",
    // Born paused and stays paused in source; live arming is the owner-authorized, measured
    // arm step after the replaced host's first beats (ADR-117, ADR-283).
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/cloud-init-git-data.yml",
        pattern: "systemctl enable --now git-data-liveness.timer",
      },
    },
    replace_target: { choice: "git-data-host-replace", server: "hcloud_server.git_data" },
    // No `arming_pending` (record PR for #9438). This row carried `arming_pending: { tracking_issue: 9438 }`
    // while the monitor was paused-yet-fed between the host replace and the arm. On 2026-10-12 a measured
    // arm (`arm-heartbeats.sh --arm-one`, #9980) read `up` within 11 s; the verdict and the pre/post
    // `--status` reads are on #9438. That is a dated record: the live state is read from Better Stack, not
    // from this file. `paused: true` above stays: it is the source `.tf` state (born paused).
  },
  {
    name: "bastion",
    // #13113 (ADR-327): the dedicated bastion's own beat. Armed by the host's cloud-init, so the feeder
    // reaches it only on a fresh boot, through the owner-authorized bastion-host-replace. ARMED 2026-12-02 (D4: replace
    // run 46976006201 READY on server 178730068, then `arm-one` outcome=armed, live `paused:false status:up`);
    // `arming_pending` dropped. `paused: true` is SOURCE state only.
    arming: "dedicated-host-boot",
    paused: true,
    feeder: {
      kind: "timer",
      evidence: {
        file: "apps/web-platform/infra/bastion-cloud-init.yml",
        pattern: "systemctl enable --now bastion-heartbeat.timer",
      },
    },
    replace_target: { choice: "bastion-host-replace", server: "hcloud_server.bastion" },
  },
  {
    name: "registry_disk_prd",
    arming: "dedicated-host-boot",
    paused: false,
    // The #6238 exemplar. NOTE its scope, which #6537 mis-stated: it pings on `df` alone, so it
    // alarms HOST death by absence but stays GREEN with zot dead. registry_prd covers that gap.
    // A cron.d drop-in is armed by existing, so its `- path:` delivery IS the arming construct.
    feeder: {
      kind: "cron",
      evidence: {
        file: "apps/web-platform/infra/cloud-init-registry.yml",
        pattern: "- path: /etc/cron.d/zot-disk-heartbeat",
      },
    },
    replace_target: { choice: "registry-host-replace", server: "hcloud_server.registry" },
  },
  {
    name: "inngest_server_probe",
    // #8516 — the dead-probe sibling of logtail_exploration_alert.inngest_luks_wrong_volume:
    // a pusher beats it only while a fresh host_role=dedicated inngest-server-probe row
    // reaches the warehouse (hourly emission cadence; period 3600 + grace 1800). FED and ARMED.
    // Since #10390 a beat certifies TWO properties of that same freshest row — freshness AND the
    // serving verdict: the feeder grades the row's server_active/http_code/cutover_flag through the
    // shared classify_dedicated_host def and beats <url>/fail on not-serving (verdict fail_beat, an
    // intended immediate incident), beats normally on healthy/stopped-by-brake, and withholds
    // (serving_unavailable, exit 3) when the verdict cannot be established.
    // No `arming_pending` (record PR for #9703). This row carried `arming_pending: { tracking_issue: 9703 }`
    // while the monitor was paused-yet-fed. On 2026-10-12 the runbook arm block unpaused it; its read-back
    // was `status=up paused=false`, and the feeder (scripts/inngest-probe-heartbeat-feeder.sh) then reported
    // `verdict=beat` on runs 38264380002 (forced), 38265381453 and 38267189184 (clock-dispatched). That is a
    // dated record: the live state is read from Better Stack, not from this file. `paused: true` below stays:
    // it is the source `.tf` state (born paused).
    arming: "external-probe",
    paused: true,
    feeder: {
      kind: "cron",
      evidence: {
        file: ".github/workflows/scheduled-inngest-probe-heartbeat.yml",
        pattern: "bash scripts/inngest-probe-heartbeat-feeder.sh",
      },
    },
    exempt_reason:
      "fed and armed (2026-10-12, #9703) — the feeder is a repo-side verifier workflow, remediation never requires an inngest-host-replace, precisely because a host push cannot see Vector-allowlist or sink failures (#6780). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "luks_monitor_host_timer",
    // #11631 — the archive-fed dead-man that replaced logtail_exploration_alert.luks_monitor_host_timer_dark
    // (a once-a-day absence alarm that read `Current value: 0` through 33 healthy nights). The feeder
    // reads the Logs archive itself (remote() UNION s3Cluster) over the old 97200 s window and beats only
    // when web-1's luks-monitor.service recorded a passing row; with none it withholds and the heartbeat
    // times out (period 3600 + grace 7200). Fed by the repo-side feeder, born paused, armed by the owner after two
    // consecutive `qualifying_row_heartbeat_paused` runs (runbook workspaces-luks-cutover-6604.md, section
    // "Arming the dead-man heartbeats (#11631)"). ARMED 2026-10-31 (live `paused:false status:up`, two
    // consecutive `verdict=beat` runs read back), so `arming_pending` is gone and a later pause is a real
    // `fed-but-paused` finding. `paused: true` above is SOURCE state only.
    arming: "external-probe",
    paused: true,
    feeder: {
      kind: "cron",
      evidence: {
        file: ".github/workflows/scheduled-deadman-heartbeat-feeder.yml",
        pattern: "bash scripts/deadman-heartbeat-feeder.sh",
      },
    },
    exempt_reason:
      "archive-reading repo-side feeder (scheduled-deadman-heartbeat-feeder.yml, hourly, dispatched by the web-server watchdog clock): it queries the Better Stack Logs archive for web-1's passing luks-monitor row and beats only when one exists, so no host change and no host replace applies (a host-side ping would need a user_data change = a web-1 replace, which web-1 cannot take). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "inngest_luks_key_probe_deadman",
    // #12230 (c1, CTO ruling 2026-11-07) — the LUKS key-continuity probe's dead-man. Heartbeat form
    // chosen after the measured 422s killed every query_period rung; fed archive-side over the
    // 93600 s measured-rows window, born paused, owner-armed after two consecutive
    // qualifying_row_heartbeat_paused runs (same #11631 discipline).
    arming: "external-probe",
    paused: true,
    feeder: {
      kind: "cron",
      evidence: {
        file: ".github/workflows/scheduled-deadman-heartbeat-feeder.yml",
        pattern: "bash scripts/deadman-heartbeat-feeder.sh",
      },
    },
    // No `arming_pending` (record PR for #12230). This row carried `arming_pending: { tracking_issue: 12230 }` while the
    // monitor was paused-yet-fed, and kept it after the unpause until this PR. Read 2026-12-01T07:17:06Z through the
    // vendor API: heartbeat 527635 `status up`, `paused_at` null; feeder runs 46579874165, 46587259855 and 46595075776
    // each printed `target=inngest-luks-key-probe verdict=beat`. The feeder verdicts date
    // the arm between 2026-11-08T21:01Z and 22:01Z (#9927, comment of 2026-11-09). That is a dated record: the live state
    // is read from Better Stack, not from this file. A later pause is a real `fed-but-paused` finding. `paused: true`
    // above is SOURCE state only.
    exempt_reason:
      "archive-reading repo-side feeder over the probe's measured rows (verdict=ok|fail_ on either channel); no host change applies — the probe rows ship off the dedicated host already. Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "claude_cost_capture",
    // #11631 — the archive-fed dead-man that replaced logtail_exploration_alert.claude_cost_capture_dark.
    // Same feeder and workflow as luks_monitor_host_timer above, over the 86400 s window and the cost-marker
    // predicate (a cron cost marker with a non-null cost_usd, or a credit-probe RED row). Fed by the repo-side feeder, born paused,
    // armed by the owner after two consecutive `qualifying_row_heartbeat_paused` runs (runbook
    // workspaces-luks-cutover-6604.md, section "Arming the dead-man heartbeats (#11631)"). ARMED 2026-10-31
    // (live `paused:false status:up`, two consecutive `verdict=beat` runs read back); `arming_pending` dropped. `paused: true` is SOURCE state only.
    arming: "external-probe",
    paused: true,
    feeder: {
      kind: "cron",
      evidence: {
        file: ".github/workflows/scheduled-deadman-heartbeat-feeder.yml",
        pattern: "bash scripts/deadman-heartbeat-feeder.sh",
      },
    },
    exempt_reason:
      "archive-reading repo-side feeder (scheduled-deadman-heartbeat-feeder.yml, hourly): it queries the Better Stack Logs archive for Inngest cron cost markers and beats only when one exists in the last 24 h, so the signal is independent of any single host and no host replace applies. Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "host_kernel_web_1",
    // #12007 - the per-host dead-man for the periodic SOLEUR_HOST_KERNEL marker (web-1). Fed by
    // scripts/deadman-heartbeat-feeder.sh (target host-kernel-web-1, literal 36 h window) once the owner
    // arms it; born paused. The feeder is NOT a workflow loop member yet (CTO ruling H1), so this row declares
    // `none` and names the issue that owns the rollout and the arming change, which flips it to the cron form.
    arming: "external-probe",
    paused: true,
    feeder: { kind: "none", url_secret: null, tracking_issue: 12386 },
    exempt_reason:
      "archive-reading repo-side feeder (scripts/deadman-heartbeat-feeder.sh target host-kernel-web-1): it queries the Better Stack Logs archive for this host's own SOLEUR_HOST_KERNEL row and beats only when one exists inside the 36 h window, so no host change and no host replace applies to the heartbeat itself (the emitter's delivery is a separate held step, #12386). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "host_kernel_web_2",
    // #12007 - the per-host dead-man for the periodic SOLEUR_HOST_KERNEL marker (web-2). Fed by
    // scripts/deadman-heartbeat-feeder.sh (target host-kernel-web-2, literal 36 h window) once the owner
    // arms it; born paused. The feeder is NOT a workflow loop member yet (CTO ruling H1), so this row declares
    // `none` and names the issue that owns the rollout and the arming change, which flips it to the cron form.
    arming: "external-probe",
    paused: true,
    feeder: { kind: "none", url_secret: null, tracking_issue: 12386 },
    exempt_reason:
      "archive-reading repo-side feeder (scripts/deadman-heartbeat-feeder.sh target host-kernel-web-2): it queries the Better Stack Logs archive for this host's own SOLEUR_HOST_KERNEL row and beats only when one exists inside the 36 h window, so no host change and no host replace applies to the heartbeat itself (the emitter's delivery is a separate held step, #12386). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "host_kernel_inngest",
    // #12007 - the per-host dead-man for the periodic SOLEUR_HOST_KERNEL marker (inngest). Fed by
    // scripts/deadman-heartbeat-feeder.sh (target host-kernel-inngest, literal 36 h window) once the owner
    // arms it; born paused. The feeder is NOT a workflow loop member yet (CTO ruling H1), so this row declares
    // `none` and names the issue that owns the rollout and the arming change, which flips it to the cron form.
    arming: "external-probe",
    paused: true,
    feeder: { kind: "none", url_secret: null, tracking_issue: 12386 },
    exempt_reason:
      "archive-reading repo-side feeder (scripts/deadman-heartbeat-feeder.sh target host-kernel-inngest): it queries the Better Stack Logs archive for this host's own SOLEUR_HOST_KERNEL row and beats only when one exists inside the 36 h window, so no host change and no host replace applies to the heartbeat itself (the emitter's delivery is a separate held step, #12386). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "host_kernel_registry",
    // #12007 - the per-host dead-man for the periodic SOLEUR_HOST_KERNEL marker (registry). Fed by
    // scripts/deadman-heartbeat-feeder.sh (target host-kernel-registry, literal 36 h window) once the owner
    // arms it; born paused. The feeder is NOT a workflow loop member yet (CTO ruling H1), so this row declares
    // `none` and names the issue that owns the rollout and the arming change, which flips it to the cron form.
    arming: "external-probe",
    paused: true,
    feeder: { kind: "none", url_secret: null, tracking_issue: 12386 },
    exempt_reason:
      "archive-reading repo-side feeder (scripts/deadman-heartbeat-feeder.sh target host-kernel-registry): it queries the Better Stack Logs archive for this host's own SOLEUR_HOST_KERNEL row and beats only when one exists inside the 36 h window, so no host change and no host replace applies to the heartbeat itself (the emitter's delivery is a separate held step, #12386). Not dedicated-host-boot, so ADR-103's replace_target requirement correctly does not fire.",
  },
  {
    name: "factory_runner_stg",
    // #14504 / ADR-352 F23: beat from factory-runner-heartbeat.timer on the factory-runner host
    // (apps/factory-runner/host, root apps/factory-orchestrator/infra). Born paused; armed only by
    // `arm-heartbeats.sh --arm-one` after A3. `none` until the A3 flip PR makes it a fed row with
    // evidence chosen against the measured host (first candidate: the factory-runner-start.service
    // ExecStart line).
    arming: "external-probe",
    paused: true,
    feeder: { kind: "none", url_secret: null, tracking_issue: 14504 },
    exempt_reason:
      "on-host probe feeder (factory-runner-heartbeat.timer runs heartbeat.sh, which pings only when the runner /health is ok and cloudflared /ready answers 200) on the dedicated factory-runner host, which belongs to a different Terraform root (apps/factory-orchestrator/infra). Its only delivery and reprovision path is the attended runner-apply.sh (stages host and host-replace, committed expected sets), which pauses this heartbeat before any host remove or replace and prints the re-arm form. It is not an apply-web-platform-infra.yml apply_target, so ADR-103's replace_target cannot express it; runner-scripts.test.sh guards that route. In substance a dedicated host boot in another root, classified external-probe because the manifest models only this root's replace routes.",
  },
];
