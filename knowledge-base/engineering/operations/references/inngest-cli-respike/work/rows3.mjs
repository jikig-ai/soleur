// ADR-251 extras + H8 data seeding. argv: version, pg|sqlite
import * as L from "./lib.mjs";
import fs from "node:fs";
const [v, mode = "pg"] = process.argv.slice(2);
const rec = (row, o) => { L.res({ v, row, ...o }); console.log(row, JSON.stringify(o)); };
if (mode === "pg") {
  await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500); await L.startServer(v, { name: "rows3" }); await L.registered("pga", 11);
  await L.send([{ name: "test/target", data: { mode: "delete" } }]); await L.waitFor(() => L.count("target.start") >= 1, 10000); await L.sleep(2500);
  const q1 = await L.gql(`query R($f: RunsFilterV2!){ runs(first:20, filter:$f, orderBy:[{field:QUEUED_AT,direction:DESC}]){ edges{ node{ id function{ slug } } } } }`, { f: { from: new Date(Date.now() - 600e3).toISOString(), timeField: "QUEUED_AT" } });
  const rid = q1.data.runs.edges.map((e) => e.node).find((n) => n.function?.slug === "spike-app-settle-target").id;
  const t0 = Date.now(); const tries = []; let del;
  for (;;) {
    del = await fetch(`${L.BASE}/v1/runs/${rid}`, { method: "DELETE", headers: { authorization: "Bearer signkey-prod-" + L.HEX } });
    tries.push([Date.now() - t0, del.status, (await del.text()).slice(0, 160)]);
    if (del.status !== 404 || Date.now() - t0 > 60000) break; await L.sleep(1000);
  }
  rec("ADR251-delete-tries", { first: tries[0], last: tries.at(-1), n: tries.length, settleAtMs: (L.entries().find((e) => e.ev === "settle.ran" && e.orphan === rid)?.t ?? t0) - t0 });
  await L.sleep(6000);
  rec("ADR251-delete", { status: del.status, settle: L.count("settle.ran", (e) => e.orphan === rid), onFailure: L.count("target.onFailure", (e) => e.failedRun === rid) });
  const forged = await L.send([{ name: "inngest/function.cancelled", data: { run_id: "x", function_id: "spike-app-settle-target" } }]);
  rec("ADR251-forge", { status: forged.status, body: forged.body.slice(0, 160) });
  const ev = await L.gql(`query E($f: EventsFilter!){ eventsV2(first:50, filter:$f){ edges{ node{ name raw } } } }`, { f: { from: new Date(Date.now() - 3600e3).toISOString(), includeInternalEvents: true } });
  const c = (ev.data?.eventsV2?.edges ?? []).map((e) => e.node).find((n) => n.name === "inngest/function.cancelled"); const d = c && JSON.parse(c.raw).data;
  rec("ADR251-payload", { keys: d && Object.keys(d).sort(), eventTsType: typeof d?.event?.ts, hasError: d ? "error" in d : null });
  for (let n = 0; n < 5; n++) await L.send([{ name: "test/hello", data: { n } }]);
  await L.send([{ name: "test/target", data: { mode: "fail" } }]);
  await L.send([{ name: "test/sleep", data: { n: 1, secs: 600 } }]); await L.sleep(8000);
  rec("ADR251-failure-env", { e: L.entries().filter((e) => e.ev === "target.onFailure").map((e) => ({ idEqRun: e.evId === e.failedRun, evTsType: e.evTsType, keys: e.keys })) });
  rec("H8-status", { byStatus: await L.q("pga", "select status, count(*)::int c, count(ended_at)::int ended from trace_runs group by 1 order by 1"), tables: await L.q("pga", "select (select count(*)::int from spans) spans,(select count(*)::int from function_finishes) ff,(select count(*)::int from history) history,(select count(*)::int from events) events") });
  await L.stopAll();
} else {
  fs.rmSync("/tmp/sq", { recursive: true, force: true });
  fs.writeFileSync(L.LOG, ""); L.startApp(13000, "A"); await L.sleep(1500); await L.startServer(v, { name: "rows3sq", redisOn: false }); await L.sleep(8000);
  for (let n = 0; n < 5; n++) await L.send([{ name: "test/hello", data: { n } }]); await L.send([{ name: "test/target", data: { mode: "fail" } }]);
  await L.send([{ name: "test/sleep", data: { n: 1, secs: 600 } }]); await L.sleep(10000); await L.stopAll();
  fs.mkdirSync(`/out/sq-${v}`, { recursive: true }); for (const f of fs.readdirSync("/tmp/sq")) fs.cpSync(`/tmp/sq/${f}`, `/out/sq-${v}/${f}`);
  rec("H8-sqlite-files", { files: fs.readdirSync("/tmp/sq"), done: L.count("hello.done") });
}
process.exit(0);
