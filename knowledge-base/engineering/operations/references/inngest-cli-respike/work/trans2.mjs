// Sharper transition: parked sleepers (10s settled) + steps in flight at the kill. argv: FROM TO SIG
import * as L from "./lib.mjs";
const [from, to, sig = "SIGKILL"] = process.argv.slice(2);
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500);
let s = await L.startServer(from, { name: `t2-${from}-${to}` }); await L.registered("pga", 11); await L.sleep(3000);
await L.sleep(60000 - (Date.now() % 60000) + 2000); const t0 = Date.now();
for (let n = 0; n < 6; n++) await L.send([{ name: "test/sleep", data: { n, secs: 45 } }]);
await L.send([{ id: "rem-x", name: "reminder.scheduled", ts: t0 + 60000, data: { rid: "rem-x" } }]);
await L.waitFor(() => L.count("sleeper.before") >= 6, 10000); await L.sleep(10000);
for (let n = 0; n < 4; n++) await L.send([{ name: "test/slowsleep", data: { n } }]);
await L.waitFor(() => L.count("ss.begin") >= 4, 10000); await L.sleep(1500);
await L.stop(s, sig); const kill = Date.now() - t0; s = await L.startServer(to, { name: `t2-${from}-${to}` });
await L.sleep(Math.max(0, t0 + 180000 - Date.now()));
const per = (ev) => { const m = {}; for (const e of L.entries().filter((x) => x.ev === ev)) m[e.n ?? e.rid] = (m[e.n ?? e.rid] ?? 0) + 1; return Object.values(m).join(","); };
const tk = {}; for (const e of L.entries().filter((x) => x.ev === "cron.tick")) { const k = Math.floor((e.t + 1500) / 60000); tk[k] = (tk[k] ?? 0) + 1; }
const st = await L.q("pga", "select status,count(*)::int c from trace_runs group by 1 order by 1");
const o = { row: "trans2", from, to, sig, kill, sleepBefore: per("sleeper.before"), sleepAfter: per("sleeper.after"), rem: per("reminder.delivered"), ssBegin: per("ss.begin"), ssEnd: per("ss.end"), ssAfter: per("ss.after"), cron: Object.values(tk), st };
L.res(o); console.log(JSON.stringify(o)); await L.stopAll(); process.exit(0);
