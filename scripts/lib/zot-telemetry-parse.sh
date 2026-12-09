#!/usr/bin/env bash
# Shared trusted-region parse + newest-boot scoping helpers for the SOLEUR_ZOT_DISK
# telemetry stream (cloud-init-registry.yml emit line, Better Stack Logs source 2457081).
#
# WHY THIS EXISTS (single source of truth for the spoof-resistance invariant): every consumer of
# this stream must apply the same invariants. (The line-oriented helpers below are looser than
# zot_samples_json: zot_newest_boot takes the LAST boot_id= match, unanchored. Reconciling them is
# #13682 item 5.) The trusted-region strip + newest-boot scoping is a
# *security* guard (a crafted zot_last_err log tail must not spoof boot_id=/exit_code=137);
# duplicating a security invariant across scripts is a maintenance hazard, so it lives here and the
# consumers `source` it: the #6288 soak probe (scripts/followthroughs/zot-restart-plateau-6288.sh),
# the standing restart-loop alarm (scripts/zot-restart-loop-alarm.sh, #6291), the htpasswd probe
# (scripts/followthroughs/registry-htpasswd-stdin-10119.sh) and the fill-rate probe
# (scripts/followthroughs/zot-fill-rate-probe.sh, #10463). (This is NOT the "don't over-abstract a
# <=3-file change" case -- that rule is about not building shared infra for convenience, not about
# copy-pasting a guard.)
#
# The line-oriented functions are stdin filters so callers can pipe them. zot_samples_json is the
# exception: it decodes JSON, writes the selected boot id to a file named by its argument, and can
# return non-zero, so callers must check its exit status.
#
# betterstack-query.sh returns JSONEachRow lines `{"dt":"<iso>","raw":"..."}`; each line begins
# with the ISO dt, so a lexical `sort` orders rows chronologically REGARDLESS of the query's
# ORDER BY (do NOT hard-couple to the shared tool's dt-ASC default — #6251-spirit).

# zot_trusted_region: stdin = raw betterstack JSONEachRow output.
# Lexical sort (dt-prefixed → chronological), then strip each row's free-text `zot_last_err=`
# tail BEFORE any key=value parse. zot_last_err is emitted LAST (cloud-init-registry.yml, the LINE= emitter in zot-disk-heartbeat.sh),
# so a greedy cut from its first occurrence bounds the trusted region and a crafted zot log line
# (containing e.g. `boot_id=`/`exit_code=137`) cannot spoof the fields a verdict keys on.
# zot_envelope_anchor: stdin = raw JSONEachRow lines. Prints only rows whose `raw` envelope
# BEGINS with the direct-POST producer shape `{"message":"SOLEUR_ZOT_DISK `.
#
# WHY (#7569, plan finding F15). `betterstack-query.sh --grep SOLEUR_ZOT_DISK` is an unanchored
# `raw LIKE '%SOLEUR_ZOT_DISK%'`, so ANY row on the shared source whose text merely quotes the
# marker satisfies it — and that is not hypothetical: on 2026-07-15 three GitHub-webhook rows
# quoting a marker were returned to the sibling NIC leg, which is why THAT leg already anchors.
#
# The zot leg did not, and the consequence is a suppression primitive rather than noise: one
# contaminated row makes the caller's `$MAIN` non-empty, which SKIPS the whole
# `if [[ -z "$MAIN" ]]` block — the block containing both the PRODUCER_SILENT branch and the
# INGEST_DARK branch. An unauthenticated party able to get one line into this shared source
# could therefore mask genuine registry-telemetry darkness indefinitely.
#
# The anchor is the NIC leg's proven form (envelope prefix + trailing space). A Vector-shipped
# journald row's raw starts `{"PRIORITY":"6",…` and buries the marker in a nested .message, so
# it cannot satisfy this prefix; the registry host's direct POST emits `{"message":"<marker> …`
# and does.
zot_envelope_anchor() {
  grep -F '"raw":"{\"message\":\"SOLEUR_ZOT_DISK ' || true
}

zot_trusted_region() {
  sort | sed 's/ zot_last_err=.*//'
}

# zot_newest_boot: stdin = trusted region (output of zot_trusted_region).
# Prints the newest real boot_id — the last (newest, post-sort) row carrying a non-'unknown'
# boot_id — or empty if none. The immutable registry-host-replace REUSES the terraform hostname,
# so boot_id (not host) is what separates old-host from new-host events.
zot_newest_boot() {
  grep -oE 'boot_id=[0-9a-fA-F-]+' | grep -v 'boot_id=unknown' | tail -1 | cut -d= -f2
}

# zot_scope_to_boot <boot_id>: stdin = trusted region. Prints only the rows for that boot_id,
# in chronological (post-sort) order.
zot_scope_to_boot() {
  grep -F "boot_id=$1"
}

# zot_nonsentinel_values <field>: stdin = scoped rows. Prints the non-'-1' integer values of
# <field> (drops the -1 inspect-miss sentinel a mid-restart `docker inspect` returns), one per
# line, in row order. Trailing `|| true` so an all-sentinel column yields empty, not a pipefail.
zot_nonsentinel_values() {
  grep -oE "$1=-?[0-9]+" | cut -d= -f2 | grep -vE '^-' || true
}

# zot_samples_json <boot_out_path>: stdin = envelope-anchored JSONEachRow rows (the output of
# zot_envelope_anchor). Prints "<epoch> <pcent>" for each sample of the newest real boot, in time
# order, and writes that boot id to <boot_out_path>. Prints nothing (rc 0, file untouched) when no
# row qualifies.
#
# The JSON-aware sibling of zot_trusted_region + zot_newest_boot + zot_scope_to_boot (#10463).
# Those three cut to END OF LINE, which on a JSONEachRow row also removes the closing quote and
# brace, so a consumer that must DECODE the row (the fill-rate probe reads dt) got n=0 from 144
# rows. This applies the same invariants to the decoded message instead:
#   - the free-text zot_last_err tail is cut at its FIRST occurrence, BEFORE any key=value parse
#     (trusted region);
#   - each key is read at its FIRST occurrence on a field boundary (start of message or after a
#     space, the emitter's only separator) and then validated. A refused value DROPS the row; the search never walks on to
#     a later occurrence or into a longer key that ends in the same name (`x_pcent=`, `prev_boot_id=`);
#   - boot_id must be hex (with dashes); boot_id=unknown, the cloud-init /proc fallback, is not an
#     identity and fails that class;
#   - an inner `raw` that starts `{` but does not decode, or repeats a key, drops the row: the
#     envelope check and json.loads must read the same `message`;
#   - only the newest real boot is emitted (a host replace reuses the hostname).
# pcent must be 1-3 digits: an over-long digit string DROPS the row instead of crashing int() or
# becoming a level, and pcent=-1 (df failed) is refused.
# dt is Better Stack naive UTC and is pinned to UTC, never read as host-local time.
zot_samples_json() {
  local boot_out="${1:?zot_samples_json: boot-id output path required}"
  BOOT_OUT="$boot_out" python3 -c '
import sys, json, re, datetime, os
def no_dups(pairs):
    keys=[k for k,_ in pairs]
    if len(keys)!=len(set(keys)): raise ValueError("duplicate key")
    return dict(pairs)
def field(msg, key):
    m=re.search(r"(?:^| )"+key+r"=(\S*)", msg)
    return m.group(1) if m else None
rows=[]
for line in sys.stdin:
    line=line.strip()
    if not line: continue
    try: row=json.loads(line)
    except Exception: continue
    if not isinstance(row,dict): continue
    dt=row.get("dt","")
    inner=row.get("raw","")
    if isinstance(inner,str) and inner.lstrip().startswith("{"):
        try: inner=json.loads(inner, object_pairs_hook=no_dups)
        except Exception: continue
    msg=inner.get("message","") if isinstance(inner,dict) else str(inner)
    if not isinstance(msg,str): continue
    msg=msg.split(" zot_last_err=")[0]
    b=field(msg,"boot_id")
    if b is None or not re.fullmatch(r"[0-9a-fA-F][0-9a-fA-F-]*", b): continue
    p=field(msg,"pcent")
    if p is None or not re.fullmatch(r"[0-9]{1,3}", p): continue
    if not dt: continue
    try:
        ts=(datetime.datetime.fromisoformat(str(dt).split(".")[0])
            .replace(tzinfo=datetime.timezone.utc).timestamp())
    except Exception: continue
    rows.append((int(ts), int(p), b))
if not rows:
    raise SystemExit(0)
rows.sort()
current=rows[-1][2]
open(os.environ["BOOT_OUT"],"w").write(current)
print("\n".join(f"{t} {p}" for t,p,b in rows if b==current))
'
}
