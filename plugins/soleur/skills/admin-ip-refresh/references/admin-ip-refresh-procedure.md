# admin-ip-refresh -- Procedure

Detailed procedure for the `admin-ip-refresh` skill. Kept out of SKILL.md to preserve the skill-description token budget.

## Inputs

- Flags: `--dry-run`, `--verify`, `--fast` (see SKILL.md for semantics).
- Environment: `doppler` and `curl` on PATH; `doppler` CLI must already be authenticated.

## Outputs

- On no-drift: exit 0, one line summary: `No drift. Current IP X.X.X.X/32 is in ADMIN_IPS (list length N).`
- On drift detected + `--dry-run`: exit 0, diff printed, no writes.
- On drift detected + operator ack: Doppler mutated, `terraform` invocation emitted, exit 0.
- On detection failure (all three IP services failed): exit 3.
- On Doppler read/write error: exit 4.
- On operator refusal: exit 5.

## Step 1 -- Detect egress IP (three-service fallback)

Query IP providers in order, accept the first response that passes validation. Strict timeouts prevent the skill from hanging on a degraded service.

```bash
detect_egress_ip() {
  local services=(
    "https://ifconfig.me/ip"
    "https://api.ipify.org"
    "https://icanhazip.com"
  )
  # Strict IPv4 octet: 0-9, 10-99, 100-199, 200-249, 250-255 (no leading zeros).
  local octet='(0|[1-9][0-9]{0,1}|1[0-9]{2}|2[0-4][0-9]|25[0-5])'
  local ipv4="^${octet}\.${octet}\.${octet}\.${octet}$"
  for svc in "${services[@]}"; do
    local ip
    # --max-filesize caps the body at 64 bytes to protect the regex from
    # a hostile/degraded provider returning multi-MB HTML.
    ip="$(curl -fsS --connect-timeout 5 --max-time 10 --max-filesize 64 "$svc" 2>/dev/null \
         | head -c 64 \
         | tr -d '[:space:]')" || continue
    if [[ "$ip" =~ $ipv4 ]]; then
      # Reject reserved / private / link-local ranges that should never be
      # the operator's public egress IP (indicates a broken provider or
      # misconfigured VPN returning a local address):
      IFS=. read -r a b c _ <<<"$ip"
      if (( a == 0 )) ; then continue; fi                  # 0.0.0.0/8
      if (( a == 10 )) ; then continue; fi                 # 10.0.0.0/8
      if (( a == 127 )) ; then continue; fi                # 127.0.0.0/8 loopback
      if (( a == 169 && b == 254 )) ; then continue; fi    # 169.254.0.0/16 link-local
      if (( a == 172 && b >= 16 && b <= 31 )) ; then continue; fi  # 172.16.0.0/12
      if (( a == 192 && b == 168 )) ; then continue; fi    # 192.168.0.0/16
      echo "$ip"
      return 0
    fi
  done
  return 1
}
```

Exit 3 (fail-closed) if all three services fail. Do not silently no-op -- a scheduled invocation with a silent no-op would hide a genuine outage.

## Step 2 -- Read current ADMIN_IPS

```bash
current_raw="$(doppler secrets get ADMIN_IPS -p soleur -c prd_terraform --plain 2>/dev/null)" || {
  echo "error: failed to read ADMIN_IPS from Doppler prd_terraform" >&2
  exit 4
}
```

Parse `current_raw` as a JSON list. If empty or missing, abort with: "ADMIN_IPS is not set in Doppler prd_terraform. Bootstrap it before running this skill."

## Step 3 -- Diff

- Compose `candidate="${egress}/32"`.
- If `candidate` is in the parsed list: print `No drift. Current IP ${candidate} is in ADMIN_IPS (list length N).` and exit 0.
- If `candidate` is NOT in the parsed list:
  - Print the pre-image list.
  - Print the post-image list (current list with `candidate` appended).
  - Continue to Step 4.

## Step 4 -- Warn on list-length invariants

- **Post-image length == 1 (P1 warning).** Print:
  > WARNING: `ADMIN_IPS` will have a single entry after this refresh. A single-entry list has no rotation margin -- the next ISP/NAT rotation will lock SSH out. Recommend adding a second known-good CIDR (home + mobile hotspot + travel) before shipping.
  >
  > Type `understood` to acknowledge and proceed, or Ctrl-C to abort.

  Require literal `understood` input before proceeding.

- **Post-image length > 10 (P2 warning).** Print:
  > NOTICE: `ADMIN_IPS` will have N entries. Stale entries should be pruned -- review and remove CIDRs you do not recognize in a follow-up pass.

  Do not require acknowledgment; continue.

## Step 5 -- Operator go-ahead prompt

Print the exact invocation the skill will run:

```bash
# Skill will run:
doppler secrets set ADMIN_IPS -p soleur -c prd_terraform --silent \
  < <temp-file>
```

Prompt the operator: `Proceed with Doppler write? Type "yes" to confirm.` Accept only literal `yes`. On anything else, print "Aborted. No changes made." and exit 5.

Per AGENTS.md `hr-menu-option-ack-not-prod-write-auth`: prod-scoped Doppler mutations do NOT take `--yes`/`--force`/`--auto-approve`. Operator ack is explicit and per-command.

If running under `--dry-run`, skip Steps 5-7 entirely and exit 0 after Step 4.

## Step 6 -- Write Doppler

Compose the new JSON list, write to a 0600 temp file, pipe via stdin, `shred -u` the temp file on exit. Never pass the list as a CLI argument -- it would leak into `ps auxf` and shell history.

```bash
umask 077
tmp="$(mktemp -p "$(mktemp -d -t soleur-run.$$.XXXXXXXX)" admin-ips.XXXXXX)"
trap 'shred -u "$tmp" 2>/dev/null || rm -f "$tmp"; rmdir "$(dirname "$tmp")" 2>/dev/null' EXIT

# Write the new list to the temp file:
printf '%s\n' "$new_list_json" > "$tmp"

# Mutate (--silent prevents value echo):
doppler secrets set ADMIN_IPS -p soleur -c prd_terraform --silent < "$tmp" \
  || { echo "error: Doppler write failed" >&2; exit 4; }
```

**Verify the write.** Re-read via `doppler secrets get ADMIN_IPS --plain` and compare byte-for-byte to `new_list_json`. Doppler's write-after-write consistency is strong for single-secret mutations, but the verify step is cheap insurance.

**Audit-trail URL.** Print:

```text
Doppler activity log: https://dashboard.doppler.com/workplace/projects/soleur/configs/prd_terraform/activity
```

## Step 7 -- Emit Terraform invocations

> **Note (`#9372`, `#14331`):** `apps/web-platform/infra` requires Tier-B `TF_STATE_AWS_*` backend credentials (`soleur-infra-privileged/prd`) and Tier-B provider tokens (`hcloud_token`, `cf_api_token_r2*`, `doppler_token_tf`). Never use `prd_terraform`'s Tier-A `AWS_*` pair; `bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply` exports the Tier-B state pair, nests all three loaders, and `cd`s to `apps/web-platform/infra` automatically.

Preferred CI path (requires `apply-web-platform-infra.yml` enabled and environment approval):

```bash
gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason="refresh ADMIN_IPS"
```

Default local output (from repository root; full-graph `plan` + `apply`):

```bash
# Preview the change:
bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply plan

# Apply (Terraform will prompt for confirmation -- do NOT pass --auto-approve):
bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply apply
```

Under `--fast`, also emit the narrow-target saved-plan form with a warning and cleanup (from repository root; `apps/web-platform/infra/tfplan` is gitignored and carries cleartext state/variables):

```text
# Fast-recovery form (skips dependency graph; use only for acute recovery):
bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply plan -target=hcloud_firewall.web -out=tfplan
# Inspect the plan to confirm its only change is the port-22 rule, then apply and remove the plan file:
bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply apply tfplan
rm -f apps/web-platform/infra/tfplan
```

Per HashiCorp guidance, `-target` is for rare/recovery cases, not habitual use.

## Step 8 -- Verify prompt

Ask: `Did you run terraform apply? [yes / no / skip]`.

- `yes`: exit 0. Suggest running `soleur:admin-ip-refresh --verify` in a follow-up session to confirm the firewall rule matches.
- `no`: print a reminder that Doppler and firewall are now out of sync; the scheduled drift check (tracked separately) will catch it within 24 hours.
- `skip`: exit 0 without reminder. Recorded as a session gap.

## Nested `doppler run` rationale

The `apps/web-platform/infra/` Terraform root hydrates `TF_VAR_*` variables from three nested `doppler run --preserve-env --name-transformer tf-var` layers (`soleur-r2-account-tokens/prd`, `soleur-infra-privileged/prd`, `soleur/prd_terraform`) and reads its R2 backend via Tier-B `TF_STATE_AWS_*` (`soleur-infra-privileged/prd`). `TF_VAR_admin_ips` is the renamed form of `ADMIN_IPS`. `bash "$(git rev-parse --show-toplevel)/scripts/lib/doppler-read.sh" tfapply` wraps all three loaders and the Tier-B state pair; running `terraform apply` directly (or under `prd_terraform` alone) fails on missing Tier-B credentials or backend 403. See AGENTS.md `cq-when-running-terraform-commands-locally`.

## Exit codes

- `0` -- success (no drift OR drift corrected + operator acked + invocation emitted).
- `3` -- all three IP-detection services failed.
- `4` -- Doppler read or write failed.
- `5` -- operator refused the mutation.

Non-zero exit codes are intentional so a future scheduled cron invocation (tracked as a deferred issue) does not silently no-op.

## CLI verification

Per AGENTS.md `cq-docs-cli-verification`:

- `curl -fsS --connect-timeout N --max-time N <url>` -- <!-- verified: 2026-04-19 source: curl --help all | grep -E "connect-timeout|max-time|fail|silent|show-error" -->
- `doppler secrets get <KEY> -p <proj> -c <config> --plain` -- <!-- verified: 2026-04-19 source: https://docs.doppler.com/docs/accessing-secrets -->
- `doppler secrets set <KEY> -p <proj> -c <config> --silent` (stdin form) -- <!-- verified: 2026-04-19 source: https://docs.doppler.com/docs/setting-secrets -->
- `doppler run --project <proj> --config <config> --name-transformer tf-var -- <cmd>` -- <!-- verified: 2026-04-19 source: AGENTS.md cq-when-running-terraform-commands-locally -->
- `doppler configure get token --plain` -- <!-- verified: 2026-04-19 source: doppler configure get --help -->
- `hcloud firewall describe <name>` -- <!-- verified: 2026-04-19 source: hcloud firewall describe --help -->
- `terraform plan [-target=<addr>]` -- <!-- verified: 2026-04-19 source: https://developer.hashicorp.com/terraform/cli/commands/plan -->
- `terraform apply [-target=<addr>]` -- <!-- verified: 2026-04-19 source: https://developer.hashicorp.com/terraform/cli/commands/apply -->
