# Evidence for item 3: does one apply carry both the version bump and the Doppler secret?

Point-in-time record, 2026-12-26. Every credential and secret below is fake. The run is reproducible with the files
quoted here.

- **Binaries.** cloudflare 5.30.0 (h1 `NxMn7OFjTtzHfywm9ApG7ihXGUWTvHyYUlE7TfSDHbs=`) and doppler 1.24.0 (h1
  `rXK5i5bpIdai0tjZY8nKCbUSiKtHEm3cEy0S4nVgn1U=`), both equal to hashes in
  `apps/factory-orchestrator/infra/.terraform.lock.hcl`. Terraform 1.10.5 (the CI pin; zip SHA-256
  `0566a24f5332098b15716ebc394be503f4094acba5ba529bf5eb0698ed5e2a90`, checked against `SHA256SUMS`) and 1.17.3 (local).
- **Isolation.** `unshare -rn` gives a network namespace that holds only `lo`; `env -i` gives an empty environment. A
  `curl` to `api.cloudflare.com` from inside fails to connect. Both providers point at `http://127.0.0.1:18080`.
- **Command**, once per Terraform binary, with `$P` the scratch directory and `mirror/` a provider directory for
  `init -plugin-dir`:

```bash
systemd-run --user --scope -q -p CPUQuota=200% -p MemoryMax=4G \
  env -i PATH=/usr/bin:/bin unshare -rn bash "$P/exp/run.sh" "$P/bin1105/terraform" 1105
```

- **Difference between the two versions:** the version line, and the order of two parallel Doppler `POST` lines.
- **Limit.** The mock answers for the API. What the real API returns to the `PUT` is not proven here. The mock left
  `/workers/services/w` unhandled, so in J and J2 the Worker script shows `create`; only the unknown binding and the
  same-apply write are evidence there, not the verb.

## Transcript, Terraform 1.10.5

```text
lo               UNKNOWN        127.0.0.1/8 ::1/128 
Terraform v1.10.5
init rc=0

== A. client_secret_version = 1 without previous_client_secret_expires_at

Error: Invalid Attribute Combination

  with cloudflare_zero_trust_access_service_token.factory_runner,
  on token.tf line 6, in resource "cloudflare_zero_trust_access_service_token" "factory_runner":
   6:   client_secret_version = 1

Attribute "previous_client_secret_expires_at" must be specified when
"client_secret_version" is specified

== A2. previous_client_secret_expires_at without a version

Error: Invalid Attribute Combination

  with cloudflare_zero_trust_access_service_token.factory_runner,
  on token.tf line 6, in resource "cloudflare_zero_trust_access_service_token" "factory_runner":
   6:   previous_client_secret_expires_at = "2026-12-28T00:00:00Z"

Attribute "client_secret_version" must be specified when
"previous_client_secret_expires_at" is specified

== B. neither attribute: create (as A1)
Success! The configuration is valid.

plan rc=0
  create cloudflare_zero_trust_access_policy.factory_runner after_unknown={"created_at":true,"id":true,"include":[{"service_token":{"token_id":true}}],"reusable":true,"updated_at":true}
  create cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_id":true,"client_secret":true,"enabled":true,"expires_at":true,"id":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  create doppler_secret.runner_worker_access_client_id after_unknown={"computed":true,"id":true,"value":true}
  create doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"id":true,"value":true}
apply rc=0
Apply complete! Resources: 4 added, 0 changed, 0 destroyed.
POST service_token body_keys {"client_secret_version": 1, "duration": "8760h", "name": "soleur-factory-runner-staging"}
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_ID fakeid.access
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_SECRET FAKE-SECRET-1
POST policy
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=1 prev=null secret=FAKE-SECRET-1 expires_at=2027-12-26T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-1 expires_at=null

== B2. re-plan: is default version 1 -> state stable
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== C. bump: version = 2 + expiry
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 0 added, 2 changed, 0 destroyed.
PUT service_token body_keys {"client_secret_version": 2, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
ROTATED to 2 previous_expires 2027-11-01T00:00:00Z
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_SECRET FAKE-SECRET-2
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=2 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2027-12-26T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null

== C2. re-plan after the rotation (does it need a second apply?)
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== C3. expires_at moved outside Terraform (POST /refresh)
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== D. only the expiry moves
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}
apply rc=0
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
PUT service_token body_keys {"client_secret_version": 2, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-10-01T00:00:00Z"}
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=2 prev=2027-10-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null

== E. rotation where the API answers without client_secret
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
PUT service_token body_keys {"client_secret_version": 3, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
ROTATED to 3 previous_expires 2027-11-01T00:00:00Z
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=3 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== F. rotated at the API, response lost; then re-plan and apply
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=1
Error: failed to make http request
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=3 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null
- retry
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
PUT service_token body_keys {"client_secret_version": 4, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
ROTATED to 4 previous_expires 2027-11-01T00:00:00Z
PUT service_token body_keys {"client_secret_version": 4, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=4 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null

== G. token rotated, Doppler write fails; then re-plan
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=1
Error: Doppler Error: mock refusal
PUT service_token body_keys {"client_secret_version": 5, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
ROTATED to 5 previous_expires 2027-11-01T00:00:00Z
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_SECRET FAKE-SECRET-5
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=5 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-5 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-5 expires_at=null
- re-plan
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true}

== G2. recovery by another bump
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 0 added, 2 changed, 0 destroyed.
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=6 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-6 expires_at=2028-06-01T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-6 expires_at=null
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== H. attributes removed again after a rotation
plan rc=0
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}

== I. create with version 1 + expiry
plan rc=0
  update cloudflare_zero_trust_access_policy.factory_runner after_unknown={"created_at":true,"include":[{"service_token":{"token_id":true}}],"reusable":true,"updated_at":true}
  create cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_id":true,"client_secret":true,"enabled":true,"expires_at":true,"id":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  update doppler_secret.runner_worker_access_client_id after_unknown={"computed":true,"value":true}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 1 added, 1 changed, 0 destroyed.
POST service_token body_keys {"client_secret_version": 1, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_SECRET FAKE-SECRET-1
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=1 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-1 expires_at=2027-12-26T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-1 expires_at=null

== J. Apply B shape: the Worker binds the client secret
plan rc=0
  create cloudflare_workers_script.factory_orchestrator after_unknown={"annotations":true,"bindings":[{},{}],"body_part":true,"compatibility_flags":true,"created_on":true,"etag":true,"handlers":true,"has_assets":true,"has_modules":true,"id":true,"last_deployed_from":true,"migration_tag":true,"modified_on":true,"named_handlers":true,"placement":true,"placement_mode":true,"placement_status":true,"startup_time_ms":true,
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}
apply rc=0
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.
PUT worker script bindings [{"name": "FACTORY_RUNNER_ACCESS_CLIENT_ID", "text": "fakeid.access", "type": "secret_text"}, {"name": "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", "text": "FAKE-SECRET-1", "type": "secret_text"}]
- re-plan
plan rc=0
  create cloudflare_workers_script.factory_orchestrator after_unknown={"annotations":true,"bindings":[{},{}],"body_part":true,"compatibility_flags":true,"created_on":true,"etag":true,"handlers":true,"has_assets":true,"has_modules":true,"id":true,"last_deployed_from":true,"migration_tag":true,"modified_on":true,"named_handlers":true,"placement":true,"placement_mode":true,"placement_status":true,"startup_time_ms":true,
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}

== J2. bump with the Worker bound
plan rc=0
  create cloudflare_workers_script.factory_orchestrator after_unknown={"annotations":true,"bindings":[{},{"text":true}],"body_part":true,"compatibility_flags":true,"created_on":true,"etag":true,"handlers":true,"has_assets":true,"has_modules":true,"id":true,"last_deployed_from":true,"migration_tag":true,"modified_on":true,"named_handlers":true,"placement":true,"placement_mode":true,"placement_status":true,"startup_tim
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  update cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={"client_secret":true,"enabled":true,"expires_at":true,"leak_report_url":true,"leak_reported_at":true,"leak_reporter":true}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  update doppler_secret.runner_worker_access_client_secret after_unknown={"computed":true,"value":true}
apply rc=0
Apply complete! Resources: 1 added, 2 changed, 0 destroyed.
UNHANDLED GET /accounts/00000000000000000000000000000000/workers/services/w
PUT service_token body_keys {"client_secret_version": 2, "duration": "8760h", "name": "soleur-factory-runner-staging", "previous_client_secret_expires_at": "2027-11-01T00:00:00Z"}
ROTATED to 2 previous_expires 2027-11-01T00:00:00Z
DOPPLER POST FACTORY_RUNNER_ACCESS_CLIENT_SECRET FAKE-SECRET-2
PUT worker script bindings [{"name": "FACTORY_RUNNER_ACCESS_CLIENT_ID", "text": "fakeid.access", "type": "secret_text"}, {"name": "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", "text": "FAKE-SECRET-2", "type": "secret_text"}]
  state cloudflare_zero_trust_access_service_token.factory_runner[0] ver=2 prev=2027-11-01T00:00:00Z secret=FAKE-SECRET-2 expires_at=2027-12-26T00:00:00Z
  state doppler_secret.runner_worker_access_client_secret ver=null prev=null secret=FAKE-SECRET-2 expires_at=null
- re-plan
plan rc=0
  create cloudflare_workers_script.factory_orchestrator after_unknown={"annotations":true,"bindings":[{},{}],"body_part":true,"compatibility_flags":true,"created_on":true,"etag":true,"handlers":true,"has_assets":true,"has_modules":true,"id":true,"last_deployed_from":true,"migration_tag":true,"modified_on":true,"named_handlers":true,"placement":true,"placement_mode":true,"placement_status":true,"startup_time_ms":true,
  no-op cloudflare_zero_trust_access_policy.factory_runner after_unknown={}
  no-op cloudflare_zero_trust_access_service_token.factory_runner[0] after_unknown={}
  no-op doppler_secret.runner_worker_access_client_id after_unknown={}
  no-op doppler_secret.runner_worker_access_client_secret after_unknown={}
```

## run.sh

```bash
#!/bin/bash
# run.sh <terraform binary> <label>: runs inside `unshare -rn` with env -i. Only loopback exists.
set -u
TF=$1 L=$2 E=$(dirname "$(readlink -f "$0")"); W=$E/work-$L; rm -rf "$W"; mkdir -p "$W"; cp "$E/root/main.tf" "$W/"
export HOME=$W CHECKPOINT_DISABLE=1; ip link set lo up; ip -br a; $TF version | head -1
: >"$W/mode"; : >"$W/http.log"
export HOME=$W; python3 -I "$E/mock.py" 18080 "$W/mode" "$W/http.log" & MP=$!; trap 'kill $MP' EXIT; sleep 1
export HOME=$W CHECKPOINT_DISABLE=1 TF_IN_AUTOMATION=1; cd "$W"
tf(){ "$TF" "$@" 2>&1; }
plan(){ rm -f p.tfplan; tf plan -input=false -no-color -out=p.tfplan >plan.log; local rc=$?; echo "plan rc=$rc"; [ $rc -eq 0 ] || { grep -A12 '^Error\|│' plan.log | head -20; return 1; }
  "$TF" show -json p.tfplan >p.json; jq -r '.resource_changes[]|"  \(.change.actions|join(",")) \(.address) after_unknown=\(.change.after_unknown|tojson)"' p.json; }
apply(){ tf apply -input=false -no-color p.tfplan >apply.log; echo "apply rc=$?"; grep -E '^(Apply|Error)|│ Error' apply.log; }
st(){ "$TF" show -json | jq -r '.values.root_module.resources[]|select(.address|test("client_secret|service_token"))|"  state \(.address) ver=\(.values.client_secret_version) prev=\(.values.previous_client_secret_expires_at) secret=\(.values.client_secret // .values.value) expires_at=\(.values.expires_at)"'; }
sec(){ echo; echo "== $*"; : >http.log; }
. "$E/tok.sh" "$W" "  client_secret_version = 1"
tf init -input=false -no-color -plugin-dir="$E/../mirror" >init.log; irc=$?; echo "init rc=$irc"; [ $irc = 0 ] || { cat init.log; exit 1; }
sec "A. client_secret_version = 1 without previous_client_secret_expires_at"; tf validate -no-color | head -20
sec "A2. previous_client_secret_expires_at without a version"; . "$E/tok.sh" "$W" '  previous_client_secret_expires_at = "2026-12-28T00:00:00Z"'; tf validate -no-color | head -12
sec "B. neither attribute: create (as A1)"; . "$E/tok.sh" "$W" ""; tf validate -no-color; plan; apply; cat http.log; st
sec "B2. re-plan: is default version 1 -> state stable"; plan
sec "C. bump: version = 2 + expiry"; . "$E/tok.sh" "$W" $'  client_secret_version             = 2\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; cat http.log; st
sec "C2. re-plan after the rotation (does it need a second apply?)"; plan
sec "C3. expires_at moved outside Terraform (POST /refresh)"; echo refreshed_expiry >mode; plan; : >mode
sec "D. only the expiry moves"; . "$E/tok.sh" "$W" $'  client_secret_version             = 2\n  previous_client_secret_expires_at = "2027-10-01T00:00:00Z"'; plan; apply; cat http.log; st
sec "E. rotation where the API answers without client_secret"; echo drop_secret >mode;  . "$E/tok.sh" "$W" $'  client_secret_version             = 3\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; cat http.log; st; plan
sec "F. rotated at the API, response lost; then re-plan and apply"; echo lost_response >mode; . "$E/tok.sh" "$W" $'  client_secret_version             = 4\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; st; : >mode; echo "- retry"; plan; apply; cat http.log; st
sec "G. token rotated, Doppler write fails; then re-plan"; echo fail_doppler >mode; . "$E/tok.sh" "$W" $'  client_secret_version             = 5\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; cat http.log; st; : >mode; echo "- re-plan"; plan
sec "G2. recovery by another bump"; . "$E/tok.sh" "$W" $'  client_secret_version             = 6\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; st; plan
sec "H. attributes removed again after a rotation"; . "$E/tok.sh" "$W" ""; plan
sec "I. create with version 1 + expiry"; tf state rm -no-color cloudflare_zero_trust_access_service_token.factory_runner >/dev/null;  . "$E/tok.sh" "$W" $'  client_secret_version             = 1\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; cat http.log; st

sec "J. Apply B shape: the Worker binds the client secret"; cat >worker.tf <<'W'
resource "cloudflare_workers_script" "factory_orchestrator" {
  account_id         = "00000000000000000000000000000000"
  script_name        = "w"
  main_module        = "index.js"
  content_file       = "${path.module}/index.js"
  content_sha256     = filesha256("${path.module}/index.js")
  content_type       = "application/javascript+module"
  compatibility_date = "2026-11-01"
  bindings = [
    { type = "secret_text", name = "FACTORY_RUNNER_ACCESS_CLIENT_ID", text = cloudflare_zero_trust_access_service_token.factory_runner[0].client_id },
    { type = "secret_text", name = "FACTORY_RUNNER_ACCESS_CLIENT_SECRET", text = cloudflare_zero_trust_access_service_token.factory_runner[0].client_secret },
  ]
}
W
echo 'export default {}' >index.js; plan; apply; cat http.log; echo "- re-plan"; plan
sec "J2. bump with the Worker bound"; . "$E/tok.sh" "$W" $'  client_secret_version             = 2\n  previous_client_secret_expires_at = "2027-11-01T00:00:00Z"'; plan; apply; cat http.log; st; echo "- re-plan"; plan
```

## tok.sh

```bash
# tok.sh <file> <extra attribute lines>
printf 'resource "cloudflare_zero_trust_access_service_token" "factory_runner" {\n  count      = 1\n  account_id = "00000000000000000000000000000000"\n  name       = "soleur-factory-runner-staging"\n  duration   = "8760h"\n%s\n  lifecycle {\n    create_before_destroy = true\n  }\n}\n' "$2" > "$1/token.tf"
```

## root/main.tf

```hcl
terraform {
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "5.30.0" }
    doppler    = { source = "DopplerHQ/doppler", version = "1.24.0" }
  }
}
provider "cloudflare" {
  api_token = "0000000000000000000000000000000000000000"
  base_url  = "http://127.0.0.1:18080"
  retries   = 0
}
provider "doppler" {
  host          = "http://127.0.0.1:18080"
  doppler_token = "dp.pt.fake"
}
resource "cloudflare_zero_trust_access_policy" "factory_runner" {
  account_id = "00000000000000000000000000000000"
  name       = "p"
  decision   = "non_identity"
  include    = [{ service_token = { token_id = cloudflare_zero_trust_access_service_token.factory_runner[0].id } }]
}
resource "doppler_secret" "runner_worker_access_client_id" {
  project = "soleur"
  config  = "fake"
  name    = "FACTORY_RUNNER_ACCESS_CLIENT_ID"
  value   = cloudflare_zero_trust_access_service_token.factory_runner[0].client_id
}
resource "doppler_secret" "runner_worker_access_client_secret" {
  project = "soleur"
  config  = "fake"
  name    = "FACTORY_RUNNER_ACCESS_CLIENT_SECRET"
  value   = cloudflare_zero_trust_access_service_token.factory_runner[0].client_secret
}
```

## mock.py

```python
# Loopback stand-in for the Cloudflare and Doppler APIs. Fake values only.
import json,sys,re,os
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import urlparse,parse_qs
MODE_FILE=sys.argv[2]; LOG=sys.argv[3]
S={"token":None,"secret_n":0,"policy":None,"doppler":{},"script":None,"script_meta":None}
def mode():
    try: return open(MODE_FILE).read().split()
    except OSError: return []
def log(*a):
    with open(LOG,"a") as f: f.write(" ".join(str(x) for x in a)+"\n")
class H(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def send(self,code,obj):
        b=json.dumps(obj).encode(); self.send_response(code); self.send_header("content-type","application/json"); self.send_header("content-length",str(len(b))); self.end_headers(); self.wfile.write(b)
    def cf(self,r,code=200): self.send(code,{"success":code<400,"errors":[] if code<400 else [{"code":1,"message":"mock"}],"messages":[],"result":r})
    def body(self): return self.rfile.read(int(self.headers.get("content-length") or 0))
    def handle_all(self):
        u=urlparse(self.path); p=u.path; q=parse_qs(u.query); m=self.command; raw=self.body(); md=mode()
        if "/access/service_tokens" in p:
            if m=="GET":
                if S["token"] and "refreshed_expiry" in md: S["token"]["expires_at"]="2028-06-01T00:00:00Z"
                return self.cf(S["token"]) if S["token"] else self.cf(None,404)
            d=json.loads(raw or b"{}"); log(m,"service_token body_keys",json.dumps(d,sort_keys=True))
            if m=="DELETE": S["token"]=None; return self.cf({"id":"x"})
            if m=="POST":
                S["secret_n"]=1; S["ver"]=d.get("client_secret_version",1)
                S["token"]={"id":"11111111-1111-4111-8111-111111111111","client_id":"fakeid.access","name":d["name"],"duration":d.get("duration","8760h"),"expires_at":"2027-12-26T00:00:00Z","enabled":True}
                return self.cf(dict(S["token"],client_secret="FAKE-SECRET-1"))
            if "fail_token_put" in md: return self.cf(None,400)
            S["token"].update({k:d[k] for k in ("name","duration") if k in d})
            v=d.get("client_secret_version",S["ver"])
            out=dict(S["token"])
            if v!=S["ver"]:
                S["ver"]=v; S["secret_n"]+=1
                if "drop_secret" not in md: out["client_secret"]="FAKE-SECRET-%d"%S["secret_n"]
                log("ROTATED to", S["secret_n"], "previous_expires", d.get("previous_client_secret_expires_at"))
                if "lost_response" in md: return self.cf(None,400)
            return self.cf(out)
        if "/access/policies" in p:
            if m=="GET": return self.cf(S["policy"]) if S["policy"] else self.cf(None,404)
            log(m,"policy")
            if m=="DELETE": return self.cf({"id":"x"})
            d=json.loads(raw); S["policy"]=dict(d,id="22222222-2222-4222-8222-222222222222",reusable=True); return self.cf(S["policy"])
        if p=="/v3/configs/config/secrets" and m=="POST":
            d=json.loads(raw)
            for c in d["change_requests"]:
                log("DOPPLER POST",c["name"],c.get("value"))
                if "fail_doppler" in md and c["name"].endswith("SECRET"): return self.send(400,{"messages":["mock refusal"],"success":False})
                S["doppler"][c["name"]]=c
            return self.send(200,{"success":True,"secrets":{}})
        if p=="/v3/configs/config/secret" and m=="GET":
            c=S["doppler"].get(q["name"][0]); v=c and c["value"]
            t={"type":"string"}
            return self.send(200,{"name":q["name"][0],"value":{"raw":v,"computed":v,"note":None,"rawVisibility":"masked","computedVisibility":"masked","rawValueType":t,"computedValueType":t} if c else {}})
        if "/workers/scripts/" in p:
            if m=="PUT":
                i=raw.find(b'name="metadata"'); j=raw.find(b"{",i); meta=json.JSONDecoder().raw_decode(raw[j:].decode("utf-8","replace"))[0]
                S["script_meta"]=meta
                log("PUT worker script bindings",json.dumps(meta.get("bindings"),sort_keys=True))
                return self.cf({"id":"w","etag":"e","has_assets":False,"has_modules":True,"created_on":"2026-12-26T00:00:00Z","modified_on":"2026-12-26T00:00:00Z","startup_time_ms":1})
            if p.endswith("/settings"):
                b=[{k:v for k,v in x.items() if not (x["type"]=="secret_text" and k=="text")} for x in S["script_meta"]["bindings"]]
                return self.cf({"bindings":b,"compatibility_date":"2026-11-01","compatibility_flags":[]})
            if p.endswith("/content/v2") or m=="GET":
                b=b'--B\r\nContent-Disposition: form-data; name="index.js"; filename="index.js"\r\nContent-Type: application/javascript+module\r\n\r\nexport default {}\n\r\n--B--\r\n'
                self.send_response(200); self.send_header("content-type","multipart/form-data; boundary=B"); self.send_header("content-length",str(len(b))); self.end_headers(); self.wfile.write(b); return
        log("UNHANDLED",m,self.path); return self.cf(None,404)
    do_GET=do_POST=do_PUT=do_DELETE=do_PATCH=handle_all
    def __init__(s,*a): super().__init__(*a)
ThreadingHTTPServer(("127.0.0.1",int(sys.argv[1])),H).serve_forever()
```
