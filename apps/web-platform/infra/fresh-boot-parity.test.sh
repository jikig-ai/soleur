#!/usr/bin/env bash
set -uo pipefail

# Fresh-boot parity guard for the Phase-2.2 SSH-only host-provisioner bakes (#6459).
#
# CONTEXT: a fresh cattle web host (web-2) never receives web-1's SSH provisioners, so the last
# SSH-only host config came up ABSENT — the #6459 silent-boot gap. Phase 2.2 bakes the 5 files
# (orphan-reaper.{sh,service,timer}, 99-bwrap-userns.conf, bwrap-userns-sysctl.service) into the
# image + installs them via soleur-host-bootstrap.sh + enables the units via cloud-init, so a
# fresh host self-configures them. The SSH provisioners (terraform_data.orphan_reaper_install +
# the sysctl half of docker_seccomp_config) are RETAINED for running-host rotation on the pet
# web-1 until Phase 5.
#
# The load-bearing guard is BYTE-IDENTITY: the baked unit bodies must equal the SSH-heredoc bodies
# in server.tf, so the two delivery paths cannot silently drift while both exist. Plus wiring
# assertions (baked in host_script_files + Dockerfile, installed in bootstrap, enabled in cloud-init).

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRV="$DIR/server.tf"
BOOT="$DIR/soleur-host-bootstrap.sh"
CI="$DIR/cloud-init.yml"
DOCKERFILE="$DIR/../Dockerfile"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "[ok] $1"; }
no() { fail=$((fail + 1)); echo "[FAIL] $1" >&2; }
# One scratch root owns every mutation copy this suite makes; the EXIT trap removes it.
PAR_SCR="$(mktemp -d -t fbp.XXXXXXXX)"  # lint-trap-ownership: ok — single scratch root, removed by the EXIT trap on the next line
trap 'rm -rf "${PAR_SCR:?}"' EXIT

BAKED_FILES="orphan-reaper.sh orphan-reaper.service orphan-reaper.timer 99-bwrap-userns.conf bwrap-userns-sysctl.service"

# ── 1. The 5 repo files exist ──
for f in $BAKED_FILES; do
  if [[ -s "$DIR/$f" ]]; then ok "1: repo file present: $f"; else no "1: missing repo file: $f"; fi
done

# ── 2. Each is baked: in host_script_files (server.tf) AND the Dockerfile COPY set ──
for f in $BAKED_FILES; do
  if grep -qE "^[[:space:]]*\"$f\",[[:space:]]*\$" "$SRV"; then
    ok "2a: $f is in server.tf host_script_files"
  else
    no "2a: $f missing from server.tf host_script_files"
  fi
  if grep -qE "^[[:space:]]*/app/infra/$f \\\\$" "$DOCKERFILE"; then
    ok "2b: $f is in the Dockerfile baked COPY"
  else
    no "2b: $f missing from the Dockerfile baked COPY"
  fi
done

# ── 3. Installed by soleur-host-bootstrap.sh ──
# orphan-reaper.sh in a 0755 /usr/local/bin install loop
if grep -qE 'orphan-reaper\.sh' "$BOOT"; then ok "3a: orphan-reaper.sh installed by bootstrap"; else no "3a: orphan-reaper.sh not installed by bootstrap"; fi
# the 3 units in a 0644 /etc/systemd/system install loop
for u in orphan-reaper.service orphan-reaper.timer bwrap-userns-sysctl.service; do
  if grep -qE "$u" "$BOOT"; then ok "3b: $u installed by bootstrap (systemd unit)"; else no "3b: $u not installed by bootstrap"; fi
done
# the sysctl.d drop-in installed to /etc/sysctl.d
if grep -qE 'install -D .*/etc/sysctl\.d/99-bwrap-userns\.conf' "$BOOT"; then
  ok "3c: 99-bwrap-userns.conf installed to /etc/sysctl.d by bootstrap"
else
  no "3c: 99-bwrap-userns.conf not installed to /etc/sysctl.d by bootstrap"
fi

# ── 4. Enabled by cloud-init (the timers/services) ──
if grep -qE 'systemctl enable --now orphan-reaper\.timer' "$CI"; then ok "4a: cloud-init enables orphan-reaper.timer"; else no "4a: cloud-init does not enable orphan-reaper.timer"; fi
if grep -qE 'systemctl enable --now bwrap-userns-sysctl\.service' "$CI"; then ok "4b: cloud-init enables bwrap-userns-sysctl.service"; else no "4b: cloud-init does not enable bwrap-userns-sysctl.service"; fi

# ── 5. BYTE-IDENTITY (the load-bearing guard): each baked unit body == its SSH-heredoc body ──
# Build the repo file as a single-line, literal-\n-joined string (matching the server.tf heredoc
# encoding `cat > <dest> << 'MARKER'\n<body>\nMARKER`), then grep server.tf for the exact match.
assert_byte_identical() { # $1=repo-file  $2=heredoc dest path  $3=marker
  local repo="$1" dest="$2" marker="$3"
  local escaped
  escaped="$(awk 'BEGIN{ORS="\\n"}1' "$DIR/$repo")"   # each line + literal \n; trailing \n included
  if grep -qF "<< '$marker'\\n${escaped}${marker}" "$SRV"; then
    ok "5: baked $repo is byte-identical to its SSH heredoc ($dest)"
  else
    no "5: baked $repo DRIFTED from its SSH heredoc ($dest) — dual-delivery divergence"
  fi
}
assert_byte_identical orphan-reaper.service /etc/systemd/system/orphan-reaper.service UNITEOF
assert_byte_identical orphan-reaper.timer   /etc/systemd/system/orphan-reaper.timer   TIMEREOF
assert_byte_identical bwrap-userns-sysctl.service /etc/systemd/system/bwrap-userns-sysctl.service UNITEOF
# the sysctl.d drop-in value must match the SSH provisioner's echo
if grep -qF "kernel.apparmor_restrict_unprivileged_userns=0" "$DIR/99-bwrap-userns.conf" \
   && grep -qF "echo 'kernel.apparmor_restrict_unprivileged_userns=0' > /etc/sysctl.d/99-bwrap-userns.conf" "$SRV"; then
  ok "5: 99-bwrap-userns.conf value matches the SSH provisioner's echo"
else
  no "5: 99-bwrap-userns.conf value drifted from the SSH provisioner"
fi

# ── 6. The SSH provisioners are RETAINED (Phase 2 adds fresh-boot coverage; Phase 5 removes SSH) ──
if grep -qE 'resource "terraform_data" "orphan_reaper_install"' "$SRV"; then
  ok "6: terraform_data.orphan_reaper_install retained (running-host rotation until Phase 5)"
else
  no "6: orphan_reaper_install SSH provisioner was removed — that is a Phase-5 change, not Phase 2"
fi

# ─────────────────────────────────────────────────────────────────────────────────────────────
# Phase 2.2 PART 2 — the SSH-only probes (#6438/#6548): private-NIC guard, zot-consumer,
# git-data reachability (and, #10455 b, the runtime Bash synthetic). Unlike Part 1's orphan-reaper (heredoc units), the probes deliver their
# .sh + .service + .timer via `provisioner "file"` from the SAME repo files, so the units are
# byte-identical across both paths BY CONSTRUCTION (no heredoc-drift risk). What DOES diverge is
# the per-host env file (/etc/default/web-<probe>): the SSH path writes it via a remote-exec
# `printf`, the fresh-boot path writes it via the baked `web-probe-envwrite.sh` invoked by
# cloud-init. The env-content parity guard (section 12) pins the KEY SET of the two writers equal.
# (#10455 b) web-bash-synthetic rides the same machinery, plus sdk-bash-verdict.sh, the verdict lib it shares with ci-deploy.sh.
PROBE_SCRIPTS="web-private-nic-guard.sh web-zot-consumer-probe.sh web-git-data-probe.sh web-probe-envwrite.sh web-bash-synthetic.sh sdk-bash-verdict.sh host-kernel-marker.sh"
PROBE_UNITS="web-private-nic-guard.service web-private-nic-guard.timer \
             web-zot-consumer-probe.service web-zot-consumer-probe.timer \
             web-git-data-probe.service web-git-data-probe.timer \
             web-bash-synthetic.service web-bash-synthetic.timer \
             host-kernel-marker.service host-kernel-marker.timer"
PROBE_DESTS="web-private-nic-guard web-zot-consumer-probe web-git-data-probe web-bash-synthetic"

# ── 7. Repo files exist (the probe scripts + the baked env-writer + the shared verdict lib + the probe units) ──
for f in $PROBE_SCRIPTS $PROBE_UNITS; do
  if [[ -s "$DIR/$f" ]]; then ok "7: repo file present: $f"; else no "7: missing repo file: $f"; fi
done

# ── 8. Each baked: in host_script_files (server.tf) AND the Dockerfile COPY set ──
for f in $PROBE_SCRIPTS $PROBE_UNITS; do
  if grep -qE "^[[:space:]]*\"$f\",[[:space:]]*\$" "$SRV"; then
    ok "8a: $f is in server.tf host_script_files"
  else
    no "8a: $f missing from server.tf host_script_files"
  fi
  if grep -qE "^[[:space:]]*/app/infra/$f \\\\$" "$DOCKERFILE"; then
    ok "8b: $f is in the Dockerfile baked COPY"
  else
    no "8b: $f missing from the Dockerfile baked COPY"
  fi
done

# ── 9. Installed by soleur-host-bootstrap.sh (scripts 0755 /usr/local/bin, units 0644 systemd) ──
for s in $PROBE_SCRIPTS; do
  if grep -qE "$s" "$BOOT"; then ok "9a: $s installed by bootstrap (script)"; else no "9a: $s not installed by bootstrap"; fi
done
for u in $PROBE_UNITS; do
  if grep -qE "$u" "$BOOT"; then ok "9b: $u installed by bootstrap (systemd unit)"; else no "9b: $u not installed by bootstrap"; fi
done

# ── 10. cloud-init invokes the baked env-writer BEFORE enabling the probe timers ──
if grep -qE 'web-probe-envwrite\.sh' "$CI"; then
  ok "10: cloud-init invokes web-probe-envwrite.sh"
else
  no "10: cloud-init does not invoke web-probe-envwrite.sh (env files would be absent on fresh boot)"
fi

# ── 11. cloud-init enables every probe timer ──
for d in $PROBE_DESTS; do
  if grep -qE "systemctl enable --now $d\.timer" "$CI"; then
    ok "11: cloud-init enables $d.timer"
  else
    no "11: cloud-init does not enable $d.timer"
  fi
done

# ── 12. ENV-CONTENT PARITY (load-bearing): the baked env-writer emits the SAME key set for each
#        /etc/default/web-<probe> as the retained SSH remote-exec printf — encoding-agnostic
#        (server.tf HCL uses `\\n`, the bash env-writer uses `\n`, so compare KEYS not raw bytes). ──
env_keys_from() { # $1=file  $2=dest-basename → sorted-unique KEY= tokens on the printf line writing that dest
  grep -F "/etc/default/$2" "$1" | grep -oE "printf '[^']*'" | grep -oE '[A-Za-z_][A-Za-z_0-9]*=' | sort -u
}
res_block() { # <tf-file> <terraform_data name> -> the resource block, comment lines stripped
  awk -v hdr="resource \"terraform_data\" \"$2\" {" '$0 == hdr {f=1} f && $0 !~ /^[[:space:]]*#/ {print} f && /^}/ {exit}' "$1"
}
# The synthetic's dest is written by TWO server.tf resources (web-1 printf; web-2 derives it, section 13b). Reading the whole file would union
# both, so the web-2 block's lone URL-key printf could hide a web-1 writer that lost a key: compare the web-1 block only.
res_block "$SRV" web_bash_synthetic_install > "$PAR_SCR/wbs1.blk"
for d in $PROBE_DESTS; do
  src="$SRV"; [[ "$d" == web-bash-synthetic ]] && src="$PAR_SCR/wbs1.blk"
  ssh_keys="$(env_keys_from "$src" "$d")"
  bake_keys="$(env_keys_from "$DIR/web-probe-envwrite.sh" "$d")"
  if [[ -n "$ssh_keys" && "$ssh_keys" == "$bake_keys" ]]; then
    ok "12: /etc/default/$d key set matches across SSH remote-exec and baked env-writer"
  else
    no "12: /etc/default/$d key set DRIFTED (ssh=[$(echo $ssh_keys)] bake=[$(echo $bake_keys)])"
  fi
done

# ── 12b. ENV-FILE CONDITIONING (#10078, the #9962/#9939 skip-vs-fail pattern): all FIVE probe
#        services fed by web-probe-envwrite.sh — the four web-<probe> units above PLUS
#        inngest-consumer-probe.service (same writer, same arming block, same class — the
#        unit the issue's enumeration missed) — carry ConditionPathExists= on their env file
#        in [Unit], with EnvironmentFile= kept unprefixed in [Service] (fail-closed on a real
#        start). A missing late-runcmd env file must SKIP the timer-driven start, never FAIL
#        it into an every-cadence journal storm; the service-level condition re-evaluates on
#        every fire, so the probe self-heals when the file appears. ──
# unit:envfile:beat triples — beat is the betteruptime_heartbeat token each unit's own
# SKIP-VS-FAIL comment must name as the detector that does not share the gated dependency.
COND_UNITS="inngest-consumer-probe.service:/etc/default/inngest-consumer-probe:inngest_consumer
            web-bash-synthetic.service:/etc/default/web-bash-synthetic:web_bash_synthetic
            web-git-data-probe.service:/etc/default/web-git-data-probe:git_data_prd
            web-private-nic-guard.service:/etc/default/web-private-nic-guard:web_nic_guard
            web-zot-consumer-probe.service:/etc/default/web-zot-consumer-probe:web_zot_consumer"
for triple in $COND_UNITS; do
  unit_f="${triple%%:*}"; rest="${triple#*:}"
  env_f="${rest%%:*}"; beat="${rest#*:}"
  svc="$DIR/$unit_f"
  [[ -s "$svc" ]] || { no "12b: missing probe unit $unit_f"; continue; }
  # Section-scoped extraction: ConditionPathExists= is valid in [Unit] only and
  # EnvironmentFile= in [Service] only — anywhere else systemd logs an unknown lvalue and the
  # property silently dies (the inert-lvalue class from the #9962 Session Errors).
  _unitsec="$(awk '/^\[Unit\]/{u=1;next} /^\[/{u=0} u' "$svc")"
  _svcsec="$(awk '/^\[Service\]/{s=1;next} /^\[/{s=0} s' "$svc")"
  if [[ -n "$_unitsec" && -n "$_svcsec" ]]; then
    ok "12b: $unit_f [Unit]/[Service] sections extract"
  else
    no "12b: could not extract $unit_f [Unit]/[Service] — the remaining arms for this unit are vacuous"
    continue
  fi
  # SET IDENTITY, not cardinality: the sorted [Unit] condition path-set must equal the sorted
  # [Service] EnvironmentFile path-set — an unconditioned env file, a condition on a foreign
  # path, or a coordinated mismatched pair all fail where a count comparison would pass.
  _ef_set="$(printf '%s\n' "$_svcsec" | sed -n 's/^[[:space:]]*EnvironmentFile=//p' | tr ' \t' '\n' | sed '/^$/d' | sort -u)"
  _cx_set="$(printf '%s\n' "$_unitsec" | sed -n 's/^[[:space:]]*ConditionPathExists=//p' | tr ' \t' '\n' | sed '/^$/d' | sort -u)"
  if [[ -n "$_ef_set" && "$_ef_set" == "$_cx_set" && "$_cx_set" == "$env_f" ]]; then
    ok "12b: $unit_f [Unit] condition path-set ≡ [Service] EnvironmentFile path-set ($env_f)"
  else
    no "12b: $unit_f EF set={${_ef_set}} vs condition set={${_cx_set}} (want exactly {$env_f}) — an unconditioned env file can fail a start"
  fi
  # Unprefixed retention: `EnvironmentFile=-` would mask the missing file even on a real
  # start attempt — the fail-closed contract the #9962 precedent deliberately retains.
  if printf '%s\n' "$_svcsec" | grep -cxF "EnvironmentFile=$env_f" >/dev/null \
     && ! printf '%s\n' "$_svcsec" | grep -cE '^[[:space:]]*EnvironmentFile=-' >/dev/null; then
    ok "12b: $unit_f EnvironmentFile= stays unprefixed in [Service] (fail-closed on a real start)"
  else
    no "12b: $unit_f EnvironmentFile= is missing, misplaced, or '-' tolerant-prefixed — the fail-closed contract is gone"
  fi
  # RESET LINES: a bare `Directive=` empties the list wholesale — the set extractors drop the
  # empty token, so this check is file-wide, not section-scoped.
  if ! grep -cE '^[[:space:]]*(EnvironmentFile|ConditionPathExists)=[[:space:]]*$' "$svc" >/dev/null; then
    ok "12b: $unit_f carries no bare EnvironmentFile=/ConditionPathExists= reset lines"
  else
    no "12b: $unit_f carries a bare reset line — systemd reset semantics empty the set invisibly to the other arms"
  fi
  # SKIP-VS-FAIL comment contract: names the writer's own fatal channel and the heartbeat
  # beat that reports the dark state — a skip must never be silent.
  if grep -qF 'SKIP-VS-FAIL' "$svc" && grep -qF 'web_probe_envwrite' "$svc" && grep -qF "$beat" "$svc"; then
    ok "12b: $unit_f SKIP-VS-FAIL comment names web_probe_envwrite + the $beat beat"
  else
    no "12b: $unit_f lost its SKIP-VS-FAIL comment (must name the boot-emit fatal channel + its own heartbeat beat)"
  fi
done
# 12b MUTATION CONTROL: dropping one condition line must break the set-identity arm — run the
# SAME predicate against a copy with the condition stripped, so a drifted needle or laxer
# predicate reds here rather than certifying a vacuous comparison.
_MUT_SVC="$PAR_SCR/web-git-data-probe.mutated.service"
grep -vxF 'ConditionPathExists=/etc/default/web-git-data-probe' "$DIR/web-git-data-probe.service" > "$_MUT_SVC"
if cmp -s "$DIR/web-git-data-probe.service" "$_MUT_SVC"; then
  no "12b mutation: condition-strip did not land — the control is vacuous"
else
  _m_unitsec="$(awk '/^\[Unit\]/{u=1;next} /^\[/{u=0} u' "$_MUT_SVC")"
  _m_svcsec="$(awk '/^\[Service\]/{s=1;next} /^\[/{s=0} s' "$_MUT_SVC")"
  _m_ef="$(printf '%s\n' "$_m_svcsec" | sed -n 's/^[[:space:]]*EnvironmentFile=//p' | tr ' \t' '\n' | sed '/^$/d' | sort -u)"
  _m_cx="$(printf '%s\n' "$_m_unitsec" | sed -n 's/^[[:space:]]*ConditionPathExists=//p' | tr ' \t' '\n' | sed '/^$/d' | sort -u)"
  if [[ "$_m_ef" == "$_m_cx" ]]; then
    no "12b mutation: a unit missing ConditionPathExists=/etc/default/web-git-data-probe still satisfies the set-identity predicate"
  else
    ok "12b mutation: dropping the condition breaks the set-identity arm (EF={$_m_ef} vs CX={${_m_cx:-<empty>}})"
  fi
fi

# ── 13. The probe SSH provisioners are RETAINED (Phase 2 adds coverage; Phase 5 removes SSH) ──
for r in private_nic_guard_install zot_consumer_probe_install git_data_probe_install web_bash_synthetic_install web_bash_synthetic_install_web2; do
  if grep -qE "resource \"terraform_data\" \"$r\"" "$SRV"; then
    ok "13: terraform_data.$r retained (web-1 running-host rotation until Phase 5)"
  else
    no "13: $r SSH provisioner was removed — that is a Phase-5 change, not Phase 2"
  fi
done

# ── 13b. The web-2 twin DERIVES its env file on the host (web_bash_synthetic_install_web2 carries no credential material, so it
#         cannot printf the file like section 12's web-1 writer). The derivation is an ALLOW-LIST filter over the nic-guard env file
#         that web-probe-envwrite.sh wrote at birth: feed that writer's REAL key set through the filter extracted from server.tf and
#         require exactly the key set the synthetic's own writer emits. A key the nic-guard file gains, or a filter that stops
#         selecting a Doppler key, reds here instead of at apply time on the host. ──
w2_filter() { # <tf-file> -> the ERE of the block's `grep -E '<ere>' "$probe_env"` derivation (empty when absent or not exactly one)
  local blk n
  blk="$(res_block "$1" web_bash_synthetic_install_web2)"
  n="$(grep -oE "grep -E '[^']+' \\\\\"\\\$probe_env\\\\\"" <<<"$blk" | grep -c . || true)"
  [[ "$n" == 1 ]] || return 0
  grep -oE "grep -E '[^']+' \\\\\"\\\$probe_env\\\\\"" <<<"$blk" | sed -E "s/^grep -E '//; s/' .*$//"
}
clean_env_keys() { # <file> <dest-basename> -> sorted-unique KEY= tokens of the printf writing that dest, split on the literal \n separators
  grep -F "/etc/default/$2" "$1" | grep -oE "printf '[^']*'" | sed -E "s/\\\\+n/\n/g" | grep -oE '^(printf .)?[A-Z][A-Z_0-9]*=' | sed -E "s/^printf .//" | sort -u
}
w2_derived_bad() { # <tf-file> -> 1 when the derivation does not yield the synthetic writer's key set from the nic-guard writer's key set
  local ere nic want got fixture="$PAR_SCR/w2-probe-env" blk
  ere="$(w2_filter "$1")"
  [[ -n "$ere" ]] || { echo 1; return; }
  blk="$(res_block "$1" web_bash_synthetic_install_web2)"
  # The deny-list form is gone for good: a filter that REMOVES known keys passes every key the next writer adds.
  if grep -qE "grep -vE" <<<"$blk"; then echo 1; return; fi
  nic="$(clean_env_keys "$DIR/web-probe-envwrite.sh" web-private-nic-guard)"
  want="$(clean_env_keys "$DIR/web-probe-envwrite.sh" web-bash-synthetic)"
  [[ -n "$nic" && -n "$want" ]] || { echo 1; return; }
  # One KEY=value line per key of the nic-guard file (a non-empty value, as the real file carries), then the same filter the host runs.
  while IFS= read -r k; do printf '%sv\n' "$k"; done <<<"$nic" > "$fixture"
  got="$({ printf 'WEB_BASH_SYNTHETIC_URL_KEY=x\n'; grep -E "$ere" "$fixture" || true; } | grep -oE '^[A-Za-z_][A-Za-z_0-9]*=' | sort -u)"
  [[ -n "$got" && "$got" == "$want" ]] && echo 0 || echo 1
}
if [[ "$(w2_derived_bad "$SRV")" == 0 ]]; then
  ok "13b: web-2's derived env file (allow-list filter over the nic-guard writer's key set) yields exactly the synthetic writer's key set"
else
  no "13b: web-2's derivation DRIFTED from the synthetic's writer (filter='$(w2_filter "$SRV")')"
fi
w2_mut() { # <name> <sed-expr>
  local m="$PAR_SCR/w2.mut"
  sed -E "$2" "$SRV" > "$m"
  if cmp -s "$SRV" "$m"; then no "13b mutation: $1 — did not land"; return; fi
  if [[ "$(w2_derived_bad "$m")" == 1 ]]; then ok "13b mutation: $1 is caught"; else no "13b mutation: $1 SURVIVED"; fi
}
w2_mut "the filter widened to also pass the nic-guard's EXPECTED_IP" "s/\^DOPPLER_\(TOKEN\|ENABLE_VERSION_CHECK\)=/^(EXPECTED_IP|DOPPLER_(TOKEN|ENABLE_VERSION_CHECK))=/"
w2_mut "the version-check key dropped from the filter" "s/\^DOPPLER_\(TOKEN\|ENABLE_VERSION_CHECK\)=/^DOPPLER_(TOKEN)=/"
w2_mut "the allow-list reverted to a deny-list" "s/grep -E '\^DOPPLER_\(TOKEN\|ENABLE_VERSION_CHECK\)='/grep -vE '^(EXPECTED_IP|BETTERSTACK_INGEST_URL|WEB_NIC_GUARD_URL_KEY)='/"

# ── 13c. PER-RESOURCE install-block pins for the two running-host synthetic installers. Sections 12/13 are satisfied by web-2 plus
#         cloud-init alone, so web-1 (where the SSH block is the ONLY delivery) could lose the verdict lib, the enable line or the
#         token's mode with every other suite green. Each block must: ship the four files to their exact destinations (one
#         `provisioner "file"` each), hash all four into triggers_replace, chmod the script +x and the sourced lib 0644, lock the env
#         file to 0600, enable the timer, and order itself after its host's journald_persistent. ──
wbs_pin_bad() { # <tf-file> <resource> <depends_on target> -> space-joined labels of the pins that do not hold (empty == all hold)
  local blk out="" pair f d
  blk="$(res_block "$1" "$2")"
  [[ -n "$blk" ]] || { echo "block-missing"; return; }
  local pairs; pairs="$(awk '/provisioner "file" \{/ {f=1; src=""; dst=""} f && /source[[:space:]]*=/ {s=$0; sub(/^.*\$\{path\.module\}\//,"",s); sub(/".*$/,"",s); src=s} f && /destination[[:space:]]*=/ {d=$0; sub(/^[^"]*"/,"",d); sub(/".*$/,"",d); dst=d} f && /^  \}/ {print src "|" dst; f=0}' <<<"$blk")"
  for pair in "web-bash-synthetic.sh|/usr/local/bin/web-bash-synthetic.sh" "sdk-bash-verdict.sh|/usr/local/bin/sdk-bash-verdict.sh" \
              "web-bash-synthetic.service|/etc/systemd/system/web-bash-synthetic.service" "web-bash-synthetic.timer|/etc/systemd/system/web-bash-synthetic.timer"; do
    [[ "$(grep -cxF -- "$pair" <<<"$pairs")" == 1 ]] || out="$out file:${pair%%|*}"
  done
  for f in web-bash-synthetic.sh web-bash-synthetic.service web-bash-synthetic.timer sdk-bash-verdict.sh; do
    grep -qF "file(\"\${path.module}/$f\")," <<<"$blk" || out="$out trigger:$f"
  done
  grep -qF '"chmod +x /usr/local/bin/web-bash-synthetic.sh",' <<<"$blk" || out="$out chmod-x"
  grep -qF '"chmod 0644 /usr/local/bin/sdk-bash-verdict.sh",' <<<"$blk" || out="$out chmod-lib"
  grep -qF '"chmod 600 /etc/default/web-bash-synthetic",' <<<"$blk" || out="$out chmod-env"
  grep -qF '"systemctl enable --now web-bash-synthetic.timer",' <<<"$blk" || out="$out enable"
  grep -qE "^[[:space:]]*depends_on[[:space:]]*=[[:space:]]*\[terraform_data\.$3\]" <<<"$blk" || out="$out depends_on"
  printf '%s' "${out# }"
}
for r in "web_bash_synthetic_install journald_persistent" "web_bash_synthetic_install_web2 journald_persistent_web2"; do
  set -- $r
  got="$(wbs_pin_bad "$SRV" "$1" "$2")"
  if [[ -z "$got" ]]; then ok "13c: terraform_data.$1 ships the four files, hashes them, chmods, enables the timer and orders after $2"; else no "13c: terraform_data.$1 install block lost a pin: $got"; fi
done
wbs_mut() { # <name> <resource> <depends> <expected-label> <sed-expr limited to the resource block>
  local m="$PAR_SCR/wbs.mut" got
  sed -E "/^resource \"terraform_data\" \"$2\" \{/,/^\}/ $5" "$SRV" > "$m"
  if cmp -s "$SRV" "$m"; then no "13c mutation: $1 — did not land"; return; fi
  got="$(wbs_pin_bad "$m" "$2" "$3")"
  if [[ " $got " == *" $4 "* ]]; then ok "13c mutation: $1 is caught as '$4'"; else no "13c mutation: $1 SURVIVED (got '${got:-green}', wanted '$4')"; fi
}
wbs_mut "web-1 stops shipping the verdict lib" web_bash_synthetic_install journald_persistent file:sdk-bash-verdict.sh 's#(source[[:space:]]*=[[:space:]]*"\$\{path\.module\}/)sdk-bash-verdict\.sh"#\1sdk-bash-verdict-moved.sh"#'
wbs_mut "web-1 drops the lib from triggers_replace" web_bash_synthetic_install journald_persistent trigger:sdk-bash-verdict.sh 's#^[[:space:]]*file\("\$\{path\.module\}/sdk-bash-verdict\.sh"\),$#    "x",#'
wbs_mut "web-1 drops the lib chmod" web_bash_synthetic_install journald_persistent chmod-lib 's#chmod 0644 /usr/local/bin/sdk-bash-verdict\.sh#true#'
wbs_mut "web-1 drops the timer enable" web_bash_synthetic_install journald_persistent enable 's#systemctl enable --now web-bash-synthetic\.timer#systemctl list-timers#'
wbs_mut "web-1 drops the journald ordering" web_bash_synthetic_install journald_persistent depends_on 's#depends_on = \[terraform_data\.journald_persistent\]#depends_on = []#'
wbs_mut "web-1 drops the env file chmod 600" web_bash_synthetic_install journald_persistent chmod-env 's#chmod 600 /etc/default/web-bash-synthetic#chmod 644 /etc/default/web-bash-synthetic#'
wbs_mut "web-2 stops shipping the verdict lib" web_bash_synthetic_install_web2 journald_persistent_web2 file:sdk-bash-verdict.sh 's#(destination[[:space:]]*=[[:space:]]*")/usr/local/bin/sdk-bash-verdict\.sh"#\1/tmp/sdk-bash-verdict.sh"#'

# ── 13d. SOLEUR_HOST_KERNEL collector (#12007): PLAIN unit names (no systemd template -- the parity loops above key on <name>.timer),
#         no env file, no credential. Sections 7/8/9 already pin presence, bake, Dockerfile COPY and bootstrap install for the three files
#         (PROBE_SCRIPTS / PROBE_UNITS); this section pins the rest: the fresh-boot enable line, .dockerignore allow lines, and the
#         per-resource installer shape on BOTH running-host paths (the web-1 installer and its web-2 twin). ──
HKM_FILES="host-kernel-marker.sh host-kernel-marker.service host-kernel-marker.timer"
DOCKERIGNORE="$DIR/../.dockerignore"
if grep -qE '^[[:space:]]*-[[:space:]]+systemctl enable --now host-kernel-marker\.timer[[:space:]]*$' "$CI"; then
  ok "13d: cloud-init enables host-kernel-marker.timer on a fresh boot"
else
  no "13d: cloud-init does not enable host-kernel-marker.timer (a fresh host would never emit)"
fi
for f in $HKM_FILES; do
  if grep -qxF "!infra/$f" "$DOCKERIGNORE"; then ok "13d: .dockerignore allows infra/$f"; else no "13d: .dockerignore does not allow infra/$f (the image would not carry it)"; fi
done
hkm_pin_bad() { # <tf-file> <resource> <depends_on target> -> space-joined labels of pins that do not hold (empty == all hold)
  local blk out="" f pairs pair want_key prev=0 n k
  blk="$(res_block "$1" "$2")"
  [[ -n "$blk" ]] || { echo "block-missing"; return; }
  pairs="$(awk '/provisioner "file" \{/ {f=1; src=""; dst=""} f && /source[[:space:]]*=/ {s=$0; sub(/^.*\$\{path\.module\}\//,"",s); sub(/".*$/,"",s); src=s} f && /destination[[:space:]]*=/ {d=$0; sub(/^[^"]*"/,"",d); sub(/".*$/,"",d); dst=d} f && /^  \}/ {print src "|" dst; f=0}' <<<"$blk")"
  for pair in "host-kernel-marker.sh|/usr/local/bin/host-kernel-marker.sh" "host-kernel-marker.service|/etc/systemd/system/host-kernel-marker.service" "host-kernel-marker.timer|/etc/systemd/system/host-kernel-marker.timer"; do
    [[ "$(grep -cxF -- "$pair" <<<"$pairs")" == 1 ]] || out="$out file:${pair%%|*}"
  done
  for f in $HKM_FILES; do
    grep -qF "file(\"\${path.module}/$f\")," <<<"$blk" || out="$out trigger:$f"
  done
  [[ "$(grep -m1 -F '"' <<<"$(awk '/inline[[:space:]]*=[[:space:]]*\[/{f=1;next} f{print; exit}' <<<"$blk")")" == *'"set -e",'* ]] || out="$out set-e-first"
  grep -qF '"chown root:root /usr/local/bin/host-kernel-marker.sh /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",' <<<"$blk" || out="$out chown"
  grep -qF '"chmod 0755 /usr/local/bin/host-kernel-marker.sh",' <<<"$blk" || out="$out chmod-script"
  grep -qF '"chmod 0644 /etc/systemd/system/host-kernel-marker.service /etc/systemd/system/host-kernel-marker.timer",' <<<"$blk" || out="$out chmod-units"
  grep -qF '"systemctl daemon-reload",' <<<"$blk" || out="$out daemon-reload"
  # server_id is bound to the block's OWN key: a web-2 installer that re-fires on web-1's id would never re-install on a replaced web-2 (and vice versa).
  want_key="web-1"; [[ "$2" == *_web2 ]] && want_key="web-2"
  grep -qE "server_id[[:space:]]*=[[:space:]]*hcloud_server\.web\[\"$want_key\"\]\.id" <<<"$blk" || out="$out server_id"
  grep -qF '"systemctl enable --now host-kernel-marker.timer",' <<<"$blk" || out="$out enable"
  # The first run is guarded: a non-zero first oneshot must NOT fail the provisioner (it would taint the resource and re-run the whole install); the timer retries.
  grep -qF '"systemctl start host-kernel-marker.service || echo \"warn: ' <<<"$blk" || out="$out start-once"
  # ORDER: chown, chmod-script, chmod-units, daemon-reload, enable, start. A reload after the enable (or a start before the units are readable) is a different install.
  for k in '"chown root:root ' '"chmod 0755 /usr/local/bin/host-kernel-marker.sh"' '"chmod 0644 ' '"systemctl daemon-reload"' '"systemctl enable --now host-kernel-marker.timer"' '"systemctl start host-kernel-marker.service'; do
    n="$(awk -v p="$k" 'index($0, p) {print NR; exit}' <<<"$blk")"
    [[ -n "$n" ]] || continue # a missing entry is reported by its own label above
    if [[ "$n" -le "$prev" ]]; then out="$out order"; break; fi
    prev="$n"
  done
  # file-before-exec: all three `provisioner "file"` blocks precede the `provisioner "remote-exec"` (the exec would otherwise chmod/enable files that are not there
  # yet). The ORDER pin above covers the inline list only; Terraform runs provisioners in declaration order.
  n="$(awk '/provisioner "file" \{/ {c++; last=NR} /provisioner "remote-exec" \{/ && !ex {ex=NR} END {print c+0 ":" last+0 ":" ex+0}' <<<"$blk")"
  IFS=: read -r nf lastf fex <<<"$n"
  { [[ "$nf" == 3 && "$fex" -gt 0 && "$lastf" -lt "$fex" ]]; } || out="$out file-before-exec"
  grep -qE "^[[:space:]]*depends_on[[:space:]]*=[[:space:]]*\[terraform_data\.$3\]" <<<"$blk" || out="$out depends_on"
  grep -qE 'script_path[[:space:]]*=.*%RAND%' <<<"$blk" || out="$out rand"
  if grep -qiE 'doppler|token|/etc/default/' <<<"$blk"; then out="$out credential-material"; fi
  printf '%s' "${out# }"
}
for r in "host_kernel_marker_install journald_persistent" "host_kernel_marker_install_web2 journald_persistent_web2"; do
  set -- $r
  got="$(hkm_pin_bad "$SRV" "$1" "$2")"
  if [[ -z "$got" ]]; then ok "13d: terraform_data.$1 ships the three files, hashes them, set -e first, enables the timer, starts the oneshot, orders after $2"; else no "13d: terraform_data.$1 install block lost a pin: $got"; fi
done
hkm_mut() { # <name> <resource> <depends> <expected-label> <sed-expr limited to the resource block>
  local m="$PAR_SCR/hkm.mut" got
  sed -E "/^resource \"terraform_data\" \"$2\" \{/,/^\}/ $5" "$SRV" > "$m"
  if cmp -s "$SRV" "$m"; then no "13d mutation: $1 -- did not land"; return; fi
  got="$(hkm_pin_bad "$m" "$2" "$3")"
  if [[ " $got " == *" $4 "* ]]; then ok "13d mutation: $1 is caught as '$4'"; else no "13d mutation: $1 SURVIVED (got '${got:-green}', wanted '$4')"; fi
}
hkm_mut "web-1 drops the timer enable" host_kernel_marker_install journald_persistent enable 's#systemctl enable --now host-kernel-marker\.timer#systemctl list-timers#'
hkm_mut "web-2 drops the one-shot start" host_kernel_marker_install_web2 journald_persistent_web2 start-once 's#systemctl start host-kernel-marker\.service#true#'
hkm_mut "web-2 drops the collector from triggers_replace" host_kernel_marker_install_web2 journald_persistent_web2 trigger:host-kernel-marker.sh 's#^[[:space:]]*file\("\$\{path\.module\}/host-kernel-marker\.sh"\),$#    "x",#'
hkm_mut "web-1 drops set -e" host_kernel_marker_install journald_persistent set-e-first 's#^[[:space:]]*"set -e",$#      "true",#'
hkm_mut "web-2 loosens the script mode" host_kernel_marker_install_web2 journald_persistent_web2 chmod-script 's#chmod 0755 /usr/local/bin/host-kernel-marker\.sh#chmod +x /usr/local/bin/host-kernel-marker.sh#'
hkm_mut "web-1 drops the daemon-reload" host_kernel_marker_install journald_persistent daemon-reload 's#"systemctl daemon-reload",#"true",#'
hkm_mut "web-2 drops the server_id re-fire trigger" host_kernel_marker_install_web2 journald_persistent_web2 server_id 's|^[[:space:]]*server_id[[:space:]]*=.*$|    gone = 1|'
hkm_mut "web-1 unguards the first oneshot run (a failed first run would taint the resource)" host_kernel_marker_install journald_persistent start-once 's#[[:space:]]\|\|[[:space:]]echo .*",$#",#'
hkm_mut "web-1 runs daemon-reload AFTER enable --now" host_kernel_marker_install journald_persistent order '{/"systemctl daemon-reload",/{N;s#([^\n]*)\n([^\n]*)#\2\n\1#}}'
hkm_mut "web-2 starts the oneshot BEFORE the daemon-reload and enable" host_kernel_marker_install_web2 journald_persistent_web2 order 's#^([[:space:]]*)("systemctl daemon-reload",)#\1"systemctl start host-kernel-marker.service || echo \\"warn: early\\"",\n\1\2#'
hkm_mut "web-2 re-fires on web-1's server id (cross-wired)" host_kernel_marker_install_web2 journald_persistent_web2 server_id 's#(server_id[[:space:]]*=[[:space:]]*hcloud_server\.web\[")web-2("\]\.id)#\1web-1\2#'
hkm_mut "web-1 re-fires on web-2's server id (cross-wired)" host_kernel_marker_install journald_persistent server_id 's#(server_id[[:space:]]*=[[:space:]]*hcloud_server\.web\[")web-1("\]\.id)#\1web-2\2#'
hkm_mut "web-1 declares its remote-exec BEFORE the three file provisioners (the three file blocks moved below it: the exec would run on files not yet shipped)" host_kernel_marker_install journald_persistent file-before-exec '{/provisioner "file" \{/,/^  \}/{H;d};/^\}/{x;s/^\n//;p;x}}'
hkm_mut "web-2 declares its remote-exec BEFORE the three file provisioners (the three file blocks moved below it)" host_kernel_marker_install_web2 journald_persistent_web2 file-before-exec '{/provisioner "file" \{/,/^  \}/{H;d};/^\}/{x;s/^\n//;p;x}}'
hkm_mut "web-1 ships the collector to the wrong path" host_kernel_marker_install journald_persistent file:host-kernel-marker.sh 's#(destination[[:space:]]*=[[:space:]]*")/usr/local/bin/host-kernel-marker\.sh"#\1/usr/local/bin/hkm.sh"#'

# ─────────────────────────────────────────────────────────────────────────────────────────────
# #6931 PART 3 — guest-side fresh-boot LUKS (ADR-263). A fresh cattle host never receives web-1's SSH
# installers (terraform_data.workspaces_boot_unlock_install / luks_monitor_install), so the LUKS
# provisioner, the reopen family and the daily probe are BAKED, installed by the bootstrap, and driven
# by cloud-init. The two delivery paths take the SAME repo files as source (byte-identical by
# construction); what is written by CODE on each path — the crypttab / fstab / drop-in / env-file lines —
# is pinned equal to local.workspaces_boot_unlock_* here.
LUKS_SCRIPTS="workspaces-luks-provision.sh workspaces-luks-reopen.sh workspaces-luks-emit.sh luks-monitor.sh"
LUKS_UNITS="workspaces-luks-reopen.service workspaces-luks-reopen.timer workspaces-luks-reopen-failure.service luks-monitor.service luks-monitor.timer"
LUKSTF="$DIR/workspaces-luks.tf"
PROV="$DIR/workspaces-luks-provision.sh"

line_of() { { grep -nF -- "$2" "$1" 2>/dev/null | sed -n '1p' | cut -d: -f1; } || true; }

# ── 14. Repo files exist; each is baked (host_script_files + Dockerfile COPY) ──
for f in $LUKS_SCRIPTS $LUKS_UNITS; do
  if [[ -s "$DIR/$f" ]]; then ok "14: repo file present: $f"; else no "14: missing repo file: $f"; fi
  if grep -qE "^[[:space:]]*\"$f\",[[:space:]]*\$" "$SRV"; then ok "14a: $f is in server.tf host_script_files"; else no "14a: $f missing from server.tf host_script_files"; fi
  if grep -qE "^[[:space:]]*/app/infra/$f \\\\$" "$DOCKERFILE"; then ok "14b: $f is in the Dockerfile baked COPY"; else no "14b: $f missing from the Dockerfile baked COPY"; fi
done

# ── 14c. The lists above are restated by hand, so a NEW baked LUKS file would be invisible to every section
# below: every workspaces-luks-*/luks-monitor script or unit in the directory (the test harness aside) must be
# named in LUKS_SCRIPTS / LUKS_UNITS.
luks_unlisted() { # <dir> -> the LUKS-family files in <dir> that are in neither list
  local d="$1" f b out=""
  for f in "$d"/workspaces-luks-*.sh "$d"/workspaces-luks-*.service "$d"/workspaces-luks-*.timer "$d"/luks-monitor.*; do
    [[ -e "$f" ]] || continue
    b="$(basename "$f")"
    case "$b" in workspaces-luks-harness.sh|*.test.sh) continue ;; esac
    case " $LUKS_SCRIPTS $LUKS_UNITS " in *" $b "*) : ;; *) out="$out $b" ;; esac
  done
  printf '%s' "$out"
}
unl="$(luks_unlisted "$DIR")"
if [[ -z "$unl" ]]; then ok "14c: every workspaces-luks-*/luks-monitor script and unit in the directory is in the baked lists"; else no "14c: LUKS-family file(s) in neither LUKS_SCRIPTS nor LUKS_UNITS (so never baked-checked):$unl"; fi
mkdir -p "$PAR_SCR/luksdir"; cp "$DIR"/workspaces-luks-reopen.sh "$PAR_SCR/luksdir/"; : > "$PAR_SCR/luksdir/workspaces-luks-newthing.sh"
if [[ "$(luks_unlisted "$PAR_SCR/luksdir")" == " workspaces-luks-newthing.sh" ]]; then ok "14c mutation: a tenth, unlisted LUKS file is seen (and the listed one is not)"; else no "14c mutation: an unlisted LUKS file SURVIVED the directory scan"; fi

# ── 15. Installed by the bootstrap (scripts 0755 /usr/local/bin — luks-monitor WITHOUT the suffix — units 0644) ──
# The install loops are PARSED (the `for f in <words>; do` list whose body installs at that mode), never
# grepped for a bare name: a name that only survives in a comment, or in the wrong loop, installs nothing.
install_words() { # <file> <body-ERE> -> one word per line of the matching `for f in ...; do` list
  BODY="$2" awk '
    /^[[:space:]]*#/ { next }
    /^for f in / { buf = ""; inl = 1 }
    inl { l = $0; sub(/[[:space:]]+#.*$/, "", l); sub(/\\$/, "", l); buf = buf " " l
          if (l ~ /; do[[:space:]]*$/) { inl = 0; if ((getline b) > 0 && b ~ ENVIRON["BODY"]) print buf } }
  ' "$1" | sed -e 's/^ *for f in //' -e 's/; do *$//' | tr -s ' ' '\n' | grep -v '^$' || true
}
SCRIPT_LOOP_BODY='install -D -m 0755 -o root -g root "\$SEED/\$f" "/usr/local/bin/\$f"'
UNIT_LOOP_BODY='install -D -m 0644 -o root -g root "\$SEED/\$f" "/etc/systemd/system/\$f"'
# install_missing <bootstrap-file> -> the LUKS names NOT installed by the right loop (empty == all installed)
install_missing() {
  local f="$1" sw uw n out=""
  sw="$(install_words "$f" "$SCRIPT_LOOP_BODY")"; uw="$(install_words "$f" "$UNIT_LOOP_BODY")"
  for n in workspaces-luks-provision.sh workspaces-luks-reopen.sh workspaces-luks-emit.sh; do
    printf '%s\n' "$sw" | grep -cxF >/dev/null -- "$n" || out="$out $n"
  done
  for n in $LUKS_UNITS; do printf '%s\n' "$uw" | grep -cxF >/dev/null -- "$n" || out="$out $n"; done
  printf '%s' "$out"
}
miss="$(install_missing "$BOOT")"
if [[ -z "$miss" ]]; then ok "15a/15c: every LUKS script and unit sits in the bootstrap's matching install loop (parsed word lists)"; else no "15a/15c: not installed by the right loop:$miss"; fi
if grep -qE 'install -D -m 0755 -o root -g root "\$SEED/luks-monitor\.sh" /usr/local/bin/luks-monitor$' "$BOOT"; then
  ok "15b: luks-monitor.sh installs as /usr/local/bin/luks-monitor (no suffix, as luks-monitor.service names it)"
else
  no "15b: luks-monitor.sh must install as /usr/local/bin/luks-monitor"
fi
# MUTATION rows for the parsed install check (each on a copy of the bootstrap; the harmless variant stays green).
boot_mut() { # <name> <sed-expr> <expect-missing-nonempty|empty>
  local name="$1" expr="$2" want="$3" m="$PAR_SCR/boot.mut" got
  sed -E "$expr" "$BOOT" > "$m"
  if cmp -s "$BOOT" "$m"; then no "15 mutation: $name — the mutation did not land"; return; fi
  got="$(install_missing "$m")"
  if [[ "$want" == nonempty && -n "$got" ]] || [[ "$want" == empty && -z "$got" ]]; then ok "15 mutation: $name -> ${got:-still green}"; else no "15 mutation: $name -> expected $want, got '${got:-}'"; fi
}
boot_mut "emit script dropped from the script loop, name kept in a trailing comment" 's/workspaces-luks-reopen\.sh workspaces-luks-emit\.sh; do/workspaces-luks-reopen.sh; do # workspaces-luks-emit.sh/' nonempty
boot_mut "luks-monitor.timer dropped from the unit loop, name kept in a trailing comment" 's/luks-monitor\.service luks-monitor\.timer; do/luks-monitor.service; do # luks-monitor.timer/' nonempty
boot_mut "units moved to the 0755 script mode" 's#(install -D -m )0644( -o root -g root "\$SEED/\$f" "/etc/systemd/system/\$f")#\10755\2#' nonempty
boot_mut "provisioner dropped from the script loop" 's/ workspaces-luks-provision\.sh//' nonempty
boot_mut "HARMLESS: two script names swapped inside the loop" 's/workspaces-luks-reopen\.sh workspaces-luks-emit\.sh; do/workspaces-luks-emit.sh workspaces-luks-reopen.sh; do/' empty

# NOTE (SIGPIPE): the checks below read the ~40 KB comment-stripped template with here-strings, never
# `printf "$CIC" | grep -q`: grep -q exits on its first match, printf is still writing, and pipefail turns the
# resulting SIGPIPE into a false "not found" (a flake that surfaces one run in a few).
# ── 16. cloud-init: env file, ONE provisioner call, and a hard gate BEFORE anything writes under /mnt/data ──
CIC="$(awk '$0 !~ /^[[:space:]]*#/' "$CI")"
ln_prov="$(line_of "$CI" '/usr/local/bin/workspaces-luks-provision.sh')"
ln_gate="$(line_of "$CI" 'workspaces_luks_not_mounted')"
ln_mk="$(line_of "$CI" 'mkdir -p /mnt/data/workspaces')"
ln_seed="$(line_of "$CI" 'docker cp soleur-plugin-seed')"
if [[ -n "$ln_prov" && -n "$ln_gate" && -n "$ln_mk" && "$ln_prov" -lt "$ln_gate" && "$ln_gate" -lt "$ln_mk" ]]; then
  ok "16a: cloud-init runs the provisioner (line $ln_prov), then the hard gate ($ln_gate), BEFORE mkdir /mnt/data/workspaces ($ln_mk)"
else
  no "16a: provisioner/gate/mkdir order wrong (prov=$ln_prov gate=$ln_gate mkdir=$ln_mk)"
fi
if [[ -n "$ln_gate" && -n "$ln_seed" && "$ln_gate" -lt "$ln_seed" ]]; then ok "16b: the hard gate precedes the plugin-seed block that also writes under /mnt/data"; else no "16b: the gate must precede the plugin-seed docker cp (gate=$ln_gate seed=$ln_seed)"; fi
if grep -qE 'poweroff -f' <<<"$CIC" && grep -E 'workspaces_luks_not_mounted' <<<"$CIC" | grep -c >/dev/null 'poweroff -f'; then ok "16c: a failed gate powers the host off (fail closed), it does not fall through"; else no "16c: the workspaces_luks_not_mounted gate must poweroff -f"; fi
# #9377: the web-class boot env file names the WEB-CLASS config. The pin is END-ANCHORED on the name (a bare prefix
# `prd_workspaces_luks` would also match `prd_workspaces_luks_web` and so could not tell the two apart) and 17d keeps
# pinning web-1's SSH installer to the un-suffixed name.
if grep -q "WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_%s" <<<"$CIC" && grep -qE 'WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks_web\\n' <<<"$CIC" && ! grep -qE 'WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks(\\n|[^_A-Za-z0-9]|$)' <<<"$CIC"; then
  ok "16d: cloud-init writes the same two env-file keys the SSH installer writes, with the web-class config name"
else
  no "16d: cloud-init must write WORKSPACES_LUKS_DEV (by-id) and WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks_web (never web-1's prd_workspaces_luks)"
fi
if grep -qF "workspaces_luks_fresh_boot_token" <<<"$CIC" && grep -qF 'LUKS_MONITOR_PROFILE=standby' <<<"$CIC" && grep -qF 'install -m 600 -o root -g root /dev/null /etc/default/luks-monitor' <<<"$CIC"; then
  ok "16e: /etc/default/luks-monitor is created 0600, carries the fresh-host token and the standby profile"
else
  no "16e: cloud-init must create /etc/default/luks-monitor 0600 with the fresh-host token + LUKS_MONITOR_PROFILE=standby"
fi
if ! grep -qE "fstab|mount /mnt/data|mount /dev/disk/by-id" <<<"$CIC"; then ok "16f: cloud-init no longer appends fstab or mounts /mnt/data itself (the provisioner owns both)"; else no "16f: cloud-init still writes fstab / mounts /mnt/data directly"; fi
if grep -qF 'workspaces_luks_fresh_boot_token = doppler_service_token.workspaces_luks_fresh_boot_web.key' "$SRV"; then ok "16g: server.tf passes the web-class fresh-host token into the user_data map"; else no "16g: server.tf must pass workspaces_luks_fresh_boot_token = doppler_service_token.workspaces_luks_fresh_boot_web.key"; fi

# ── 17. CANONICAL-LINES PARITY (load-bearing): what the provisioner WRITES == what the web-1 installer writes ──
# crypttab: the HCL line with the volume id folded into $DEV equals the provisioner's CRYPTTAB_LINE.
tf_crypt="$(sed -n "s/^[[:space:]]*\"LINE='\\(workspaces [^']*\\)'\",\$/\\1/p" "$LUKSTF" | sed -n '1p' | sed 's|/dev/disk/by-id/scsi-0HC_Volume_\${hcloud_volume.workspaces_luks.id}|$DEV|')"
prov_crypt="$(sed -n 's/^CRYPTTAB_LINE="\(.*\)"$/\1/p' "$PROV" | sed -n '1p' | sed 's/\$MAPPER_NAME/workspaces/')"
if [[ -n "$tf_crypt" && "$tf_crypt" == "$prov_crypt" ]]; then ok "17a: crypttab line is byte-identical across the SSH installer and the provisioner ($tf_crypt)"; else no "17a: crypttab line DRIFTED (tf='$tf_crypt' provisioner='$prov_crypt')"; fi
# fstab: the one canonical mapper line.
tf_fstab="$(sed -n "s/.*printf '%s\\\\\\\\n' '\\(\\/dev\\/mapper\\/workspaces \\/mnt\\/data [^']*\\)' >> .*/\\1/p" "$LUKSTF" | sed -n '1p')"
prov_fstab="$(sed -n "s/^FSTAB_LINE='\\(.*\\)'\$/\\1/p" "$PROV" | sed -n '1p')"
if [[ -n "$tf_fstab" && "$tf_fstab" == "$prov_fstab" ]]; then ok "17b: fstab line is byte-identical across the two paths ($tf_fstab)"; else no "17b: fstab line DRIFTED (tf='$tf_fstab' provisioner='$prov_fstab')"; fi
# docker drop-in: three lines.
prov_drop="$(awk '/^DROPIN_BODY=/{f=1; sub(/^DROPIN_BODY=.\x27?/,""); if ($0 != "") printf "%s\\\\n", $0; next} f && /^\x27$/{f=0} f{printf "%s\\\\n", $0}' "$PROV")"
prov_drop="[Unit]${prov_drop#\[Unit\]}"
if [[ "$prov_drop" == '[Unit]\\nRequiresMountsFor=/mnt/data\\nAfter=workspaces-luks-reopen.service\\n' ]] && grep -qF "printf '$prov_drop' > " "$LUKSTF"; then
  ok "17c: docker.service.d drop-in body is byte-identical across the two paths"
else
  no "17c: drop-in DRIFTED (provisioner body='$prov_drop' not found verbatim in the SSH installer's printf)"
fi
# env-file keys.
if grep -qF "WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_%s" "$LUKSTF" && grep -qF "WORKSPACES_DOPPLER_CONFIG=%s" "$LUKSTF" && grep -qE "'prd_workspaces_luks'" "$LUKSTF"; then ok "17d: the SSH installer writes the env-file keys the provisioner reads"; else no "17d: SSH installer env-file keys drifted from the provisioner's reads"; fi
# Both baked reopen files are the SAME source files the SSH installer ships.
for f in workspaces-luks-reopen.sh workspaces-luks-reopen.service workspaces-luks-reopen.timer workspaces-luks-reopen-failure.service; do
  if grep -qE "\\\$\{path\.module\}/$f" "$LUKSTF"; then ok "17e: the SSH installer sources $f from the same repo file the image bakes"; else no "17e: SSH installer does not source $f from the repo file"; fi
done

# The daily-probe family is delivered to web-1 from the SAME repo files (provisioner source = ... blocks),
# so what 14/15 bake is what the SSH installer ships.
luks_src_ok() { # <tf-file> <name>
  grep -qE "^[[:space:]]*source[[:space:]]*=[[:space:]]*\"\\\$\{path\.module\}/$2\"" "$1"
}
for f in luks-monitor.sh workspaces-luks-emit.sh luks-monitor.service luks-monitor.timer; do
  if luks_src_ok "$LUKSTF" "$f"; then ok "17f: the SSH installer sources $f from the same repo file the image bakes"; else no "17f: SSH installer does not source $f from the repo file"; fi
done
sed -E 's#(source[[:space:]]*=[[:space:]]*"\$\{path\.module\}/)luks-monitor\.timer"#\1luks-monitor-other.timer"#' "$LUKSTF" > "$PAR_SCR/luks.tf.mut"
if ! cmp -s "$LUKSTF" "$PAR_SCR/luks.tf.mut" && ! luks_src_ok "$PAR_SCR/luks.tf.mut" luks-monitor.timer; then ok "17f mutation: a re-pointed SSH-installer source is caught"; else no "17f mutation: a re-pointed SSH-installer source SURVIVED (or did not land)"; fi

# ── 18. Guard 1 static scope: no destructive verb outside the provisioner's chokepoints ──
# Only workspaces-luks-provision.sh may format or wipe; the reopen script's `cryptsetup isLuks` is the
# read-only header refusal (the opposite polarity) and is the one allowed isLuks outside the provisioner.
DESTRUCT_ERE='luksFormat|mkfs|mke2fs|wipefs|sgdisk|blkdiscard'
destruct_hits() { # <file> [allow-isLuks] -> count of comment-stripped code lines naming a destructive verb
  local ere="$DESTRUCT_ERE"; [[ "${2:-}" == allow-isLuks ]] || ere="$ere|isLuks"
  awk '$0 !~ /^[[:space:]]*#/' "$1" | grep -cE "$ere" || true
}
for f in "$CI" "$BOOT" "$DIR/workspaces-luks-emit.sh" "$DIR/luks-monitor.sh"; do
  if [[ "$(destruct_hits "$f")" == 0 ]]; then ok "18: $(basename "$f") names no isLuks/luksFormat/mkfs/mke2fs/wipefs/sgdisk/blkdiscard"; else no "18: $(basename "$f") names a destructive verb (only the provisioner may; reopen's isLuks is read-only)"; fi
done
if [[ "$(destruct_hits "$DIR/workspaces-luks-reopen.sh" allow-isLuks)" == 0 ]]; then ok "18: workspaces-luks-reopen.sh names no destructive verb (its isLuks is the read-only refusal)"; else no "18: workspaces-luks-reopen.sh names a destructive verb"; fi
if grep -qF 'by-label/workspaces_luks' "$BOOT"; then no "18: the bootstrap still writes the foreign by-label crypttab line (it would collide with the canonical one)"; else ok "18: the bootstrap no longer writes a foreign crypttab line"; fi
# MUTATION rows: the spellings a deny-list of exact phrases missed (options between the verb and its operand).
destr_mut() { # <name> <appended-line> <victim-file>
  local m="$PAR_SCR/destr.mut"
  cp "$3" "$m"; printf '%s\n' "$2" >> "$m"
  if [[ "$(destruct_hits "$m")" -ge 1 ]]; then ok "18 mutation: $1 is seen"; else no "18 mutation: $1 SURVIVED the static scan"; fi
}
destr_mut "cryptsetup --batch-mode luksFormat" '  - cryptsetup --batch-mode luksFormat /dev/x' "$CI"
destr_mut "mke2fs -t ext4" '  - mke2fs -t ext4 /dev/x' "$CI"
destr_mut "wipefs -a" 'wipefs -a /dev/x' "$BOOT"
destr_mut "sgdisk --zap-all" 'sgdisk --zap-all /dev/x' "$DIR/luks-monitor.sh"
destr_mut "blkdiscard" 'blkdiscard /dev/x' "$DIR/workspaces-luks-emit.sh"

# ── 19. The raw-at-birth volume: no `format`, and `ignore_changes = [format]` beside `prevent_destroy` ──
VOLBLK="$(awk '/^resource "hcloud_volume" "workspaces" \{/{f=1} f{print} f&&/^\}/{exit}' "$SRV" | awk '$0 !~ /^[[:space:]]*#/')"
if [[ -n "$VOLBLK" ]] && ! grep -qE '^[[:space:]]*format[[:space:]]*=' <<<"$VOLBLK"; then ok "19a: hcloud_volume.workspaces declares no format (a volume is born raw)"; else no "19a: hcloud_volume.workspaces must not declare format"; fi
if grep -qE '^[[:space:]]*ignore_changes[[:space:]]*=[[:space:]]*\[format\]' <<<"$VOLBLK" && grep -qE '^[[:space:]]*prevent_destroy[[:space:]]*=[[:space:]]*true' <<<"$VOLBLK"; then ok "19b: ignore_changes = [format] sits beside prevent_destroy = true (a no-op merge for the live volumes)"; else no "19b: hcloud_volume.workspaces must carry ignore_changes = [format] AND prevent_destroy = true (neither half may be dropped alone)"; fi

# ── 20. THE HARD GATE, EXECUTED. cloud-init's `mountpoint ... || { soleur-boot-emit ...; poweroff -f; }` item is
# the last line against "plaintext /mnt/data on the root disk"; 16a-16c pin only its position and its tail,
# which a flipped `&&`, an inverted compare or a wrong device all preserve. So the item (and the boot-env
# writer + chmod, and the bare provisioner call) is EXTRACTED from the template and RUN under stubs.
ci_item() { # <file> <fixed-substring> -> the runcmd list item(s) containing it, without the "  - " marker
  grep -F -- "$2" "$1" | grep -E '^[[:space:]]+- ' | sed -E 's/^[[:space:]]+- //' || true
}
gate_battery() { # <cloud-init-file> -> the number of FAILED checks (0 == the gate behaves in all five cases)
  local f="$1" gate prov_line prov_cmd envw chm bad=0 n
  local sb="$PAR_SCR/gate"
  rm -rf "${sb:?}"; mkdir -p "$sb/bin" "$sb/etc-default"
  gate="$(ci_item "$f" 'workspaces_luks_not_mounted fatal')"
  [[ "$(printf '%s\n' "$gate" | grep -c .)" == 1 ]] || { echo 99; return; }
  # The provisioner is invoked BARE: a trailing `|| true` would hide its failure from any errexit regime.
  prov_line="$(grep -E '^[[:space:]]+- /usr/local/bin/workspaces-luks-provision\.sh([[:space:]]|$)' "$f" || true)"
  [[ "$prov_line" == '  - /usr/local/bin/workspaces-luks-provision.sh' ]] || bad=$((bad + 1))
  prov_cmd="$sb/bin/workspaces-luks-provision.sh"
  printf '#!/bin/sh\nexit "${GB_PROV_RC:-0}"\n' > "$prov_cmd"
  cat > "$sb/bin/mountpoint" <<'STUB'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = "-q" ] && [ "$2" = "/mnt/data" ] || { echo "REFUSED mountpoint $*" >> "$GB_LOG"; exit 64; }
[ "${GB_MP:-1}" = 0 ]
STUB
  cat > "$sb/bin/findmnt" <<'STUB'
#!/bin/sh
[ "$#" -eq 3 ] && [ "$1" = "-no" ] && [ "$2" = "SOURCE" ] && [ "$3" = "/mnt/data" ] || { echo "REFUSED findmnt $*" >> "$GB_LOG"; exit 64; }
printf '%s\n' "${GB_SRC:-}"
STUB
  cat > "$sb/bin/poweroff" <<'STUB'
#!/bin/sh
[ "$#" -eq 1 ] && [ "$1" = "-f" ] || { echo "REFUSED poweroff $*" >> "$GB_LOG"; exit 64; }
echo POWEROFF >> "$GB_LOG"
STUB
  cat > "$sb/bin/soleur-boot-emit" <<'STUB'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = "workspaces_luks_not_mounted" ] && [ "$2" = "fatal" ] || { echo "REFUSED soleur-boot-emit $*" >> "$GB_LOG"; exit 64; }
echo EMIT >> "$GB_LOG"
STUB
  chmod +x "$sb/bin/"*
  # case <name> <GB_MP 0=mountpoint> <GB_SRC> <GB_PROV_RC> <expect: pass|poweroff>
  gate_case() {
    local want="$5" log="$sb/log" got
    : > "$log"
    PATH="$sb/bin:$PATH" GB_LOG="$log" GB_MP="$2" GB_SRC="$3" GB_PROV_RC="$4" \
      sh -c "$(printf '%s' "$prov_line" | sed -E 's#^[[:space:]]+- ##; s#^/usr/local/bin/#'"$sb"'/bin/#')
$gate" >/dev/null 2>&1
    got="$(paste -sd' ' "$log")"
    if [[ "$want" == pass ]]; then [[ -z "$got" ]]; else [[ "$got" == "EMIT POWEROFF" ]]; fi
  }
  gate_case mapper-mounted 0 /dev/mapper/workspaces 0 pass || bad=$((bad + 1))
  gate_case plaintext-mounted 0 /dev/sdb 0 poweroff || bad=$((bad + 1))
  gate_case not-a-mountpoint-but-findmnt-says-mapper 1 /dev/mapper/workspaces 0 poweroff || bad=$((bad + 1))
  gate_case not-a-mountpoint 1 '' 0 poweroff || bad=$((bad + 1))
  gate_case provisioner-nonzero 1 '' 14 poweroff || bad=$((bad + 1))
  # The boot-env file is written 0600 BEFORE the provisioner runs (its _secure_file refuses 0644 with rc 10).
  envw="$(ci_item "$f" 'WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_%s')"
  chm="$(ci_item "$f" 'chmod 600 /etc/default/workspaces-luks-boot')"
  [[ -n "$envw" ]] || bad=$((bad + 1))
  ( umask 022
    sh -c "$(printf '%s\n%s\n' "$envw" "$chm" | sed -e "s#/etc/default/#$sb/etc-default/#g" -e "s#\\\${workspaces_volume_id}#vol123#g")" >/dev/null 2>&1 )
  n="$sb/etc-default/workspaces-luks-boot"
  [[ "$(stat -c %a "$n" 2>/dev/null)" == 600 ]] || bad=$((bad + 1))
  grep -qxF 'WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_vol123' "$n" 2>/dev/null || bad=$((bad + 1))
  grep -qxF 'WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks_web' "$n" 2>/dev/null || bad=$((bad + 1))
  echo "$bad"
}
g0="$(gate_battery "$CI")"
if [[ "$g0" == 0 ]]; then ok "20a: the gate, the boot-env writer and the bare provisioner call behave in all five executed cases"; else no "20a: the executed gate battery failed $g0 check(s) on the real cloud-init.yml"; fi
gate_mut() { # <name> <sed-expr> <expect: red|green>
  local name="$1" expr="$2" want="$3" m="$PAR_SCR/ci.mut" got
  sed -E "$expr" "$CI" > "$m"
  if cmp -s "$CI" "$m"; then no "20 mutation: $name — the mutation did not land"; return; fi
  got="$(gate_battery "$m")"
  if [[ "$want" == red && "$got" != 0 ]] || [[ "$want" == green && "$got" == 0 ]]; then ok "20 mutation: $name -> $want ($got failed check(s))"; else no "20 mutation: $name -> expected $want, got $got failed check(s)"; fi
}
GATE_LN='/workspaces_luks_not_mounted fatal/'
gate_mut "&& flipped to || (a plaintext mount now passes)" "$GATE_LN s/ && \\[ / || [ /" red
gate_mut "compare inverted (!=)" "$GATE_LN s# = /dev/mapper/workspaces \\]# != /dev/mapper/workspaces ]#" red
gate_mut "compare against the wrong device" "$GATE_LN s# = /dev/mapper/workspaces \\]# = /dev/sdb ]#" red
gate_mut "mountpoint half dropped" "$GATE_LN s#mountpoint -q /mnt/data && ##" red
gate_mut "poweroff loses -f" "$GATE_LN s#poweroff -f#poweroff#" red
gate_mut "the emit loses its stage" "$GATE_LN s#soleur-boot-emit workspaces_luks_not_mounted fatal; ##" red
gate_mut "the whole gate item removed" "$GATE_LN d" red
gate_mut "|| true on the provisioner call" 's#^([[:space:]]+- /usr/local/bin/workspaces-luks-provision\.sh)$#\1 || true#' red
gate_mut "chmod 600 of the boot env file removed" '/chmod 600 \/etc\/default\/workspaces-luks-boot/d' red
# #9377 / Guard 3 row 1: a revert of the boot-env printf to web-1's config name must flip the executed battery red.
gate_mut "the boot-env printf reverts to web-1's prd_workspaces_luks (Guard 3)" 's#(WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks)_web#\1#' red
gate_mut "HARMLESS: doubled spaces inside the gate item" "$GATE_LN s#mountpoint -q /mnt/data#mountpoint  -q  /mnt/data#" green

# ── 21. Cross-artifact literals that every unit test overrides (#6931): the provisioner's journald tag must be
# in the exact-match Vector Source 4 allowlist, and the stage-detail directory the provisioner writes must equal
# the one soleur-boot-emit reads (a drifted default ships every Sentry page with an empty detail).
VECTOR="$DIR/vector.toml"
PROV_TAG="$(sed -n 's/^[[:space:]]*logger -t \([a-z0-9-]*\) .*/\1/p' "$PROV" | sed -n '1p')"
vec_pin_bad() { # <vector.toml> <provisioner> -> 0 when the logger tag is in the allowlist exactly once
  local tag block n
  tag="$(sed -n 's/^[[:space:]]*logger -t \([a-z0-9-]*\) .*/\1/p' "$2" | sed -n '1p')"
  [[ -n "$tag" ]] || { echo 1; return; }
  block="$(awk '/^\[sources\.host_scripts_journald\]/{f=1} f&&/^include_matches\.SYSLOG_IDENTIFIER/{l=1} l{print} l&&/^\]/{exit}' "$1")"
  n="$(printf '%s\n' "$block" | grep -cE "^[[:space:]]*\"$tag\",[[:space:]]*\$" || true)"
  [[ "$n" == 1 ]] && echo 0 || echo 1
}
ddir_bad() { # <provisioner> <bootstrap> -> 0 when the provisioner's detail-dir default equals every emitter default
  local p e
  p="$(sed -n 's|^DETAIL_DIR="\${SOLEUR_STAGE_DETAIL_DIR:-\${ROOT}\(/[^}]*\)}"$|\1|p' "$1" | sed -n '1p')"
  e="$(sed -n 's|.*DDIR="\${SOLEUR_STAGE_DETAIL_DIR:-\(/[^}]*\)}".*|\1|p' "$2" | sort -u)"
  [[ -n "$p" && "$p" == "$e" ]] && echo 0 || echo 1
}
if [[ "$(vec_pin_bad "$VECTOR" "$PROV")" == 0 ]]; then ok "21a: the provisioner's logger tag is in vector.toml Source 4 exactly once"; else no "21a: the provisioner's logger -t tag ('${PROV_TAG:-?}') is not in the vector.toml host_scripts_journald allowlist exactly once (its SOLEUR_WORKSPACES_LUKS_PROVISION row never reaches Better Stack; vector.toml is an inngest-image carrier, so reuse an allowlisted tag rather than add one)"; fi
if [[ "$(ddir_bad "$PROV" "$BOOT")" == 0 ]]; then ok "21b: the provisioner and soleur-boot-emit share one stage-detail directory default"; else no "21b: the stage-detail directory default DRIFTED between the provisioner and the emitters"; fi
mut_vec() { # <name> <file-to-mutate: vector|prov> <sed-expr>
  local vt="$VECTOR" pv="$PROV" m="$PAR_SCR/vec.mut"
  if [[ "$2" == vector ]]; then sed -E "$3" "$VECTOR" > "$m"; vt="$m"; cmp -s "$VECTOR" "$m" && { no "21 mutation: $1 — did not land"; return; }
  else sed -E "$3" "$PROV" > "$m"; pv="$m"; cmp -s "$PROV" "$m" && { no "21 mutation: $1 — did not land"; return; }; fi
  if [[ "$(vec_pin_bad "$vt" "$pv")" == 1 ]]; then ok "21 mutation: $1 is caught"; else no "21 mutation: $1 SURVIVED"; fi
}
mut_vec "the tag dropped from the Vector allowlist" vector "/^  \"$PROV_TAG\",\$/d"
mut_vec "the tag listed twice" vector "s/^  \"$PROV_TAG\",\$/&\n  \"$PROV_TAG\",/"
mut_vec "the provisioner's logger tag renamed" prov "s/logger -t $PROV_TAG /logger -t ${PROV_TAG}-renamed /"
mut_vec "the tag moved into a comment" vector "s/^  \"$PROV_TAG\",\$/  # \"$PROV_TAG\",/"
mut_ddir() { # <name> <which: prov|boot> <sed-expr>
  local m="$PAR_SCR/ddir.mut" pv="$PROV" bt="$BOOT"
  if [[ "$2" == prov ]]; then sed -E "$3" "$PROV" > "$m"; pv="$m"; cmp -s "$PROV" "$m" && { no "21 mutation: $1 — did not land"; return; }
  else sed -E "$3" "$BOOT" > "$m"; bt="$m"; cmp -s "$BOOT" "$m" && { no "21 mutation: $1 — did not land"; return; }; fi
  if [[ "$(ddir_bad "$pv" "$bt")" == 1 ]]; then ok "21 mutation: $1 is caught"; else no "21 mutation: $1 SURVIVED"; fi
}
mut_ddir "the provisioner's detail dir default drifted" prov 's#(DETAIL_DIR=.*)/run/soleur-stage-detail\.d#\1/run/soleur-stage-detail2.d#'
mut_ddir "ONE emitter's detail dir default drifted" boot '0,/DDIR="\$\{SOLEUR_STAGE_DETAIL_DIR:-\/run\/soleur-stage-detail\.d\}"/s##DDIR="${SOLEUR_STAGE_DETAIL_DIR:-/run/soleur-stage-detail2.d}"#'

# ── 22. core-pattern-harden.sh (#13946 Gate B-3): both twins run it with a time limit, and the bootstrap reports it without stopping the boot ──
CPH="$DIR/core-pattern-harden.sh"
cph_twin_want() { # <resource name> <web-N>  -- the whole block without comments and `connection`, whose host and key web-host-provisioner-parity.test.sh checks
  sed -e "s/@NAME@/$1/" -e "s/@HOST@/$2/" <<'EOF'
resource "terraform_data" "@NAME@" {
  triggers_replace = {
    config_hash = sha256(join(",", [
      file("${path.module}/core-pattern-harden.sh"),
    ]))
    server_id = hcloud_server.web["@HOST@"].id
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
EOF
}
cph_twins_bad() { # <server.tf>  -- 0 only if each twin IS the wanted block. A list of bad attributes would stay open.
  local pair body
  # Without %RAND% a leftover copy of an earlier run's commands could run under the new hash (#8706).
  grep -qxF '    script_path = "/root/tf-core-pattern-harden-web2-%RAND%.sh"' "$1" || { echo 1; return; }
  for pair in core_pattern_harden:web-1 core_pattern_harden_web2:web-2; do
    body="$(awk -v n="${pair%%:*}" '$0 == "resource \"terraform_data\" \"" n "\" {" { f=1 }
      f && /^  connection \{$/ { skip=1 } f && !skip && !/^[[:space:]]*(#|$)/ { print } skip && /^  \}$/ { skip=0 } f && /^}$/ { exit }' "$1")"
    [[ "$body" == "$(cph_twin_want "${pair%%:*}" "${pair#*:}")" ]] || { echo 1; return; }
  done
  echo 0
}
if [[ "$(cph_twins_bad "$SRV")" == 0 ]]; then ok "22a: both running-host twins deliver core-pattern-harden.sh, run it bounded and unswallowed, and re-fire on its hash"; else no "22a: a core_pattern_harden twin differs from the wanted block"; fi
mut_twin() { # <twin> <name> <sed-expr>
  sed -E "/^resource \"terraform_data\" \"$1\" \{\$/,/^\}\$/ $3" "$SRV" > "$PAR_SCR/cph.tf"
  if [[ ! -s "$PAR_SCR/cph.tf" ]] || cmp -s "$SRV" "$PAR_SCR/cph.tf"; then no "22a mutation: $2 — did not land"
  elif [[ "$(cph_twins_bad "$PAR_SCR/cph.tf")" == 1 ]]; then ok "22a mutation: $2 is caught"; else no "22a mutation: $2 SURVIVED"; fi
}
mut_twin core_pattern_harden "'|| true' on twin 1" 's/^(      "timeout .*\.sh)",$/\1 || true",/'
mut_twin core_pattern_harden_web2 "'|| true' on twin 2" 's/^(      "timeout .*\.sh)",$/\1 || true",/'
mut_twin core_pattern_harden_web2 "'on_failure = continue'" 's/^  provisioner "remote-exec" \{$/&\n    on_failure = continue/'
mut_twin core_pattern_harden_web2 "'when = destroy'" 's/^  provisioner "remote-exec" \{$/&\n    when = destroy/'
mut_twin core_pattern_harden_web2 "'count = 0'" 's/^  triggers_replace = \{$/  count = 0\n&/'
mut_twin core_pattern_harden_web2 "another file delivered" 's#^(    source +=).*#\1 "${path.module}/disk-monitor.sh"#'
mut_twin core_pattern_harden_web2 "the file provisioner removed" '{/^  provisioner "file" \{$/,/^  \}$/d}'
mut_twin core_pattern_harden_web2 "an early exit 0" 's/^      "set -e",$/&\n      "[ -d \/run\/systemd\/system ] || exit 0",/'
mut_twin core_pattern_harden_web2 "the trigger ignored" 's/^  triggers_replace = \{$/  lifecycle { ignore_changes = [triggers_replace] }\n&/'
mut_twin core_pattern_harden_web2 "a fixed script_path" 's/-%RAND%//'
mut_twin core_pattern_harden_web2 "the trigger moved to input" 's/^  triggers_replace = \{$/  input = {/'

# The bootstrap block is EXECUTED, not matched. core_pattern belongs to the whole kernel, so the run is refused
# unless the script's override list is the one redirected here and systemctl is the stub.
CPH_ENV="$PAR_SCR/cph"
mkdir -p "$PAR_SCR/cph/bin" "$PAR_SCR/cph/sysctl.d"
cat > "$PAR_SCR/cph/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "show --property=LoadState --value apport.service") echo not-found ;;
  "mask apport.service") ;;
  *) exit 64 ;;
esac
EOF
cat > "$PAR_SCR/cph/bin/systemd-sysctl" <<'EOF'
#!/usr/bin/env bash
# Reports what the row asks for; that the drop-in decides the value is proven in ci-deploy-broker-probes.test.sh.
[[ "$*" == "--prefix=kernel.core_pattern" ]] || exit 64
printf '%s\n' "$STUB_LIVE" > "$CPH_PROC_CORE_PATTERN"
EOF
cat > "$PAR_SCR/cph/noisy.sh" <<'EOF'
#!/usr/bin/env bash
printf 'first line\ncore_pattern_harden status=fail "reason"=\\x{odd}\n'
exit 1
EOF
cat > "$PAR_SCR/cph/silent.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod 755 "$PAR_SCR/cph/bin/systemctl" "$PAR_SCR/cph/bin/systemd-sysctl"
cat > "$PAR_SCR/cph/prelude.sh" <<'EOF'
set -euo pipefail
HOST_ID=h-1
_sentry_emit() { printf '%s\n' "$1" >> "$REC"; }
EOF
cph_run() { # <bootstrap> <script> <live value>  -- prints "<events>|<message>|<level>|<stage>|<action>|<detail>|<host name>|<host id>|<next ran>"
  local block vars out
  vars="$(grep -oE 'CPH_[A-Z_]+' "$CPH" | sort -u | tr '\n' ' ')"
  [[ "$vars" == "CPH_DEAD_PATH CPH_DUMP_DIRS CPH_PROC_CORE_PATTERN CPH_SYSCTL_DIR CPH_SYSTEMD_SYSCTL " \
    && "$(PATH="$CPH_ENV/bin:/usr/bin:/bin" command -v systemctl)" == "$CPH_ENV/bin/systemctl" ]] || { echo refused-overrides; return; }
  # Bounded by the blank line that ends the block, so a mutant can never run the rest of the bootstrap.
  block="$(awk '/^# Stop the kernel handing crash dumps/ { f=1 } f && /^$/ { exit } f { print }' "$1")"
  [[ "$(grep -cF /usr/local/bin/core-pattern-harden.sh <<<"$block")" -eq 1 ]] || { echo refused-path; return; }
  [[ "$(grep -cF 'CPH_LINE=$(timeout -k 10 30 /usr/local/bin/core-pattern-harden.sh)' <<<"$block")" -eq 1 ]] || { echo unbounded; return; }
  { cat "$PAR_SCR/cph/prelude.sh"
    printf '%s\n' "${block//\/usr\/local\/bin\/core-pattern-harden.sh/bash $2}"
    printf 'echo NEXT\n'; } > "$PAR_SCR/cph/run.sh"
  : > "$PAR_SCR/cph/rec"
  printf '|/usr/share/apport/apport -p%%p\n' > "$PAR_SCR/cph/core_pattern"
  out="$(env -i PATH="$CPH_ENV/bin:/usr/bin:/bin" REC="$CPH_ENV/rec" SOLEUR_HOST_NAME=web-9 STUB_LIVE="$3" CPH_DEAD_PATH="$CPH_ENV/nonexistent" \
    CPH_SYSCTL_DIR="$CPH_ENV/sysctl.d" CPH_SYSTEMD_SYSCTL="$CPH_ENV/bin/systemd-sysctl" CPH_PROC_CORE_PATTERN="$CPH_ENV/core_pattern" \
    CPH_DUMP_DIRS="$CPH_ENV/none" bash "$CPH_ENV/run.sh" 2>/dev/null | tail -n 1)"
  printf '%s|%s|%s\n' "$(wc -l < "$CPH_ENV/rec")" "$(jq -r '[.message, .level, .tags.stage, .tags.action, .tags.detail, .tags.host_name, .tags.host_id] | join("|")' "$CPH_ENV/rec" 2>/dev/null)" "$out"
}
CPH_TAIL='crash_files=0 crash_kib=0|web-9|h-1|NEXT'
CPH_WANT_OK="1|core_pattern_harden ok|info|core_pattern_harden|ok|core_pattern_harden status=ok reason=none core_pattern_piped=false $CPH_TAIL"
CPH_WANT_FAIL="1|core_pattern_harden failed|warning|core_pattern_harden|failed|core_pattern_harden status=fail reason=readback_mismatch core_pattern_piped=true $CPH_TAIL"
cph_ok_arm() { [[ "$(cph_run "$1" "$CPH" /nonexistent/core)" == "$CPH_WANT_OK" ]]; }
cph_fail_arm() { [[ "$(cph_run "$1" "$CPH" '|/usr/share/apport/apport -p%p')" == "$CPH_WANT_FAIL" ]]; }
if cph_ok_arm "$BOOT"; then ok "22b: a hardened fresh host sends one info event with the script's line"; else no "22b: success event differs: $(cph_run "$BOOT" "$CPH" /nonexistent/core)"; fi
if cph_fail_arm "$BOOT"; then ok "22c: a failed run sends one warning event with the exact reason, no raw pattern, and the boot continues"; else no "22c: failure event differs: $(cph_run "$BOOT" "$CPH" '|/usr/share/apport/apport -p%p')"; fi
cph_got="$(cph_run "$BOOT" "$CPH_ENV/silent.sh" x)"
if [[ "$cph_got" == '1|core_pattern_harden failed|warning|core_pattern_harden|failed|no_output|web-9|h-1|NEXT' ]]; then ok "22d: a script that prints nothing still sends an event"; else no "22d: silent run differs: $cph_got"; fi
cph_got="$(cph_run "$BOOT" "$CPH_ENV/noisy.sh" x)"
if [[ "$cph_got" == '1|core_pattern_harden failed|warning|core_pattern_harden|failed|core_pattern_harden status=fail reason=xodd|web-9|h-1|NEXT' ]]; then ok "22e: quotes and backslashes cannot break the event JSON, and only the last line is sent"; else no "22e: noisy run differs: $cph_got"; fi
mut_cph() { # <name> <sed-expr>  -- killed when EITHER arm differs
  sed -E "$2" "$BOOT" > "$PAR_SCR/cph.boot"
  if [[ ! -s "$PAR_SCR/cph.boot" ]] || cmp -s "$BOOT" "$PAR_SCR/cph.boot"; then no "22 mutation: $1 — did not land"; return; fi
  if cph_ok_arm "$PAR_SCR/cph.boot" && cph_fail_arm "$PAR_SCR/cph.boot"; then no "22 mutation: $1 SURVIVED"; else ok "22 mutation: $1 is caught"; fi
}
mut_cph "the call no longer guarded by if" 's/^if ! (CPH_LINE=.*); then$/\1; if false; then/'
mut_cph "the arms inverted" 's/^if ! CPH_LINE=/if CPH_LINE=/'
mut_cph "the event dropped" '/^_sentry_emit .*core_pattern_harden/d'
mut_cph "the levels swapped" 's/CPH_LEVEL=warning/CPH_LEVEL=@/; s/CPH_LEVEL=info/CPH_LEVEL=warning/; s/CPH_LEVEL=@/CPH_LEVEL=info/'
mut_cph "the time limit dropped" 's/timeout -k 10 30 (\/usr\/local\/bin\/core-pattern-harden)/\1/'
mut_cph "one message for both arms" 's/CPH_RESULT=failed/CPH_RESULT=ok/'

# ── Anti-vacuity: an exact assertion count (deleting sections 14-22 leaves a lower one) ──
EXPECTED_ASSERTIONS=280  # 258 + 22 (#13946 §22: 22a and its eleven mutations, 22b-22e, six bootstrap mutations); 258 = 256 + 2 (13d file-before-exec pin: file-blocks-moved-below-exec mutation on each installer); 256 = 251 + 5 (#12007 fix round: 13d order pin and own-key server_id pin, five mutations: unguarded first run, reload after enable, start before reload, two cross-wired server_id); 225 + 26 for #12007 (measured: the three host-kernel-marker files join the PROBE sections 7/8/9, plus the 13d enable/.dockerignore/installer pins and eight mutations); before that 199 + 26 for the #10078 env-file conditioning pins: §12b = 5 units x 5 arms (extract / set-identity / unprefixed / no-reset-lines / SKIP-VS-FAIL comment) + 1 mutation control
if [[ "$((pass + fail))" -ne "$EXPECTED_ASSERTIONS" ]]; then no "floor: ran $((pass + fail)) assertions, expected exactly $EXPECTED_ASSERTIONS (a section was deleted or added without moving the floor)"; fi

echo "=== fresh-boot-parity: $pass passed, $fail failed ==="
[[ "$fail" -eq 0 ]]
