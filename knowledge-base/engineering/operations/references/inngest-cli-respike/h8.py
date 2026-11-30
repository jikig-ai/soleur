"""H8: run inngest-trace-retention.sh on a store the given binary wrote.

Negative control first (nothing is 7 days old, so nothing may go), then age only
the finished rows by 10 days and run again. The in-flight run must survive both.
"""
import json, os, re, sqlite3, subprocess, sys, tempfile
mode, ver, repo, out = sys.argv[1:5]
SH = f"{repo}/apps/web-platform/infra/inngest-trace-retention.sh"
env = {**os.environ}
TMP = tempfile.TemporaryDirectory()  # removed at exit
if mode == "pg":
    ip = subprocess.check_output(["docker", "inspect", "-f", "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}", "rspk12787-pga"], text=True).strip()
    uri = f"postgres://postgres@{ip}:5432/ing?sslmode=disable"
    env["INNGEST_POSTGRES_URI"] = uri; env["INNGEST_TRACE_RETENTION_SQLITE"] = ""
    def q(sql): return subprocess.check_output(["psql", uri, "-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", sql], text=True).strip()
    tables = ["spans", "traces", "event_batches", "trace_runs", "history", "function_runs", "function_finishes", "events"]
    # The script refuses a sequential scan; a handful of rows would always get one.
    q("alter database ing set enable_seqscan = off")
else:
    db = f"{out}/sq-{ver}/main.db"
    env["INNGEST_TRACE_RETENTION_SQLITE"] = db; env.pop("INNGEST_POSTGRES_URI", None)
    con = sqlite3.connect(db); con.isolation_level = None
    def q(sql):
        return "\n".join("|".join(str(c) for c in r) for r in con.execute(sql).fetchall())
    tables = ["spans", "traces", "event_batches", "trace_runs", "history", "function_runs", "function_finishes", "events"]
def snap(): return {t: int(q(f"select count(*) from {t}")) for t in tables}
def status(): return q("select status, count(*), count(ended_at), max(ended_at) from trace_runs group by status order by status").splitlines()
def go(tag, *args):
    e = {**env, "INNGEST_TRACE_RETENTION_MARKER": f"{TMP.name}/{tag}"}
    p = subprocess.run(["bash", SH, *args], env=e, capture_output=True, text=True)
    return {"rc": p.returncode, "out": (p.stdout + p.stderr).strip().splitlines()}
r = {"row": f"H8-{mode}", "v": ver, "status_codes": status(), "created_at_sample": q("select created_at from function_finishes limit 1"), "before": snap()}
if mode == "pg": r["ensure_indexes"] = go("idx", "--ensure-indexes")
r["control_run"] = go("control"); r["after_control"] = snap()
if mode == "pg":
    q("update trace_runs set ended_at = ended_at - 864000000 where ended_at is not null and ended_at > 0")
    q("update function_finishes set created_at = created_at - interval '10 days'")
    q("update events set received_at = received_at - interval '10 days'")
else:
    q("update trace_runs set ended_at = ended_at - 864000000 where ended_at is not null and ended_at > 0")
    q("update function_finishes set created_at = '2026-01-01' || substr(created_at, 11)")
    q("update events set received_at = '2026-01-01' || substr(received_at, 11)")
# Spans of runs that are not finished; counted before the delete so the check below is exact.
if mode == "pg":
    keep = int(q("select count(*) from spans s join trace_runs t on t.run_id = s.run_id where t.status not in (50,300,400,500,600)"))
else:
    abc = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    live = [int.from_bytes(b, "big") for (b,) in con.execute("select run_id from trace_runs where status not in (50,300,400,500,600)")]
    keep = sum(con.execute("select count(*) from spans where run_id = ?", ("".join(abc[(n >> k) & 31] for k in range(125, -1, -5)),)).fetchone()[0] for n in live)
r["spans_to_keep"] = keep
r["aged_run"] = go("aged"); r["after_aged"] = snap(); r["status_after"] = status()
line = json.dumps(r)
print(json.dumps(r, indent=1)); open(f"{out}/results.jsonl", "a").write(line + "\n")
bad = [k for k in ("control_run", "aged_run") if r[k]["rc"] != 0]
if r["after_control"] != r["before"]: bad.append("control deleted rows")
# Every finished run's spans go and the in-flight run's spans stay.
r_spans = r["after_aged"]["spans"]
if keep == 0 or r_spans != keep: bad.append(f"spans {r['before']['spans']} -> {r_spans}, expected {keep}")
if bad: sys.exit("H8 not clean: " + ", ".join(bad))
