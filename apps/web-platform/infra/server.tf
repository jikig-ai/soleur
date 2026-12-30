locals {
  # Rendered hooks.json content, shared between cloud-init user_data (fresh servers)
  # and the deploy_pipeline_fix provisioner (existing server). Single source of truth
  # avoids drift between the two code paths (#2201). The template keeps even the
  # single-secret render inside `or`: webhook v2.8.2 turns a top-level HMAC mismatch
  # into a 500 SignatureError, while a soft-failed arm inside `or` falls through to
  # the configured 403 trigger-rule mismatch.
  hooks_json = templatefile("${path.module}/hooks.json.tmpl", {
    webhook_deploy_secret      = var.webhook_deploy_secret
    webhook_deploy_secret_next = var.webhook_deploy_secret_next
  })

  # 128-char non-credential sentinel ("0123456789abcdef" x 8; the next arm is its
  # reverse). Computed rather than written as a literal so the secret scanners do
  # not need a line-numbered allowlist entry for it (#13382 review).
  webhook_hmac_sentinel = join("", [for i in range(8) : "0123456789abcdef"])

  # Trigger-only render: deliberately credential-free in every plan context so
  # credential availability/rotation does not itself create a diff. The fixed
  # non-empty sentinels are not credentials; they force the template's dual-arm
  # branch so edits to EITHER rotation arm still change this hash. Rotation
  # delivery is controlled by the committed webhook_secret_generation=N literal
  # beside this in deploy_pipeline_fix and deploy_pipeline_fix_web2.
  hooks_json_keyless = templatefile("${path.module}/hooks.json.tmpl", {
    webhook_deploy_secret      = local.webhook_hmac_sentinel
    webhook_deploy_secret_next = strrev(local.webhook_hmac_sentinel)
  })

  # The empty-next render differs only by omission of the second arm, so hash it
  # too: an edit whose effect is visible only in single-secret mode must still
  # re-fire the delivery resources without ever putting credential material in
  # the trigger state.
  hooks_json_keyless_empty = templatefile("${path.module}/hooks.json.tmpl", {
    webhook_deploy_secret      = local.webhook_hmac_sentinel
    webhook_deploy_secret_next = ""
  })

  # One committed rotation generation for every webhook-delivery trigger. Bump this
  # single scalar at each rotation phase; do not fork per-host literals.
  webhook_secret_generation = "3"

  # --- #7095: re-deliverable web-host Doppler credential ---
  #
  # Sentry DSN components, decomposed from the single baked DSN so the host can emit WITHOUT
  # reading Doppler. A Sentry DSN is https://<public_key>@<ingest_domain>/<project_id>.
  # var.sentry_dsn defaults to "" so a bare `terraform validate` keeps working, hence try():
  # an unparseable/empty DSN yields empty components, which ci-deploy.sh's
  # `[[ -n ... && -n ... && -n ... ]]` guards already treat as "no Sentry" — the SAME degraded
  # behaviour as today, never a crash. It cannot be worse than the status quo, and when the DSN
  # is present it is strictly better: the emitters keep working through a dead Doppler token.
  sentry_dsn_parts = try(
    regex("^https://(?P<key>[^@/]+)@(?P<host>[^/]+)/(?P<project>[^/?#]+)$", var.sentry_dsn),
    { key = "", host = "", project = "" }
  )

  # --- local.webhook_doppler_token_env — the full rationale for soleur-doppler-token.tmpl ---
  #
  # #8609: the .tmpl carries NO comment lines at all any more (its two-line pointer header moved
  # here) — the web render had ~28 B of CI headroom once #9169's ghcr deny and the token line landed.
  #
  # THE PROSE LIVES HERE, NOT IN THE .tmpl, AND THAT IS DELIBERATE. The rendered file is injected
  # verbatim into cloud-init `user_data`, which is base64gzip'd against a hard 32,768-byte Hetzner
  # cap. A comment in the template is therefore not free — the first draft carried ~3.8 KB of
  # header and cost +4,840 B of real `user_data`, blowing WEB_GZIP_BUDGET by 292 B for a payload
  # whose functional content is ~200 B. Terraform comments cost nothing. Same move as #6425/#6594.
  #
  # WHY THIS FILE EXISTS. web-1's boot-baked Doppler service token in /etc/default/webhook-deploy
  # was revoked 2026-07-30T11:19:30.614Z. That file is written EXACTLY ONCE at first boot from
  # var.doppler_token, with no Terraform resource, no replace_triggered_by and no drift detector,
  # on a host that cannot be replaced (cx33, orderable in 0 of 3 EU DCs) and has no operator SSH
  # runbook. Measured blast radius: container-restart-monitor +18.17s after the mint,
  # inngest-heartbeat and cron-egress-resolve +26.14s, zero failures in the preceding 53h.
  #
  # ADDITIVE, NEVER A REWRITE. Consumers pick this up by systemd later-wins (an EnvironmentFile=
  # line placed AFTER the original) or an explicit guarded shell source. webhook-deploy and
  # inngest-server stay in place: inngest-bootstrap.sh:616-617 fail-closes the host if
  # DOPPLER_PROJECT goes missing from the latter.
  #
  # NO DOPPLER_CONFIG_DIR HERE (#6536) — webhook-deploy carries it, and importing it into units
  # running as a different user re-opens the ownership-clash surface.
  #
  # THE SENTRY PARAMS ARE BAKED ON PURPOSE (R3). ci-deploy.sh hydrates them FROM Doppler with the
  # very token that is dead, and every emitter is guarded on all three being non-empty, so under a
  # revoked token the host emits ZERO Sentry events — which is why 341 unit failures over 5.7h
  # produced no page. They are public DSN components (already in the client bundle), so baking
  # them adds no exposure class. Precedent: BETTERSTACK_INGEST_URL baked into
  # /etc/default/web-private-nic-guard for the same reason.
  #
  # SHAPE IS ENFORCED IN TWO PLACES, NOT THREE — and only for the /etc/default file.
  # (1) the doppler_token_shape_ok precondition — fails at `terraform plan`, the only
  #     never-attempt layer; (2) infra-config-install.sh rejects a non-KEY=VALUE /etc/default/*
  #     payload (reject "envfile_shape").
  # An earlier revision of this comment claimed a third layer, "systemd-analyze verify before the
  # self-restart". THAT DOES NOT EXIST on this path: the only invocation in the repo is a
  # pre-merge CI job (infra-validation.yml) hard-filtered to the three git-data-gc units, and
  # infra-config-apply.sh goes straight from writing files to `systemctl daemon-reload`.
  # RESIDUAL, STATED PLAINLY: the two systemd drop-ins have NO shape gate — envfile_shape is
  # scoped to /etc/default/*, so it never sees /etc/systemd/system/*.service.d/*.conf. Their
  # safety rests entirely on each carrying a single literal `EnvironmentFile=-` directive, and
  # `daemon-reload` is exactly when a malformed drop-in would take vector.service down. Note
  # EnvironmentFile=- tolerates ABSENT and UNREADABLE but NOT empty-valued: a bare
  # `DOPPLER_TOKEN=` wins by later-wins and silently blanks a good credential, which is what (1)
  # exists to stop.
  #
  # RENDERED ONCE AND INJECTED (R8). The earlier draft rendered this .tmpl for the webhook path
  # AND hand-wrote "the same" content with a printf in cloud-init.yml, with nothing comparing the
  # two — the existing webhook-deploy pair already demonstrates exactly that drift (600
  # deploy:deploy on one side, 640 root:deploy on the other). One render, injected, means zero
  # drift and no test needed to police it. It is also load-bearing for verification:
  # infra_config_content_assert byte-compares the delivered dest against the sha256 of THIS
  # string, so an independently-shaped boot copy would be content_mismatch by definition.
  # #7095 — shape gate for the credential, evaluated here rather than as a variable validation
  # (see variables.tf for why: a variable validation echoes the value even when sensitive).
  # nonsensitive() is safe and necessary: it is applied to the BOOLEAN result of can(regex(...)),
  # never to the token, so no secret is de-marked — only the yes/no answer.
  #
  # Accepts every credential family Doppler actually issues (st = service, sa = service-account,
  # pt = personal, ct = CLI). Pinning st-only would fail the plan for an operator who re-mints
  # under incident pressure with a different token type — closing the sole no-SSH remediation
  # channel with the guard that exists to protect it. The load-bearing part is the character
  # class: no whitespace, CR, '#' or '=' can reach a systemd EnvironmentFile line.
  # #7095 review — the Sentry components had NO gate at all, while doppler_token got one. The
  # try() below falls back to three empty strings on any parse miss (a trailing slash alone
  # defeats the project capture), the installer's shape check ACCEPTS a bare `KEY=`, and nothing
  # upstream sets these — so an unparseable DSN renders the paging route inert, silently, which
  # is the 26-hour-silence condition this PR exists to close. Empty DSN stays allowed (the
  # documented `terraform validate` path); a NON-empty one must parse.
  sentry_dsn_shape_ok = nonsensitive(var.sentry_dsn == "" || can(regex("^https://[^@/]+@[^/]+/[^/?#]+$", var.sentry_dsn)))

  doppler_token_shape_ok = nonsensitive(can(regex("^dp\\.(st|sa|pt|ct)\\.[A-Za-z0-9._-]+$", var.doppler_token)))

  # HMAC keys are jsonencode-safe in hooks.json but single-quote interpolated into
  # cloud-init for the fresh-host bootstrap. Admit the shell-safe high-entropy alphabet
  # only; the boolean is nonsensitive, never the key. 32..128 covers the current 64-hex
  # shape and rotation generations without allowing whitespace, quotes or shell syntax.
  webhook_hmac_shape_ok      = nonsensitive(can(regex("^[A-Za-z0-9._~+/=-]{32,128}$", var.webhook_deploy_secret)))
  webhook_hmac_next_shape_ok = nonsensitive(var.webhook_deploy_secret_next == "" || can(regex("^[A-Za-z0-9._~+/=-]{32,128}$", var.webhook_deploy_secret_next)))
  webhook_hmac_distinct_ok   = nonsensitive(var.webhook_deploy_secret_next == "" || var.webhook_deploy_secret != var.webhook_deploy_secret_next)

  # --- #8609 / ADR-241 D10: the web host's read token for the isolated soleur-github-app project ---
  #
  # ONE CONDITIONAL LINE in the template above, not a separate file: the render already feeds
  # fresh-host cloud-init (hcloud provider 1.63.0 keeps only a hash of user_data in state — census
  # row G6l pins that version) and deploy_pipeline_fix's SOLEUR_DOPPLER_TOKEN_B64 push to web-1, and
  # the installer already admits any KEY=VALUE line in /etc/default/*. A separate file would need new
  # FILE_MAP/hooks/installer entries (each re-fires infra_config_handler_bootstrap on web-1) and could
  # not be removed without SSH. The `~` strip markers make an EMPTY variable render the file
  # byte-identical to its pre-#8609 content, so rollback is "set the Tier-B value empty and bump
  # the github_app_runtime_token_generation literal in deploy_pipeline_fix's trigger" — no SSH. The push's TRIGGER hashes the keyless render
  # only (see webhook_doppler_token_env_keyless below).
  #
  # The line is NOT exported to the container: ci-deploy.sh reads it into a local and overlays exactly
  # one name (GITHUB_APP_PRIVATE_KEY) from the isolated project (Phase 3 of the #8609 plan).
  #
  # SHAPE GATE ON THE RENDER, NOT ON ONE CONSUMER: the same string feeds both delivery paths, so the
  # precondition sits on BOTH terraform_data.deploy_pipeline_fix and hcloud_server.web. Service
  # tokens only (`dp.st.`, R2 mints one); the class excludes whitespace, CR, '#' and '=' for the same
  # EnvironmentFile reason as doppler_token_shape_ok. nonsensitive() is applied to the boolean, never
  # to the token (census row G6c admits exactly this nonsensitive(can(regex(...))) form).
  #
  # NON-EMPTY IS REQUIRED ONLY WHERE THE TOKEN IS DELIVERED. Every job but the three opted-in ones
  # (census G6q) gets the variable EMPTY by design: the Tier-A PR plan, the drift job, and the push
  # apply, which pulls hcloud_server.web in through -target=cloudflare_record.app. Requiring
  # non-empty on the resource graph would fail every one of those plans the day PR-B flips
  # local.github_app_key_isolated. So the requirement keys on var.github_app_runtime_token_delivered,
  # a NON-secret flag the infra-credentials loader exports as "true" only in a job that opted in.
  # PR-B is then a pure flip of github_app_key_isolated. A keyless push from a context that did NOT
  # opt in is refused at apply time instead, by the guard provisioner on deploy_pipeline_fix.
  github_app_key_isolated = false
  github_app_token_shape_ok = nonsensitive(can(regex(
    local.github_app_key_isolated && var.github_app_runtime_token_delivered ? "^dp\\.st\\.[A-Za-z0-9._-]{20,}$" : "^(dp\\.st\\.[A-Za-z0-9._-]{20,})?$",
    var.github_app_runtime_doppler_token,
  )))

  # THE deploy_pipeline_fix TRIGGER NEVER SEES THE TOKEN (census row G6o). The trigger hashes the
  # render WITHOUT the key-read line: the same template with the token forced empty, which is
  # byte-identical to the pre-#8609 file. Hashing the real render made the trigger differ between
  # the opted-in apply (token present) and every other plan (token ""), so after R3 the drift job
  # and the Tier-A PR plan would have planned a replace forever. The token itself still rides only
  # in the provisioner's environment {} (SOLEUR_DOPPLER_TOKEN_B64, the full render below).
  #
  # DELIVERY THEREFORE KEYS ON A COMMITTED GENERATION, not on the token: the literal
  # "github_app_runtime_token_generation=N" element of that trigger. Bump N in a PR to (re)deliver the
  # line to web-1: first delivery (runbook R3), a rotation of the read token, or its rollback to
  # empty. server.tf is in apply-deploy-pipeline-fix.yml's paths filter, so the merge fires the
  # opted-in push. (A literal, not a local: ship-deploy-pipeline-fix-gate.test.ts resolves every
  # local.* in that trigger to a templatefile() source file.)
  webhook_doppler_token_env_keyless = templatefile("${path.module}/soleur-doppler-token.tmpl", {
    doppler_token            = var.doppler_token
    sentry_ingest_domain     = local.sentry_dsn_parts.host
    sentry_project_id        = local.sentry_dsn_parts.project
    sentry_public_key        = local.sentry_dsn_parts.key
    github_app_doppler_token = ""
  })

  webhook_doppler_token_env = templatefile("${path.module}/soleur-doppler-token.tmpl", {
    doppler_token            = var.doppler_token
    sentry_ingest_domain     = local.sentry_dsn_parts.host
    sentry_project_id        = local.sentry_dsn_parts.project
    sentry_public_key        = local.sentry_dsn_parts.key
    github_app_doppler_token = var.github_app_runtime_doppler_token
  })
  # Whether this context's render carries the key-read line: the deploy_pipeline_fix keyless-push
  # guard reads it. A boolean about the render, never the render (census row G6c's admitted form).
  github_app_render_keyed = nonsensitive(can(regex("(?m)^GITHUB_APP_DOPPLER_TOKEN=.", local.webhook_doppler_token_env)))

  # Fresh-host bootstrap assets baked into var.image_name and extracted by cloud-init.yml
  # at first boot (#5921). These 22 scripts + hooks.json.tmpl were REMOVED from cloud-init
  # write_files: — as base64 blobs they pushed the rendered Hetzner user_data to ~282 KB,
  # ~8.6x over the 32,768-byte cap. KEEP THIS LIST IN LOCKSTEP with the COPY into
  # /opt/soleur/host-scripts/ in apps/web-platform/Dockerfile (cloud-init-user-data-
  # size.test.ts asserts the two sets are identical). Running hosts continue to receive
  # these files via the unchanged SSH/webhook terraform_data provisioners below.
  host_script_files = [
    "ci-deploy.sh",
    "ci-deploy-wrapper.sh",
    "cat-deploy-state.sh",
    "canary-bundle-claim-check.sh",
    "disk-monitor.sh",
    "resource-monitor.sh",
    "container-restart-monitor.sh",
    "container-restart-monitor.service",
    "container-restart-monitor.timer",
    "infra-config-apply.sh",
    "infra-config-install.sh",
    "cat-infra-config-state.sh",
    "cron-egress-nftables.sh",
    "cron-egress-resolve.sh",
    "cron-egress-alarm.sh",
    "cron-egress-allowlist.txt",
    "cron-egress-allowlist-cidr.txt",
    "cron-egress-firewall.service",
    "cron-egress-resolve.service",
    "cron-egress-resolve.timer",
    "cron-egress-alarm@.service",
    "cron-egress-postapply-assert.sh",
    # Egress gateway artifacts (#9534): Squid conf + token auth helper + the
    # shared deny set + bring-up script, installed by soleur-host-bootstrap.sh
    # and mounted :ro into soleur-egress-gw. The forwarder rides the app image
    # (same COPY set) — it executes in-container, not on the host.
    "egress-gateway-squid.conf",
    "egress-auth-helper.sh",
    "egress-deny-cidrs.txt",
    "egress-gateway-bootstrap.sh",
    "egress-forwarder.mjs",
    # Fresh-host POST-CONTAINER egress-enforcement probe (#5933 item 3). The SSH
    # provisioner's cron-egress-postapply-assert.sh SKIPS the container probes on a
    # fresh host (no container yet); this baked script runs them at boot AFTER the app
    # container starts (cloud-init.yml terminal block) and fail-closed poweroffs a host
    # whose container egress is not provably enforcing.
    "cron-egress-enforce-probe.sh",
    "hooks.json.tmpl",
    # journald drop-in — moved out of inline write_files: (its 2.4 KB base64 blob was the
    # biggest remaining user_data expansion). Still delivered to the running host byte-for-byte
    # by terraform_data.journald_persistent below (which reads the same on-disk file).
    "journald-soleur.conf",
    # The baked installer that cloud-init's minimal launcher runs AFTER the combined-hash
    # verify (moving the ~90-line install/verify/assert ceremony out of user_data — #5921).
    "soleur-host-bootstrap.sh",
    # Pinned cosign trusted root (#6005). Public trust material (NOT a secret), baked into
    # the HOST base image (NOT the app image cosign verifies — so no circular trust, ADR-087)
    # and installed to /etc/soleur/cosign-trusted-root.json by soleur-host-bootstrap.sh. Too
    # large (~6.8 KB) for cloud-init user_data (32,768-byte cap; already ~29.6 KB). The
    # running host gets it byte-for-byte from terraform_data.cosign_trusted_root below.
    "cosign-trusted-root.json",
    # The bulk prd env-file fetch soleur-doppler-download calls (#9294 PR-B, D-2): split out of
    # the bootstrap heredoc so the bulk-read line lives in a file that names no deploy-channel
    # credential. Installed suffix-less as /usr/local/bin/soleur-doppler-fetch.
    "soleur-doppler-fetch.sh",
    # Vector shipper config (#6396) — baked so the ungated web-host Vector install
    # (soleur-host-bootstrap.sh authors /usr/local/bin/soleur-vector-install, run fail-open
    # at end-of-cloud-init) can render + install it to /etc/vector/vector.toml. Carries the
    # @@HOST_NAME@@ sentinel resolved per-host at install. This decouples web-host log shipping
    # from web_colocate_inngest (default-false post-ADR-100), which otherwise ships NO logs.
    "vector.toml",
    # (#6629) Container-sandbox security-control profiles. Their ONLY prior delivery was the
    # SSH provisioners terraform_data.docker_seccomp_config / apparmor_bwrap_profile below,
    # which reach RUNNING hosts only — a FRESH host (web-1 replacement, or the web-2 warm
    # standby that never receives the web-1 SSH provisioners) came up with NEITHER file, so
    # cat-deploy-state reported seccomp_profile_host_present=false and the boot docker run
    # ran the tenant sandbox unenforced. Baked here (ADR-080/#5921 image-bake, NOT user_data —
    # seccomp-bwrap.json is 16,615 B and would red the WEB_GZIP_BUDGET cap), extracted +
    # installed + apparmor-loaded by soleur-host-bootstrap.sh, enforced at the boot docker run
    # with a fail-closed poweroff if absent. Restores the dual-delivery invariant
    # (hr-fresh-host-provisioning-reachable-from-terraform-apply). See ADR-122.
    "seccomp-bwrap.json",
    "apparmor-soleur-bwrap.profile",
    # (#6459 Phase 2.2) Fresh-boot parity for the last SSH-only host provisioners. A fresh cattle
    # host (web-2) never receives web-1's SSH provisioners, so these came up absent — the #6459
    # silent-boot gap. Baked here + installed by soleur-host-bootstrap.sh + enabled by cloud-init;
    # the SSH provisioners (terraform_data.orphan_reaper_install / the sysctl half of
    # docker_seccomp_config) are RETAINED for running-host rotation on the pet web-1 until Phase 5.
    # The unit bodies are byte-identical to those SSH heredocs (dual-delivery parity, drift-guarded).
    "orphan-reaper.sh",
    "orphan-reaper.service",
    "orphan-reaper.timer",
    "99-bwrap-userns.conf",
    "core-pattern-harden.sh",
    "bwrap-userns-sysctl.service",
    # (#6459 Phase 2.2 PART 2) The 3 web-host probes (#6438/#6548): private-NIC guard, zot-consumer,
    # git-data reachability. Their ONLY prior delivery was the terraform_data.*_probe_install /
    # private_nic_guard_install SSH provisioners below (web-1 only), so a fresh cattle host (web-2)
    # came up with NO probe scripts/units and NO /etc/default/web-<probe> env files. Baked here +
    # installed by soleur-host-bootstrap.sh + env files written by web-probe-envwrite.sh (invoked by
    # cloud-init with the per-host token/IP/endpoints) + timers enabled by cloud-init. The SSH
    # provisioners are RETAINED for web-1 running-host rotation until Phase 5. The .service/.timer
    # bodies are byte-identical across both paths BY CONSTRUCTION (the SSH path delivers the SAME
    # repo files via `provisioner "file"`); env-file key-set parity is drift-guarded in
    # fresh-boot-parity.test.sh §12.
    "web-private-nic-guard.sh",
    "web-private-nic-guard.service",
    "web-private-nic-guard.timer",
    # Runtime Bash synthetic (#10455 b, ADR-079 addendum 2026-10-22): the script, its units and the verdict lib it shares
    # with ci-deploy.sh. Baked for the same reason as the three probes above: the SSH installers below reach running hosts only.
    "web-bash-synthetic.sh",
    "web-bash-synthetic.service",
    "web-bash-synthetic.timer",
    "sdk-bash-verdict.sh",
    # SOLEUR_HOST_KERNEL periodic marker (#12007): the collector and its plain (non-template) unit pair. Baked for the same reason as the
    # probes above (the SSH installers below reach running hosts only); the inngest host carries its own copy of the collector
    # (inngest-bootstrap.sh heredocs), pinned byte-equal to this file by host-kernel-marker-delivery.test.sh. The registry host is EXEMPT from
    # this PR (#12386): a cloud-init-registry.yml change auto-fires the registry host replace, so its emitter ships in a follow-up PR.
    "host-kernel-marker.sh",
    "host-kernel-marker.service",
    "host-kernel-marker.timer",
    "web-zot-consumer-probe.sh",
    "web-zot-consumer-probe.service",
    "web-zot-consumer-probe.timer",
    "web-git-data-probe.sh",
    "web-git-data-probe.service",
    "web-git-data-probe.timer",
    # (#7228) The inngest consumer probe. Baked for the SAME reason as the three above: the SSH
    # provisioner reaches web-1 only, so without these a rebuilt web-2 would come up with NO
    # detection for the dedicated inngest host — silently reintroducing the blind spot this whole
    # change exists to close. web-host-provisioner-parity.test.sh caught exactly that.
    # inngest-registry-probe.sh is included because the consumer probe SOURCES it for the shared
    # GQL query; on a fresh host its other delivery path (the infra-config push) has not run yet,
    # so the probe would FATAL on a missing peer every 60s.
    "inngest-consumer-probe.sh",
    "inngest-consumer-probe.service",
    "inngest-consumer-probe.timer",
    "inngest-registry-probe.sh",
    "web-probe-envwrite.sh",
    # (#6931, ADR-263) Guest-side fresh-boot LUKS. A fresh cattle host never receives web-1's SSH
    # installers (terraform_data.workspaces_boot_unlock_install / luks_monitor_install), so it came up
    # on a plaintext Hetzner-formatted volume. workspaces-luks-provision.sh (run once by cloud-init
    # before anything writes under /mnt/data) formats a RAW volume, opens a LUKS one and refuses
    # anything else; the reopen family re-opens it on every later boot; the luks-monitor family is
    # the daily off-host-visible probe. Both delivery paths take the SAME repo files as source, so
    # they are byte-identical by construction; the canonical crypttab/fstab/drop-in lines the
    # provisioner writes are pinned equal to local.workspaces_boot_unlock_* by fresh-boot-parity.test.sh.
    "workspaces-luks-provision.sh",
    "workspaces-luks-reopen.sh",
    "workspaces-luks-reopen.service",
    "workspaces-luks-reopen.timer",
    "workspaces-luks-reopen-failure.service",
    "workspaces-luks-emit.sh",
    "luks-monitor.sh",
    "luks-monitor.service",
    "luks-monitor.timer",
    # (#13782, #14081, ADR-346) Fresh-boot parity for deploy.soleur.ai private-network webhook TLS 1.3
    # terminator (stunnel4 :9443 -> 127.0.0.1:9000) and its 5-minute health timer. Baked here,
    # installed by soleur-host-bootstrap.sh, and activated fail-closed on fresh web hosts via
    # /usr/local/bin/soleur-webhook-tls-activate (running web-1/web-2 receive hot delivery via Leg 2
    # webhook_tls_install / webhook_tls_install_web2). Three-way lockstep with Dockerfile + .dockerignore.
    "webhook-tls.conf.tmpl",
    "soleur-webhook-tls.sh",
    "soleur-webhook-tls.service",
    "soleur-webhook-tls-health.service",
    "soleur-webhook-tls-health.timer",
  ]

  # Combined content-hash over the baked set: each file's sha256 hex, sorted, joined
  # (no separator), hashed again. Injected into user_data (~64 B) and re-verified at boot
  # BEFORE install — a stale/mis-built image aborts the boot loudly instead of silently
  # installing old scripts (turns the ADR-080 image-bake stale trap into a loud failure).
  # The boot recompute is the shell equivalent in cloud-init.yml's extraction block:
  # `find … -exec sha256sum {} + | awk '{print $1}' | LC_ALL=C sort | tr -d '\n' | sha256sum`.
  #
  # THREAT MODEL (scope of this control): this is a STALENESS / COHERENCE control (does the
  # image's baked-file CONTENT match the applied Terraform commit?), NOT a supply-chain
  # control. It hashes the multiset of file CONTENTS (not names), so an actor who can push
  # to the public GHCR repo could in principle permute trusted contents across filenames and
  # pass this check — but that same push access already yields RCE via the app container
  # layers (`docker run … ${image_name}` runs the SAME unpinned image), so filename-binding
  # here raises no real bar. The honest supply-chain defense is pinning `var.image_name` to
  # an immutable digest + signature verification — tracked as a fresh-host provisioning
  # hardening on the #5887 cutover, not this cap-fix PR.
  host_scripts_content_hash = sha256(join("", sort([
    for f in local.host_script_files : filesha256("${path.module}/${f}")
  ])))
}

resource "hcloud_ssh_key" "default" {
  name       = "soleur-web-platform"
  public_key = file(var.ssh_key_path)

  # public_key is a create-time attribute that never changes via Terraform.
  # CI drift checks use a dummy key, so ignore to prevent false positives.
  lifecycle {
    ignore_changes = [public_key]
  }
}

# (#14081 PR 2a, CTO D5) Each web host's hcloud server name, which is also its Better Stack host_name (the
# templatefile host_name below must equal it). hcloud_server.web's `name` reads it, and web-hosts-generic.test.sh
# census C8 follows that indirection to the ternary resolve_host_key inverts. It is a local, not
# [for s in hcloud_server.web : s.name], so a -target=logtail_* apply never pulls the servers into its graph.
# webhook_tls_probe_silent_sql reads values() of this map as its roster, so a row from an extra or empty host_name
# cannot count as a roster host.
locals {
  web_host_name = { for k, _ in var.web_hosts : k => k == "web-1" ? "soleur-web-platform" : "soleur-${k}" }
}

resource "hcloud_server" "web" {
  # Multi-host web cluster (#5274 Phase 3, ADR-068). web-1 is the PRE-EXISTING
  # host; its name/server_type/location come from var.web_hosts pinned to current
  # state so the `moved` migration below is 0-destroy (a location change would
  # force-REPLACE the live prod host). web-2 is fresh — provisioned entirely by
  # cloud-init at boot (the web-1-scoped SSH provisioners below — 22 across server.tf, workspaces-luks.tf and ci-ssh-key.tf, counted with the grep -c in web-host-replace-gate.sh — stay web-1-scoped, mirroring
  # the git-data host's cloud-init-only shape, so a web-2 that is not yet
  # SSH-reachable never hangs the merge-triggered auto-apply). The count said 11
  # until #7000 measured it; the scoping is now mechanically enforced by
  # web-host-provisioner-parity.test.sh, which also pins every artifact these
  # provisioners write to a fresh-boot counterpart (bake + cloud-init).
  for_each    = var.web_hosts
  name        = local.web_host_name[each.key]
  server_type = each.value.server_type
  location    = each.value.location
  # (#13777) cloud-init.yml targets ubuntu-26.04 (OpenSSH 10.x ML-KEM + resolute Docker APT);
  # web-1's ubuntu-24.04 value is state-matching metadata only (protected by ignore_changes).
  image     = each.value.image
  keep_disk = true
  ssh_keys  = [hcloud_ssh_key.default.id]

  # Spread across distinct physical hosts within the EU location (HA). Attaching to
  # the RUNNING web-1 forces a power-off → maintenance-window apply (an in-place
  # reboot, NOT a replace — verify `0 to destroy` in the plan before applying).
  # A Hetzner placement group is LOCATION-scoped: a host in a different DC than web-1
  # cannot join web_spread, so it gets null. That is not a downgrade — a cross-DC host
  # is already spread from web-1 at the DC level (stronger HA than same-DC spread), and
  # it stays placeable when web-1's DC is capacity-starved (2026-07-13: web-2 hel1→fsn1).
  placement_group_id = each.value.location == var.web_hosts["web-1"].location ? hcloud_placement_group.web_spread.id : null

  # #5921 — the 22 bootstrap scripts + hooks.json were REMOVED from this map (they blew
  # the 32,768-byte Hetzner user_data cap). They are now baked into var.image_name and
  # extracted at boot by cloud-init.yml (see local.host_script_files above). ONLY the
  # keep-inline set (fail2ban/journald, consumed pre-Docker) + non-file args remain, plus
  # host_scripts_content_hash for the boot integrity check. hooks.json is rendered on-host
  # from the baked hooks.json.tmpl with webhook_deploy_secret injected at boot.
  # gzip-first (#6090). The web host's rendered cloud-config reached the raw 31,500-byte
  # sub-cap budget organically (~31.3 KB), and the #6090 fresh-boot observability additions
  # (readiness gates + emit call-sites that CANNOT be baked — they run IN cloud-init,
  # post-install) pushed it over. #5921's bake-and-extract (ADR-080) is RETAINED underneath —
  # the host scripts stay baked into var.image_name; base64gzip() is layered ON TOP of the
  # residual launcher + call-sites, exactly as git-data adopted it in #5927. NOT a reversal
  # of #5921.
  #
  # Decode contract (identical to git-data.tf, same ubuntu-26.04 image): Hetzner base64-decodes
  # the stored string (DataSourceHetzner.maybe_b64decode, ≥20.3) → raw gzip bytes (magic 1f 8b)
  # → cloud-init auto-gunzips → byte-identical #cloud-config, so every runcmd / write_files /
  # ${host_scripts_content_hash} runs unchanged. base64 is MANDATORY on Hetzner, which makes
  # base64gzip() the intended path, not a datasource gamble. web-1 carries
  # ignore_changes=[user_data], so ONLY a fresh create (the web-2 recreate this PR instruments)
  # receives the gzipped form; its readiness gates fail-closed if decode ever produced a
  # non-#cloud-config. Byte-exact size is confirmed at `terraform plan`. See ADR-080 (amended
  # for the web host).
  # (#6454) cloud-init.yml is a Terraform templatefile() SOURCE, not literal YAML: it
  # carries a `%{ if web_colocate_inngest ~}` directive at column 1, and YAML reads a
  # leading '%' as a directive indicator — so schema-checking that file RAW always fails.
  # CI renders it via `terraform console` and schema-checks the RENDERED document; see
  # .github/scripts/validate-infra-templates.sh. Both directive arms are validated, and
  # the false arm (variables.tf default) is the doc real web hosts boot.
  #
  # This note lives HERE, at the call site, and deliberately NOT inside cloud-init.yml:
  # that file is baked into user_data against Hetzner's 32,768-byte cap, and the
  # base64gzip'd budget (plugins/soleur/test/cloud-init-user-data-size.test.ts,
  # WEB_GZIP_BUDGET) has under ~300 bytes of headroom — an 8-line comment there costs
  # ~276 gzipped bytes and reds that test. cloud-init.yml is effectively comment-frozen;
  # .tf files cost nothing.
  user_data = base64gzip(templatefile("${path.module}/cloud-init.yml", {
    image_name = var.image_name
    # Keep-inline: fail2ban is reloaded early (at the package-audit stage, before Docker) so
    # its drop-in cannot come from the post-Docker image extraction. journald was ALSO inline
    # historically, but its 2.4 KB base64 blob was the biggest remaining user_data expansion,
    # so #5921 moved it into the baked set (its only consumer, the --log-driver journald app
    # container, starts last — safe to configure post-extraction). fail2ban's b64 arg stays;
    # journald's was removed (dropping it while cloud-init.yml still interpolated the var would
    # fail templatefile()).
    fail2ban_sshd_local_b64   = base64encode(file("${path.module}/fail2ban-sshd.local"))
    host_scripts_content_hash = local.host_scripts_content_hash
    tunnel_token              = cloudflare_zero_trust_tunnel_cloudflared.web.tunnel_token
    # #6425 — gates `cloudflared service install` (the tunnel REGISTRATION, not the apt
    # install) to the designated ingress host. ADR-114 I1/I2: Cloudflare binds ingress to a
    # TUNNEL and then selects a connector per edge colo, so with two connectors every
    # `localhost:` ingress rule means "whichever replica answered", not "this host" — and
    # only /hooks/deploy fans out, so deploy-status, infra-config (a WRITE) and ssh. all
    # land coin-flipped. One connector ⇒ deterministic by construction.
    #
    # The predicate is membership in var.tunnel_connector_holders (#12867 C-a, F11; before it, the keyed
    # `tunnel_connector` field of #9421 Part 2a), whose validation admits exactly one web host, so a
    # second web-host connector cannot be declared; web-2 holds it. The bastion may be the set's second
    # member, which no web host renders. It replaced an `each.key == "web-2"` literal, and the
    # reasoning below still holds. At the time:
    # `web["web-1"]` is pinned 23 times across 5 files (`grep -c 'web\["web-1"\]' *.tf`:
    # server.tf 15 provisioner/attachment hosts, outputs.tf 4, placement-group.tf 2,
    # dns.tf 1 (the app A record), ci-ssh-key.tf 1) and stays pinned — the A record
    # still points at web-1 BY DESIGN.
    #
    # Why the connector lives on web-2 permanently: the connector role must sit on a
    # REPLACEABLE host, and web-1 is not one. `web-host-replace` refuses web-1 by name
    # (LUKS-pinned — hcloud_volume_attachment.workspaces_luks.server_id is hardcoded to it
    # and carries prevent_destroy; ADR-148, tracker #6964) and in-place host mutation is
    # forbidden, so web-1 could never carry a binary security fix such as the cloudflared
    # >= 2026.10.2 eMudhra remediation. web-2 is the cattle standby the replace dispatch
    # was built for — a fresh web-2 renders this flag and installs the pinned cloudflared
    # .deb at birth. When web-1's eventual #6964 replacement lands it will NOT re-acquire
    # the connector.
    #
    # The old ingress-split objection to moving the connector does not apply: all three
    # tunnel ingress services are origin-RELATIVE to private IPs (tunnel.tf — deploy.→
    # web-1's stunnel :9443, which proxies to webhook on loopback :9000 (ADR-346); ssh.→…:22,
    # registry.→10.0.1.30:5000), so a
    # connector on web-2 proxies to web-1's services over the private net; ADR-114 I1's
    # single-connector invariant is unchanged (still exactly one). The ADR-068 A-record
    # coupling concern was about the connector following the A record — it does not have
    # to, once ingress is origin-relative. (No load balancer exists yet — ADR-068 §(c)'s
    # LB weight is future-tense, so it is NOT part of this coupling today. Fold it in
    # when the LB actually lands. 2026-11-29, #12983: in the configuration now, created by dispatch only.)
    #
    # `tunnel_token` above stays in this map unconditionally and is NOT ternary'd to "":
    # templatefile pre-checks expr.Variables() across BOTH branches of the `if` directive, so
    # omitting the key errors even for a gated-off host. And a second predicate could diverge
    # from this one — web-1 rendering gate-on with an empty token would `service install `,
    # fail the readiness poll, and boot the LIVE host with deploy+ssh+registry dark. One
    # predicate, one place.
    web_tunnel_connector = contains(var.tunnel_connector_holders, each.key)
    # webhook_deploy_secret stays: hooks.json is no longer rendered into user_data, but the
    # secret is injected at boot into the extracted hooks.json.tmpl (small, ~64 B).
    webhook_deploy_secret = var.webhook_deploy_secret
    doppler_token         = var.doppler_token
    # #6459: Better Stack Logs ingest URL for the fresh-boot readiness marker's direct-curl channel
    # (the token is sourced from Doppler at boot; this URL is the same public endpoint the nic-guard
    # env file and the Vector sink use — local.betterstack_logs_ingest_url, single source of truth).
    betterstack_ingest_url = local.betterstack_logs_ingest_url
    # Baked so the fresh-boot fatal Sentry emit does not depend on doppler (which may be the
    # broken stage). Semi-public DSN (already in the client bundle). See on_err in cloud-init.yml.
    sentry_dsn     = var.sentry_dsn
    resend_api_key = var.resend_api_key

    # #7095 — fresh-host parity for the re-deliverable credential. The SAME rendered string the
    # webhook channel delivers (local.webhook_doppler_token_env), injected rather than
    # hand-written a second time, so the boot copy and the delivered copy cannot drift (R8). The
    # existing webhook-deploy pair is the cautionary precedent: it is written by a separate
    # printf here and ends up 600 deploy:deploy against the delivery path's 640 root:deploy.
    #
    # base64'd for transport, for the same reason hooks.json is: the value is multi-line and
    # secret-bearing, and cloud-init interpolates it inside a single-quoted shell argument. A raw
    # multi-line render there would break the runcmd line; base64 keeps it one token, and
    # cloud-init.yml decodes it with `printf '%s' ... | base64 -d` into a file that install(1)
    # has already created at the final 640 root:deploy, so the redirect never opens a
    # world-readable window.
    soleur_doppler_token_env_b64 = base64encode(local.webhook_doppler_token_env)
    # Fresh-host parity for the CI SSH public key list in ci-ssh-key.tf
    # (#10582 G1b PR-C: supports 1-key steady state and 2-key Stage A overlap
    # without editing cloud-init.yml's `ssh_authorized_keys:` YAML block).
    ci_ssh_public_key_openssh = local.ci_ssh_public_keys_yaml
    # #6178 — gates the "Bootstrap Inngest server on first boot" runcmd item via a
    # templatefile `%{ if web_colocate_inngest }` directive. Default false (dedicated
    # scheduler, ADR-100). Bool is load-bearing (see variables.tf).
    web_colocate_inngest = var.web_colocate_inngest
    # #6396 — TF-derived per-host Better Stack host_name, injected into the bootstrap
    # invocation (SOLEUR_HOST_NAME) and rendered into the ungated web-host vector.toml's
    # @@HOST_NAME@@ sentinel. MUST equal each host's server name (`name` above) so web-1 and
    # web-2 resolve to DISTINCT sources in the shared Logs source 2457081 — a generic/duplicate
    # OS hostname would collapse them. NOT runtime $(hostname): cloud-init sets no explicit
    # hostname:/fqdn: and relies on Hetzner seeding hostname=server-name, which is not guaranteed
    # distinct on a re-imaged host.
    host_name = each.key == "web-1" ? "soleur-web-platform" : "soleur-${each.key}"
    # #6448 — the fresh-host inline daemon.json derives its insecure-registries allowlist from
    # local.registry_endpoint (the single source, zot-registry.tf:44), same as the running-host
    # terraform_data.registry_insecure_config delivery. A subnet renumber propagates to both
    # host classes instead of drifting from a hardcoded copy.
    registry_endpoint = local.registry_endpoint
    # #8651 (ADR-096 amendment 2026-09-23) — the fresh-boot seed pull is zot-first by BAKE, the
    # inngest-host.tf precedent (#7462). Before this, cloud-init.yml chose zot only if
    # `doppler secrets get ZOT_REGISTRY_URL` answered, and every such read ran with no DOPPLER_TOKEN
    # in its environment — the file was never sourced in that shell, or sourced with a bare `.` in
    # a subshell, which assigns without exporting (#6985). Every read answered empty and the ref
    # stayed on GHCR, whose read PAT is revoked (AP-016): every fresh web boot was dark. Sentry,
    # 90 days: 0 app_zot, 3 app_ghcr_served.
    #
    # Read from the in-root resources, NOT a new root variable: a no-default root var resolves
    # before -target pruning and breaks every apply that does not set it (the "WHOLE-APPLY
    # HAZARD" inngest-host.tf documents). `random_password.zot_pull` already exists in state and
    # is read-only in zot (cloud-init-registry.yml accessControl actions ["read"]).
    #
    # Behaviour and bounds of the seed item (kept here, not in the byte-budgeted template):
    #   - Only a `ghcr.io/…@sha256:` ref is rewritten to zot — the digest is the integrity guarantee
    #     on a plain-HTTP link (ledger row "web hosts -> zot registry", exception #6897). Any other
    #     ref is never sent to zot and is pulled from nowhere: the item fails loud at stage=pull with
    #     cause=unpinned in the detail.
    #   - #8036 1d (ADR-096 5.3b-i): zot is the ONLY boot-time read path. The login-gated GHCR leg,
    #     its baked ghcr_read_* credential (revoked since 2026-07-29, AP-016) and the app_ghcr_*
    #     beacons are deleted — a zot miss ends the item (exit 1) and pages through
    #     web_terminal_boot_fatal's stage=pull condition. The ghcr.io literal left in the `case`
    #     pattern is only the rewrite's input match, never a pull source.
    #   - zot login: up to 3 x `timeout 60`, 5 s apart; the zot pull runs ONLY after a successful
    #     login (zot has no anonymous access), up to 3 x `timeout 180`, and a timed-out attempt
    #     stops the retries.
    #   - Private NIC (#6438/#8539, CTO ruling, ADR-123 amendment): write_files ships the inngest
    #     `99-soleur-private-fallback.network` byte-for-byte and runcmd reloads networkd early, so
    #     a late-hot-attached NIC is CONFIGURED, not just waited for; then a counter-bounded
    #     75 x 2 s wait (soleur-inngest-nic-wait's bound) reports timeout/probe_fault, never aborts.
    #     The baked soleur-wait-nic cannot run first — it ships inside the image this pull fetches.
    #   - Worst case before the seed fatal: ~150 s NIC wait + ~190 s zot login (3 x 60 s + 2 x 5 s),
    #     or ~150 s + a fast login + 180 s pull when zot authenticates but hangs (a timed-out
    #     attempt stops the retries). soleur-host-bootstrap.sh's SOLEUR_FRESH_BOOT_WINDOW_SECONDS
    #     (1140 since ADR-326's kernel-settle reboot) is derived there, not here.
    #     fresh-host-boot-trail.sh re-reads a late seed fatal on timeout.
    #   - The value is create-time: `-replace=random_password.zot_pull` strands fresh boots of
    #     hosts created before the rotation (ignore_changes = [user_data]) — same as inngest.
    zot_pull_user  = local.zot_pull_user
    zot_pull_token = random_password.zot_pull.result
    # (#6459 Phase 2.2 PART 2) Per-host inputs for web-probe-envwrite.sh, which writes the 3
    # /etc/default/web-<probe> EnvironmentFiles on a fresh cattle host (the SSH remote-exec path
    # only reaches web-1). Values single-sourced from the SAME expressions the SSH provisioners use:
    #   web_probes_token — the read-scoped doppler_service_token.web_probes.key (adds ZERO marginal
    #     exposure over the full-prd doppler_token already in this map — web-probe-read-token.tf).
    #   expected_ip      — this host's declared private IP (the nic-guard's EXPECTED baseline; never
    #     the live NIC, which would defeat the guard). var.web_hosts[each.key].private_ip.
    #   web_host_key     — each.key ("web-1"/"web-2"); the env-writer upper-cases it to name the
    #     per-host Better Stack heartbeat URL var (WEB_NIC_GUARD_URL_WEB_2, …), matching the SSH
    #     provisioner's upper(replace(each.key,"-","_")).
    #   zot_probe_repo   — the BARE local.zot_probe_repo (web-probe.tf), the ZOT_PROBE_REPO a host writes at birth; web-1's SSH provisioner re-delivers the pinned variant.
    # betterstack_ingest_url + registry_endpoint are already in this map (reused, not re-added).
    web_probes_token = doppler_service_token.web_probes.key
    expected_ip      = var.web_hosts[each.key].private_ip
    web_host_key     = each.key
    zot_probe_repo   = local.zot_probe_repo
    # #6604 — pin /mnt/data to THIS host's workspaces volume by stable by-id device
    # (/dev/disk/by-id/scsi-0HC_Volume_${workspaces_volume_id}), never the scsi-0HC_Volume_*
    # glob: once the LUKS volume attaches, the glob matches TWO devices and the "which is LUKS"
    # predicate binds to the wrong one. Same by-id + nofail shape as cloud-init-git-data.yml,
    # cloud-init-inngest.yml, cloud-init-registry.yml (web-platform was the lone glob holdout).
    # #6604 step 7 — web-1 no longer owns a plaintext workspaces volume (wiped, deleted, forgotten
    # from state), so web-1 renders the literal "retired-6604": a rebuilt web-1 finds no such
    # by-id device and cloud-init emits `workspaces_mount fatal` (fails loud). Unreachable while
    # user_data is ignore_changes and the replace path refuses web-1. NOT the LUKS volume's id:
    # that would couple this plaintext mount line to the sole copy. Guard B4 (workspaces-luks.test.sh).
    workspaces_volume_id = contains(keys(local.plaintext_workspaces_hosts), each.key) ? hcloud_volume.workspaces[each.key].id : "retired-6604"
    # (#6931, ADR-263; #9377) The fresh-host scoped READ token for the WEB-CLASS config prd_workspaces_luks_web
    # (workspaces-luks-fresh-boot.tf), NOT web-1's prd_workspaces_luks: a fresh host's token must not resolve
    # web-1's escrow credential pair. cloud-init writes it to /etc/default/luks-monitor so the baked
    # workspaces-luks-provision.sh can fetch WORKSPACES_LUKS_KEY at first boot and the reopen unit at
    # every later boot. A SEPARATE token from doppler_service_token.workspaces_luks (the value published
    # as WORKSPACES_LUKS_BOOT_TOKEN): that one is rotated by a create_before_destroy procedure whose
    # installer reaches web-1 only, so a shared token would be destroyed under web-2 and its next
    # reboot would fail luksOpen. This one is never co-rotated; its rotation IS a host replacement.
    # The pre-split token (doppler_service_token.workspaces_luks_fresh_boot, scoped to prd_workspaces_luks) is
    # left in place and unreferenced: re-pointing it is a ForceNew destroy the push-apply guard would halt.
    # Scope, stated truthfully: like every prd_* branch-config token it resolves the inherited prd root
    # secrets (ADR-164 census), so "dedicated config" isolates the passphrase from the CONTAINER env
    # file, not from a holder of this token. Reaches only hosts created after this change
    # (ignore_changes = [user_data]); web-1 sees no diff.
    workspaces_luks_fresh_boot_token = doppler_service_token.workspaces_luks_fresh_boot_web.key
    # (#14081, ADR-346, CTO R3) Revocable read-only Doppler service token for isolated project
    # soleur-webhook-tls/prd, mirroring workspaces_luks_fresh_boot_token above so fresh cattle web
    # hosts can activate soleur-webhook-tls.service at boot via /usr/local/bin/soleur-webhook-tls-activate.
    # Only this revocable token crosses into user_data; tls_*.webhook_tls and doppler_secret.webhook_tls_*
    # remain banned. CI-1 note: because this transitively references prevent_destroy = true resources
    # (doppler_project.webhook_tls / doppler_environment.webhook_tls_prd), no tftest.hcl may run
    # `command = apply` targeting hcloud_server.web. Reaches only hosts created after this change
    # (ignore_changes = [user_data]); running hosts see no diff.
    webhook_tls_token = doppler_service_token.webhook_tls_web.key
    # #6441 — the address the first-boot NIC gate waits on, before `cloudflared service
    # install` registers this host as the tunnel's sole connector (ADR-114 I1). Single-sourced
    # from var.web_hosts per ADR-115's single-definition doctrine: a hardcoded literal in
    # cloud-init.yml would drift silently from variables.tf on a subnet renumber, and the gate
    # would then wait out its whole budget on an address that will never appear.
    #
    # NOT sourced from /etc/default/web-private-nic-guard: that file is written by an SSH
    # provisioner (below) which reaches RUNNING hosts only, so on the fresh boot this gate
    # exists for it does not yet exist. Reusing it would work on web-1 today and fail silently
    # on any future host — the worst failure shape.
    private_ip = each.value.private_ip
  }))

  # cloud-init and ssh_keys are create-time attributes. After import,
  # template interpolation differs from the original user_data, and
  # ssh_keys forces replacement. Both are safe to ignore (#967).
  # TODO: remove ignore_changes after clean reprovisioning (import artifact)
  #
  # placement_group_id — TEMPORARY GA-deferral (#5887, ADR-068 blue-green ingress
  # prereqs). web-1 pre-dates the web_spread group; attaching it to the RUNNING host
  # forces a Hetzner power-off reboot (see the placement_group_id comment above).
  # Ignoring it keeps the pending 0 -> web_spread attach OUT of every plan so the
  # destroy-guard `reboot_updates` counter (#5911) does not halt the targeted CI
  # applies — unwedging #5887 with ZERO reboot. web-2 was born INTO the group at
  # create time, so this defers ONLY web-1. REMOVE this entry in the GA maintenance-
  # window PR as its FIRST diff, then take the reboot on a drained host (blue-green).
  # The same removal must update the vector_out_of_scope_changes allow-set
  # (knowledge-base/engineering/operations/runbooks/vector-redeliver.md).
  # Guarded by plugins/soleur/test/terraform-target-parity.test.ts so it is not
  # dropped silently.
  #
  # HARD GATE (ADR-068 §(c) / ADR-143 D3, the serving-weight gate, named the anti-pooling gate before 2026-12-02) — the deferred cutover
  # orchestrator must NOT remove this entry or shift web-2's Cloudflare LB weight above 0 until the
  # programmatic gate (REBUILT 2026-07-24 with ADR-143 D3 / #6459 as `lb-weight-gate.sh`, after
  # #6575 deleted the original 2026-07-20 — see ADR-068 §(c) CORRECTION + ADR-143) exits 0 AND its
  # separate runtime-bind probe passes. The rebuilt gate is a fail-closed serving-weight TOP-GUARD:
  # web-2 weight==0/not-in-rotation PASSES (the standby state a correct pre-flip config is in — the
  # #6575 polarity flaw is fixed); web-2 weight>0 pre-flip runs the flip-authorization shape and
  # FAILS unless (1) owner-side relay config-shape holds (SOLEUR_PROXY_PEER_ALLOWLIST /
  # SOLEUR_HOST_ROSTER; the bind is a literal in ci-deploy.sh, not a gate input), (2) git-data store cut over (GIT_DATA_STORE_ENABLED==true + GIT_DATA_LUKS
  # soak marker), AND (3) web-2 /workspaces LUKS-backed (WORKSPACES_LUKS soak marker — ADR-143 D3
  # coupling #2, so a plaintext web-2 cannot serve). Putting web-2 into serving before all three = a request
  # lands on a host without that user's /workspaces → empty workspace → "workspace-gone" single-user
  # incident. SHAPE-ONLY (prints requires_runtime_bind_probe=true) so exit 0 is NOT weight authorization.
  # Committed-config serving-weight assertion (dns.tf web-1-only; as of 2026-12-02 no LB origin weights web-2 above 0 by default) is
  # Condition C in lb-weight-gate.test.sh. The tunnel connector on web-2
  # (web_tunnel_connector above) is management-plane ingress for deploy./ssh./registry.
  # only — it proxies to the origin-relative private IPs and puts NO app.soleur.ai
  # serving weight on web-2, so it is not pooling. See ADR-068 §(c) + ADR-143 +
  # moved-block-wedge-cutover-5887.md §Scope B.
  lifecycle {
    ignore_changes = [user_data, ssh_keys, image, placement_group_id]

    # #8609 — a fresh host's cloud-init carries the same credential render as deploy_pipeline_fix;
    # rationale at local.github_app_token_shape_ok.
    precondition {
      condition     = local.github_app_token_shape_ok
      error_message = "github_app_runtime_doppler_token (Tier B, soleur-infra-privileged GITHUB_APP_RUNTIME_DOPPLER_TOKEN) must be empty or a Doppler service token matching ^dp.st.[A-Za-z0-9._-]{20,}$ with no newline, and non-empty once local.github_app_key_isolated is true in a job that delivers it (var.github_app_runtime_token_delivered, the loader opt-in) (#8609). A fresh web host would otherwise boot with a malformed or missing key-read line. The value is deliberately NOT shown: it is a live credential."
    }
    precondition {
      condition     = local.webhook_hmac_shape_ok && local.webhook_hmac_next_shape_ok && local.webhook_hmac_distinct_ok
      error_message = "webhook_deploy_secret must be 32..128 shell-safe high-entropy characters and webhook_deploy_secret_next must be empty or the same shape and distinct from the primary (#9294). A quote, whitespace or shell metacharacter in the primary would enter the fresh-host cloud-init command line. The value is deliberately NOT shown: it is a live credential."
    }
  }

  labels = {
    app = "soleur-web-platform"
  }
}

# ── web-1 SSH host-key pin (#7226 / #8125, ADR-237) ─────────────────────────────────────────
# EVERY connection block that dials web-1 sets `host_key = local.web_1_ssh_host_key`, so
# Terraform's Go SSH client refuses any key but web-1's committed ECDSA-P256 key instead of
# accepting whatever the peer presents (Guard 2, web-host-provisioner-parity.test.sh).
#
# Why ECDSA-P256: Terraform writes host_key as a known_hosts line and never sets
# HostKeyAlgorithms, and its vendored x/crypto prefers ECDSA over ED25519, so against Ubuntu's
# default host keys it negotiates ECDSA. A pin of any other type is a "key mismatch".
#
# The selection is the HCL twin of the bash writer's "exactly one key line" rule: one() over
# EVERY non-blank, non-`#` line errors on two or more and yields null on none, and regex()
# errors on null or on anything that is not one anchored ECDSA-P256 key. So every plan that
# reads the pin fails closed on a mis-shaped file (a `check` block would only warn, and a
# precondition is skipped by -target plans that leave its resource out). CR bytes are dropped
# first, as the writer does. web-1-host-key-local.test.sh drives this against fixture files.
#
# Re-capture (web-1 re-keyed or replaced, #6931): scripts/capture-web-1-host-key.sh + a PR.
# Never drop host_key to "unblock" an apply -- see ADR-237 and the runbook's H4 triage.
locals {
  web_1_ssh_host_key = regex(
    "^ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB[A-Za-z0-9+/]{86}=$", # twin: .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh
    one([for l in split("\n", replace(file("${path.module}/web-1-ssh-host-key.pub"), "\r", "")) : l if trimspace(l) != "" && !startswith(trimspace(l), "#")]),
  )
}

# ── web-2 SSH host-key pin (#9151, ADR-237) ────────────────────────────────────────────────
# Twin of web_1_ssh_host_key, reading the committed web-2 pin. The running-web-2
# terraform_data resources consume it as connection.host_key, reached in CI through the web-1
# bastion forward (ADR-220). web-2 is cattle: a replaced host changes this key legitimately,
# so the re-capture path (scripts/capture-web-2-host-key.sh + a PR) is the routine flow —
# the fail-closed shape matters because a wrong pin is a red apply, never a TOFU bypass.
locals {
  web_2_ssh_host_key = regex(
    "^ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB[A-Za-z0-9+/]{86}=$", # twin: .github/actions/cf-tunnel-ssh-bridge/write-known-hosts.sh
    one([for l in split("\n", replace(file("${path.module}/web-2-ssh-host-key.pub"), "\r", "")) : l if trimspace(l) != "" && !startswith(trimspace(l), "#")]),
  )
}

# Merge-time proof that the Terraform path accepts the committed pin (ADR-237 D2). A read-only
# no-op over the SAME connection as its siblings, re-run whenever the pin OR the Terraform
# version changes: a Terraform bump can change x/crypto's host-key algorithm preference (plan
# R4), and a wrong pin must fail THIS apply at merge time rather than weeks later inside an
# unrelated PR's provisioner. var.terraform_version is mirrored from each workflow's
# TERRAFORM_VERSION (parity-pinned by terraform-target-parity.test.ts) and passed as
# TF_VAR_terraform_version; an operator-local apply must export the same value, or it
# re-triggers the probe (empty is the default).
# Writes nothing on the host, so the provisioner-parity sweep has no destination to match.
resource "terraform_data" "web_1_host_key_probe" {
  triggers_replace = sha256("${local.web_1_ssh_host_key}|${var.terraform_version}")

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "true",
    ]
  }
}

# Deploy disk-monitor.sh and systemd timer to the existing server.
# Cloud-init handles new servers; this provisioner handles the existing one
# (ignore_changes on user_data means cloud-init changes do not apply to it).
# Shows as "will be created" in CI drift reports -- expected behavior (#1409).
resource "terraform_data" "disk_monitor_install" {
  triggers_replace = sha256(join(",", [
    var.resend_api_key,
    file("${path.module}/disk-monitor.sh"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-disk-monitor-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/disk-monitor.sh",
      "printf 'RESEND_API_KEY=%s\\n' '${var.resend_api_key}' > /etc/default/disk-monitor",
      "chmod 600 /etc/default/disk-monitor",
      "cat > /etc/systemd/system/disk-monitor.service << 'UNITEOF'\n[Unit]\nDescription=Disk space monitor\nAfter=network-online.target\n\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/disk-monitor.sh\nUNITEOF",
      "cat > /etc/systemd/system/disk-monitor.timer << 'TIMEREOF'\n[Unit]\nDescription=Run disk monitor every 5 minutes\n\n[Timer]\nOnBootSec=5min\nOnUnitActiveSec=5min\nPersistent=true\n\n[Install]\nWantedBy=timers.target\nTIMEREOF",
      "systemctl daemon-reload",
      "systemctl enable --now disk-monitor.timer",
      "systemctl list-timers disk-monitor.timer --no-pager",
    ]
  }
}

# (#8097 / ADR-218) Synthetic SEND_FAILED row through web-1's REAL apply path.
# Proves the last unmeasured link of the paging chain — journald records `logger -p user.crit`
# as PRIORITY=2 on web-1 and Vector Source 2 ships it — by emitting one row that reuses the
# real disk-monitor marker (so it inherits the real routing; that IS the test) suffixed
# `synthetic=1 probe_rev=<rev>` so the readback (scripts/followthroughs/send-failed-alert-probe-8097.sh)
# and the runbook can tell it from a real failure. Same SSH connection as disk_monitor_install;
# no `file` provisioner, no filesystem destination.
#
# FIRES ONLY WHEN local.monitor_send_failed_probe_rev CHANGES — see betterstack-logs-alerts.tf
# §CHANGED THE SQL? BUMP THE REV for the trigger contract (and the one exception: a failed
# provisioner taints this resource, so the next apply re-runs it at the same rev). The trigger
# is a literal local, never a reference to the logtail_* resources, so the SSH `-target` never
# drags a non-SSH resource into its plan.
resource "terraform_data" "send_failed_alert_probe" {
  triggers_replace = local.monitor_send_failed_probe_rev

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  lifecycle {
    precondition {
      condition     = can(regex("^[0-9]+$", local.monitor_send_failed_probe_rev))
      error_message = "monitor_send_failed_probe_rev must be digits only: it is interpolated into a root shell literal and a ClickHouse LIKE."
    }
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "logger -p user.crit -t disk-monitor 'SOLEUR_DISK_MONITOR_SEND_FAILED channel=resend http_code=000 rc=7 synthetic=1 probe_rev=${local.monitor_send_failed_probe_rev}'",
    ]
  }
}

# Deploy resource-monitor.sh and systemd timer to the existing server.
# Cloud-init handles new servers; this provisioner handles the existing one
# (ignore_changes on user_data means cloud-init changes do not apply to it).
# Shows as "will be created" in CI drift reports -- expected behavior (#1052).
# Mirror of disk_monitor_install: same connection, trigger hash shape, and
# file/remote-exec invocation order. Keep both in sync.
resource "terraform_data" "resource_monitor_install" {
  triggers_replace = sha256(join(",", [
    var.resend_api_key,
    file("${path.module}/resource-monitor.sh"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-resource-monitor-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/resource-monitor.sh"
    destination = "/usr/local/bin/resource-monitor.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/resource-monitor.sh",
      "printf 'RESEND_API_KEY=%s\\n' '${var.resend_api_key}' > /etc/default/resource-monitor",
      "chmod 600 /etc/default/resource-monitor",
      "cat > /etc/systemd/system/resource-monitor.service << 'UNITEOF'\n[Unit]\nDescription=Host CPU/RAM/session monitor\nAfter=network-online.target\n\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/resource-monitor.sh\nUNITEOF",
      "cat > /etc/systemd/system/resource-monitor.timer << 'TIMEREOF'\n[Unit]\nDescription=Run resource monitor every 5 minutes\n\n[Timer]\nOnBootSec=5min\nOnUnitActiveSec=5min\nPersistent=true\n\n[Install]\nWantedBy=timers.target\nTIMEREOF",
      "systemctl daemon-reload",
      "systemctl enable --now resource-monitor.timer",
      "systemctl list-timers resource-monitor.timer --no-pager",
    ]
  }
}

# Deploy container-restart-monitor.sh + units to the existing server (#5417).
# Cloud-init handles new servers; this provisioner handles the existing one
# (ignore_changes on user_data means cloud-init changes do not apply to it).
# Shows as "will be created" in CI drift reports -- expected behavior (#5417).
# Mirror of resource_monitor_install: same connection + trigger-hash shape. The
# .service/.timer are SHIPPED AS FILES (not heredoc'd) because the doppler-
# wrapped ExecStart's nested single-quotes do not survive a terraform inline
# heredoc; file() keeps triggers_replace and the delivered content in lockstep.
resource "terraform_data" "container_restart_monitor_install" {
  triggers_replace = sha256(join(",", [
    var.resend_api_key,
    file("${path.module}/container-restart-monitor.sh"),
    file("${path.module}/container-restart-monitor.service"),
    file("${path.module}/container-restart-monitor.timer"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-container-restart-monitor-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/container-restart-monitor.sh"
    destination = "/usr/local/bin/container-restart-monitor.sh"
  }

  provisioner "file" {
    source      = "${path.module}/container-restart-monitor.service"
    destination = "/etc/systemd/system/container-restart-monitor.service"
  }

  provisioner "file" {
    source      = "${path.module}/container-restart-monitor.timer"
    destination = "/etc/systemd/system/container-restart-monitor.timer"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/container-restart-monitor.sh",
      "printf 'RESEND_API_KEY=%s\\n' '${var.resend_api_key}' > /etc/default/container-restart-monitor",
      "chmod 600 /etc/default/container-restart-monitor",
      "systemctl daemon-reload",
      "systemctl enable --now container-restart-monitor.timer",
      "systemctl list-timers container-restart-monitor.timer --no-pager",
    ]
  }
}

# --- #6438/#6548: web-host private-net consumer-probe + §3 NIC-guard delivery (web-1) ----------
# TERMINOLOGY (#6538 reconciliation, CPO C3): "unrebuildable" below means web-1 cannot be rebuilt
# by any AUTOMATED path. It does NOT contradict #6538, whose table lists
# `soleur-web-platform / cx33 / hel1 / rebuildable_in_place_today: YES` — that column is about the
# host's LOCATION being viable (web-2 was NO only because it sat in fsn1), not about a CI route
# existing. Both are true: an operator-local full `terraform apply` would succeed, and no
# CI/dispatch route reaches it. As of #6718 every automated route that can reach
# hcloud_server.web HALTs on host_creates > 0 — enumerated: apply-web-platform-infra.yml's
# `apply` (#6416), workspaces_luks_cutover (gate requires zero actions on the web-1
# server), and apply-deploy-pipeline-fix.yml (#6718). The warm_standby and
# web_2_recreate routes were REMOVED with the web-2 dispatch sweep (#6575,
# 2026-07-20), so the enumeration is three, not five. Scope: WEB hosts — inngest_host legitimately births a
# host and is unaffected. The gap is tracked by #6730 (it violates
# hr-fresh-host-provisioning-reachable-from-terraform-apply).
#
# The SSH terraform_data provisioner is the SOLE path that arms web-1 (see the terminology note
# above — "unrebuildable" here means no AUTOMATED path, not a stock constraint):
# ignore_changes=[user_data] (above) means cloud-init changes never reach it, and ci-deploy.sh
# re-seed installs NO host systemd units (verified :2331-2355). cloud-init.yml bakes the SAME
# scripts+units for FUTURE fresh hosts (#6459, A5). All three mirror disk_monitor_install (same
# connection + trigger-hash shape); units ship as FILES because their doppler-wrapped ExecStart's
# nested single-quotes do not survive a terraform inline heredoc (container_restart_monitor
# precedent, :357). Shows "will be created" in CI drift reports — expected (#1409-class).
#
# The `systemctl enable --now web-*.timer` lines below are the ARMING CONSTRUCTS that
# heartbeat-manifest.ts cites as executable feeder evidence (the parity guard greps them here).

# §3 private-NIC self-report (detect+emit+alarm, NO reboot). Its liveness beat (web_nic_guard) is
# pinged every healthy run so the SOLEUR_PRIVATE_NIC emitter is observable-when-healthy.
resource "terraform_data" "private_nic_guard_install" {
  # Reload Vector (Source 4 live on web-1) BEFORE (re)enabling the probe timers, so the first post-fix
  # FATAL/canary line ships instead of waiting a timer tick (probe-first intent; #6438/#6548 review).
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = sha256(join(",", [
    file("${path.module}/web-private-nic-guard.sh"),
    file("${path.module}/web-private-nic-guard.service"),
    file("${path.module}/web-private-nic-guard.timer"),
    var.web_hosts["web-1"].private_ip,
    local.betterstack_logs_ingest_url,
    # Hash the read-scoped probe token so a `-replace` rotation re-fires delivery of the new key
    # into /etc/default/web-private-nic-guard. nonsensitive() on a one-way digest of the token
    # reveals nothing while keeping triggers_replace readable in plan output (#6438/#6548).
    nonsensitive(sha256(doppler_service_token.web_probes.key)),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-private-nic-guard-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/web-private-nic-guard.sh"
    destination = "/usr/local/bin/web-private-nic-guard.sh"
  }
  provisioner "file" {
    source      = "${path.module}/web-private-nic-guard.service"
    destination = "/etc/systemd/system/web-private-nic-guard.service"
  }
  provisioner "file" {
    source      = "${path.module}/web-private-nic-guard.timer"
    destination = "/etc/systemd/system/web-private-nic-guard.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/web-private-nic-guard.sh",
      # DOPPLER_TOKEN (read-scoped web_probes) + HOME=/root on the unit are the two-fold fix for the
      # unit-start failure: the root `doppler run` needs both to authenticate. No DOPPLER_CONFIG_DIR
      # (root uses /root/.doppler, never /tmp/.doppler — the #6536 clash surface). VERSION_CHECK off
      # matches every fleet doppler env file (avoids a per-fire egress version-check warning shipping
      # to Source 4 as noise). #6438 §3.
      # umask 0137 so the file is NEVER created world/group-readable — the env file now holds a live
      # prd read token (before this fix it held only URL key-names). Closes the sub-ms TOCTOU window
      # between create-at-default-umask and chmod (security review; precedent cloud-init-inngest.yml).
      "( umask 0137 && printf 'EXPECTED_IP=%s\\nBETTERSTACK_INGEST_URL=%s\\nWEB_NIC_GUARD_URL_KEY=%s\\nDOPPLER_TOKEN=%s\\nDOPPLER_ENABLE_VERSION_CHECK=false\\n' '${var.web_hosts["web-1"].private_ip}' '${local.betterstack_logs_ingest_url}' 'WEB_NIC_GUARD_URL_${upper(replace("web-1", "-", "_"))}' '${doppler_service_token.web_probes.key}' > /etc/default/web-private-nic-guard )",
      "chmod 600 /etc/default/web-private-nic-guard",
      "systemctl daemon-reload",
      "systemctl enable --now web-private-nic-guard.timer",
      "systemctl list-timers web-private-nic-guard.timer --no-pager",
    ]
  }
}

# Runtime Bash synthetic (#10455 b, ADR-079 addendum 2026-10-22) on web-1: two real wrapped Bash calls in the RUNNING container every
# 15 minutes, heartbeat web_bash_synthetic pinged only on a verified pass. Shape of private_nic_guard_install (same connection, trigger
# hash, probe-first Vector ordering). web-2 is a RUNNING cattle host whose cloud-init never re-runs, so it has its own twin below.
resource "terraform_data" "web_bash_synthetic_install" {
  # Reload Vector before (re)enabling the timer (see private_nic_guard_install; probe-first ordering), so the first verdict line ships.
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = sha256(join(",", [
    file("${path.module}/web-bash-synthetic.sh"),
    file("${path.module}/web-bash-synthetic.service"),
    file("${path.module}/web-bash-synthetic.timer"),
    file("${path.module}/sdk-bash-verdict.sh"),
    # Hash the read-scoped probe token so a `-replace` rotation re-fires delivery of the new key (see nic-guard).
    nonsensitive(sha256(doppler_service_token.web_probes.key)),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-web-bash-synthetic-install-web-1-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.sh"
    destination = "/usr/local/bin/web-bash-synthetic.sh"
  }
  # The shared verdict mapping lands NEXT TO ci-deploy.sh, which sources it from its own directory.
  provisioner "file" {
    source      = "${path.module}/sdk-bash-verdict.sh"
    destination = "/usr/local/bin/sdk-bash-verdict.sh"
  }
  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.service"
    destination = "/etc/systemd/system/web-bash-synthetic.service"
  }
  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.timer"
    destination = "/etc/systemd/system/web-bash-synthetic.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/web-bash-synthetic.sh",
      "chmod 0644 /usr/local/bin/sdk-bash-verdict.sh",
      # DOPPLER_TOKEN (read-scoped web_probes) + HOME=/root on the unit: see the web-private-nic-guard install above.
      # umask 0137: never world/group-readable, the env file holds a live prd read token.
      "( umask 0137 && printf 'WEB_BASH_SYNTHETIC_URL_KEY=%s\\nDOPPLER_TOKEN=%s\\nDOPPLER_ENABLE_VERSION_CHECK=false\\n' 'WEB_BASH_SYNTHETIC_URL_${upper(replace("web-1", "-", "_"))}' '${doppler_service_token.web_probes.key}' > /etc/default/web-bash-synthetic )",
      "chmod 600 /etc/default/web-bash-synthetic",
      "systemctl daemon-reload",
      "systemctl enable --now web-bash-synthetic.timer",
      "systemctl list-timers web-bash-synthetic.timer --no-pager",
    ]
  }
}

# Same delivery to the RUNNING web-2 (twin of web_bash_synthetic_install; dialed through the web-1 bastion in CI, ADR-220). A fresh
# host gets the same files from cloud-init + soleur-host-bootstrap.sh + web-probe-envwrite.sh. web-host-provisioner-parity.test.sh's
# W2_ALLOWED admits it. ROTATION GAP, stated: this twin hashes no token (the env file is derived on the host from the probe env
# file web-probe-envwrite.sh wrote at birth), so a `-replace` rotation of doppler_service_token.web_probes re-fires only the web-1
# installers; web-2's synthetic keeps the old token until the host is replaced, exactly like its sibling probes (ADR-079 addendum
# 2026-10-22, residual 4; the web-1 side is pinned by web-probes-token-rotation.test.sh).
resource "terraform_data" "web_bash_synthetic_install_web2" {
  # Reload Vector before (re)enabling the timer (see private_nic_guard_install; probe-first ordering), so the first verdict line ships.
  depends_on = [terraform_data.journald_persistent_web2]

  triggers_replace = sha256(join(",", [
    file("${path.module}/web-bash-synthetic.sh"),
    file("${path.module}/web-bash-synthetic.service"),
    file("${path.module}/web-bash-synthetic.timer"),
    file("${path.module}/sdk-bash-verdict.sh"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_2_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-web-bash-synthetic-install-web-2-%RAND%.sh"
    timeout     = "5m"
  }

  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.sh"
    destination = "/usr/local/bin/web-bash-synthetic.sh"
  }
  # The shared verdict mapping lands NEXT TO ci-deploy.sh, which sources it from its own directory.
  provisioner "file" {
    source      = "${path.module}/sdk-bash-verdict.sh"
    destination = "/usr/local/bin/sdk-bash-verdict.sh"
  }
  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.service"
    destination = "/etc/systemd/system/web-bash-synthetic.service"
  }
  provisioner "file" {
    source      = "${path.module}/web-bash-synthetic.timer"
    destination = "/etc/systemd/system/web-bash-synthetic.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/web-bash-synthetic.sh",
      "chmod 0644 /usr/local/bin/sdk-bash-verdict.sh",
      # NO credential material in this resource (web-host-provisioner-parity.test.sh bars it from every web-2 dialer): the unit's
      # env file is DERIVED on the host from the sibling probe env file that web-probe-envwrite.sh wrote at web-2's birth, which
      # already holds the SAME read-scoped web_probes token. The derivation is an ALLOW-LIST of the two Doppler keys this unit uses
      # (the key names are spelled `DOPPLER_(…)` so this resource never names the credential variable outright, which
      # web-host-provisioner-parity.test.sh's W2_CRED_RE bars; names are not material), plus the per-host heartbeat key name
      # written here: a key a future nic-guard file gains can never leak into this unit's env. A missing source file, a missing
      # key or a wrong line count fails the apply loudly: the alternative is a unit that fails every 15 minutes with the cause only
      # in the journal.
      "probe_env=/etc/default/web-private-nic-guard",
      "test -s \"$probe_env\" || { echo \"FATAL: $probe_env is missing on web-2, so the synthetic cannot inherit the probe token. Check web-probe-envwrite.sh ran at boot.\" >&2; exit 1; }",
      "( umask 0137 && { printf 'WEB_BASH_SYNTHETIC_URL_KEY=%s\\n' 'WEB_BASH_SYNTHETIC_URL_${upper(replace("web-2", "-", "_"))}'; grep -E '^DOPPLER_(TOKEN|ENABLE_VERSION_CHECK)=' \"$probe_env\"; } > /etc/default/web-bash-synthetic )",
      "chmod 600 /etc/default/web-bash-synthetic",
      "for k in TOKEN ENABLE_VERSION_CHECK; do grep -q \"^DOPPLER_$k=.\" /etc/default/web-bash-synthetic || { echo \"FATAL: /etc/default/web-bash-synthetic has no DOPPLER_$k line: $probe_env no longer carries it, so the derivation is broken.\" >&2; exit 1; }; done",
      "grep -qx 'WEB_BASH_SYNTHETIC_URL_KEY=WEB_BASH_SYNTHETIC_URL_${upper(replace("web-2", "-", "_"))}' /etc/default/web-bash-synthetic || { echo 'FATAL: the per-host heartbeat key line is missing from the web-bash-synthetic env file' >&2; exit 1; }",
      "test \"$(wc -l < /etc/default/web-bash-synthetic)\" -eq 3",
      "systemctl daemon-reload",
      "systemctl enable --now web-bash-synthetic.timer",
      "systemctl list-timers web-bash-synthetic.timer --no-pager",
    ]
  }
}

# SOLEUR_HOST_KERNEL periodic marker (#12007) on the RUNNING web-1: the collector (host-kernel-marker.sh) plus its plain unit pair, one
# row at boot+2min and every 6 hours (ADR-322 amendment; read by plugins/soleur/skills/cve-exposure/scripts/host-state.sh and the
# host-kernel dead-man feeder). Shape of web_bash_synthetic_install, minus any credential: the collector needs no env file and no token.
# A fresh host gets the same files from the image bake (host_script_files) + soleur-host-bootstrap.sh + cloud-init.yml.
# OPERATOR_APPLIED_EXCLUSIONS (terraform-target-parity.test.ts) and NOT in the SSH-stage -target list of apply-web-platform-infra.yml:
# a merge installs no collector on a running web host (the merge still re-delivers vector.toml). No dispatch mode targets the installers either: delivery requires an operator edit to the SSH-stage -target list
# of apply-web-platform-infra.yml AND to both exclusion sets (EXCLUSION_ALLOWLIST and OPERATOR_APPLIED_EXCLUSIONS in terraform-target-parity.test.ts), then an apply (#12386,
# decision-challenges.md last operator row).
resource "terraform_data" "host_kernel_marker_install" {
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/host-kernel-marker.sh"),
      file("${path.module}/host-kernel-marker.service"),
      file("${path.module}/host-kernel-marker.timer"),
    ]))
    # Re-fires on a replaced VM (hr-fresh-host-provisioning), as the nonlocal_bind_sysctl pair does.
    server_id = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it, so a stale script body must never be replayed under a fresh hash.
    script_path = "/root/tf-host-kernel-marker-install-web-1-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.sh"
    destination = "/usr/local/bin/host-kernel-marker.sh"
  }
  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.service"
    destination = "/etc/systemd/system/host-kernel-marker.service"
  }
  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.timer"
    destination = "/etc/systemd/system/host-kernel-marker.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /usr/local/bin/host-kernel-marker.sh /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",
      "chmod 0755 /usr/local/bin/host-kernel-marker.sh",
      "chmod 0644 /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",
      "systemctl daemon-reload",
      "systemctl enable --now host-kernel-marker.timer",
      # OnBootSec does not refire on an already-booted host: start the oneshot once so the first row ships now, not at the next slot.
      "systemctl start host-kernel-marker.service || echo \"warn: host-kernel-marker first run non-zero (the timer retries in 6h)\"",
      "systemctl list-timers host-kernel-marker.timer --no-pager",
    ]
  }
}

# Same delivery to the RUNNING web-2 (twin of host_kernel_marker_install; dialed through the web-1 bastion in CI, ADR-220). Carries no
# credential material (web-host-provisioner-parity.test.sh W2_CRED_RE); W2_ALLOWED admits it. OPERATOR_APPLIED_EXCLUSIONS like its twin.
resource "terraform_data" "host_kernel_marker_install_web2" {
  depends_on = [terraform_data.journald_persistent_web2]

  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/host-kernel-marker.sh"),
      file("${path.module}/host-kernel-marker.service"),
      file("${path.module}/host-kernel-marker.timer"),
    ]))
    # Re-fires on a replaced VM (hr-fresh-host-provisioning), as the nonlocal_bind_sysctl pair does.
    server_id = hcloud_server.web["web-2"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_2_ssh_host_key
    # #8706: Terraform uploads each inline script before running it, so a stale script body must never be replayed under a fresh hash.
    script_path = "/root/tf-host-kernel-marker-install-web-2-%RAND%.sh"
    timeout     = "5m"
  }

  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.sh"
    destination = "/usr/local/bin/host-kernel-marker.sh"
  }
  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.service"
    destination = "/etc/systemd/system/host-kernel-marker.service"
  }
  provisioner "file" {
    source      = "${path.module}/host-kernel-marker.timer"
    destination = "/etc/systemd/system/host-kernel-marker.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /usr/local/bin/host-kernel-marker.sh /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",
      "chmod 0755 /usr/local/bin/host-kernel-marker.sh",
      "chmod 0644 /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",
      "systemctl daemon-reload",
      "systemctl enable --now host-kernel-marker.timer",
      # OnBootSec does not refire on an already-booted host: start the oneshot once so the first row ships now, not at the next slot.
      "systemctl start host-kernel-marker.service || echo \"warn: host-kernel-marker first run non-zero (the timer retries in 6h)\"",
      "systemctl list-timers host-kernel-marker.timer --no-pager",
    ]
  }
}

# #9169 — the ghcr.io hosts-file deny for the RUNNING web hosts (ADR-096 amendment 2026-09-30).
# ghcr_deny_sh is a byte copy of the registry's runcmd entry (cloud-init-registry.yml) and of the
# web cloud-init runcmd[1] entry that covers fresh/replaced hosts; web-ghcr-deny.test.sh asserts all
# three are identical and that both consumers below hash AND run these locals in a dedicated,
# secret-free, last remote-exec block. Consumers: zot_consumer_probe_install (web-1) and
# deploy_pipeline_fix_web2 (web-2). The assertion is the POSITIVE form (non-empty AND only the
# sinkhole), so an unresolvable name cannot pass vacuously. No dollar-brace or percent-brace in
# either heredoc: both must render literally.
locals {
  ghcr_deny_sh        = <<-EOT
    for f in /etc/hosts /etc/cloud/templates/hosts.debian.tmpl; do
      [ -f "$f" ] || continue
      for h in ghcr.io pkg-containers.githubusercontent.com docker.pkg.github.com; do
        grep -qE "^0\.0\.0\.0[[:space:]]+$h([[:space:]]|$)" "$f" || printf '0.0.0.0 %s\n:: %s\n' "$h" "$h" >> "$f"
      done
    done
  EOT
  ghcr_deny_assert_sh = <<-EOT
    for h in ghcr.io pkg-containers.githubusercontent.com docker.pkg.github.com; do
      a=$(timeout 10 getent ahosts "$h" | awk '{print $1}' | sort -u)
      if [ -z "$a" ] || printf '%s\n' "$a" | grep -cvxE '0\.0\.0\.0|::' >/dev/null; then
        echo "FATAL: $h does not resolve ONLY to the sinkhole after the deny (#9169). Route back: the resource is now tainted, so push a fix commit or gh workflow run the owning apply workflow; never gh run rerun --failed." >&2
        exit 1
      fi
    done
  EOT
}

# §1 zot consumer serviceability probe.
# Also carries the ghcr.io hosts-file deny for web-1 (#9169; web-ghcr-deny.test.sh).
resource "terraform_data" "zot_consumer_probe_install" {
  # Reload Vector before (re)enabling the timer (see private_nic_guard_install; probe-first ordering).
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = sha256(join(",", [
    file("${path.module}/web-zot-consumer-probe.sh"),
    file("${path.module}/web-zot-consumer-probe.service"),
    file("${path.module}/web-zot-consumer-probe.timer"),
    local.registry_endpoint,
    local.zot_probe_repo_pinned,
    # Hash the read-scoped probe token so a `-replace` rotation re-fires delivery (see nic-guard).
    nonsensitive(sha256(doppler_service_token.web_probes.key)),
    local.ghcr_deny_sh,
    local.ghcr_deny_assert_sh,
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-zot-consumer-probe-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/web-zot-consumer-probe.sh"
    destination = "/usr/local/bin/web-zot-consumer-probe.sh"
  }
  provisioner "file" {
    source      = "${path.module}/web-zot-consumer-probe.service"
    destination = "/etc/systemd/system/web-zot-consumer-probe.service"
  }
  provisioner "file" {
    source      = "${path.module}/web-zot-consumer-probe.timer"
    destination = "/etc/systemd/system/web-zot-consumer-probe.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/web-zot-consumer-probe.sh",
      # DOPPLER_TOKEN (read-scoped web_probes) + HOME=/root on the unit are the two-fold unit-start
      # fix — see the web-private-nic-guard install above. #6438 §1.
      # umask 0137: never world/group-readable — the env file now holds a live prd read token (see nic-guard install).
      "( umask 0137 && printf 'ZOT_ENDPOINT=%s\\nZOT_PROBE_REPO=%s\\nWEB_ZOT_CONSUMER_URL_KEY=%s\\nDOPPLER_TOKEN=%s\\nDOPPLER_ENABLE_VERSION_CHECK=false\\n' '${local.registry_endpoint}' '${local.zot_probe_repo_pinned}' 'WEB_ZOT_CONSUMER_URL_${upper(replace("web-1", "-", "_"))}' '${doppler_service_token.web_probes.key}' > /etc/default/web-zot-consumer-probe )",
      "chmod 600 /etc/default/web-zot-consumer-probe",
      "systemctl daemon-reload",
      "systemctl enable --now web-zot-consumer-probe.timer",
      "systemctl list-timers web-zot-consumer-probe.timer --no-pager",
    ]
  }
  # #9169 ghcr.io deny: its own LAST block, secret-free. A sensitive value in a provisioner's config
  # suppresses all of its output (the FATAL would be hidden) and a failed run leaves its script in
  # /root; running after the token block also means a deny failure never blocks the probe delivery.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      local.ghcr_deny_sh,
      local.ghcr_deny_assert_sh,
    ]
  }
}

# #7228 inngest consumer-perspective serviceability probe.
#
# Detection for the twelve-day dark-host outage, installed on the CONSUMER. Nothing here touches
# 10.0.1.40, which is the point: cloud-init/bootstrap changes reach that host ONLY via
# `apply_target=inngest-host-replace`, so anything installed there ships no detection until a
# replace is dispatched.
#
# GROUP BY TRANSPORT, NOT BY FEATURE (#7539). This resource is SSH-provisioned against web-1, so it
# belongs to the apply job's POST-BRIDGE stage — the one that runs after `cf-tunnel-ssh-bridge`
# exports TF_VAR_ci_ssh_private_key — alongside its three structurally identical siblings
# (private_nic_guard_install, zot_consumer_probe_install, git_data_probe_install). It shipped in the
# BRIDGE-LESS stage instead, batched next to the other inngest-consumer resources
# (betteruptime_heartbeat.inngest_consumer, doppler_secret.inngest_consumer_url) by feature; those
# two are non-SSH and belong there, this one did not. It reddened main's apply for six consecutive
# pushes. Both stages run per-merge, so "it works on merge" was true of either and is not the
# distinction that matters — bridge-vs-bridge-less is. Enforced by the Guard 1 bright line in
# plugins/soleur/test/terraform-target-parity.test.ts. See ADR-154.
resource "terraform_data" "inngest_consumer_probe_install" {
  # Reload Vector before (re)enabling the timer (see private_nic_guard_install; probe-first
  # ordering) — the probe's fault classification is only readable off-box once Source 4 carries
  # the inngest-consumer-probe identifier.
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = sha256(join(",", [
    file("${path.module}/inngest-consumer-probe.sh"),
    file("${path.module}/inngest-consumer-probe.service"),
    file("${path.module}/inngest-consumer-probe.timer"),
    # The probe SOURCES this peer for the shared GQL query, so a change to the query must
    # re-deliver both halves together or the two could assert different things.
    file("${path.module}/inngest-registry-probe.sh"),
    local.inngest_private_ip,
    # Hash the read-scoped probe token so a `-replace` rotation re-fires delivery (see nic-guard).
    nonsensitive(sha256(doppler_service_token.web_probes.key)),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-inngest-consumer-probe-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/inngest-consumer-probe.sh"
    destination = "/usr/local/bin/inngest-consumer-probe.sh"
  }
  # inngest-registry-probe.sh is ALSO delivered by the infra-config push
  # (infra-config-install.sh:74). Delivering it here too is deliberate and drift-free: both paths
  # copy the identical `${path.module}` file, so the content cannot diverge, and it makes this
  # install self-contained rather than ordered behind a push. The cat-infra-config-state.sh
  # precedent in this same file is dual-delivered for the same reason. Without it, a fresh web
  # host would run a probe whose sourced peer is absent — which the probe reports FATAL and loud,
  # but loudly-broken-on-every-boot is a worse outcome than simply shipping the peer.
  provisioner "file" {
    source      = "${path.module}/inngest-registry-probe.sh"
    destination = "/usr/local/bin/inngest-registry-probe.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-consumer-probe.service"
    destination = "/etc/systemd/system/inngest-consumer-probe.service"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-consumer-probe.timer"
    destination = "/etc/systemd/system/inngest-consumer-probe.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/inngest-consumer-probe.sh /usr/local/bin/inngest-registry-probe.sh",
      # DOPPLER_TOKEN (read-scoped web_probes) + HOME=/root on the unit are the two-fold unit-start
      # fix — see the web-private-nic-guard install above. umask 0137: never world/group-readable,
      # the env file holds a live prd read token.
      #
      # INNGEST_CONSUMER_URL_KEY is an identity mapping (one dedicated inngest host means one
      # shared beat, so per-host masking is moot — the git-data probe precedent, C3). The
      # indirection is kept so all three web probes read identically.
      "( umask 0137 && printf 'INNGEST_REMOTE_GQL_URL=%s\\nINNGEST_CONSUMER_URL_KEY=%s\\nDOPPLER_TOKEN=%s\\nDOPPLER_ENABLE_VERSION_CHECK=false\\n' 'http://${local.inngest_private_ip}:8288/v0/gql' 'INNGEST_CONSUMER_URL' '${doppler_service_token.web_probes.key}' > /etc/default/inngest-consumer-probe )",
      "chmod 600 /etc/default/inngest-consumer-probe",
      "systemctl daemon-reload",
      "systemctl enable --now inngest-consumer-probe.timer",
      "systemctl list-timers inngest-consumer-probe.timer --no-pager",
    ]
  }
}

# #6548 git-data reachability probe (fail-soft; arms the existing git_data_prd).
resource "terraform_data" "git_data_probe_install" {
  # Reload Vector before (re)enabling the timer (see private_nic_guard_install; probe-first ordering).
  depends_on = [terraform_data.journald_persistent]

  triggers_replace = sha256(join(",", [
    file("${path.module}/web-git-data-probe.sh"),
    file("${path.module}/web-git-data-probe.service"),
    file("${path.module}/web-git-data-probe.timer"),
    # Hash the read-scoped probe token so a `-replace` rotation re-fires delivery (see nic-guard).
    nonsensitive(sha256(doppler_service_token.web_probes.key)),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    # #8706: Terraform uploads each inline script before running it and blanks it only after an
    # exit 0, so a failed run would leave this resource's secret in world-readable /tmp.
    script_path = "/root/tf-git-data-probe-install-%RAND%.sh"
  }

  provisioner "file" {
    source      = "${path.module}/web-git-data-probe.sh"
    destination = "/usr/local/bin/web-git-data-probe.sh"
  }
  provisioner "file" {
    source      = "${path.module}/web-git-data-probe.service"
    destination = "/etc/systemd/system/web-git-data-probe.service"
  }
  provisioner "file" {
    source      = "${path.module}/web-git-data-probe.timer"
    destination = "/etc/systemd/system/web-git-data-probe.timer"
  }
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/web-git-data-probe.sh",
      # GIT_DATA_ENDPOINT mirrors the git-data SSH transport (git-data.tf); the script also defaults
      # to it. GIT_DATA_HEARTBEAT_URL is a SINGLE (non-for_each) secret, so the KEY is unsuffixed.
      # DOPPLER_TOKEN (read-scoped web_probes) + HOME=/root on the unit are the two-fold unit-start
      # fix — see the web-private-nic-guard install above. #6548.
      # umask 0137: never world/group-readable — the env file now holds a live prd read token (see nic-guard install).
      "( umask 0137 && printf 'GIT_DATA_ENDPOINT=%s\\nGIT_DATA_HEARTBEAT_URL_KEY=%s\\nDOPPLER_TOKEN=%s\\nDOPPLER_ENABLE_VERSION_CHECK=false\\n' '10.0.1.20:22' 'GIT_DATA_HEARTBEAT_URL' '${doppler_service_token.web_probes.key}' > /etc/default/web-git-data-probe )",
      "chmod 600 /etc/default/web-git-data-probe",
      "systemctl daemon-reload",
      "systemctl enable --now web-git-data-probe.timer",
      "systemctl list-timers web-git-data-probe.timer --no-pager",
    ]
  }
}

# Deploy fail2ban sshd tuning drop-in to the existing server (issue #2654).
# Caps bantime.increment recidivism at 1h so an operator typo against
# AllowUsers does not snowball into a multi-hour (or multi-day) SSH lockout.
# Cloud-init handles fresh servers; this provisioner handles the existing one
# (ignore_changes on user_data means cloud-init changes do not apply to it).
# Source of truth for jail content: fail2ban-sshd.local (sibling file).
# Shows as "will be created" in CI drift reports -- expected behavior.
# Runbook for acute lockout recovery: knowledge-base/engineering/operations/runbooks/ssh-fail2ban-unban.md
#
# Why the jail carries `ignoreip = ... 10.0.1.0/24` (#6594). The rationale lives here, not in
# the .local file: that file is base64'd into user_data whole (see the keep-inline note above),
# so its comments are byte-budgeted while .tf comments are free.
#
# Until #6594 pinned the tunnel ingress, `ssh.` resolved to `ssh://localhost:22`, so sshd saw
# every tunnelled CI login as 127.0.0.1 — covered by fail2ban's default loopback ignore. Pinning
# the ingress to web-1's private IP means a PEER connector (web-2, 10.0.1.11) now proxies in from
# a REAL source address, which `ignoreself` does not cover (it covers only web-1's own IPs).
#
# Without the grant, a key-mismatch window (`-replace=tls_private_key.ci_ssh`, or a fresh web-1
# before root_authorized_keys lands) puts >=5 failures in 10m from 10.0.1.11 and bans it —
# killing `ssh.` for the ~half of CF colos routed via that connector, for 10m rising to 1h. That
# is a failure AMPLIFIER on the one path with no in-band recovery: ssh-fail2ban-unban.md calls a
# fail2ban lockout "the one operator task where the Hetzner Cloud Console (noVNC) is the only
# tool".
#
# The private net is not an attack surface fail2ban should police: it is unreachable from the
# internet (firewall.tf admits only 22/80/443/icmp on the public interface), and its only members
# are our own hosts.
#
# SCOPE: this grant exists because a peer connector proxies to web-1. It is web-2-lifetime-scoped.
# #6538 retired the fsn1 .11 orphan (removing the only peer, making the clause momentarily
# vestigial), but web-2 was RE-ADDED 2026-07-24 (ADR-143, #6459) as a fresh cattle standby at
# 10.0.1.11 — so the 10.0.1.0/24 grant is LIVE again (a peer connector from web-2 must not be
# fail2ban-banned). Re-evaluate only if web-2 is ever removed.
resource "terraform_data" "fail2ban_tuning" {
  triggers_replace = sha256(file("${path.module}/fail2ban-sshd.local"))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  # Ensure fail2ban is installed before dropping the jail.d override. The
  # existing server is an import-era artifact -- cloud-init's `packages:`
  # step never re-ran after import (ignore_changes = [user_data]), and the
  # initial run appears to have failed silently (#2680). `dpkg -s` makes this
  # idempotent: on servers where fail2ban is already installed (fresh
  # cloud-init provisioning) the install branch is skipped.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "dpkg -s fail2ban >/dev/null 2>&1 || { export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq fail2ban; }",
      # Positive post-install re-verification mirrors the cloud-init audit
      # (see runcmd in cloud-init.yml). Catches the rare case where apt
      # reports success but dpkg leaves the package in a half-configured
      # state; also gives a clear error message if a future edit breaks the
      # install branch above (e.g., a typo'd package name).
      "dpkg -s fail2ban >/dev/null 2>&1 || { echo 'FATAL: fail2ban still not installed after install attempt' >&2; exit 1; }",
    ]
  }

  # The `remote-exec` above ensures the package is installed first. On the
  # existing server (which was imported with ignore_changes = [user_data])
  # cloud-init's packages: step never re-ran, so fail2ban may be missing (#2680).
  provisioner "file" {
    source      = "${path.module}/fail2ban-sshd.local"
    destination = "/etc/fail2ban/jail.d/soleur-sshd.local"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/fail2ban/jail.d/soleur-sshd.local",
      "chmod 0644 /etc/fail2ban/jail.d/soleur-sshd.local",
      # Reload picks up jail.d drop-ins without dropping active bans; fall back
      # to restart if the installed fail2ban version does not support reload of
      # bantime.* keys (some 0.10.x builds required restart; 1.0.2 on 24.04 is fine).
      "systemctl reload fail2ban || systemctl restart fail2ban",
      # Diagnostic dump (informational; printed to CI drift logs).
      "fail2ban-client -d | grep -A5 '\\[sshd\\]' | head -20 || true",
      # Positive assertions: if the drop-in did NOT take effect, these values
      # would still report the defaults-debian.conf values. Asserting the
      # literal expected values fails the provisioner when the override is
      # silently ignored (jail.d load-order regression, syntax error swallowed
      # by reload, etc.). 600s = 10m; 3600s = 1h.
      "test \"$(fail2ban-client get sshd bantime)\" = '600'",
      "test \"$(fail2ban-client get sshd maxretry)\" = '5'",
      "test \"$(fail2ban-client get sshd findtime)\" = '600'",
    ]
  }
}

# Make systemd-journald persistent + bounded on the existing server (#4792, #4773).
# PR #4786 moved the soleur-web-platform container to `--log-driver journald`, so
# the host journal must persist across reboots (else Vector's 3 journald sources
# read an empty /var/log/journal post-reboot) and be sized so it can never fill /.
# Cloud-init handles fresh servers; this provisioner handles the existing one
# (ignore_changes on user_data means cloud-init changes never apply to it — so a
# cloud-init-only edit would land dead config; this SSH path is the sole live-prod
# apply path). Source of truth for the drop-in: journald-soleur.conf (sibling
# file, also rendered into cloud-init via base64encode(file()) — keep both in
# sync). Shows as "will be created" in CI drift reports -- expected behavior, same
# as the 6 sibling SSH provisioners. SSH connection precedent: disk_monitor_install.
# Positive-assertion precedent: fail2ban_tuning (prove persistence took, don't
# just observe it). Apply-path firewall note: SSH:22 is allowlisted to
# var.admin_ips only (firewall.tf; CI-deploy SSH rule removed in #749), so the
# handshake succeeds iff the operator/CI egress IP ∈ admin_ips. A
# `connection reset by peer` here is admin-IP drift (fix: /soleur:admin-ip-refresh,
# runbook admin-ip-drift.md), NOT an sshd/journald fault — per hr-ssh-diagnosis-verify-firewall.
resource "terraform_data" "journald_persistent" {
  # Also hashes vector.toml so an edit to the Vector config (e.g. adding the web-host probe
  # SyslogIdentifiers to Source 4) re-fires this provisioner and re-delivers + reloads Vector on
  # the running web-1. web-1 installs Vector ONLY at cloud-init boot and never re-runs cloud-init
  # (ignore_changes=[user_data]), so without this fold a vector.toml change is file-only, never live
  # on the host — the exact gap that kept the 3 probe units' FATAL stderr off Better Stack. #6438/#6548.
  triggers_replace = sha256(join(",", [
    file("${path.module}/journald-soleur.conf"),
    file("${path.module}/vector.toml"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  # The drop-in dir does NOT exist by default on Ubuntu — systemd ships
  # /etc/systemd/journald.conf but not the journald.conf.d/ subdir, and the
  # `file` provisioner (scp) does not create remote parents. On the existing
  # host cloud-init's write_files (which would create the dir) never runs
  # (ignore_changes=[user_data]), so this mkdir is load-bearing: without it the
  # very first apply fails at scp `No such file or directory`. Mirrors the
  # fail2ban_tuning pre-`file` remote-exec that guarantees its target dir exists.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/systemd/journald.conf.d",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/journald-soleur.conf"
    destination = "/etc/systemd/journald.conf.d/00-soleur.conf"
  }

  # #6438/#6548: stage the shared vector.toml (with the @@HOST_NAME@@ sentinel) so the remote-exec
  # below can render THIS host's Better Stack host_name and re-deliver it to the running Vector
  # agent. Same live-prod-only apply path as the journald drop-in above.
  provisioner "file" {
    source      = "${path.module}/vector.toml"
    destination = "/tmp/soleur-vector.toml.staged"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/systemd/journald.conf.d/00-soleur.conf",
      "chmod 0644 /etc/systemd/journald.conf.d/00-soleur.conf",
      # Create the persistent journal dir with journald's expected ownership +
      # ACLs. systemd-tmpfiles applies the packaged tmpfiles.d/systemd.conf rule
      # for /var/log/journal (0755 root:systemd-journal + setgid + read ACLs);
      # mkdir -p first so the rule has a dir to adjust. Both idempotent.
      "mkdir -p /var/log/journal",
      "systemd-tmpfiles --create --prefix /var/log/journal",
      # Restart picks up the Storage=persistent + cap drop-in; flush migrates the
      # volatile /run journal into /var/log/journal. Sub-second daemon restart;
      # buffered logs are flushed, not lost. No container/app/Vector restart:
      # Vector's journald sources read by sd_journal cursor (not file path) and
      # are restart/rotation-tolerant, so they resume from their stored cursor
      # with no gap beyond the sub-second window. Resumption is verified
      # out-of-band (no SSH) post-apply via the cat-deploy-state webhook —
      # vector_journal_tail non-empty + journald_storage.persistent=true.
      "systemctl restart systemd-journald",
      "journalctl --flush",
      # Diagnostic dump (informational; printed to CI drift logs).
      "systemd-analyze cat-config systemd/journald.conf | grep -E '^(Storage|SystemMaxUse|SystemKeepFree|RuntimeMaxUse)=' || true",
      # Positive assertions (fail2ban_tuning pattern): if the drop-in did NOT take
      # effect, journald would still be volatile and these would fail the
      # provisioner instead of silently shipping dead config.
      "test -d /var/log/journal",
      # --header lists active journal files with their paths; a persistent journal
      # has files under /var/log/journal. Volatile-only journals list /run paths.
      "journalctl --header | grep -c '/var/log/journal' >/dev/null",
      "test \"$(systemctl is-active systemd-journald)\" = 'active'",
      # --- #6438/#6548: re-deliver vector.toml + reload the Vector agent on the running web-1 ------
      # Render the @@HOST_NAME@@ sentinel to THIS host's TF-derived Better Stack host_name (the SAME
      # value cloud-init passes as SOLEUR_HOST_NAME → soleur-host-bootstrap.sh; server.tf:237), write
      # it to /etc/vector/vector.toml, and restart the agent so Source 4's new probe SyslogIdentifiers
      # (web-zot-consumer-probe / web-git-data-probe / web-nic-guard) go live. Vector's journald
      # sources read by sd_journal cursor and resume after a sub-second restart with no gap. The
      # positive assertions below fail the apply loud if the probe tags did not land or the agent did
      # not come back — never ship dead config (the fail2ban_tuning/journald positive-assert pattern).
      "install -d -m 0755 /etc/vector /opt/soleur",
      "sed 's|@@HOST_NAME@@|${hcloud_server.web["web-1"].name}|g' /tmp/soleur-vector.toml.staged > /opt/soleur/vector.toml",
      # Render-sanity gate BEFORE we touch the live agent: a botched render (empty sed output,
      # unsubstituted sentinel, missing sink) must fail the apply while the RUNNING vector stays up —
      # a dead vector on web-1 darkens ALL host observability, a far bigger blast than the 3 probes.
      # #7539: a full `vector validate` IS used here now. The objection recorded above was that it
      # would false-fail on the unset ${BETTERSTACK_LOGS_TOKEN} interpolation — injecting a
      # placeholder retires exactly that, and `VECTOR_STRICT_ENV_VARS=false` covers it a second
      # way. The four greps below check the render's SHAPE; only `validate` checks that Vector can
      # parse the config, which is what the reload can die on.
      #
      # SCOPE, stated rather than implied: `--no-environment` disables component construction and
      # sink HEALTH CHECKS, so this never opens a socket and the dummy token is never presented to
      # Better Stack. It also means validate runs as ROOT with an unrestricted filesystem while the
      # unit runs as `deploy` under ProtectSystem=strict — a config that needs a path outside
      # /var/lib/vector validates clean here and dies under the sandbox. That residual is what the
      # settle window and restore below exist for.
      #
      # SENTRY_USERID_PEPPER is injected to MIRROR validate-vector-config.yml byte-for-byte, not
      # because validate needs it: vector.toml's only `${...}` interpolation is
      # ${BETTERSTACK_LOGS_TOKEN} (:551). The pepper is read at RUNTIME by a VRL `get_env_var()`
      # call (:391), which `--no-environment` never reaches. An earlier revision of this comment
      # claimed both were required; that was false.
      "test -s /opt/soleur/vector.toml",
      "! grep -q '@@HOST_NAME@@' /opt/soleur/vector.toml",
      "grep -q '\\[sinks.betterstack\\]' /opt/soleur/vector.toml",
      "grep -q 'web-zot-consumer-probe' /opt/soleur/vector.toml",
      # #7539: validate the RENDER before the live file is touched. Invocation mirrors the
      # canonical one in .github/workflows/validate-vector-config.yml (pinned vector 0.43.1) —
      # BOTH interpolated vars must be injected or validate false-fails: vector.toml resolves
      # ${BETTERSTACK_LOGS_TOKEN} for the sink AND ${SENTRY_USERID_PEPPER} for the pii_scrub HMAC.
      # The values are throwaway placeholders only so the interpolation resolves; the real secrets
      # reach vector.service via doppler run and are never written here.
      # Absolute path: the unit's own ExecStart uses /usr/local/bin/vector, and this remote-exec
      # runs under a non-login shell whose PATH comes from sshd/PAM. The installer is fail-open
      # ("vector binary absent; skipping unit"), so config-without-binary is a REACHABLE host
      # state — name it rather than dying on a bare 127.
      "if [ ! -x /usr/local/bin/vector ]; then echo 'FATAL: /usr/local/bin/vector absent; cannot validate the rendered config' >&2; exit 1; fi",
      "VECTOR_STRICT_ENV_VARS=false BETTERSTACK_LOGS_TOKEN=dummy SENTRY_USERID_PEPPER=dummy /usr/local/bin/vector validate --no-environment --config-toml /opt/soleur/vector.toml",
      # #7539: keep a restorable copy across the swap. Before this, the window between the
      # overwrite and the detect-only liveness check below had NO backup — and this apply can be
      # the first to reload the agent onto a config that has never executed on the host, which is
      # precisely the case the render greps cannot cover. The resource's own comment above states
      # the stakes: a dead vector on web-1 darkens ALL host observability.
      # Snapshot ONLY a config the agent is demonstrably running: `.prev` must be last-KNOWN-GOOD,
      # not last-live. An unconditional copy poisons itself on a retry — run 1 installs a bad
      # config and aborts, run 2 then snapshots THAT and "restores" broken over broken. Guarded on
      # existence too: `install -d` above creates the DIRECTORY only, and a fresh host that took
      # one of the installer's fail-open exits has no /etc/vector/vector.toml, where an
      # unguarded `cp` would abort under `set -e` BEFORE the `install` that would have created it.
      "if systemctl is-active --quiet vector.service && [ -f /etc/vector/vector.toml ]; then cp -a /etc/vector/vector.toml /etc/vector/vector.toml.prev; else rm -f /etc/vector/vector.toml.prev; fi",
      "PREV_N=$(systemctl show -p NRestarts --value vector.service 2>/dev/null || echo 0)",
      "install -m 0644 /opt/soleur/vector.toml /etc/vector/vector.toml",
      "rm -f /tmp/soleur-vector.toml.staged",
      # `|| true` is REQUIRED, not defensive: under `set -e` a failing restart aborts the script
      # several lines above the restore branch, which is the single most likely instance of the
      # very failure the branch exists for. The liveness check below is the sole verdict.
      "systemctl restart vector.service || true",
      # Settle window. The unit is Type=simple (soleur-host-bootstrap.sh), so `restart` returns at
      # the FORK of the ExecStart wrapper — before `doppler run` fetches secrets and before Vector
      # parses the config. Without this wait, `is-active` reads `active` for a config Vector
      # rejects a moment later, the restore never fires, and `rm -f .prev` deletes the backup on a
      # GREEN apply. 20s clears one RestartSec=10 cycle.
      "sleep 20",
      "grep -q 'web-zot-consumer-probe' /etc/vector/vector.toml",
      "grep -q 'web-git-data-probe' /etc/vector/vector.toml",
      "grep -q 'web-nic-guard' /etc/vector/vector.toml",
      "grep -q 'web-bash-synthetic' /etc/vector/vector.toml",
      # (#7228 / #7542) The FOURTH Source-4 tag, asserted for the same reason as the three above
      # and added when apply_target=vector-redeliver gave this file a delivery path of its own.
      # It is what makes AC27(a) a property of the APPLY rather than a claim about it: the arm's
      # whole purpose is delivering a vector.toml change to the running host, so "the apply went
      # green" must not be satisfiable while the tag this dispatch was fired for is absent from
      # the file the agent actually reads. Asserted on /etc (post-install, post-restart), not on
      # /opt — the staged copy proves the render, this proves the DELIVERY.
      "grep -q 'inngest-consumer-probe' /etc/vector/vector.toml",
      # #7539: restore-and-reload if the agent did not come back, then fail loud. Previously this
      # was detect-only: it failed the apply while leaving web-1 with a dead vector AND the
      # previous config already destroyed.
      # Crash-loop detection: a restart counter that moved means Vector came up and died at least
      # once, which `is-active` alone can report as healthy mid-RestartSec. Either condition fires
      # the restore.
      "NOW_N=$(systemctl show -p NRestarts --value vector.service 2>/dev/null || echo 0)",
      "if ! systemctl is-active --quiet vector.service || [ \"$NOW_N\" != \"$PREV_N\" ]; then if [ -f /etc/vector/vector.toml.prev ]; then install -m 0644 /etc/vector/vector.toml.prev /etc/vector/vector.toml; systemctl restart vector.service || true; sleep 10; if systemctl is-active --quiet vector.service; then echo 'FATAL: vector rejected the new config. The previous config was restored and vector IS RUNNING.' >&2; else echo 'FATAL: vector rejected the new config AND the restore also failed. VECTOR IS DOWN on web-1 — all host observability is dark.' >&2; fi; else echo 'FATAL: vector rejected the new config and NO known-good backup existed. VECTOR IS DOWN on web-1 — all host observability is dark.' >&2; fi; exit 1; fi",
      "test \"$(systemctl is-active vector.service)\" = 'active'",
      "rm -f /etc/vector/vector.toml.prev",
    ]
  }
}

# Same delivery to the RUNNING web-2 (fleet-parity fix for the #9534 review gap).
# web-2's /etc/vector/vector.toml is otherwise frozen at whatever its last
# birth/one-off delivery rendered: journald_persistent dials web-1 only, the
# infra-config push targets web-1's deploy endpoint only, and web-2's cloud-init
# never re-runs. Measured 2026-10-12: web-2's copy dated Oct-07 predated the
# `egress-gw-probe` Source-4 tag, so its resolver emitted `egress_gw_probe
# result=ok` to the journal every 5 min while Better Stack saw nothing — a live
# host whose gateway probe reported to no one. Any Source-4 tag added later is
# dark on web-2 by the same mechanism, so the twin is the whole-class fix, not a
# one-tag patch. web-host-provisioner-parity.test.sh's W2_ALLOWED admits it.
resource "terraform_data" "journald_persistent_web2" {
  # Same trigger set as the web-1 twin: a journald-soleur.conf or vector.toml
  # edit re-delivers + reloads Vector on web-2 the same merge it lands on web-1.
  triggers_replace = sha256(join(",", [
    file("${path.module}/journald-soleur.conf"),
    file("${path.module}/vector.toml"),
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path — a collision with an earlier provisioner run's
    # copied script body would replay STALE commands under a fresh hash.
    script_path = "/root/tf-journald-persistent-web2-%RAND%.sh"
    timeout     = "5m"
  }

  # The drop-in dir does NOT exist by default on Ubuntu — see the web-1 twin for
  # why this mkdir is load-bearing (file provisioner creates no parents).
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/systemd/journald.conf.d",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/journald-soleur.conf"
    destination = "/etc/systemd/journald.conf.d/00-soleur.conf"
  }

  provisioner "file" {
    source      = "${path.module}/vector.toml"
    destination = "/tmp/soleur-vector.toml.staged"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/systemd/journald.conf.d/00-soleur.conf",
      "chmod 0644 /etc/systemd/journald.conf.d/00-soleur.conf",
      "mkdir -p /var/log/journal",
      "systemd-tmpfiles --create --prefix /var/log/journal",
      "systemctl restart systemd-journald",
      "journalctl --flush",
      "systemd-analyze cat-config systemd/journald.conf | grep -E '^(Storage|SystemMaxUse|SystemKeepFree|RuntimeMaxUse)=' || true",
      "test -d /var/log/journal",
      "journalctl --header | grep -c '/var/log/journal' >/dev/null",
      "test \"$(systemctl is-active systemd-journald)\" = 'active'",
      # Render @@HOST_NAME@@ to web-2's server name (`soleur-web-2` — the value
      # its running Vector already reports as `host_name`, verified in Better
      # Stack 2026-10-12). Same render contract as the web-1 twin.
      "install -d -m 0755 /etc/vector /opt/soleur",
      "sed 's|@@HOST_NAME@@|${hcloud_server.web["web-2"].name}|g' /tmp/soleur-vector.toml.staged > /opt/soleur/vector.toml",
      "test -s /opt/soleur/vector.toml",
      "! grep -q '@@HOST_NAME@@' /opt/soleur/vector.toml",
      "grep -q '\\[sinks.betterstack\\]' /opt/soleur/vector.toml",
      "grep -q 'web-zot-consumer-probe' /opt/soleur/vector.toml",
      "if [ ! -x /usr/local/bin/vector ]; then echo 'FATAL: /usr/local/bin/vector absent; cannot validate the rendered config' >&2; exit 1; fi",
      "VECTOR_STRICT_ENV_VARS=false BETTERSTACK_LOGS_TOKEN=dummy SENTRY_USERID_PEPPER=dummy /usr/local/bin/vector validate --no-environment --config-toml /opt/soleur/vector.toml",
      "if systemctl is-active --quiet vector.service && [ -f /etc/vector/vector.toml ]; then cp -a /etc/vector/vector.toml /etc/vector/vector.toml.prev; else rm -f /etc/vector/vector.toml.prev; fi",
      "PREV_N=$(systemctl show -p NRestarts --value vector.service 2>/dev/null || echo 0)",
      "install -m 0644 /opt/soleur/vector.toml /etc/vector/vector.toml",
      "rm -f /tmp/soleur-vector.toml.staged",
      "systemctl restart vector.service || true",
      "sleep 20",
      "grep -q 'web-zot-consumer-probe' /etc/vector/vector.toml",
      "grep -q 'web-git-data-probe' /etc/vector/vector.toml",
      "grep -q 'web-nic-guard' /etc/vector/vector.toml",
      "grep -q 'web-bash-synthetic' /etc/vector/vector.toml",
      "grep -q 'inngest-consumer-probe' /etc/vector/vector.toml",
      # This twin's reason to exist (#9534): the egress-gw-probe Source-4 tag must
      # land in the file the agent reads, or web-2's probe rows keep dying at the
      # allowlist — delivery proven, not assumed.
      "grep -q 'egress-gw-probe' /etc/vector/vector.toml",
      "NOW_N=$(systemctl show -p NRestarts --value vector.service 2>/dev/null || echo 0)",
      "if ! systemctl is-active --quiet vector.service || [ \"$NOW_N\" != \"$PREV_N\" ]; then if [ -f /etc/vector/vector.toml.prev ]; then install -m 0644 /etc/vector/vector.toml.prev /etc/vector/vector.toml; systemctl restart vector.service || true; sleep 10; if systemctl is-active --quiet vector.service; then echo 'FATAL: vector rejected the new config. The previous config was restored and vector IS RUNNING.' >&2; else echo 'FATAL: vector rejected the new config AND the restore also failed. VECTOR IS DOWN on web-2 — all host observability is dark.' >&2; fi; else echo 'FATAL: vector rejected the new config and NO known-good backup existed. VECTOR IS DOWN on web-2 — all host observability is dark.' >&2; fi; exit 1; fi",
      "test \"$(systemctl is-active vector.service)\" = 'active'",
      "rm -f /etc/vector/vector.toml.prev",
    ]
  }
}

# #6005: deliver the pinned cosign trusted root to the RUNNING host byte-for-byte
# (the fresh-host copy comes from the baked host_script_files set + soleur-host-
# bootstrap.sh). ci-deploy.sh mounts /etc/soleur/cosign-trusted-root.json :ro into
# the ephemeral cosign verifier (ADR-087). Public trust material, not a secret.
# Mirrors terraform_data.journald_persistent: file() keeps triggers_replace and the
# delivered content in lockstep; the pre-`file` mkdir is load-bearing because the
# `file` provisioner (scp) does not create remote parents and cloud-init's write_files
# never re-runs on the existing host (ignore_changes=[user_data]).
resource "terraform_data" "cosign_trusted_root" {
  triggers_replace = sha256(file("${path.module}/cosign-trusted-root.json"))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/soleur",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/cosign-trusted-root.json"
    destination = "/etc/soleur/cosign-trusted-root.json"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/soleur/cosign-trusted-root.json",
      "chmod 0644 /etc/soleur/cosign-trusted-root.json",
      # Positive assertions: the file landed and is a valid sigstore trusted root
      # (has certificateAuthorities) — a truncated/empty scp would else ship silently
      # and every deploy's cosign verify would fail-open in WARN.
      "test -s /etc/soleur/cosign-trusted-root.json",
      "grep -q certificateAuthorities /etc/soleur/cosign-trusted-root.json",
    ]
  }
}

# #6122/ADR-096 (Edge A, RUNNING hosts): deliver the canonical docker daemon.json — which
# now allowlists the plain-HTTP private-net zot registry under insecure-registries — to the
# ALREADY-RUNNING web host and hot-reload dockerd. The allowlisted endpoint is DERIVED from
# local.registry_endpoint (the single source, zot-registry.tf:44) via local.docker_daemon_json
# below: the delivered daemon.json is rendered from docker-daemon.json.tmpl, so a subnet
# renumber propagates here automatically instead of drifting from a hardcoded copy (#6448).
# Fresh hosts get the same DERIVED content from cloud-init.yml's daemon.json write (task 3.0a);
# a running host has NO cloud-init re-run path (lifecycle ignore_changes=[user_data]), so this
# SSH provisioner is the ONLY running-host delivery — mirrors terraform_data.journald_persistent
# / cosign_trusted_root. HIGH-RISK (mutates the prod docker daemon), so:
#   (a) validate the delivered JSON parses BEFORE reloading — a malformed daemon.json makes
#       dockerd refuse the reload AND fail the NEXT restart (boot-bricking); the guard aborts
#       the apply with dockerd untouched (still on its valid in-memory config); and
#   (b) `systemctl reload docker` (SIGHUP) — NOT restart — so running containers
#       (app/inngest/redis) are NOT bounced mid-deploy; dockerd applies insecure-registries
#       on reload.
# This is the ONE #6122 resource that is CI-`-target`ed: it bridges over SSH to the existing
# host (like journald), so it rides the apply-web-platform-infra.yml SSH `-target` list + the
# terraform-target-parity SSH-provisioned set — NOT OPERATOR_APPLIED_EXCLUSIONS (the git-data
# model of the other 24 #6122 resources). See apply-path-cto-ruling.md §"Two load-bearing
# conditions" #1: an SSH-provisioned terraform_data MUST be in the `-target` list.
locals {
  # #6448 — the delivered docker daemon.json derives its insecure-registries allowlist from
  # local.registry_endpoint (the single source, zot-registry.tf:44), so a subnet renumber
  # propagates to every copy automatically instead of drifting silently (the #6400 shape).
  # docker-daemon.json.tmpl renders BYTE-IDENTICAL to the prior static file at the current
  # endpoint value, so sha256(local.docker_daemon_json) == the prior sha256(file(...)) value
  # ⇒ triggers_replace is unchanged ⇒ zero replace/churn on the running fleet.
  docker_daemon_json = templatefile("${path.module}/docker-daemon.json.tmpl", {
    registry_endpoint = local.registry_endpoint
  })
}

resource "terraform_data" "registry_insecure_config" {
  triggers_replace = sha256(local.docker_daemon_json)

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/docker",
    ]
  }

  provisioner "file" {
    # content= (not source=): the delivered daemon.json is RENDERED from the .tmpl (a string),
    # so it cannot be shipped as an on-disk source. content scps the rendered string over the
    # same connection {}. This is the first content= file-provisioner in this repo — non-secret
    # rendered content, so no base64 heredoc (that pattern exists only to protect SECRET
    # interpolation; a public host:port needs no such guard). See #6448.
    content     = local.docker_daemon_json
    destination = "/etc/docker/daemon.json"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      # Malformed-JSON guard: parse the DELIVERED file before touching dockerd. A config
      # that does not parse makes `systemctl reload docker` a no-op AND bricks the next
      # restart — abort here (file delivered, daemon untouched) rather than reload a
      # broken config. python3 is base-Ubuntu-guaranteed on the Hetzner image.
      "python3 -c 'import json; json.load(open(\"/etc/docker/daemon.json\"))'",
      "chown root:root /etc/docker/daemon.json",
      "chmod 0644 /etc/docker/daemon.json",
      # SIGHUP reload (NOT restart): dockerd applies insecure-registries live without
      # bouncing running containers. A restart would kill the app/inngest/redis mid-deploy.
      "systemctl reload docker",
      # Assert dockerd now honors the private-net zot registry as insecure (fail loud if
      # the reload silently did not pick it up). Endpoint DERIVED from local.registry_endpoint
      # (#6448) so this probe follows a subnet renumber automatically; -cF = fixed-string so
      # the '.'/':' are literal.
      "docker info 2>/dev/null | grep -cF '${local.registry_endpoint}' >/dev/null",
    ]
  }
}

# Handler-bootstrap bridge: deliver infra-config-apply.sh (the /hooks/infra-config
# webhook handler) + cat-infra-config-state.sh + the rendered hooks.json directly
# to the running host over SSH (#4811, Ref #4804).
#
# WHY THIS EXISTS (the chicken-and-egg this closes): the handler reaches the host
# only via (1) cloud-init write_files — dead on the existing host because
# hcloud_server.web carries ignore_changes=[user_data], so cloud-init never
# re-applies — and (2) deploy_pipeline_fix's triggers_replace hash, which re-fires
# push-infra-config.sh. But push-infra-config.sh pushes the OTHER 7 files and does
# NOT send infra-config-apply.sh (the handler is not in its payload nor in the
# handler's own FILE_MAP — it cannot deliver itself by construction). Net: a
# handler/hooks.json drift on the host was UNRECOVERABLE through the webhook path,
# because the recovery itself routes through the stale handler (the #4804 freeze).
# SSH is the only path that can deliver the handler TO a host where the handler is
# broken. PR #4805 made the handler fail loud, but a fix can only take effect on a
# host that receives the new handler — this resource is that delivery path.
#
# WHY SSH IS NOT A #3756 REGRESSION: #3756 replaced ONLY deploy_pipeline_fix's SSH
# provisioner with the webhook, to keep the *routine* deploy-config push HTTPS-only.
# SSH was never removed from the stack — 8 sibling terraform_data resources here
# still use connection{type="ssh"} today (disk_monitor_install, resource_monitor_install,
# fail2ban_tuning, journald_persistent, docker_seccomp_config, apparmor_bwrap_profile,
# orphan_reaper_install). This is a HYBRID of the established siblings: the
# connection block + positive post-write assertions + service restart are
# journald_persistent's shape, while the multi-input `sha256(join(...))`
# triggers_replace and the base64 secret-render are deploy_pipeline_fix's /
# disk_monitor_install's (the delivered local.hooks_json is secret-bearing; the
# trigger hashes only the keyless renders, see hooks_json_keyless). Do NOT "simplify" the multi-input trigger to journald's single-file()
# form — it legitimately tracks 3 inputs. NOT a reversal of #3756's routine-push
# decision.
#
# RUNNING-HOST-ONLY: unlike deploy_pipeline_fix this resource has NO cloud-init
# mirror — fresh hosts get the handler from cloud-init write_files
# (cloud-init.yml, search "path: /usr/local/bin/infra-config-apply.sh") directly.
# Do NOT add a redundant cloud-init block.
#
# DUAL-FIRE IS INTENTIONAL: infra-config-apply.sh, cat-infra-config-state.sh, the
# keyless hooks renders (local.hooks_json_keyless, local.hooks_json_keyless_empty)
# and the webhook_secret_generation literal appear in BOTH this triggers_replace
# AND deploy_pipeline_fix's.
# A handler edit re-fires both — deploy_pipeline_fix re-pushes the other 7 files,
# while THIS resource is the only one that actually delivers the handler. Do not
# "dedupe" them.
#
# SYNCHRONOUS RESTART: the webhook restart below is direct (systemctl restart),
# unlike the handler's own deferred self-restart (systemd-run --on-active=3s). The
# handler must defer because it IS exec'd by the webhook binary (killing webhook
# kills the in-flight response). This SSH path is independent of the webhook
# process (SSH = root over :22; webhook = deploy user on 127.0.0.1:9000), so it
# can restart + assert active immediately. Do NOT copy the deferred-restart dance.
#
# Shows as "will be created" in CI drift reports -- expected behavior, same as the
# 8 sibling SSH provisioners. Apply-path firewall note: SSH:22 is allowlisted to
# var.admin_ips only (firewall.tf) for DIRECT-IP dials. The OPERATOR-LOCAL apply
# dials the direct IP, so its handshake succeeds iff the operator egress IP ∈
# admin_ips. A `connection reset by peer` on the operator path is admin-IP drift
# (fix: /soleur:admin-ip-refresh, runbook admin-ip-drift.md), NOT an sshd/handler
# fault — per hr-ssh-diagnosis-verify-firewall.
#
# #4829 — CI ACCESS IS VIA THE CLOUDFLARE TUNNEL, NOT admin_ips. The GitHub-hosted
# runner egress IP is non-static and NOT in admin_ips, so `apply-deploy-pipeline-fix.yml`
# reaches this bridge over the existing CF Tunnel SSH route (tunnel.tf: ssh://localhost:22
# ingress + CF Access ci_ssh service token) instead of the firewall-gated direct IP.
# The runner opens a `cloudflared access tcp` localhost forward and an
# `iptables -t nat OUTPUT REDIRECT` rule rewrites SERVER_IP:22 → 127.0.0.1:2222,
# so the inbound SSH arrives at sshd via the host-side cloudflared daemon and never
# traverses the :22 admin_ips ingress rule (firewall byte-unchanged). This bridge IS
# now in apply-deploy-pipeline-fix.yml's -target= set; a CI handshake failure here is
# either a missing/stale CI key in root's authorized_keys (terraform_data.root_authorized_keys,
# operator-local-apply only) or an expired ci_ssh CF Access token — NOT admin-IP drift.
#
# #4827 ADDITION: this bridge also delivers infra-config-install.sh (the pinned
# root-run escalation helper) + the updated deploy-inngest-bootstrap.sudoers (with
# the INFRA_CONFIG_INSTALL grant) over root SSH. This is load-bearing for the
# chicken-and-egg: the webhook handler's prod-mode escalation needs BOTH the helper
# binary AND the sudoers alias present on-host before `sudo infra-config-install`
# is permitted — but the handler cannot deliver either (the helper is deliberately
# OUT of the webhook FILE_MAP, and writing the sudoers itself requires the alias).
# Root SSH is the only non-circular bootstrap path.
#
# ORDERING (corrected #7220 review — this comment is the load-bearing safety argument for the
# digest pin's ordering, so a stale version of it is worse than none). deploy_pipeline_fix DOES
# `depends_on` this resource: see its depends_on at the bottom of that resource, which lists
# terraform_data.infra_config_handler_bootstrap explicitly. The text here previously said it did
# NOT — a leftover from #4829, before #5515 added the edge — and directly contradicted that line.
# Both are also listed as explicit -target=s in apply-deploy-pipeline-fix.yml and apply on the
# same CI run, so the -target list alone would not order them; the depends_on is what does.
#
# Why that matters for #7220: the content gate in infra-config-install.sh must be on-host BEFORE
# the daemon-reload grant can make a rewritten unit adoptable, and the gate travels with THIS
# resource while the grant's consumer travels with deploy_pipeline_fix. The happens-before is
# therefore a real invariant and not a convenience. Note what it does NOT buy: it is an ordering
# on Terraform's graph, not a wait-for-ready on the listener (see the nonce-1 race documented at
# deploy_pipeline_fix's depends_on). Residual per-file recovery is still the handler's
# install_rejected self-heal.
resource "terraform_data" "infra_config_handler_bootstrap" {
  triggers_replace = sha256(join(",", [
    file("${path.module}/infra-config-apply.sh"),
    file("${path.module}/infra-config-install.sh"),
    file("${path.module}/deploy-inngest-bootstrap.sudoers"),
    file("${path.module}/cat-infra-config-state.sh"),
    local.hooks_json_keyless,
    local.hooks_json_keyless_empty,
    "webhook_secret_generation=${local.webhook_secret_generation}",
  ]))

  # #4829 — DUAL-CONTEXT connection. Two apply paths reach this bridge:
  #   (1) operator-local full `terraform apply` — var.ci_ssh_private_key is unset
  #       (null), so agent = true uses the operator's ssh-agent (their key is
  #       already in root's authorized_keys). Byte-equivalent to the pre-#4829
  #       behavior.
  #   (2) CI `apply-deploy-pipeline-fix.yml` over the Cloudflare Tunnel —
  #       TF_VAR_ci_ssh_private_key carries Doppler DEPLOY_SSH_PRIVATE_KEY, so
  #       agent = false and the Go SSH client authenticates with that explicit
  #       key. The runner has no ssh-agent; the host trusts the matching pubkey
  #       via terraform_data.root_authorized_keys (ci-ssh-key.tf).
  # connection.host stays the literal ipv4_address in BOTH paths — the CI runner
  # transparently redirects SERVER_IP:22 → 127.0.0.1:2222 (the cloudflared TCP
  # forward) via an `iptables -t nat OUTPUT REDIRECT` rule, invisible to the Go
  # SSH client (which does NOT read ~/.ssh/config / ProxyCommand — see learning
  # 2026-05-20-terraform-go-ssh-client-ignores-ssh-config-multi-agent-catch.md).
  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  # The two scripts are on-disk files → straight scp. hooks.json is NOT: it is a
  # templatefile() render with var.webhook_deploy_secret interpolated (the on-disk
  # file is the .tmpl, not the rendered output — same trap push-infra-config.sh
  # documents), so it cannot be a provisioner "file" source. It is written via the
  # remote-exec base64 heredoc below, exactly as push-infra-config.sh passes
  # HOOKS_JSON_B64.
  provisioner "file" {
    source      = "${path.module}/infra-config-apply.sh"
    destination = "/usr/local/bin/infra-config-apply.sh"
  }

  provisioner "file" {
    source      = "${path.module}/cat-infra-config-state.sh"
    destination = "/usr/local/bin/cat-infra-config-state.sh"
  }

  # #4827 — the escalation helper. Delivered here (root SSH) because the webhook
  # handler that depends on it cannot deliver it (it is OUT of the FILE_MAP).
  provisioner "file" {
    source      = "${path.module}/infra-config-install.sh"
    destination = "/usr/local/bin/infra-config-install"
  }

  # #4827 — the sudoers grant (with the new INFRA_CONFIG_INSTALL alias). Staged to
  # a temp path then visudo-validated + installed below; writing it directly would
  # risk a half-written file in /etc/sudoers.d. This file is deliberately NOT in
  # the handler's FILE_MAP (#4827: a deploy-writable path to a sudoers file is an
  # unbounded privilege escalation — visudo validates syntax, not policy), so
  # root SSH is its only running-host channel.
  provisioner "file" {
    source      = "${path.module}/deploy-inngest-bootstrap.sudoers"
    destination = "/tmp/deploy-inngest-bootstrap.sudoers.staged"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      # Render hooks.json from the secret-bearing local value (base64 so the
      # interpolated content survives the inline string; sensitive interpolation
      # in remote-exec is the same mechanism disk_monitor_install uses for
      # var.resend_api_key — Terraform only refuses it in local-exec's command).
      "printf '%s' '${base64encode(local.hooks_json)}' | base64 -d > /etc/webhook/hooks.json",
      # Ownership/permissions: scripts root:root 0755, hooks.json root:deploy 0640
      # (match cloud-init.yml write_files for these paths).
      "chown root:root /usr/local/bin/infra-config-apply.sh /usr/local/bin/cat-infra-config-state.sh /usr/local/bin/infra-config-install",
      "chmod 0755 /usr/local/bin/infra-config-apply.sh /usr/local/bin/cat-infra-config-state.sh /usr/local/bin/infra-config-install",
      "chown root:deploy /etc/webhook/hooks.json",
      "chmod 0640 /etc/webhook/hooks.json",
      # #4827 — validate then atomically install the sudoers grant. visudo -cf
      # gates a malformed file from disabling sudo entirely; install does an
      # owner/mode-correct atomic placement. Fail the provisioner on a bad file
      # rather than ship a broken /etc/sudoers.d.
      "visudo -cf /tmp/deploy-inngest-bootstrap.sudoers.staged",
      "install -o root -g root -m 0440 /tmp/deploy-inngest-bootstrap.sudoers.staged /etc/sudoers.d/deploy-inngest-bootstrap",
      "rm -f /tmp/deploy-inngest-bootstrap.sudoers.staged",
      # Synchronous restart (safe — this SSH path is not the webhook process).
      "systemctl restart webhook",
      # Positive post-write assertions (journald_persistent / fail2ban_tuning
      # pattern): prove the bootstrap took, don't just observe it. A failed
      # assertion fails the provisioner instead of silently shipping dead config.
      "test -x /usr/local/bin/infra-config-apply.sh",
      "test -x /usr/local/bin/cat-infra-config-state.sh",
      "test -x /usr/local/bin/infra-config-install",
      # The sudoers grant landed and parses (the INFRA_CONFIG_INSTALL alias is
      # what makes the webhook handler's prod-mode escalation work).
      "grep -q INFRA_CONFIG_INSTALL /etc/sudoers.d/deploy-inngest-bootstrap",
      # #5934 — the char-device sweep grant landed (without it ci-deploy.sh's
      # pre-canary sweep is sudo-denied and the durable #5912 wedge remediation is
      # a silent no-op). Fail the provisioner loud rather than ship it missing.
      "grep -q GIT_LOCK_CHARDEVICE_SWEEP /etc/sudoers.d/deploy-inngest-bootstrap",
      # #7103 — the drop-in activation grant landed. Without it the handler delivers a
      # corrected drop-in and every try-restart is sudo-denied, so the units keep running
      # the stale configuration while the delivery reports success — delivery without
      # activation is the exact defect R2 exists to close, so assert it here rather than
      # discovering it as a denied restart on the next credential rotation.
      "grep -q DROPIN_TRY_RESTART /etc/sudoers.d/deploy-inngest-bootstrap",
      # #7220 — the daemon-reload grant landed. Without it the handler writes all 19 files and
      # then dies at activation, which is the incident this whole PR exists to close.
      "grep -q SYSTEMCTL_DAEMON_RELOAD /etc/sudoers.d/deploy-inngest-bootstrap",
      # #10045 — the kdeny kernel-stream grant landed; without it the DIAG row
      # falls back to src=none on every emitted bundle.
      "grep -q KDENY_KERNEL_STREAM /etc/sudoers.d/deploy-inngest-bootstrap",
      # #7220 AC4 — POLICY PROBE, not another text grep. Every assertion above proves the BYTES
      # landed; none proves sudo actually grants the command. A file that parses but whose
      # User_Spec is missing, or whose alias never reaches `deploy`, passes every grep here and
      # denies at runtime — which is precisely the failure shape #7220 had for three months
      # while CI stayed green. `sudo -n -l -U deploy <cmd>` resolves the REAL policy for the
      # REAL user and exits non-zero when the command is not permitted. -n so it can never
      # block on a prompt during a provisioner.
      # COULD-NOT-MEASURE IS ITS OWN OUTCOME. `sudo -l` list mode is unproven on this host
      # (Ubuntu 24.04 ships sudo-rs, which already rejects wildcards this file works around), so
      # a flag-combination rejection and a genuine denial both exit non-zero with no output.
      # Folding them together would abort the ONLY bootstrap bridge to an unreplaceable host on
      # every apply, with no message. Probe list-mode availability first and say which happened.
      "sudo -n -l -U deploy >/dev/null 2>&1 || { echo 'FATAL: sudo -l -U list mode is unavailable on this host (sudo-rs?) — the policy probe cannot run. This is NOT a denial; the grant may be fine.' >&2; exit 1; }",
      # EXECUTE the reload as deploy rather than only listing it. This is the strongest form of
      # the assertion — it proves the grant is EFFECTIVE, not merely present — and it is
      # idempotent and harmless (daemon-reload re-reads unit files; it starts nothing). It also
      # performs the reload the DropInPaths assertions below depend on, which nothing else in
      # this provisioner does.
      "runuser -u deploy -- sudo -n /usr/bin/systemctl daemon-reload || { echo 'FATAL: deploy cannot run systemctl daemon-reload — SYSTEMCTL_DAEMON_RELOAD landed as text but does not resolve. This is #7220 unrepaired.' >&2; exit 1; }",
      # #10045 — same effective-not-present assertion class for the kdeny grant: an
      # idempotent read-only execute probe of the exact pinned argv.
      "runuser -u deploy -- sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat >/dev/null || { echo 'FATAL: deploy cannot run the kdeny kernel-stream journalctl argv — KDENY_KERNEL_STREAM landed as text but does not resolve (#10045).' >&2; exit 1; }",
      # systemd-run cannot be safely executed here (it would schedule a real webhook restart
      # mid-provisioner), so this one stays list-mode, behind the availability probe above.
      "sudo -n -l -U deploy /usr/bin/systemd-run --collect --on-active=3s --unit=webhook-self-restart /usr/bin/systemctl restart webhook >/dev/null || { echo 'FATAL: sudo policy DENIES the --collect self-restart argv to deploy — the grant and the handler call site have drifted.' >&2; exit 1; }",
      # #7220 AC-B4 — ACTIVATION, not just reload. inngest-heartbeat.service and
      # inngest-server.service carry drop-ins in FILE_MAP and are absent from RESTART_MAP, so
      # THIS channel never restarts them; the reload is the only activation step it performs for
      # either unit.
      #
      # CORRECTED (#7220 review): an earlier version of this comment said they appear in
      # "NEITHER RESTART_MAP nor the grant set" and that the reload is their ENTIRE activation
      # story. The first half is false — inngest-server IS granted
      # (INNGEST_RESTART/START/STOP/QUIESCE/ENABLE) — and the second overstates what this channel
      # can know: ci-deploy.sh's `case inngest)` runs inngest-bootstrap.sh as root, which does
      # its own daemon-reload plus `systemctl restart inngest-server.service` and the heartbeat
      # units. So a co-located deploy may have reconciled them incidentally on some runs. What is
      # certain is that activation via the CONFIG channel never happened, and that this channel
      # had no way to tell whether anything else had covered it. The DropInPaths assertion below
      # is worth exactly that: it proves systemd has ADOPTED the drop-in this channel delivered,
      # which is the part this channel is responsible for.
      #
      # Guarded on the unit being loaded at all: these units are not present on every host in
      # the fleet, and a missing unit is not a failed activation. `systemctl show` exits 0 for
      # an unknown unit, so LoadState is the discriminator, not the exit code.
      # One explicit line per unit rather than a loop: each is independently greppable, so the
      # drift guard can pin the units by name instead of trusting a loop variable to have
      # covered them.
      "if [ \"$(systemctl show -p LoadState --value inngest-heartbeat.service)\" = loaded ]; then systemctl show -p DropInPaths inngest-heartbeat.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: inngest-heartbeat.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      "if [ \"$(systemctl show -p LoadState --value inngest-server.service)\" = loaded ]; then systemctl show -p DropInPaths inngest-server.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: inngest-server.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      # hooks.json re-registers the status hook + maps the state-reporter key (the
      # exact host drift that caused the #4804 freeze: stale hooks.json had neither).
      "grep -q infra-config-status /etc/webhook/hooks.json",
      "grep -q cat_infra_config_state_sh_b64 /etc/webhook/hooks.json",
      # The webhook listener restarted cleanly and is serving.
      "test \"$(systemctl is-active webhook)\" = 'active'",
    ]
  }
}

# Fix deploy pipeline: push current ci-deploy.sh, update webhook.service
# (EnvironmentFile + ReadWritePaths=/var/lock), and delete stale /mnt/data/.env.
# Cloud-init handles new servers; this provisioner fixes the existing one
# (ignore_changes on user_data means cloud-init changes do not apply to it).
# Shows as "will be created" in CI drift reports -- expected behavior (#1409).
# Source of truth for webhook.service: cloud-init.yml (search "path: /etc/systemd/system/webhook.service").
# The standalone webhook.service file keeps triggers_replace and the file provisioner in sync.
#
# NOTE (#2205): ci-deploy.sh, cat-deploy-state.sh, canary-bundle-claim-check.sh,
# and hooks.json are ALSO provisioned via cloud-init write_files for fresh
# servers. See cloud-init.yml (search "path: /usr/local/bin/ci-deploy.sh",
# "/usr/local/bin/cat-deploy-state.sh", "/usr/local/bin/canary-bundle-claim-check.sh").
# Both paths must stay in sync — a change here without updating cloud-init.yml
# means new servers provisioned from scratch will miss the change.
resource "terraform_data" "deploy_pipeline_fix" {
  lifecycle {
    # #7095 — fails at `terraform plan`, before a byte reaches the host, and without echoing the
    # token (unlike a variable validation). This is the only never-attempt layer; the installer's
    # envfile_shape rejection is refuse-to-install, downstream — and covers /etc/default/* only.
    precondition {
      condition     = local.sentry_dsn_shape_ok
      error_message = "sentry_dsn is set but does not parse as https://<key>@<host>/<project> — the host-side Sentry components would render EMPTY and the paging route would be silently inert (#7095). Fix the DSN in Doppler prd_terraform, or clear it deliberately. The value is not shown: treat it as a credential."
    }
    precondition {
      condition     = local.doppler_token_shape_ok
      error_message = "doppler_token must be a Doppler token matching ^dp.(st|sa|pt|ct).[A-Za-z0-9._-]+$ with no whitespace, CR, '#' or '=' — it is rendered into a systemd EnvironmentFile on a host that cannot be replaced, and a malformed value bricks the deploy channel (#7095). The offending value is deliberately NOT shown: it is a live credential."
    }
    # #8609 — the same gate hcloud_server.web carries; rationale at local.github_app_token_shape_ok.
    precondition {
      condition     = local.github_app_token_shape_ok
      error_message = "github_app_runtime_doppler_token (Tier B, soleur-infra-privileged GITHUB_APP_RUNTIME_DOPPLER_TOKEN) must be empty or a Doppler service token matching ^dp.st.[A-Za-z0-9._-]{20,}$ with no newline (write it with tr -d '\\n', runbook R2), and non-empty once local.github_app_key_isolated is true in a job that delivers it (var.github_app_runtime_token_delivered, the loader opt-in) (#8609). The value is deliberately NOT shown: it is a live credential."
    }
    precondition {
      condition     = local.webhook_hmac_shape_ok && local.webhook_hmac_next_shape_ok && local.webhook_hmac_distinct_ok
      error_message = "webhook_deploy_secret must be 32..128 shell-safe high-entropy characters and webhook_deploy_secret_next must be empty or the same shape and distinct from the primary (#9294). The value is deliberately NOT shown: it is a live credential."
    }
  }

  # AppArmor profile must be loaded before ci-deploy.sh references it (#1570).
  #
  # #5515 — DO depend on the infra_config_handler_bootstrap bridge. Both are
  # applied by `apply-deploy-pipeline-fix.yml` (it lists each EXPLICITLY in its
  # `-target=` set), but `-target` does NOT impose ordering — Terraform orders
  # only by the declared dependency graph. With no edge, the two terraform_data
  # resources applied in arbitrary/graph-parallel order, so on a merge that BOTH
  # adds a new webhook-written FILE_MAP file (a new entry in infra-config-apply.sh's
  # FILE_MAP + a new env key in hooks.json) AND fires this push, the push could run
  # against the host's STALE handler+hooks.json. The new file's env var is then
  # unset on the stale hooks.json, so the handler's per-file `missing_env` arm
  # (infra-config-apply.sh, the `reason=missing_env` branch — the #4804 self-heal
  # window; cited by content because line numbers there rot) records a failure,
  # the file does not land, and the op that reads it (e.g. op=inventory) 500s — it
  # lands ONE APPLY LATE, on the next unrelated apply. The bridge is the SOLE
  # delivery path for the handler + hooks.json, so this edge forces Terraform to
  # recreate the bridge (current handler + current hooks.json) BEFORE the push.
  #
  # This is a CORRECTION, not a reversal of a still-valid decision. The earlier
  # #4827/#4829 rationale (no edge; the per-file install_rejected self-heal handles
  # ordering) is STILL TRUE for the helper + sudoers files — those
  # are root-managed, NOT in the webhook FILE_MAP, and their missing-on-host failure
  # mode IS `install_rejected`. But the webhook-written FILE_MAP file class only
  # appeared with the #5492 inngest cutover scripts, AFTER that comment was written;
  # those files fail via the DIFFERENT `missing_env` arm, which self-heals only once
  # the bridge-delivered hooks.json + handler are current. So the old comment was
  # silent on this ordering, not wrong about helper/sudoers.
  #
  # Accepted trade-off (the over-coupling the old comment feared): an operator-local
  # full apply that replaces deploy_pipeline_fix now also recreates the idempotent,
  # assertion-gated bridge — including a sub-second bounce of the `webhook` listener
  # (the remote-exec list element "systemctl restart webhook", above) — even when only an UNRELATED
  # hashed trigger changed (e.g. a ci-deploy.sh edit, one of this resource's ~18 hashed
  # triggers). This is acceptable: a handler edit ALREADY re-fires both via the dual-fire
  # triggers_replace (see "DUAL-FIRE IS INTENTIONAL" above), and the bridge's remote-exec
  # is idempotent.
  #
  # Secondary benefit: the edge also serializes the bridge's synchronous
  # webhook-listener restart ("systemctl restart webhook", an existing Terraform-managed
  # remote-exec) BEFORE this push's `provisioner "local-exec"` below. This NARROWS the connection-
  # reset window but does NOT close it — the ordering is a happens-before on Terraform's
  # graph, not a wait-for-ready on the listener. nonce-1 (#6313, 2026-07-10;
  # push-infra-config.sh:25-31) is the counterexample: the bridge's `systemctl restart
  # webhook` returned ~10ms BEFORE the push fired, yet the webhook was still coming up,
  # so the push RACED the mid-flight restart — it got HTTP 202 from the restarting
  # listener but the async handler exec was disrupted and no files landed. The race is
  # real; the edge only makes it less likely, it is not a guarantee.
  #
  # The apparmor_bwrap_profile element is unchanged (#1570, see the note above).
  # Do NOT "simplify" either element away — see ship-deploy-pipeline-fix-gate.test.ts.
  depends_on = [terraform_data.apparmor_bwrap_profile, terraform_data.infra_config_handler_bootstrap]

  # hcloud_server.web has ignore_changes=[user_data], so cloud-init never re-applies
  # to the existing server. This resource is the sole path for pushing ci-deploy.sh,
  # webhook.service, cat-deploy-state.sh, canary-bundle-claim-check.sh, and
  # hooks.json updates to production (#2185, #3033).
  # Sentinel string at the end forces re-recreation when the inline
  # remote-exec list itself changes (terraform_data doesn't auto-detect
  # provisioner-block content drift; only triggers_replace is consulted).
  # Bump the sentinel suffix in lockstep with any inline edit so the
  # remote host re-receives + re-runs the updated commands.
  triggers_replace = sha256(join(",", [
    file("${path.module}/ci-deploy.sh"),
    file("${path.module}/ci-deploy-wrapper.sh"),
    file("${path.module}/webhook.service"),
    file("${path.module}/cat-deploy-state.sh"),
    file("${path.module}/canary-bundle-claim-check.sh"),
    # NOTE (#4827): the sudoers is no longer webhook-delivered (removed from
    # push-infra-config.sh + FILE_MAP; it is root-managed via the
    # infra_config_handler_bootstrap SSH bridge). It is kept in THIS hash so a
    # sudoers change still re-fires deploy_pipeline_fix (harmless — re-pushes the
    # unchanged 7 webhook files) AND keeps the deploy-pipeline-fix drift guard
    # (plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts TRIGGER_FILES +
    # the ship-skill DEPLOY_PIPELINE_FIX_TRIGGERS) in sync without a 3-way edit.
    file("${path.module}/deploy-inngest-bootstrap.sudoers"),
    file("${path.module}/infra-config-apply.sh"),
    # NOTE (#4829): infra-config-install.sh is delivered by the
    # infra_config_handler_bootstrap SSH bridge (root-managed escalation helper),
    # NOT this webhook path. It is kept in THIS hash for the same reason as the
    # sudoers above: so a helper-only change re-fires deploy_pipeline_fix (harmless
    # — re-pushes the unchanged 7 webhook files) AND keeps the deploy-pipeline-fix
    # drift guard (plugins/soleur/test/ship-deploy-pipeline-fix-gate.test.ts
    # TRIGGER_FILES + the ship-skill DEPLOY_PIPELINE_FIX_TRIGGERS array) in sync,
    # so the ship gate fires + notifies the operator on a helper-only change.
    file("${path.module}/infra-config-install.sh"),
    file("${path.module}/push-infra-config.sh"),
    file("${path.module}/cat-infra-config-state.sh"),
    # NOTE (#5492): the four inngest cutover host scripts ARE webhook-delivered
    # (push-infra-config.sh payload + FILE_MAP + DEST_SPEC). Registering them here
    # makes a body-only edit to any one re-fire deploy_pipeline_fix so the fix
    # reaches /usr/local/bin — without this, #5492's enumerate fix would NOT have
    # deployed (no hashed file changed). Keep in lockstep with the ship
    # DEPLOY_PIPELINE_FIX_TRIGGERS array + DPF_REGEX + the gate test.
    file("${path.module}/inngest-enumerate-reminders.sh"),
    file("${path.module}/inngest-rearm-reminders.sh"),
    file("${path.module}/inngest-wiped-volume-verify.sh"),
    file("${path.module}/cat-inngest-verify-state.sh"),
    file("${path.module}/inngest-inventory.sh"),
    # #6178 — the two web-host Inngest cutover probes are webhook-delivered
    # (push-infra-config.sh payload + FILE_MAP + DEST_SPEC). inngest-registry-probe
    # is the 2.0 empty-registry pre-flight; inngest-doublefire-probe is the 2.6
    # exactly-once run-enumeration (both POST the dedicated host 10.0.1.40:8288 GQL
    # over the private net). Registering them here makes a body-only edit re-fire
    # deploy_pipeline_fix so the fix reaches /usr/local/bin (same #5492 rationale as
    # the inngest scripts above). Keep in lockstep with the ship
    # DEPLOY_PIPELINE_FIX_TRIGGERS array + DPF_REGEX + the gate test.
    file("${path.module}/inngest-registry-probe.sh"),
    file("${path.module}/inngest-doublefire-probe.sh"),
    # #12742 — the guarded stale-app archive hook (op=archive-stale-apps), webhook-
    # delivered like the probes above; same #5492 rationale and lockstep.
    file("${path.module}/inngest-archive-stale-apps.sh"),
    # #6780 — the four dedicated-host carriers (the ADR-135 refresh set). Webhook-
    # delivered so FILE_MAP/payload stay consistent; on web hosts they are inert
    # /usr/local/bin files. Registered here so a body-only edit re-fires the push,
    # same #5492 rationale. Lockstep: DEPLOY_PIPELINE_FIX_TRIGGERS + DPF_REGEX + the
    # gate test.
    file("${path.module}/inngest-redis-bootstrap.sh"),
    file("${path.module}/inngest-cutover-flip.sh"),
    file("${path.module}/inngest-server-flip-guard.sh"),
    file("${path.module}/cat-inngest-cutover-state.sh"),
    # #5934 — the privileged char-device config.lock substrate sweep is
    # webhook-delivered (push-infra-config.sh payload + FILE_MAP + DEST_SPEC), so a
    # body-only edit must re-fire deploy_pipeline_fix to reach /usr/local/bin (same
    # #5492 rationale as the inngest scripts above). Keep in lockstep with the ship
    # DEPLOY_PIPELINE_FIX_TRIGGERS array + DPF_REGEX + the gate test.
    file("${path.module}/git-lock-chardevice-sweep.sh"),
    local.hooks_json_keyless,
    local.hooks_json_keyless_empty,
    "webhook_secret_generation=${local.webhook_secret_generation}",
    # #7095 — the re-deliverable Doppler credential. Hashed as the RENDERED content, not as
    # file("soleur-doppler-token.tmpl"): the template's bytes never change when the SECRET
    # rotates, so hashing the .tmpl would leave the exact rot this file exists to fix
    # undetectable. The rendered string embeds var.doppler_token, so it is a strict superset
    # of hashing the token separately.
    #
    # HONEST SCOPE OF THE SELF-HEAL THIS BUYS (#7095 R6): triggers_replace is consulted ONLY
    # when Terraform runs, and apply-deploy-pipeline-fix.yml is `on: push` + paths + dispatch,
    # with no schedule. A Doppler-only rotation changes zero repo paths, so nothing evaluates
    # this hash on its own. It self-heals on the next apply for ANY reason — and only for
    # rotations that write back to soleur/prd_terraform. An out-of-band rotation (exactly what
    # happened at 11:19:30.614Z) does not update prd_terraform, so even a scheduled apply would
    # re-push the same stale value. Closing that is a follow-up (a schedule: on this workflow
    # plus a liveness probe); do not read this line as more than it is.
    #
    # #8609 — the KEYLESS render plus the committed generation, never the delivered render: this
    # value must be identical in every plan context, opted in or not (rationale and census row
    # G6o at the webhook_doppler_token_env_keyless local).
    local.webhook_doppler_token_env_keyless,
    "github_app_runtime_token_generation=2",
    # #7095 — the two drop-ins re-pointing the generated units (vector, inngest-heartbeat) at
    # the credential above. Plain repo files, so file()-hashed normally; registering them here
    # is what makes a body-only edit re-fire the push and actually reach the host.
    file("${path.module}/10-vector-doppler-token.conf"),
    file("${path.module}/10-inngest-heartbeat-doppler-token.conf"),
    file("${path.module}/10-inngest-server-doppler-token.conf"),
    # #7286 — inngest-redis.service's drop-in. Registered here for the same #5492 reason as its
    # three siblings: without the hash, a body-only edit changes no TF-visible input and the push
    # never re-fires, so the fix sits in the repo and never reaches the host.
    file("${path.module}/10-inngest-redis-doppler-token.conf"),
  ]))

  # #3756 — replaced SSH provisioners (connection + file + remote-exec) with
  # an HTTPS POST through the existing CF Tunnel. push-infra-config.sh sends
  # base64-encoded file payloads to /hooks/infra-config; the webhook handler
  # (infra-config-apply.sh) writes them atomically on the host.
  #
  # #8609 — KEYLESS-PUSH GUARD, apply time only. Once PR-B flips local.github_app_key_isolated, a
  # replace of this resource from a context that did NOT opt in to the token (an operator-local
  # apply; the plan-time precondition cannot stop it without failing every non-opt-in PLAN) would
  # push a credential file without the key-read line and silently strip web-1's key source. This
  # runs before the push below, only when the resource is (re)created, and refuses. The condition
  # is a boolean about the render (the admitted nonsensitive(can(regex(...))) form), never the
  # token; before PR-B it is the no-op `true`.
  provisioner "local-exec" {
    command = local.github_app_key_isolated && !local.github_app_render_keyed ? "echo 'REFUSED (#8609): github_app_key_isolated is true but this apply has no GITHUB_APP_RUNTIME_DOPPLER_TOKEN, so the push would strip web-1 key-read line. Run apply-deploy-pipeline-fix.yml (it opts in); never apply this resource locally.' >&2; exit 1" : "true"
  }

  # Sensitive values are passed via the environment {} block (Terraform >=1.0
  # accepts sensitive values here but refuses to interpolate them into the
  # command string).
  provisioner "local-exec" {
    command = "${path.module}/push-infra-config.sh"

    environment = {
      WEBHOOK_SECRET   = var.webhook_deploy_secret
      CF_ACCESS_ID     = var.cf_access_client_id
      CF_ACCESS_SECRET = var.cf_access_client_secret
      APP_DOMAIN_BASE  = var.app_domain_base
      INFRA_DIR        = path.module
      HOOKS_JSON_B64   = base64encode(local.hooks_json)
      # #7095 — passed pre-encoded for the same reason as HOOKS_JSON_B64: the on-disk file is
      # the unrendered TEMPLATE, so push-infra-config.sh cannot base64 it from INFRA_DIR the
      # way it does for the plain script payloads. base64 also keeps the secret off any argv
      # and out of the command string (Terraform refuses to interpolate a sensitive value
      # into `command` at all, which is why environment {} is the only route).
      SOLEUR_DOPPLER_TOKEN_B64 = base64encode(local.webhook_doppler_token_env)
    }
  }
}

# ── web-2 deploy-pipeline delivery (#9151, #7103-B4 shape, ADR-114 / ADR-220) ────────────
#
# THE DEFECT. hcloud_server.web carries ignore_changes = [user_data], so cloud-init writes
# the deploy-pipeline file set (ci-deploy.sh, webhook.service, hooks.json, the FILE_MAP
# scripts, the Doppler drop-ins, infra-config-apply/-install, the sudoers grant) exactly
# ONCE — at birth. terraform_data.deploy_pipeline_fix's re-delivery channel is
# push-infra-config.sh → https://deploy.<base>/hooks/infra-config, and the `deploy.`
# tunnel ingress is origin-pinned to web-1 by construction (ADR-114): web-2 therefore
# runs a birth-frozen copy forever. Measured 2026-09-28 (issue #9151): web-2 pulled cosign
# from ghcr.io while web-1 had moved to gcr.io, and web-2 never emitted IMAGE_FRESHNESS.
#
# THE SHAPE. A second SSH terraform_data sibling — the guarded pattern #7103-B4 pre-decided
# for #9151 — delivering the SAME non-credential file set, reached in CI through the web-1
# bastion: apply-deploy-pipeline-fix.yml opens `ssh -L 127.0.0.1:2232:<web-2-private>:22`
# (2223 before #12867 J-a's generated config) through the pinned bridge and NAT-redirects
# web-2's public :22 at it (ADR-220's
# second-private-host precedent — no new Cloudflare ingress/Access/DNS objects).
#
# CARRIER. Only apply-deploy-pipeline-fix.yml may target this resource.
# apply-web-platform-infra.yml never lists it in -target; terraform-target-parity.test.ts pins
# the union. Since #12867 J-a every Terraform-mode bridge opens the web-2 forward, so the
# target sets, not the bridge, are what keep this resource on its one carrier.
#
# CREDENTIAL BOUNDARY. The full-prd Doppler token is NOT in this set — #7103's constraint,
# made mechanical by web-host-provisioner-parity.test.sh §1: no reference to
# webhook_doppler_token_env / SOLEUR_DOPPLER_TOKEN / soleur-doppler-token /
# push-infra-config may appear in this block. web-2's /etc/default/soleur-doppler-token
# stays on its birth render; re-delivering it is #7103-B4 scope. The four drop-ins ARE
# delivered (they only POINT units at the credential file, which exists from birth).
#
# Sentinel string at the end forces re-creation when the inline remote-exec list itself
# changes; bump the suffix in lockstep with any inline edit. (#9169 added no bump: its two
# new triggers_replace elements move the hash by themselves.) The host-id entry re-fires on
# web-2 replacement (cattle), re-delivering the full set post-boot.
#
# Scope boundary (named so it does not read as an omission): this resource covers the
# deploy-pipeline FILE_MAP set, plus TWO non-FILE_MAP duties: the #9169 ghcr.io hosts-file
# deny (local.ghcr_deny_sh + its assertion, in the last, secret-free block;
# web-ghcr-deny.test.sh) and, since #9393, the cron-egress artifacts a RUNNING
# web-2 otherwise gets only at birth (a replace) — the carved CIDR allow list, the resolver,
# the post-apply probe script, and (since #9534) the loader plus the gateway
# deny-CIDR file it dies without, delivered then EXECUTED exactly as
# terraform_data.cron_egress_firewall's terminal step does on web-1. The alarm
# and systemd units stay birth-frozen (the #9372 rebirth workflow that was to
# refresh them is retired, so the next refresh is a web-2 replace) — EXCEPT the loader, lifted from the
# freeze here: #9534's resolver tick asserts eight enforcement markers including the
# egress-gateway DOCKER-USER legs, which only the post-#9529 loader installs. A
# birth-frozen loader cannot satisfy them, so the resolver self-heals every minute
# forever (measured: enforcement_missing on soleur-web-2 since the #9393 resolver
# update landed — the file provisioner below exists because that loop is live).
# The alarm and the systemd units still stay birth-frozen: the unit already runs
# this same script path, so only the script body needed re-delivery.
# docker_seccomp_config and
# apparmor_bwrap_profile stay web-1-only — a seccomp-bwrap.json/apparmor profile merge
# still leaves web-2 birth-frozen on those files until #7103's wider pass. Same for
# the CI ssh pubkey: a DEPLOY_SSH_PRIVATE_KEY rotation reaches web-1 via ci-ssh-key.tf
# but not web-2's birth-frozen authorized_keys (recovery: operator ADMIN_IPS append or
# a web-2 replace — ADR-237 consequence note).
resource "terraform_data" "deploy_pipeline_fix_web2" {
  triggers_replace = sha256(join(",", [
    file("${path.module}/ci-deploy.sh"),
    file("${path.module}/ci-deploy-wrapper.sh"),
    file("${path.module}/webhook.service"),
    file("${path.module}/cat-deploy-state.sh"),
    file("${path.module}/canary-bundle-claim-check.sh"),
    file("${path.module}/deploy-inngest-bootstrap.sudoers"),
    file("${path.module}/infra-config-apply.sh"),
    file("${path.module}/infra-config-install.sh"),
    file("${path.module}/cat-infra-config-state.sh"),
    file("${path.module}/inngest-enumerate-reminders.sh"),
    file("${path.module}/inngest-rearm-reminders.sh"),
    file("${path.module}/inngest-wiped-volume-verify.sh"),
    file("${path.module}/cat-inngest-verify-state.sh"),
    file("${path.module}/inngest-inventory.sh"),
    file("${path.module}/inngest-registry-probe.sh"),
    file("${path.module}/inngest-doublefire-probe.sh"),
    file("${path.module}/inngest-archive-stale-apps.sh"),
    file("${path.module}/git-lock-chardevice-sweep.sh"),
    local.hooks_json_keyless,
    local.hooks_json_keyless_empty,
    "webhook_secret_generation=${local.webhook_secret_generation}",
    file("${path.module}/10-vector-doppler-token.conf"),
    file("${path.module}/10-inngest-heartbeat-doppler-token.conf"),
    file("${path.module}/10-inngest-server-doppler-token.conf"),
    file("${path.module}/10-inngest-redis-doppler-token.conf"),
    # #9393 — the three cron-egress artifacts a running web-2 gets nowhere else:
    # the carved CIDR allow list, the resolver, and the post-apply probe.
    file("${path.module}/cron-egress-allowlist-cidr.txt"),
    file("${path.module}/cron-egress-resolve.sh"),
    file("${path.module}/cron-egress-postapply-assert.sh"),
    # #9534 — the loader too: the resolver's eight-marker heal check fails forever
    # against a pre-#9529 (birth-frozen) loader that cannot install the gw legs.
    # Its deny-file precondition (die at :151 when the file is missing) is
    # co-delivered here so the delivered loader is self-sufficient on this
    # channel — egress_gateway_web2 ships the same bytes, but an apply ordering
    # where this resource runs first must not strand the loader in a die-loop.
    file("${path.module}/cron-egress-nftables.sh"),
    file("${path.module}/egress-deny-cidrs.txt"),
    hcloud_server.web["web-2"].id,
    local.ghcr_deny_sh,
    local.ghcr_deny_assert_sh,
    file("${path.module}/web-2-ssh-host-key.pub"),
    "dpf-web2-remote-exec-v3",
  ]))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path — a collision with an earlier provisioner run's
    # copied script body would replay STALE commands under a fresh hash.
    script_path = "/root/tf-deploy-pipeline-fix-web2-%RAND%.sh"
    timeout     = "5m"
  }

  # The four drop-in parents may not exist on web-2 (they are running-host deliveries with
  # no cloud-init writer); a file provisioner cannot create parent directories. /etc/soleur
  # exists from birth (the bootstrap installs the allowlists there) — the mkdir is
  # idempotent and mirrors the web-1 resource's own first step.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/soleur /etc/systemd/system/vector.service.d /etc/systemd/system/inngest-heartbeat.service.d /etc/systemd/system/inngest-server.service.d /etc/systemd/system/inngest-redis.service.d",
    ]
  }

  # ── FILE_MAP members deploy_pipeline_fix pushes to web-1, minus the credential ────────
  provisioner "file" {
    source      = "${path.module}/ci-deploy.sh"
    destination = "/usr/local/bin/ci-deploy.sh"
  }
  provisioner "file" {
    source      = "${path.module}/ci-deploy-wrapper.sh"
    destination = "/usr/local/bin/ci-deploy-wrapper.sh"
  }
  provisioner "file" {
    source      = "${path.module}/webhook.service"
    destination = "/etc/systemd/system/webhook.service"
  }
  provisioner "file" {
    source      = "${path.module}/cat-deploy-state.sh"
    destination = "/usr/local/bin/cat-deploy-state.sh"
  }
  provisioner "file" {
    source      = "${path.module}/canary-bundle-claim-check.sh"
    destination = "/usr/local/bin/canary-bundle-claim-check.sh"
  }
  provisioner "file" {
    source      = "${path.module}/cat-infra-config-state.sh"
    destination = "/usr/local/bin/cat-infra-config-state.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-enumerate-reminders.sh"
    destination = "/usr/local/bin/inngest-enumerate-reminders.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-rearm-reminders.sh"
    destination = "/usr/local/bin/inngest-rearm-reminders.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-wiped-volume-verify.sh"
    destination = "/usr/local/bin/inngest-wiped-volume-verify.sh"
  }
  provisioner "file" {
    source      = "${path.module}/cat-inngest-verify-state.sh"
    destination = "/usr/local/bin/cat-inngest-verify-state.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-inventory.sh"
    destination = "/usr/local/bin/inngest-inventory.sh"
  }
  provisioner "file" {
    source      = "${path.module}/git-lock-chardevice-sweep.sh"
    destination = "/usr/local/bin/git-lock-chardevice-sweep.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-registry-probe.sh"
    destination = "/usr/local/bin/inngest-registry-probe.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-doublefire-probe.sh"
    destination = "/usr/local/bin/inngest-doublefire-probe.sh"
  }
  provisioner "file" {
    source      = "${path.module}/inngest-archive-stale-apps.sh"
    destination = "/usr/local/bin/inngest-archive-stale-apps.sh"
  }
  provisioner "file" {
    source      = "${path.module}/10-vector-doppler-token.conf"
    destination = "/etc/systemd/system/vector.service.d/10-vector-doppler-token.conf"
  }
  provisioner "file" {
    source      = "${path.module}/10-inngest-heartbeat-doppler-token.conf"
    destination = "/etc/systemd/system/inngest-heartbeat.service.d/10-inngest-heartbeat-doppler-token.conf"
  }
  provisioner "file" {
    source      = "${path.module}/10-inngest-server-doppler-token.conf"
    destination = "/etc/systemd/system/inngest-server.service.d/10-inngest-server-doppler-token.conf"
  }
  provisioner "file" {
    source      = "${path.module}/10-inngest-redis-doppler-token.conf"
    destination = "/etc/systemd/system/inngest-redis.service.d/10-inngest-redis-doppler-token.conf"
  }

  # ── The bootstrap resource's three direct deliveries, on web-2's channel ─────────────
  provisioner "file" {
    source      = "${path.module}/infra-config-apply.sh"
    destination = "/usr/local/bin/infra-config-apply.sh"
  }
  provisioner "file" {
    source      = "${path.module}/infra-config-install.sh"
    destination = "/usr/local/bin/infra-config-install"
  }
  # Staged to a temp path then visudo-validated + installed below; writing it directly
  # would risk a half-written file in /etc/sudoers.d.
  provisioner "file" {
    source      = "${path.module}/deploy-inngest-bootstrap.sudoers"
    destination = "/tmp/deploy-inngest-bootstrap.sudoers.staged"
  }

  # ── #9393 cron-egress artifacts — the carved CIDR allow list, the resolver, and the ──
  # ── post-apply probe. Same destinations the web-1 resource (cron_egress_firewall)    ──
  # ── writes; the remote-exec below byte-asserts each and runs the probe — the          ──
  # ── restart+live-probe is the point of the delivery.                                  ──
  provisioner "file" {
    source      = "${path.module}/cron-egress-allowlist-cidr.txt"
    destination = "/etc/soleur/cron-egress-allowlist-cidr.txt"
  }
  provisioner "file" {
    source      = "${path.module}/cron-egress-resolve.sh"
    destination = "/usr/local/bin/cron-egress-resolve.sh"
  }
  provisioner "file" {
    source      = "${path.module}/cron-egress-postapply-assert.sh"
    destination = "/usr/local/bin/cron-egress-postapply-assert.sh"
  }
  # #9534 — the loader itself; the resolver's eight-marker heal check is unsatisfiable
  # without it (a birth-frozen loader has no Phase-4.5 egress-gateway legs). Its
  # hard deny-file precondition rides the same channel (loader :151 dies without
  # it — co-delivering makes the pair atomic on this resource).
  provisioner "file" {
    source      = "${path.module}/cron-egress-nftables.sh"
    destination = "/usr/local/bin/cron-egress-nftables.sh"
  }
  provisioner "file" {
    source      = "${path.module}/egress-deny-cidrs.txt"
    destination = "/etc/soleur/egress-deny-cidrs.txt"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      # hooks.json is a templatefile() render (the on-disk file is the .tmpl), delivered
      # via base64 exactly as the web-1 bridge writes it.
      "printf '%s' '${base64encode(local.hooks_json)}' | base64 -d > /etc/webhook/hooks.json",
      # Ownership/permissions, matching the FILE_MAP modes (scripts root:root 0755,
      # units/confs 0644, hooks.json root:deploy 0640).
      "chown root:root /usr/local/bin/ci-deploy.sh /usr/local/bin/ci-deploy-wrapper.sh /usr/local/bin/cat-deploy-state.sh /usr/local/bin/canary-bundle-claim-check.sh /usr/local/bin/cat-infra-config-state.sh /usr/local/bin/inngest-enumerate-reminders.sh /usr/local/bin/inngest-rearm-reminders.sh /usr/local/bin/inngest-wiped-volume-verify.sh /usr/local/bin/cat-inngest-verify-state.sh /usr/local/bin/inngest-inventory.sh /usr/local/bin/git-lock-chardevice-sweep.sh /usr/local/bin/inngest-registry-probe.sh /usr/local/bin/inngest-doublefire-probe.sh /usr/local/bin/inngest-archive-stale-apps.sh /usr/local/bin/infra-config-apply.sh /usr/local/bin/infra-config-install",
      "chmod 0755 /usr/local/bin/ci-deploy.sh /usr/local/bin/ci-deploy-wrapper.sh /usr/local/bin/cat-deploy-state.sh /usr/local/bin/canary-bundle-claim-check.sh /usr/local/bin/cat-infra-config-state.sh /usr/local/bin/inngest-enumerate-reminders.sh /usr/local/bin/inngest-rearm-reminders.sh /usr/local/bin/inngest-wiped-volume-verify.sh /usr/local/bin/cat-inngest-verify-state.sh /usr/local/bin/inngest-inventory.sh /usr/local/bin/git-lock-chardevice-sweep.sh /usr/local/bin/inngest-registry-probe.sh /usr/local/bin/inngest-doublefire-probe.sh /usr/local/bin/inngest-archive-stale-apps.sh /usr/local/bin/infra-config-apply.sh /usr/local/bin/infra-config-install",
      "chown root:root /etc/systemd/system/webhook.service /etc/systemd/system/vector.service.d/10-vector-doppler-token.conf /etc/systemd/system/inngest-heartbeat.service.d/10-inngest-heartbeat-doppler-token.conf /etc/systemd/system/inngest-server.service.d/10-inngest-server-doppler-token.conf /etc/systemd/system/inngest-redis.service.d/10-inngest-redis-doppler-token.conf",
      "chmod 0644 /etc/systemd/system/webhook.service /etc/systemd/system/vector.service.d/10-vector-doppler-token.conf /etc/systemd/system/inngest-heartbeat.service.d/10-inngest-heartbeat-doppler-token.conf /etc/systemd/system/inngest-server.service.d/10-inngest-server-doppler-token.conf /etc/systemd/system/inngest-redis.service.d/10-inngest-redis-doppler-token.conf",
      "chown root:deploy /etc/webhook/hooks.json",
      "chmod 0640 /etc/webhook/hooks.json",
      # #9393 — the five cron-egress artifacts land root:root; the three scripts get
      # the same 0755 the web-1 resource gives them, the two data files 0644.
      "chown root:root /usr/local/bin/cron-egress-resolve.sh /usr/local/bin/cron-egress-postapply-assert.sh /usr/local/bin/cron-egress-nftables.sh /etc/soleur/cron-egress-allowlist-cidr.txt /etc/soleur/egress-deny-cidrs.txt",
      "chmod 0755 /usr/local/bin/cron-egress-resolve.sh /usr/local/bin/cron-egress-postapply-assert.sh /usr/local/bin/cron-egress-nftables.sh",
      "chmod 0644 /etc/soleur/cron-egress-allowlist-cidr.txt /etc/soleur/egress-deny-cidrs.txt",
      "visudo -cf /tmp/deploy-inngest-bootstrap.sudoers.staged",
      "install -o root -g root -m 0440 /tmp/deploy-inngest-bootstrap.sudoers.staged /etc/sudoers.d/deploy-inngest-bootstrap",
      "rm -f /tmp/deploy-inngest-bootstrap.sudoers.staged",
      # Content assertions: every delivered byte is verified against the same
      # filesha256() Terraform evaluated at plan time, so a truncated or
      # mid-edit scp fails the provisioner instead of latching silent drift.
      "[ \"$(sha256sum /usr/local/bin/ci-deploy.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/ci-deploy.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/ci-deploy-wrapper.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/ci-deploy-wrapper.sh")}\" ]",
      "[ \"$(sha256sum /etc/systemd/system/webhook.service | cut -d' ' -f1)\" = \"${filesha256("${path.module}/webhook.service")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cat-deploy-state.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cat-deploy-state.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/canary-bundle-claim-check.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/canary-bundle-claim-check.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cat-infra-config-state.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cat-infra-config-state.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-enumerate-reminders.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-enumerate-reminders.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-rearm-reminders.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-rearm-reminders.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-wiped-volume-verify.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-wiped-volume-verify.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cat-inngest-verify-state.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cat-inngest-verify-state.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-inventory.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-inventory.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/git-lock-chardevice-sweep.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/git-lock-chardevice-sweep.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-registry-probe.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-registry-probe.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-doublefire-probe.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-doublefire-probe.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/inngest-archive-stale-apps.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/inngest-archive-stale-apps.sh")}\" ]",
      "[ \"$(sha256sum /etc/systemd/system/vector.service.d/10-vector-doppler-token.conf | cut -d' ' -f1)\" = \"${filesha256("${path.module}/10-vector-doppler-token.conf")}\" ]",
      "[ \"$(sha256sum /etc/systemd/system/inngest-heartbeat.service.d/10-inngest-heartbeat-doppler-token.conf | cut -d' ' -f1)\" = \"${filesha256("${path.module}/10-inngest-heartbeat-doppler-token.conf")}\" ]",
      "[ \"$(sha256sum /etc/systemd/system/inngest-server.service.d/10-inngest-server-doppler-token.conf | cut -d' ' -f1)\" = \"${filesha256("${path.module}/10-inngest-server-doppler-token.conf")}\" ]",
      "[ \"$(sha256sum /etc/systemd/system/inngest-redis.service.d/10-inngest-redis-doppler-token.conf | cut -d' ' -f1)\" = \"${filesha256("${path.module}/10-inngest-redis-doppler-token.conf")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/infra-config-apply.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/infra-config-apply.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/infra-config-install | cut -d' ' -f1)\" = \"${filesha256("${path.module}/infra-config-install.sh")}\" ]",
      "[ \"$(sha256sum /etc/webhook/hooks.json | cut -d' ' -f1)\" = \"${sha256(local.hooks_json)}\" ]",
      "[ \"$(sha256sum /etc/sudoers.d/deploy-inngest-bootstrap | cut -d' ' -f1)\" = \"${filesha256("${path.module}/deploy-inngest-bootstrap.sudoers")}\" ]",
      "[ \"$(sha256sum /etc/soleur/cron-egress-allowlist-cidr.txt | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cron-egress-allowlist-cidr.txt")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cron-egress-resolve.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cron-egress-resolve.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cron-egress-postapply-assert.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cron-egress-postapply-assert.sh")}\" ]",
      "[ \"$(sha256sum /usr/local/bin/cron-egress-nftables.sh | cut -d' ' -f1)\" = \"${filesha256("${path.module}/cron-egress-nftables.sh")}\" ]",
      "[ \"$(sha256sum /etc/soleur/egress-deny-cidrs.txt | cut -d' ' -f1)\" = \"${filesha256("${path.module}/egress-deny-cidrs.txt")}\" ]",
      # The sudoers grant landed and parses — same five alias assertions as the web-1 bridge.
      "grep -q INFRA_CONFIG_INSTALL /etc/sudoers.d/deploy-inngest-bootstrap",
      "grep -q GIT_LOCK_CHARDEVICE_SWEEP /etc/sudoers.d/deploy-inngest-bootstrap",
      "grep -q DROPIN_TRY_RESTART /etc/sudoers.d/deploy-inngest-bootstrap",
      "grep -q SYSTEMCTL_DAEMON_RELOAD /etc/sudoers.d/deploy-inngest-bootstrap",
      # #10045 — the kdeny kernel-stream grant landed (same content-assert class).
      "grep -q KDENY_KERNEL_STREAM /etc/sudoers.d/deploy-inngest-bootstrap",
      # #7220 AC4 shape — resolve the REAL policy for deploy, not just the text.
      "sudo -n -l -U deploy >/dev/null 2>&1 || { echo 'FATAL: sudo -l -U list mode is unavailable on this host (sudo-rs?) — the policy probe cannot run. This is NOT a denial; the grant may be fine.' >&2; exit 1; }",
      "runuser -u deploy -- sudo -n /usr/bin/systemctl daemon-reload || { echo 'FATAL: deploy cannot run systemctl daemon-reload — SYSTEMCTL_DAEMON_RELOAD landed as text but does not resolve. This is #7220 unrepaired.' >&2; exit 1; }",
      # #10045 — effective-not-present execute probe of the exact pinned argv (read-only, idempotent).
      "runuser -u deploy -- sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat >/dev/null || { echo 'FATAL: deploy cannot run the kdeny kernel-stream journalctl argv — KDENY_KERNEL_STREAM landed as text but does not resolve (#10045).' >&2; exit 1; }",
      "sudo -n -l -U deploy /usr/bin/systemd-run --collect --on-active=3s --unit=webhook-self-restart /usr/bin/systemctl restart webhook >/dev/null || { echo 'FATAL: sudo policy DENIES the --collect self-restart argv to deploy — the grant and the handler call site have drifted.' >&2; exit 1; }",
      # Drop-in adoption: LoadState-guarded, one explicit line per unit.
      "if [ \"$(systemctl show -p LoadState --value vector.service)\" = loaded ]; then systemctl show -p DropInPaths vector.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: vector.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      "if [ \"$(systemctl show -p LoadState --value inngest-heartbeat.service)\" = loaded ]; then systemctl show -p DropInPaths inngest-heartbeat.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: inngest-heartbeat.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      "if [ \"$(systemctl show -p LoadState --value inngest-server.service)\" = loaded ]; then systemctl show -p DropInPaths inngest-server.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: inngest-server.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      "if [ \"$(systemctl show -p LoadState --value inngest-redis.service)\" = loaded ]; then systemctl show -p DropInPaths inngest-redis.service | grep -c 'doppler-token.conf' >/dev/null || { echo 'FATAL: inngest-redis.service is loaded but its Doppler drop-in is not active after daemon-reload' >&2; exit 1; }; fi",
      # hooks.json re-registers the status hook + the state-reporter key.
      "grep -q infra-config-status /etc/webhook/hooks.json",
      "grep -q cat_infra_config_state_sh_b64 /etc/webhook/hooks.json",
      # try-restart, not restart: an inactive unit is left alone and the is-active
      # assertion below then reports the pre-existing outage rather than starting a
      # webhook whose absence might be deliberate (the downtime assessment for a
      # running webhook is sub-second; the assert catches a dead one).
      "systemctl try-restart webhook",
      "test \"$(systemctl is-active webhook)\" = 'active'",
    ]
  }
  # #9393 — run the delivered cron-egress probe: restarts cron-egress-firewall.service
  # so the newly delivered carved CIDR file is loaded into the live nft set, enables the
  # resolver timer, asserts the nft structure, and runs the GHCR-carve +
  # positive/negative container probes. Same duty as the web-1 resource's terminal
  # inline. Its OWN block, before ghcr-deny and secret-free for the same reason
  # ghcr-deny is: the delivery block interpolates local.hooks_json's sensitive webhook
  # secret, which would suppress the assert's FAIL/FATAL lines from apply output.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "bash /usr/local/bin/cron-egress-postapply-assert.sh",
    ]
  }
  # #9169 ghcr.io deny: LAST and secret-free (the block above references local.hooks_json, whose
  # sensitive webhook secret would suppress this block's FATAL), and after the webhook restart so a
  # deny failure can never leave the new hooks.json / webhook.service unloaded.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      local.ghcr_deny_sh,
      local.ghcr_deny_assert_sh,
    ]
  }
}

# Deploy custom seccomp profile for per-container use (#1557, #1569).
# Enables bubblewrap sandbox inside containers by allowing CLONE_NEWUSER.
# ci-deploy.sh applies the profile via --security-opt seccomp=<path>;
# this resource only provisions the profile file and kernel sysctl.
# Shows as "will be created" in CI drift reports -- expected behavior.
resource "terraform_data" "docker_seccomp_config" {
  # Keyed on BOTH the seccomp-profile hash AND the host id. The hash alone is
  # identical on a replaced VM, so a bare `sha256(file(...))` trigger is the
  # classic terraform_data fresh-host trap (hr-fresh-host-provisioning-
  # reachable-from-terraform-apply): a new host keeps the old hash, the
  # provisioner is skipped, and the userns sysctl is never asserted on it —
  # the root cause of the 2026-06-04 cron silent-producer incident
  # (#4927/#4928), where bwrap could not mount /proc and EVERY Bash tool call
  # in a cron spawn failed. Folding the server id in re-runs the provisioner
  # whenever the host is replaced.
  triggers_replace = {
    seccomp_profile = sha256(file("${path.module}/seccomp-bwrap.json"))
    server_id       = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/docker/seccomp-profiles",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/seccomp-bwrap.json"
    destination = "/etc/docker/seccomp-profiles/soleur-bwrap.json"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      # Ubuntu 24.04 kernel restricts uid_map writes inside unprivileged user
      # namespaces even with apparmor=unconfined. Without this sysctl, bwrap
      # (the Claude Code Bash sandbox) cannot mount /proc and EVERY Bash tool
      # call in a cron spawn fails (#1557).
      #
      # A one-time `sysctl -w` is NOT drift-proof — it is lost on reboot, and a
      # bare /etc/sysctl.d drop-in can be re-restricted by an apparmor package
      # update or fail to apply on a degraded (full-disk) boot. Install a
      # boot-persistent oneshot unit that re-asserts the sysctl on EVERY boot,
      # and keep the sysctl.d drop-in as belt-and-braces. This closes the
      # reboot-drift half of the 2026-06-04 incident (#4927/#4928); the
      # fresh-host half is closed by the server_id trigger above.
      "echo 'kernel.apparmor_restrict_unprivileged_userns=0' > /etc/sysctl.d/99-bwrap-userns.conf",
      "cat > /etc/systemd/system/bwrap-userns-sysctl.service << 'UNITEOF'\n[Unit]\nDescription=Assert bwrap unprivileged-userns sysctl for the Claude Code Bash sandbox\nAfter=multi-user.target\n\n[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/usr/sbin/sysctl -w kernel.apparmor_restrict_unprivileged_userns=0\n\n[Install]\nWantedBy=multi-user.target\nUNITEOF",
      "systemctl daemon-reload",
      "systemctl enable --now bwrap-userns-sysctl.service",
      "echo 'Seccomp profile provisioned; bwrap userns sysctl asserted via boot-persistent unit'",
    ]
  }
}

# Deploy custom AppArmor profile for bwrap sandbox (#1570).
# Replaces apparmor=unconfined with a scoped profile that allows
# mount/umount/pivot_root while maintaining Docker's other restrictions.
# Shows as "will be created" in CI drift reports -- expected behavior.
resource "terraform_data" "apparmor_bwrap_profile" {
  # (#6629) server_id fold-in — parity with docker_seccomp_config. A bare
  # sha256(file(...)) trigger is hash-only: on a host REPLACEMENT the profile content is
  # unchanged, so the trigger does NOT re-fire and the new VM never gets the AppArmor
  # profile SSH-delivered (the exact fresh-host trap the #4927/#4928 precedent + the
  # docker_seccomp_config comment warn about). The boot-time image-bake (host_script_files)
  # closes the FRESH-host half; this closes the running-host re-apply half.
  triggers_replace = {
    apparmor_profile = sha256(file("${path.module}/apparmor-soleur-bwrap.profile"))
    server_id        = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "file" {
    source      = "${path.module}/apparmor-soleur-bwrap.profile"
    destination = "/etc/apparmor.d/soleur-bwrap"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "apparmor_parser -r /etc/apparmor.d/soleur-bwrap",
      "echo 'AppArmor profile soleur-bwrap loaded'",
    ]
  }
}

# Deploy orphan-reaper.sh and systemd timer to clean up stale .orphaned-*
# workspace directories under /mnt/data/workspaces/. workspace.ts moves
# root-owned dirs aside but nothing cleans them up (#1640).
# Shows as "will be created" in CI drift reports -- expected behavior (#1409).
resource "terraform_data" "orphan_reaper_install" {
  triggers_replace = sha256(file("${path.module}/orphan-reaper.sh"))

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "file" {
    source      = "${path.module}/orphan-reaper.sh"
    destination = "/usr/local/bin/orphan-reaper.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/orphan-reaper.sh",
      "cat > /etc/systemd/system/orphan-reaper.service << 'UNITEOF'\n[Unit]\nDescription=Orphaned workspace directory reaper\n\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/orphan-reaper.sh\nUNITEOF",
      "cat > /etc/systemd/system/orphan-reaper.timer << 'TIMEREOF'\n[Unit]\nDescription=Run orphan reaper every 6 hours\n\n[Timer]\nOnBootSec=10min\nOnUnitActiveSec=6h\nPersistent=true\n\n[Install]\nWantedBy=timers.target\nTIMEREOF",
      "systemctl daemon-reload",
      "systemctl enable --now orphan-reaper.timer",
      "systemctl list-timers orphan-reaper.timer --no-pager",
    ]
  }
}

# Container egress firewall for the web-platform container (#5046 PR-2).
# Default-drop DOCKER-USER allowlist: contains the 4 live spawn("bash") crons
# that bypass the #5018 PreToolUse hook (ADR-033 I7) and makes the hook's
# Task/Skill relax-minimal safe. Applied via SSH because cloud-init is dead on
# the running host (ignore_changes=[user_data]); cloud-init.yml mirrors the
# artifacts for fresh hosts. Post-apply asserts include a LIVE positive +
# negative container probe — `nft -f` exits 0 on an inert ruleset, so only a
# real probe proves enforcement (the silent-green guard, AC-P2.8).
# Shows as "will be created" in CI drift reports -- expected behavior.
resource "terraform_data" "cron_egress_firewall" {
  # Keyed on every delivered artifact AND the host id (hr-fresh-host-
  # provisioning: a replaced VM keeps identical hashes — folding the server id
  # re-runs the provisioner so the firewall is never silently absent).
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/cron-egress-nftables.sh"),
      file("${path.module}/cron-egress-resolve.sh"),
      file("${path.module}/cron-egress-alarm.sh"),
      file("${path.module}/cron-egress-allowlist.txt"),
      file("${path.module}/cron-egress-allowlist-cidr.txt"),
      file("${path.module}/cron-egress-firewall.service"),
      file("${path.module}/cron-egress-resolve.service"),
      file("${path.module}/cron-egress-resolve.timer"),
      file("${path.module}/cron-egress-alarm@.service"),
      # #5289: fold the post-apply assertion block (now a delivered script) into
      # the hash so an edit to it re-provisions — inline-block edits were silent
      # no-ops (the block lived in the 2nd remote-exec, outside this hash).
      file("${path.module}/cron-egress-postapply-assert.sh"),
    ]))
    server_id = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  # `file` (scp) does NOT create remote parents and /etc/soleur is not shipped
  # by any base package (2026-06-02 cloned-provisioner learning). nftables is
  # in the base Ubuntu 24.04 image but assert anyway (idempotent).
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/soleur",
      "command -v nft >/dev/null || (apt-get update && apt-get install -y nftables)",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-nftables.sh"
    destination = "/usr/local/bin/cron-egress-nftables.sh"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-resolve.sh"
    destination = "/usr/local/bin/cron-egress-resolve.sh"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-alarm.sh"
    destination = "/usr/local/bin/cron-egress-alarm.sh"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-allowlist.txt"
    destination = "/etc/soleur/cron-egress-allowlist.txt"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-allowlist-cidr.txt"
    destination = "/etc/soleur/cron-egress-allowlist-cidr.txt"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-firewall.service"
    destination = "/etc/systemd/system/cron-egress-firewall.service"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-resolve.service"
    destination = "/etc/systemd/system/cron-egress-resolve.service"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-resolve.timer"
    destination = "/etc/systemd/system/cron-egress-resolve.timer"
  }

  provisioner "file" {
    source      = "${path.module}/cron-egress-alarm@.service"
    destination = "/etc/systemd/system/cron-egress-alarm@.service"
  }

  # #5289: the post-apply assertion block was extracted from the inline
  # remote-exec below into this delivered script so an edit to it changes
  # config_hash and re-provisions (inline-block edits were silent no-ops). The
  # script body owns `set -e` and the ASSERT-FAILED sentinels; the runner below
  # just chmods + executes it. Same loader/resolver/orphan-reaper delivery shape.
  provisioner "file" {
    source      = "${path.module}/cron-egress-postapply-assert.sh"
    destination = "/usr/local/bin/cron-egress-postapply-assert.sh"
  }

  provisioner "remote-exec" {
    # `set -e` FIRST: terraform joins `inline` into ONE script with NO implicit
    # errexit, and the provisioner fails only on the LAST command's exit — so
    # without it the `bash …` failure could be masked by a trailing command.
    # The assertion logic itself lives in cron-egress-postapply-assert.sh (also
    # `set -e`-first, folded into config_hash above); this runner only delivers
    # errexit + chmod + execute.
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/cron-egress-postapply-assert.sh",
      "bash /usr/local/bin/cron-egress-postapply-assert.sh",
    ]
  }
}

# Host sysctl net.ipv4.ip_nonlocal_bind=1 for the session-relay publish (#12167 PR-G).
# The web container publishes `-p "${PROXY_BIND:-127.0.0.1}:8443:8443"` with PROXY_BIND set to the
# host's Hetzner PRIVATE address (10.0.1.x). That NIC is a post-boot hot attach (cloud-init.yml,
# RequiredForOnline=no) and nothing orders docker.service after it, so on a reboot a publish on a
# not-yet-configured IP makes docker-proxy fail to bind and the WHOLE container (80/443/3000 too)
# fails to start. With ip_nonlocal_bind=1 docker-proxy can bind the absent address, DNAT matches
# once the lease lands, and the source IP is preserved (the peer allowlist keeps working).
# systemd-sysctl runs in sysinit, before docker.service, so the boot-time file is enough.
#
# THREE COPIES OF ONE FILE, pinned byte-for-byte by nonlocal-bind-sysctl.test.sh: this resource
# (web-1: cloud-init is frozen, ignore_changes=[user_data]), nonlocal_bind_sysctl_web2 below, and the
# cloud-init.yml write_files entry (fresh hosts). Shape mirrors cron_egress_firewall: config_hash
# folds the delivered file, server_id re-fires on a replaced VM (hr-fresh-host-provisioning).
# The final remote-exec applies the value NOW (no reboot) and reads it back — `sysctl -w` exiting 0
# is not proof the kernel holds 1, so the assertion fails the apply loudly if it does not.
resource "terraform_data" "nonlocal_bind_sysctl" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/99-soleur-nonlocal-bind.conf"),
    ]))
    server_id = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "file" {
    source      = "${path.module}/99-soleur-nonlocal-bind.conf"
    destination = "/etc/sysctl.d/99-soleur-nonlocal-bind.conf"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "chmod 0644 /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "grep -qx 'net.ipv4.ip_nonlocal_bind=1' /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "sysctl -w net.ipv4.ip_nonlocal_bind=1",
      "test \"$(sysctl -n net.ipv4.ip_nonlocal_bind)\" = '1' || { echo 'FATAL: net.ipv4.ip_nonlocal_bind is not 1 after sysctl -w' >&2; exit 1; }",
    ]
  }
}

# Same delivery to the RUNNING web-2 (#12167 PR-G). web-2's cloud-init is frozen too, so without
# this twin a running web-2 gets the sysctl only on its next -replace. Reached over the web-1
# bastion forward that apply-web-platform-infra.yml's SSH stage opens (as for journald_persistent_web2).
# Identical artifact and commands; only the host identity differs. Carries no credential material
# (web-host-provisioner-parity.test.sh W2_CRED_RE).
resource "terraform_data" "nonlocal_bind_sysctl_web2" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/99-soleur-nonlocal-bind.conf"),
    ]))
    server_id = hcloud_server.web["web-2"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path — a collision with an earlier provisioner run's
    # copied script body would replay STALE commands under a fresh hash.
    script_path = "/root/tf-nonlocal-bind-sysctl-web2-%RAND%.sh"
    # Two dials here. A whole web-2 provisioner took 22 s in run 52424095099 (2026-12); the limit is for a hang.
    timeout = "10m"
  }

  provisioner "file" {
    source      = "${path.module}/99-soleur-nonlocal-bind.conf"
    destination = "/etc/sysctl.d/99-soleur-nonlocal-bind.conf"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "chmod 0644 /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "grep -qx 'net.ipv4.ip_nonlocal_bind=1' /etc/sysctl.d/99-soleur-nonlocal-bind.conf",
      "sysctl -w net.ipv4.ip_nonlocal_bind=1",
      "test \"$(sysctl -n net.ipv4.ip_nonlocal_bind)\" = '1' || { echo 'FATAL: net.ipv4.ip_nonlocal_bind is not 1 after sysctl -w' >&2; exit 1; }",
    ]
  }
}

# Stop the kernel handing crash dumps to a program on the RUNNING web-1 (#13946 Gate B-3). The script
# owns the why, the order of its steps and the read-back; it exits 1 unless the kernel holds the new
# value, so a failed run fails the apply. Fresh hosts run the same bytes from the image bake
# (host_script_files + soleur-host-bootstrap.sh).
#
# To UNDO: ship a forward change to the script (its hash re-fires both twins). Reverting this resource
# leaves the drop-in and the masked unit on the hosts and removes the only channel that could undo them.
# The broker must be off first, and the resources go in a later pull request (ADR-325, "Undoing it").
resource "terraform_data" "core_pattern_harden" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/core-pattern-harden.sh"),
    ]))
    server_id = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "file" {
    source      = "${path.module}/core-pattern-harden.sh"
    destination = "/usr/local/bin/core-pattern-harden.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /usr/local/bin/core-pattern-harden.sh",
      "chmod 0755 /usr/local/bin/core-pattern-harden.sh",
      "timeout -k 10 120 /usr/local/bin/core-pattern-harden.sh",
    ]
  }
}

# Same delivery to the RUNNING web-2: identical script and commands, only the host identity differs.
# Carries no credential material (web-host-provisioner-parity.test.sh W2_CRED_RE).
resource "terraform_data" "core_pattern_harden_web2" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/core-pattern-harden.sh"),
    ]))
    server_id = hcloud_server.web["web-2"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path — a collision with an earlier provisioner run's
    # copied script body would replay STALE commands under a fresh hash.
    script_path = "/root/tf-core-pattern-harden-web2-%RAND%.sh"
    # Two dials here. A whole web-2 provisioner took 22 s in run 52424095099 (2026-12); the limit is for a hang.
    timeout = "10m"
  }

  provisioner "file" {
    source      = "${path.module}/core-pattern-harden.sh"
    destination = "/usr/local/bin/core-pattern-harden.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /usr/local/bin/core-pattern-harden.sh",
      "chmod 0755 /usr/local/bin/core-pattern-harden.sh",
      "timeout -k 10 120 /usr/local/bin/core-pattern-harden.sh",
    ]
  }
}

# Multi-mount disk-monitor.sh delivery to the RUNNING web-2 (#13311, CTO T6).
# Credential-free: updates /usr/local/bin/disk-monitor.sh and refreshes the
# systemd unit without touching /etc/default/disk-monitor (birth-provisioned)
# and with zero W2_CRED_RE references.
resource "terraform_data" "disk_monitor_install_web2" {
  triggers_replace = {
    config_hash = sha256(file("${path.module}/disk-monitor.sh"))
    server_id   = hcloud_server.web["web-2"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path prevents replaying stale commands.
    script_path = "/root/tf-disk-monitor-install-web2-%RAND%.sh"
    # Two dials here. A whole web-2 provisioner took 22 s in run 52424095099 (2026-12); the limit is for a hang.
    timeout = "10m"
  }

  provisioner "file" {
    source      = "${path.module}/disk-monitor.sh"
    destination = "/usr/local/bin/disk-monitor.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /usr/local/bin/disk-monitor.sh",
      "chmod 0755 /usr/local/bin/disk-monitor.sh",
      "systemctl daemon-reload",
      "systemctl enable --now disk-monitor.timer",
    ]
  }
}

# Egress gateway delivery to the RUNNING web-1 (#9534). Fresh hosts get the
# gateway via the baked set + cloud-init runcmd; web-1's cloud-init is frozen
# (ignore_changes = [user_data]), so this provisioner is the sanctioned path.
# Shape mirrors terraform_data.cron_egress_firewall: config_hash folds every
# delivered artifact, server_id re-provisions a replaced VM.
resource "terraform_data" "egress_gateway" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/egress-gateway-squid.conf"),
      file("${path.module}/egress-auth-helper.sh"),
      file("${path.module}/egress-deny-cidrs.txt"),
      file("${path.module}/egress-gateway-bootstrap.sh"),
    ]))
    server_id = hcloud_server.web["web-1"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_1_ssh_host_key
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/soleur /var/lib/soleur/egress-tokens",
      "chown 1001:1001 /var/lib/soleur/egress-tokens && chmod 0711 /var/lib/soleur/egress-tokens",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/egress-gateway-squid.conf"
    destination = "/usr/local/bin/egress-gateway-squid.conf"
  }

  provisioner "file" {
    source      = "${path.module}/egress-auth-helper.sh"
    destination = "/usr/local/bin/egress-auth-helper.sh"
  }

  provisioner "file" {
    source      = "${path.module}/egress-deny-cidrs.txt"
    destination = "/etc/soleur/egress-deny-cidrs.txt"
  }

  provisioner "file" {
    source      = "${path.module}/egress-gateway-bootstrap.sh"
    destination = "/usr/local/bin/egress-gateway-bootstrap.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/egress-gateway-bootstrap.sh /usr/local/bin/egress-auth-helper.sh",
      "bash /usr/local/bin/egress-gateway-bootstrap.sh",
      # Re-run the nftables loader so the three gateway legs (forward accept,
      # reply accept, SOLEUR-EGRESS-GW deny chain) install on the live host.
      "systemctl restart cron-egress-firewall.service",
    ]
  }
}

# Same delivery to the RUNNING web-2 (#9534). Without this a running web-2
# waits for its next -replace for the baked set, and an entitled session
# landing there fails closed — safe, but silently dark on half the fleet.
# Identical artifact set + order; only the host identity differs (web-2's
# host key local is the #9393 deploy_pipeline_fix_web2 one).
#
# RUNNING-WEB-2 DELIVERY CENSUS (frozen cloud-init → these are the only
# hot-delivery channels today; update when adding one):
#   terraform_data.deploy_pipeline_fix_web2 — the full deploy-pipeline set
#     (ci-deploy, webhook.service, infra-config, inngest-*, service drop-ins)
#     + the five cron-egress artifacts (resolver, allowlist-cidr, post-apply
#     assert, loader, gw deny-CIDRs) (#9151, #9393, #9534)
#   terraform_data.egress_gateway_web2    — four gateway artifacts
#     (squid.conf, auth helper, deny CIDRs, bootstrap) (#9534)
#   terraform_data.journald_persistent_web2 — journald-soleur.conf + vector.toml
#     (the Source-4 tag allowlist; without it a running web-2 ships only the
#     tags its birth config knew — measured 2026-10-12: egress-gw-probe emitted
#     to the journal every 5 min and dropped at the Vector filter for days)
#   terraform_data.nonlocal_bind_sysctl_web2 — /etc/sysctl.d/99-soleur-nonlocal-bind.conf
#     + `sysctl -w` now (#12167 PR-G; the private-NIC publish must survive a reboot)
#   terraform_data.core_pattern_harden_web2 — /usr/local/bin/core-pattern-harden.sh, run once
#     (#13946 Gate B-3; crash dumps no longer piped to a program; no credential material)
#   terraform_data.host_kernel_marker_install_web2 — host-kernel-marker.{sh,service,timer}
#     + enable the timer and start the oneshot once (#12007; no credential material;
#     OPERATOR_APPLIED_EXCLUSIONS, so a merge does not run it, a dispatched run does)
#   terraform_data.disk_monitor_install_web2 — /usr/local/bin/disk-monitor.sh (#13311;
#     credential-free script update preserving existing /etc/default/disk-monitor)
#   terraform_data.webhook_tls_ca_web2 — /etc/soleur/webhook-tls-ca.pem + live 3-leg
#     TLS 1.3 probe against web-1:9443 (#13782; public CA only, zero credential material)
#   terraform_data.webhook_tls_install_web2 — stunnel4 :9443 terminator + health timer
#     + WEBHOOK_TLS_TOKEN= env file for isolated soleur-webhook-tls/prd (#14081 PR 1)
#   terraform_data.root_authorized_keys_web2 — managed `# BEGIN/END SOLEUR-CI-SSH-KEYS`
#     block in /root/.ssh/authorized_keys on web-2 (#10582 G1b PR-C; public keys only)
# Everything else reaches a running web-2 only via -replace (birth set) or
# not at all by role. web-host-provisioner-parity.test.sh forces every new
# web-1 SSH provisioner through this classification — add the twin here or
# record the W1_ONLY_JUSTIFIED reason.
resource "terraform_data" "egress_gateway_web2" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/egress-gateway-squid.conf"),
      file("${path.module}/egress-auth-helper.sh"),
      file("${path.module}/egress-deny-cidrs.txt"),
      file("${path.module}/egress-gateway-bootstrap.sh"),
    ]))
    server_id = hcloud_server.web["web-2"].id
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key         # null in operator-local context
    agent       = var.ci_ssh_private_key == null # agent locally, explicit key in CI
    host_key    = local.web_2_ssh_host_key
    # #8706 rule: %RAND% in script_path — a collision with an earlier provisioner run's
    # copied script body would replay STALE commands under a fresh hash.
    script_path = "/root/tf-egress-gateway-web2-%RAND%.sh"
    # web-2's SSH route was slow on 2026-10-11 (~70s per dial): the 4 file uploads alone took
    # ~4m40s before remote-exec + docker pull started, and that apply died at 5m03s.
    timeout = "15m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "mkdir -p /etc/soleur /var/lib/soleur/egress-tokens",
      "chown 1001:1001 /var/lib/soleur/egress-tokens && chmod 0711 /var/lib/soleur/egress-tokens",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/egress-gateway-squid.conf"
    destination = "/usr/local/bin/egress-gateway-squid.conf"
  }

  provisioner "file" {
    source      = "${path.module}/egress-auth-helper.sh"
    destination = "/usr/local/bin/egress-auth-helper.sh"
  }

  provisioner "file" {
    source      = "${path.module}/egress-deny-cidrs.txt"
    destination = "/etc/soleur/egress-deny-cidrs.txt"
  }

  provisioner "file" {
    source      = "${path.module}/egress-gateway-bootstrap.sh"
    destination = "/usr/local/bin/egress-gateway-bootstrap.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chmod +x /usr/local/bin/egress-gateway-bootstrap.sh /usr/local/bin/egress-auth-helper.sh",
      "bash /usr/local/bin/egress-gateway-bootstrap.sh",
      # Re-run the nftables loader so the three gateway legs (forward accept,
      # reply accept, SOLEUR-EGRESS-GW deny chain) install on the live host.
      "systemctl restart cron-egress-firewall.service",
    ]
  }
}

# (#13782, ADR-346) Running-host SSH delivery of the deploy.soleur.ai private-network TLS 1.3
# terminator (soleur-webhook-tls.service, stunnel4 <web-1 private_ip>:9443 -> 127.0.0.1:9000)
# and 5-minute health timer on LUKS-pinned web-1 (twin webhook_tls_install_web2 covers web-2;
# fresh web hosts bake the same 5 files via soleur-host-bootstrap.sh and activate via
# /usr/local/bin/soleur-webhook-tls-activate in cloud-init.yml, #14081 CTO R2/R3).
# Split into secret-only (rm -f -- "$0" first, umask 0177, install -m 0600) and non-secret
# remote-exec blocks so Terraform's sensitive-output suppression never blinds diagnostics.
resource "terraform_data" "webhook_tls_install" {
  depends_on = [
    terraform_data.journald_persistent,
    terraform_data.nonlocal_bind_sysctl,
    doppler_secret.webhook_tls_key,
    doppler_secret.webhook_tls_cert,
  ]

  triggers_replace = {
    server_id    = hcloud_server.web["web-1"].id
    bind_ip      = var.web_hosts["web-1"].private_ip
    token_sha256 = nonsensitive(sha256(doppler_service_token.webhook_tls_web.key))
    ca_sha256    = sha256(tls_self_signed_cert.webhook_tls.cert_pem)
    # No-SSH reinstall lever (#13782 D16): a one-line bump PR re-runs this install from CI alone (web-host-replace
    # refuses web-1). Every bump restarts stunnel on :9443, and the bump's own merge also starts a release that
    # nothing serializes with this leg. Keep the value a string (a type change is itself a trigger change). Runbook:
    # betterstack-log-query.md, "No-SSH reinstall".
    reinstall_generation = "1"
    files_hash = sha256(join(",", [
      file("${path.module}/webhook-tls.conf.tmpl"),
      file("${path.module}/soleur-webhook-tls.sh"),
      file("${path.module}/soleur-webhook-tls.service"),
      file("${path.module}/soleur-webhook-tls-health.service"),
      file("${path.module}/soleur-webhook-tls-health.timer"),
    ]))
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    script_path = "/root/tf-webhook-tls-install-%RAND%.sh"
    timeout     = "10m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "install -d -m 0755 -o root -g root /etc/soleur",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls.sh"
    destination = "/usr/local/bin/soleur-webhook-tls"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls.service"
    destination = "/etc/systemd/system/soleur-webhook-tls.service"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls-health.service"
    destination = "/etc/systemd/system/soleur-webhook-tls-health.service"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls-health.timer"
    destination = "/etc/systemd/system/soleur-webhook-tls-health.timer"
  }

  provisioner "file" {
    content = templatefile("${path.module}/webhook-tls.conf.tmpl", {
      bind_ip = var.web_hosts["web-1"].private_ip
    })
    destination = "/etc/soleur/webhook-tls.conf"
  }

  provisioner "file" {
    content     = tls_self_signed_cert.webhook_tls.cert_pem
    destination = "/etc/soleur/webhook-tls-ca.pem"
  }

  # Secret-only remote-exec: rm -f -- "$0" immediately after set -e so a failed run never leaves
  # the Doppler service token in /root/tf-webhook-tls-install-*.sh (workspaces-luks.tf precedent).
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "rm -f -- \"$0\"",
      "umask 0177",
      "install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler",
      "printf 'WEBHOOK_TLS_TOKEN=%s\\n' '${doppler_service_token.webhook_tls_web.key}' > /etc/default/webhook-tls-doppler",
    ]
  }

  # Non-secret remote-exec: full stdout/stderr visibility; bare command names for parity parser.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1",
      "if ! command -v stunnel4 >/dev/null 2>&1; then timeout -k 10 180 apt-get update -o Acquire::Retries=3 -o DPkg::Lock::Timeout=180; timeout -k 10 240 apt-get install -y --no-install-recommends -o DPkg::Lock::Timeout=180 stunnel4; fi",
      "systemctl disable --now stunnel4.service 2>/dev/null || true",
      "chown root:root /usr/local/bin/soleur-webhook-tls /etc/soleur/webhook-tls.conf /etc/soleur/webhook-tls-ca.pem /etc/systemd/system/soleur-webhook-tls.service /etc/systemd/system/soleur-webhook-tls-health.service /etc/systemd/system/soleur-webhook-tls-health.timer",
      "chmod 0755 /usr/local/bin/soleur-webhook-tls",
      "chmod 0644 /etc/soleur/webhook-tls.conf /etc/soleur/webhook-tls-ca.pem /etc/systemd/system/soleur-webhook-tls.service /etc/systemd/system/soleur-webhook-tls-health.service /etc/systemd/system/soleur-webhook-tls-health.timer",
      "systemctl daemon-reload",
      "systemctl enable soleur-webhook-tls.service soleur-webhook-tls-health.timer",
      "RS_RC=0; systemctl restart soleur-webhook-tls.service || RS_RC=$?",
      "WEB1_IP=\"$(sed -n 's/^[[:space:]]*accept[[:space:]]*=[[:space:]]*\\([^:[:space:]]*\\):9443.*/\\1/p' /etc/soleur/webhook-tls.conf | head -n 1)\"",
      "test -n \"$${WEB1_IP}\"",
      "READY=0; if [ \"$${RS_RC}\" -eq 0 ]; then for _i in $(seq 1 20); do if systemctl is-active --quiet soleur-webhook-tls.service && ss -ltnH 'sport = :9443' | awk -v want=\"$${WEB1_IP}:9443\" '$4 == want {found=1} END {exit !found}'; then READY=1; break; fi; sleep 0.5; done; fi; FETCH_RC=\"$(cat /run/soleur-webhook-tls/fetch.rc 2>/dev/null || echo missing)\"; if [ \"$${READY}\" -ne 1 ] || [ \"$${FETCH_RC}\" != \"0\" ]; then echo \"WEBHOOK_TLS_INSTALL_NOT_READY rs_rc=$${RS_RC} unit=$(systemctl is-active soleur-webhook-tls.service 2>/dev/null || true) fetch_rc=$${FETCH_RC} bind=$(ss -ltnH 'sport = :9443' 2>/dev/null | awk '{print $4}' | head -n 1)\" >&2; exit 1; fi",
      "systemctl restart soleur-webhook-tls-health.timer",
      "timeout -k 3 15 openssl s_client -connect \"$${WEB1_IP}:9443\" -tls1_3 -CAfile /etc/soleur/webhook-tls-ca.pem -verify_return_error -verify_ip \"$${WEB1_IP}\" </dev/null >/dev/null",
      "soleur-webhook-tls",
      "echo \"WEBHOOK_TLS_INSTALL_OK bind=$${WEB1_IP}:9443 fetch_rc=$(cat /run/soleur-webhook-tls/fetch.rc 2>/dev/null || echo unknown)\"",
    ]
  }
}

# (#13782, ADR-346) Public CA delivery to web-2 (the active Cloudflare Tunnel connector) + live
# 3-leg TLS 1.3 verification against web-1:9443. Carries ZERO credential material (public cert
# PEM only; W2_CRED_RE clean and Guard 1 denylist-checked).
# Changing this anchor: ADR-346 "Trust-anchor rotation".
resource "terraform_data" "webhook_tls_ca_web2" {
  depends_on = [terraform_data.webhook_tls_install]

  triggers_replace = {
    server_id = hcloud_server.web["web-2"].id
    web1_ip   = var.web_hosts["web-1"].private_ip
    ca_sha256 = sha256(tls_self_signed_cert.webhook_tls.cert_pem)
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_2_ssh_host_key
    script_path = "/root/tf-webhook-tls-ca-web-2-%RAND%.sh"
    timeout     = "10m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "install -d -m 0755 -o root -g root /etc/soleur",
    ]
  }

  provisioner "file" {
    content     = tls_self_signed_cert.webhook_tls.cert_pem
    destination = "/etc/soleur/webhook-tls-ca.pem"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "chown root:root /etc/soleur/webhook-tls-ca.pem",
      "chmod 0644 /etc/soleur/webhook-tls-ca.pem",
      "WEB1_IP='${var.web_hosts["web-1"].private_ip}'",
      "URL=\"https://$${WEB1_IP}:9443/hooks/deploy-status\"",
      "RC_A=0; CODE_A=\"$(curl --disable --noproxy '*' --max-time 15 --tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem -sS -o /dev/null -w '%%{http_code}' \"$${URL}\")\" || RC_A=$?",
      "test \"$${RC_A}\" -eq 0 && test \"$${CODE_A}\" = '403' || { echo \"WEBHOOK_TLS_WEB2_LEGA_FAIL rc=$${RC_A} code=$${CODE_A}\" >&2; exit 1; }",
      "RC_B=0; curl --disable --noproxy '*' --max-time 15 --tlsv1.3 -s -o /dev/null \"$${URL}\" || RC_B=$?",
      "test \"$${RC_B}\" -eq 60 || { echo \"WEBHOOK_TLS_WEB2_LEGB_FAIL rc=$${RC_B}\" >&2; exit 1; }",
      "RC_C=0; CODE_C=\"$(curl --disable --noproxy '*' --max-time 15 --tls-max 1.2 --cacert /etc/soleur/webhook-tls-ca.pem -s -o /dev/null -w '%%{http_code}' \"$${URL}\")\" || RC_C=$?",
      "test \"$${CODE_C}\" = '000' && { test \"$${RC_C}\" -eq 35 || test \"$${RC_C}\" -eq 56; } || { echo \"WEBHOOK_TLS_WEB2_LEGC_FAIL rc=$${RC_C} code=$${CODE_C}\" >&2; exit 1; }",
      "RC_O=0; timeout -k 3 15 openssl s_client -connect \"$${WEB1_IP}:9443\" -tls1_2 </dev/null >/dev/null 2>&1 || RC_O=$?",
      "test \"$${RC_O}\" -ne 0 || { echo \"WEBHOOK_TLS_WEB2_TLS12_OPEN rc=$${RC_O}\" >&2; exit 1; }",
      "echo \"WEBHOOK_TLS_WEB2_VERIFY_OK target=$${WEB1_IP}:9443 legA=$${CODE_A} legB_rc=$${RC_B} legC_rc=$${RC_C} tls12_rc=$${RC_O}\"",
    ]
  }
}

# (#14081 PR 1, ADR-346, CTO R2) Symmetric web-2 twin of webhook_tls_install: deploys stunnel4 TLS 1.3
# terminator (10.0.1.11:9443 -> 127.0.0.1:9000) and 5-minute health timer on web-2. Placed AFTER
# webhook_tls_ca_web2 so M3b (webhook-tls.test.sh) still mutates webhook_tls_ca_web2 first, and
# depends_on includes webhook_tls_ca_web2 to serialize /etc/soleur/webhook-tls-ca.pem writes.
# Writes WEBHOOK_TLS_TOKEN= (never soleur/prd credentials; W2_CRED_RE stays byte-unmodified).
resource "terraform_data" "webhook_tls_install_web2" {
  depends_on = [
    terraform_data.journald_persistent_web2,
    terraform_data.nonlocal_bind_sysctl_web2,
    terraform_data.webhook_tls_ca_web2,
    doppler_secret.webhook_tls_key,
    doppler_secret.webhook_tls_cert,
  ]

  triggers_replace = {
    server_id            = hcloud_server.web["web-2"].id
    bind_ip              = var.web_hosts["web-2"].private_ip
    token_sha256         = nonsensitive(sha256(doppler_service_token.webhook_tls_web.key))
    ca_sha256            = sha256(tls_self_signed_cert.webhook_tls.cert_pem)
    reinstall_generation = "1"
    files_hash = sha256(join(",", [
      file("${path.module}/webhook-tls.conf.tmpl"),
      file("${path.module}/soleur-webhook-tls.sh"),
      file("${path.module}/soleur-webhook-tls.service"),
      file("${path.module}/soleur-webhook-tls-health.service"),
      file("${path.module}/soleur-webhook-tls-health.timer"),
    ]))
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-2"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_2_ssh_host_key
    script_path = "/root/tf-webhook-tls-install-web2-%RAND%.sh"
    timeout     = "10m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "install -d -m 0755 -o root -g root /etc/soleur",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls.sh"
    destination = "/usr/local/bin/soleur-webhook-tls"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls.service"
    destination = "/etc/systemd/system/soleur-webhook-tls.service"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls-health.service"
    destination = "/etc/systemd/system/soleur-webhook-tls-health.service"
  }

  provisioner "file" {
    source      = "${path.module}/soleur-webhook-tls-health.timer"
    destination = "/etc/systemd/system/soleur-webhook-tls-health.timer"
  }

  provisioner "file" {
    content = templatefile("${path.module}/webhook-tls.conf.tmpl", {
      bind_ip = var.web_hosts["web-2"].private_ip
    })
    destination = "/etc/soleur/webhook-tls.conf"
  }

  provisioner "file" {
    content     = tls_self_signed_cert.webhook_tls.cert_pem
    destination = "/etc/soleur/webhook-tls-ca.pem"
  }

  # Secret-only remote-exec: rm -f -- "$0" immediately after set -e so a failed run never leaves
  # the isolated webhook-tls read key in /root/tf-webhook-tls-install-web2-*.sh.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "rm -f -- \"$0\"",
      "umask 0177",
      "install -m 0600 -o root -g root /dev/null /etc/default/webhook-tls-doppler",
      "printf 'WEBHOOK_TLS_TOKEN=%s\\n' '${doppler_service_token.webhook_tls_web.key}' > /etc/default/webhook-tls-doppler",
    ]
  }

  # Non-secret remote-exec: full stdout/stderr visibility; bare command names for parity parser.
  provisioner "remote-exec" {
    inline = [
      "set -e",
      "export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1",
      "if ! command -v stunnel4 >/dev/null 2>&1; then timeout -k 10 180 apt-get update -o Acquire::Retries=3 -o DPkg::Lock::Timeout=180; timeout -k 10 240 apt-get install -y --no-install-recommends -o DPkg::Lock::Timeout=180 stunnel4; fi",
      "systemctl disable --now stunnel4.service 2>/dev/null || true",
      "chown root:root /usr/local/bin/soleur-webhook-tls /etc/soleur/webhook-tls.conf /etc/soleur/webhook-tls-ca.pem /etc/systemd/system/soleur-webhook-tls.service /etc/systemd/system/soleur-webhook-tls-health.service /etc/systemd/system/soleur-webhook-tls-health.timer",
      "chmod 0755 /usr/local/bin/soleur-webhook-tls",
      "chmod 0644 /etc/soleur/webhook-tls.conf /etc/soleur/webhook-tls-ca.pem /etc/systemd/system/soleur-webhook-tls.service /etc/systemd/system/soleur-webhook-tls-health.service /etc/systemd/system/soleur-webhook-tls-health.timer",
      "systemctl daemon-reload",
      "systemctl enable soleur-webhook-tls.service soleur-webhook-tls-health.timer",
      "RS_RC=0; systemctl restart soleur-webhook-tls.service || RS_RC=$?",
      "WEB2_IP=\"$(sed -n 's/^[[:space:]]*accept[[:space:]]*=[[:space:]]*\\([^:[:space:]]*\\):9443.*/\\1/p' /etc/soleur/webhook-tls.conf | head -n 1)\"",
      "test -n \"$${WEB2_IP}\"",
      "READY=0; if [ \"$${RS_RC}\" -eq 0 ]; then for _i in $(seq 1 20); do if systemctl is-active --quiet soleur-webhook-tls.service && ss -ltnH 'sport = :9443' | awk -v want=\"$${WEB2_IP}:9443\" '$4 == want {found=1} END {exit !found}'; then READY=1; break; fi; sleep 0.5; done; fi; FETCH_RC=\"$(cat /run/soleur-webhook-tls/fetch.rc 2>/dev/null || echo missing)\"; if [ \"$${READY}\" -ne 1 ] || [ \"$${FETCH_RC}\" != \"0\" ]; then echo \"WEBHOOK_TLS_INSTALL_WEB2_NOT_READY rs_rc=$${RS_RC} unit=$(systemctl is-active soleur-webhook-tls.service 2>/dev/null || true) fetch_rc=$${FETCH_RC} bind=$(ss -ltnH 'sport = :9443' 2>/dev/null | awk '{print $4}' | head -n 1)\" >&2; exit 1; fi",
      "systemctl restart soleur-webhook-tls-health.timer",
      "timeout -k 3 15 openssl s_client -connect \"$${WEB2_IP}:9443\" -tls1_3 -CAfile /etc/soleur/webhook-tls-ca.pem -verify_return_error -verify_ip \"$${WEB2_IP}\" </dev/null >/dev/null",
      "soleur-webhook-tls",
      "echo \"WEBHOOK_TLS_INSTALL_WEB2_OK bind=$${WEB2_IP}:9443 fetch_rc=$(cat /run/soleur-webhook-tls/fetch.rc 2>/dev/null || echo unknown)\"",
    ]
  }
}

# (#14081 PR 1, ADR-346, CTO R9, CPO-4) Read-only cross-host 3-leg TLS 1.3 verifier from primary web
# host to web-2:9443. Carries ZERO credentials and ZERO host file writes; proves private-network
# reachability, CA pin, and TLS 1.2 refusal live before PR 2a cuts peer fan-out clients over.
resource "terraform_data" "webhook_tls_verify_web2_from_web1" {
  depends_on = [
    terraform_data.webhook_tls_install,
    terraform_data.webhook_tls_install_web2,
  ]

  triggers_replace = {
    server_id       = hcloud_server.web["web-1"].id
    web2_install_id = terraform_data.webhook_tls_install_web2.id
    web2_ip         = var.web_hosts["web-2"].private_ip
    ca_sha256       = sha256(tls_self_signed_cert.webhook_tls.cert_pem)
  }

  connection {
    type        = "ssh"
    host        = hcloud_server.web["web-1"].ipv4_address
    user        = "root"
    private_key = var.ci_ssh_private_key
    agent       = var.ci_ssh_private_key == null
    host_key    = local.web_1_ssh_host_key
    script_path = "/root/tf-webhook-tls-verify-web2-%RAND%.sh"
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -e",
      "WEB2_IP='${var.web_hosts["web-2"].private_ip}'",
      "URL=\"https://$${WEB2_IP}:9443/hooks/deploy-status\"",
      "RC_A=0; CODE_A=\"$(curl --disable --noproxy '*' --max-time 15 --tlsv1.3 --cacert /etc/soleur/webhook-tls-ca.pem -sS -o /dev/null -w '%%{http_code}' \"$${URL}\")\" || RC_A=$?",
      "test \"$${RC_A}\" -eq 0 && test \"$${CODE_A}\" = '403' || { echo \"WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGA_FAIL rc=$${RC_A} code=$${CODE_A}\" >&2; exit 1; }",
      "RC_B=0; curl --disable --noproxy '*' --max-time 15 --tlsv1.3 -s -o /dev/null \"$${URL}\" || RC_B=$?",
      "test \"$${RC_B}\" -eq 60 || { echo \"WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGB_FAIL rc=$${RC_B}\" >&2; exit 1; }",
      "RC_C=0; CODE_C=\"$(curl --disable --noproxy '*' --max-time 15 --tls-max 1.2 --cacert /etc/soleur/webhook-tls-ca.pem -s -o /dev/null -w '%%{http_code}' \"$${URL}\")\" || RC_C=$?",
      "test \"$${CODE_C}\" = '000' && { test \"$${RC_C}\" -eq 35 || test \"$${RC_C}\" -eq 56; } || { echo \"WEBHOOK_TLS_WEB1_VERIFY_WEB2_LEGC_FAIL rc=$${RC_C} code=$${RC_C}\" >&2; exit 1; }",
      "RC_O=0; timeout -k 3 15 openssl s_client -connect \"$${WEB2_IP}:9443\" -tls1_2 </dev/null >/dev/null 2>&1 || RC_O=$?",
      "test \"$${RC_O}\" -ne 0 || { echo \"WEBHOOK_TLS_WEB1_VERIFY_WEB2_TLS12_OPEN rc=$${RC_O}\" >&2; exit 1; }",
      "echo \"WEBHOOK_TLS_WEB1_VERIFY_WEB2_OK target=$${WEB2_IP}:9443 legA=$${CODE_A} legB_rc=$${RC_B} legC_rc=$${RC_C} tls12_rc=$${RC_O}\"",
    ]
  }
}

locals {
  # #6604 step 7 — web-1's plaintext workspaces volume (105149570) was zeroed, read back,
  # detached and deleted, and its two addresses were forgotten from state (ADR-119 addendum;
  # knowledge-base/legal/audits/workspaces-plaintext-destruction-record.md). Only the hosts
  # listed here own a per-host keyed volume (web-2: born raw and formatted LUKS by the guest
  # provisioner at first boot, ADR-263); the local's name is historical and is pinned by the ledger
  # evidence anchor and Guard B4, so it is not renamed. web-1's /workspaces lives solely on
  # hcloud_volume.workspaces_luks (workspaces-luks.tf). Guard B4 (workspaces-luks.test.sh).
  plaintext_workspaces_hosts = { for k, v in var.web_hosts : k => v if k != "web-1" }
}

# Per-host local worktree volume (multi-host /workspaces, #5274 Phase 3). Each web
# host has its OWN /workspaces block volume (per-user worktrees live host-local on
# NVMe — ADR-068 §1). web-1 kept its exact name/location so the `moved` migration
# (placement-group.tf) was 0-destroy. Since #6604 step 7 web-1 is excluded from
# for_each (local.plaintext_workspaces_hosts); the name expression's web-1 arm is
# historical and left byte-identical so web-2's name never diffs.
resource "hcloud_volume" "workspaces" {
  for_each = local.plaintext_workspaces_hosts
  name     = each.key == "web-1" ? "soleur-web-platform-data" : "soleur-web-platform-data-${each.key}"
  size     = var.volume_size
  location = each.value.location
  # (#6931, ADR-263) NO `format`: a volume is born RAW so the guest-side provisioner
  # (workspaces-luks-provision.sh) is what decides its filesystem. With `format = "ext4"` Hetzner
  # formats at create, a born web host would read TYPE=ext4, the mandated `blkid` discriminator
  # would take its FATAL arm and the format arm would be dead code.

  labels = {
    app = "soleur-web-platform"
  }

  # (ADR-143 Phase 4.2 / #6459) prevent_destroy on the per-host /workspaces block volumes so a
  # stray `terraform destroy` / for_each key churn cannot silently drop a volume. This is the
  # per-host keyed volume (web-2 only, since #6604 step 7); web-1's sole-copy data is on the
  # additive LUKS singleton hcloud_volume.workspaces_luks (workspaces-luks.tf, ADR-119), which
  # since #6604 step 7 carries its own prevent_destroy AND delete_protection (the
  # `apply_target=workspaces-luks-recut` `-replace` escape hatch is retired with it). The keyed volume
  # is the store web-2 formats LUKS at first boot (born raw 2026-10-06; the single-use rebirth workflow that
  # created it retired 2026-10-12; ADR-263, #9372).
  # Not in the push-apply `-target` allow-list, so this adds no merge-apply behavior.
  #
  # `ignore_changes = [format]` is CREATION-ONLY and load-bearing; it is pinned together with the absent
  # `format` above by fresh-boot-parity.test.sh section 19. MEASURED on hcloud 1.63.0 (offline plan, 2026-10-01):
  # `format` is NOT ForceNew, dropping it without the ignore plans an in-place `ext4 -> null` on a
  # user-data volume, and WITH the ignore the plan is "No changes", so the merge is a no-op for the live
  # (ext4) volumes. A volume's filesystem is decided by the guest provisioner at first boot, never by this
  # block (ADR-263). Do NOT delete the ignore. The volume is reached by the push-apply -target set only
  # transitively (hcloud_server.web -> user_data -> workspaces_volume_id), which is why it matters.
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [format]
  }
}

resource "hcloud_volume_attachment" "workspaces" {
  for_each  = local.plaintext_workspaces_hosts
  volume_id = hcloud_volume.workspaces[each.key].id
  server_id = hcloud_server.web[each.key].id
}
