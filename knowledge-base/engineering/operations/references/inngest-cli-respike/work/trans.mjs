// State transitions. argv: FROM TO [label] -> sleeping runs, crons, scheduled events carried across a server swap on same PG+Redis.
import * as L from "./lib.mjs";
const [from, to, sig = "SIGTERM"] = process.argv.slice(2);
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500);
let s = await L.startServer(from, { name: `trans-${from}-${to}`, poll: 5 }); await L.registered(); await L.sleep(3000);
// park just after a minute boundary so the cron accounting is unambiguous
const ms = 60000 - (Date.now() % 60000); await L.sleep(ms + 4000);
const t0 = Date.now();
const N = 6; for (let n = 0; n < N; n++) await L.send([{ name: "test/sleep", data: { n, secs: 40 + n } }]);
for (let i = 0; i < 4; i++) await L.send([{ id: `rem-${i}`, name: "reminder.scheduled", ts: t0 + 55000 + i * 500, data: { rid: `rem-${i}` } }]);
await L.waitFor(() => L.count("sleeper.before") >= N, 10000);
const killedAt = Date.now() - t0;
await L.stop(s, sig); const downFrom = Date.now();
s = await L.startServer(to, { name: `trans-${from}-${to}`, poll: 5 }); const downMs = Date.now() - downFrom;
await L.sleep(Math.max(0, t0 + 130000 - Date.now()));
const per = (ev) => { const m = {}; for (const e of L.entries().filter((x) => x.ev === ev)) m[e.n ?? e.rid] = (m[e.n ?? e.rid] ?? 0) + 1; return m; };
const ticks = {}; for (const e of L.entries().filter((x) => x.ev === "cron.tick")) { const k = Math.floor((e.t + 1500) / 60000); ticks[k] = (ticks[k] ?? 0) + 1; }
const o = { row: "trans", from, to, sig, killedAt, downMs, before: per("sleeper.before"), after: per("sleeper.after"), end: per("sleeper.handler-end"), reminder: per("reminder.delivered"), cronPerMinute: Object.values(ticks), runs: (await L.q("pga", "select count(*)::int c from trace_runs"))[0] };
L.res(o); console.log(JSON.stringify(o)); await L.stopAll(); process.exit(0);
