#!/usr/bin/env bash
#
# Drift guard: the NINE GitHub Actions jobs that mutate web-1 — or that invalidate the
# credential the jobs mutating web-1 authenticate with — MUST share ONE job-level
# `web-1-swap` concurrency group so GitHub's scheduler serializes them across
# pipelines — at most one web-1 mutation in flight at a time (#6060 item (c) /
# FINDING 1 from #6051's review). A further member — the #6604 freeze workflow — carries
# the group at WORKFLOW scope (it is a dedicated dispatch, not a job in a shared
# workflow), asserted separately below.
#
# Two swap the web-1 container via `command: deploy web-platform …` → /hooks/deploy →
# ci-deploy.sh; #6604 attaches the encrypted volume; #6854 recuts it; #6730 births a web host
# and #6969 replaces one, both of which pull web-1 in via the firewall-attachment singleton;
# #7095 destroys the CF Access ci_ssh token the others' live SSH bridges authenticate with;
# #7542 replaces terraform_data.journald_persistent, whose provisioners run root commands on
# web-1 and restart vector + systemd-journald.
#
# reason: 5 job-level members -> 3 (the `warm_standby` and `web_2_recreate` members were
# DELETED with the web-2 dispatch sweep, #6575, 2026-07-20) -> 4 (#6854) -> 5 (#6730)
# -> 6 (#6969) -> 7 (#7095) -> 8 (#7542) -> 9 (#11294: key-rotate.yml job `redeploy`, in its own workflow file).
#
# The nine job-level members (eight in the three shared workflows, a ninth in key-rotate.yml; allow-list — an explicit named list so a DELIBERATE
# future member is a visible allow-list edit, while a silently-dropped copy OR an
# accidentally-enrolled job both fail loud):
#   1. web-platform-release.yml        job `deploy`                  (tagged-release deploy)
#   2. apply-deploy-pipeline-fix.yml   job `apply`                   (POSTs deploy at :607)
#   3. apply-web-platform-infra.yml    job `workspaces_luks_cutover` (#6604 attaches the LUKS volume to web-1)
#   4. apply-web-platform-infra.yml    job `workspaces_luks_recut`   (#6854 destroys + recreates that volume)
#   5. apply-web-platform-infra.yml    job `web_host_create`         (#6730 births a web host; the firewall-attachment singleton pulls web-1 into the plan)
#   6. apply-web-platform-infra.yml    job `web_host_replace`        (#6969 replaces a web host; same singleton, same reason)
#   7. apply-web-platform-infra.yml    job `ci_ssh_token_replace`    (#7095 destroys the credential the other members' SSH bridges use)
#   8. apply-web-platform-infra.yml    job `vector_redeliver`        (#7542 root remote-exec on web-1; restarts vector + systemd-journald)
#   9. key-rotate.yml                  job `redeploy`                (#11294: the same track.sh canary-then-prod fleet redeploy as member 1, in its own workflow file)
#  10. web-worktree-flush.yml          job `count`                   (#12870: read-only, but it holds web-1's deploy lock; in its own workflow file)
# Plus the WORKFLOW-level member: workspaces-luks-cutover.yml (#6604 freeze — stops/repoints web-1's /mnt/data).
#
# NOT a member (negative assertion): the routine `apply` job in
# apply-web-platform-infra.yml runs terraform but does NOT POST /hooks/deploy
# (does not swap web-1) — enrolling it would over-serialize every routine release
# behind every routine infra apply.
#
# Invariants asserted:
#   - each named member carries a job-level `concurrency.group: web-1-swap` with
#     `cancel-in-progress: false` (a killed in-progress swap would widen a 521 window);
#   - key-rotate.yml carries exactly ONE `group: web-1-swap` (its redeploy job), counted separately from the eight below;
#   - the TOTAL count of `group: web-1-swap` across the three workflows == 8
#     (allow-list length — NOT head -1, NOT >= 3: a dropped OR an unlisted member fails);
#   - the workflow-level `terraform-apply-web-platform-host` R2 serializer literal is
#     still present in BOTH apply-web-platform-infra.yml AND apply-deploy-pipeline-fix.yml
#     (job-level web-1-swap coexists with, does not replace, the R2 state serializer);
#   - no stale `deploy-web-platform` group name remains anywhere (the release deploy
#     job's old group was renamed to web-1-swap);
#   - the routine `apply` job in apply-web-platform-infra.yml is NOT a web-1-swap member.
#
# Run: bash apps/web-platform/infra/web-1-swap-concurrency-parity.test.sh
# Registered in .github/workflows/infra-validation.yml.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WF_DIR="${DIR}/../../../.github/workflows"
RELEASE_WF="${WF_DIR}/web-platform-release.yml"
APPLY_INFRA_WF="${WF_DIR}/apply-web-platform-infra.yml"
PIPELINE_FIX_WF="${WF_DIR}/apply-deploy-pipeline-fix.yml"
FREEZE_WF="${WF_DIR}/workspaces-luks-cutover.yml"
KEY_ROTATE_WF="${WF_DIR}/key-rotate.yml"
FLUSH_WF="${WF_DIR}/web-worktree-flush.yml"

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

for f in "$RELEASE_WF" "$APPLY_INFRA_WF" "$PIPELINE_FIX_WF" "$FREEZE_WF" "$KEY_ROTATE_WF" "$FLUSH_WF"; do
  [ -f "$f" ] || { echo "FAIL: workflow not found at $f" >&2; exit 1; }
done

# Extract a single top-level job's block: from its `^  <job>:` header (2-space
# indent) up to (but not including) the next 2-space-indented job header, a
# top-level key, or EOF. Job sub-keys are 4-space-indented and stay inside the
# block; sibling job headers and top-level keys close it.
job_block() {
  local file="$1" job="$2"
  awk -v job="$job" '
    $0 ~ "^  " job ":([[:space:]]|$)" { inblock = 1; print; next }
    inblock && /^  [A-Za-z_]/ { inblock = 0 }
    inblock && /^[A-Za-z]/    { inblock = 0 }
    inblock { print }
  ' "$file"
}

# Assert a named member job carries job-level web-1-swap + cancel-in-progress: false.
assert_member() {
  local file="$1" job="$2" label="$3" block
  block="$(job_block "$file" "$job")"
  if [ -z "$block" ]; then
    fail "$label: job '$job' not found in $(basename "$file")"
    return
  fi
  # #6178: use a here-string, NOT `printf "$block" | grep -q`. Under `set -o pipefail`
  # a matching `grep -q` closes the pipe early → printf gets SIGPIPE (141) → the pipeline
  # exits non-zero even on a MATCH → the `if` spuriously takes the else branch. The race
  # only bites LARGE blocks (printf still writing when grep exits), so it flaked on the
  # big pipeline-fix `apply` job in CI while passing locally. A here-string has no pipe.
  if grep -qE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' <<<"$block"; then
    pass
  else
    fail "$label: job '$job' missing job-level concurrency.group: web-1-swap"
  fi
  if grep -qE '^[[:space:]]+cancel-in-progress:[[:space:]]*false[[:space:]]*$' <<<"$block"; then
    pass
  else
    fail "$label: job '$job' missing cancel-in-progress: false"
  fi
}

# --- The eight named members (allow-list) ---
assert_member "$RELEASE_WF"      "deploy"                  "release-deploy"
assert_member "$PIPELINE_FIX_WF" "apply"                   "pipeline-fix-apply"
assert_member "$APPLY_INFRA_WF"  "workspaces_luks_cutover" "workspaces-luks-cutover"
# #6854: the gated workspaces-luks-recut job also mutates web-1's /mnt/data (destroys +
# recreates the LUKS volume), so it legitimately shares the web-1-swap group. It was added
# without enrolling here — the drift this member closes.
assert_member "$APPLY_INFRA_WF"  "workspaces_luks_recut"   "workspaces-luks-recut"
# #6730: the web-host BIRTH job targets `hcloud_firewall_attachment.web`, a SINGLETON over
# `[for h in hcloud_server.web : h.id]`. It must ride the birth (a host born without it is
# briefly reachable with no firewall — half of #6416), and targeting it pulls every web host
# into the plan, web-1 included. That is a genuine web-1 mutation surface, so the job
# legitimately shares this group rather than being exempted from it.
assert_member "$APPLY_INFRA_WF"  "web_host_create"         "web-host-create"
# #6969: the web-host REPLACE job shares the birth job's reason verbatim — it targets the
# same `hcloud_firewall_attachment.web` singleton, so its plan pulls web-1 in. It is if
# anything a stronger member than the birth: a replace DESTROYS a host, and a concurrent
# container swap on web-1 during that plan/apply window is exactly what this group exists
# to serialize. This guard caught the new member at /work rather than in review — the
# allow-list length assertion is what makes an unenrolled mutation surface fail loud.
assert_member "$APPLY_INFRA_WF"  "web_host_replace"        "web-host-replace"
# #10582 G1b PR-C retired `ci_ssh_token_replace` (ci_ssh rotates out-of-band via
# `cf-access-deploy-token-mint.sh --target ci-ssh --rotate-secret` with overlap window).
# #7542: the vector-redeliver job REPLACES terraform_data.journald_persistent, whose create-time
# provisioners run root commands on web-1 and restart both vector.service and systemd-journald. It
# is a member of the FIRST kind — a genuine web-1 mutation surface, like members 3-6 — not of the
# ci_ssh kind. A concurrent container swap (members 1-2) or a LUKS cutover/recut (3-4) during that
# remote-exec window is exactly what this group exists to serialize. It also holds an SSH bridge
# authenticated with the credential member 7 destroys, so it needs the mutex in both directions.
assert_member "$APPLY_INFRA_WF"  "vector_redeliver"        "vector-redeliver"

# #11294: the key-rotate workflow's `redeploy` job runs the same track.sh canary-then-prod fleet redeploy as member 1 (it swaps the
# web-1 container so the new secret value is picked up), so it holds the same job-level group. It lives in its OWN workflow file
# (key-rotate.yml), so it is a ninth member that is asserted here and counted separately below: the eight-count over the three shared
# workflows is unchanged. (The sibling inngest-key-rotate.yml redeploy job also holds the group and predates this guard; it is not
# enrolled here, which is a pre-existing gap, not something this PR widens.)
assert_member "$KEY_ROTATE_WF"   "redeploy"                "key-rotate-redeploy"
key_rotate_count=$(grep -cE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' "$KEY_ROTATE_WF")
if [ "$key_rotate_count" -eq 1 ]; then
  pass
else
  fail "key-rotate.yml: expected exactly 1 'group: web-1-swap' (the redeploy job), found $key_rotate_count"
fi

# #12870: the unflushed count does not swap web-1, but it holds the host's deploy lock for up to 40 minutes (80 at the hard limit), so a swap that overlapped it
# would be refused. Its own workflow file, like key-rotate.yml, so it is not part of the count below.
assert_member "$FLUSH_WF"        "count"                   "worktree-flush-count"

# Its `clear` job refuses while another member workflow has an unfinished run, because a second waiting run cancels the first. The list it
# reads must be the group: every workflow file with the group line, minus itself.
group_files=$(grep -lE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' "$WF_DIR"/*.yml | sed 's,.*/,,' | grep -vx "$(basename "$FLUSH_WF")" | sort)
clear_files=$(grep -oE 'for wf in [^;]+' "$FLUSH_WF" | tr ' ' '\n' | grep '\.yml$' | sort)
if [ -n "$group_files" ] && [ "$group_files" = "$clear_files" ]; then
  pass
else
  fail "web-worktree-flush.yml: the clear job reads [$(tr '\n' ' ' <<<"$clear_files")] but the group is [$(tr '\n' ' ' <<<"$group_files")]"
fi

# --- The #6604 freeze workflow (workspaces-luks-cutover.yml) carries web-1-swap at
# WORKFLOW scope (it is a dedicated dispatch, not a job in a shared workflow), so it
# is asserted directly, not via job_block. It stops/repoints web-1's /mnt/data and MUST
# serialize against the container-swap jobs. ---
if grep -qE '^[[:space:]]*group:[[:space:]]*web-1-swap[[:space:]]*$' "$FREEZE_WF"; then
  pass
else
  fail "workspaces-luks-cutover.yml (freeze): workflow-level 'group: web-1-swap' missing"
fi
if grep -qE '^[[:space:]]*cancel-in-progress:[[:space:]]*false[[:space:]]*$' "$FREEZE_WF"; then
  pass
else
  fail "workspaces-luks-cutover.yml (freeze): 'cancel-in-progress: false' missing"
fi

# --- Total count of job-level `group: web-1-swap` across the three shared workflows
# == 8. History: 5 -> 3 (warm_standby + web_2_recreate DELETED with the web-2 dispatch
# sweep #6575, 2026-07-20) -> 4 (the #6854 workspaces-luks-recut job added a legitimate
# member) -> 5 (#6730's web_host_create) -> 6 (#6969's web_host_replace) -> 7 (#7095's
# ci_ssh_token_replace) -> 8 (#7542's vector_redeliver; apply-web-platform-infra.yml now
# carries SIX of the eight: workspaces_luks_cutover + workspaces_luks_recut +
# web_host_create + web_host_replace + ci_ssh_token_replace + vector_redeliver). The eight
# members are the release deploy, the pipeline-fix apply, the #6604 volume-attach, the #6854
# volume-recut, the #6730 host-birth, the #6969 host-replace, the #7095 credential re-mint
# and the #7542 vector redelivery. A silently-dropped member drops below 8; an
# accidentally-enrolled or duplicated job pushes above 8. The freeze workflow's
# workflow-level group is asserted above and NOT part of this count.
#
# KEEP THIS NUMBER EQUAL TO THE assert_member COUNT ABOVE FOR THE THREE SHARED WORKFLOWS (8 of the 9 assert_member calls; the ninth,
# key-rotate.yml's redeploy job, is a different file and has its own exactly-one check above). The count and the allow-list are
# two encodings of one fact, and #6730 tripped exactly that: the job enrolled itself in the
# group without adding either, so the count went 4 -> 5 and this suite reddened on a change
# that was otherwise correct. The failure is the guard working; the fix is enrolling, never
# widening the number alone. #6969 tripped it again in the same way, and was fixed the same
# way — both halves edited together, so the count still means what it says. ---
web1_count=$(grep -rhE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' \
  "$RELEASE_WF" "$APPLY_INFRA_WF" "$PIPELINE_FIX_WF" | grep -c .)
if [ "$web1_count" -eq 7 ]; then
  pass
else
  fail "expected exactly 7 'group: web-1-swap' occurrences (allow-list length; ci_ssh_token_replace retired #10582), found $web1_count"
fi

# --- Workflow-level R2 serializer preserved in BOTH apply workflows (coexists
# with the new job-level group; must NOT be replaced by it). ---
for f in "$APPLY_INFRA_WF" "$PIPELINE_FIX_WF"; do
  if grep -qE '^[[:space:]]*group:[[:space:]]*terraform-apply-web-platform-host[[:space:]]*$' "$f"; then
    pass
  else
    fail "$(basename "$f"): workflow-level 'group: terraform-apply-web-platform-host' R2 serializer missing"
  fi
done

# --- No stale `deploy-web-platform` group NAME remains anywhere (the release
# deploy job's old group was renamed to web-1-swap). Anchor to the `group:` key
# shape so this asserts on a resurrected group DECLARATION only — a future
# comment documenting the rename (e.g. "was deploy-web-platform") must not
# false-FAIL this guard. ---
if grep -rqE '^[[:space:]]*group:[[:space:]]*deploy-web-platform[[:space:]]*$' \
  "$RELEASE_WF" "$APPLY_INFRA_WF" "$PIPELINE_FIX_WF"; then
  fail "stale 'deploy-web-platform' concurrency group remains (should be renamed to web-1-swap)"
else
  pass
fi

# --- Negative: the routine `apply` job in apply-web-platform-infra.yml must NOT
# be a web-1-swap member (it does not POST /hooks/deploy / swap web-1). Guard
# the block-non-empty precondition first, else a renamed/removed job or an awk
# extractor regression would vacuously PASS this negative check (grep -q on
# empty input → non-zero → else-pass). ---
routine_apply_block="$(job_block "$APPLY_INFRA_WF" "apply")"
if [ -z "$routine_apply_block" ]; then
  fail "routine 'apply' job not found in apply-web-platform-infra.yml — negative assertion cannot run (extractor regressed or job renamed)"
elif grep -qE '^[[:space:]]+group:[[:space:]]*web-1-swap[[:space:]]*$' <<<"$routine_apply_block"; then
  fail "routine 'apply' job in apply-web-platform-infra.yml is enrolled in web-1-swap (over-serialization trap)"
else
  pass
fi

total=$((passes + fails))
echo "web-1-swap-concurrency-parity: ${passes} passed, ${fails} failed (${total} assertions)"
[ "$fails" -eq 0 ]
