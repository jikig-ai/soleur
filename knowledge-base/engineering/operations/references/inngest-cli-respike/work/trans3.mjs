// Long outage with queue constraints. argv: "<v>,<v>[,<v>]" SIG [downMs]
// Each hop but the last seeds work, is stopped while a limit-1 step runs, and stays down past due times.
import * as L from "./lib.mjs";
const [list, sig = "SIGKILL", down = "75000"] = process.argv.slice(2);
const hops = list.split(","), want = { sleep: 0, rem: 0, conc: 0 };
const name = `t3-${hops.join("-")}-${sig}`;
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500);
let s = await L.startServer(hops[0], { name }); await L.registered("pga", 14); await L.sleep(3000);
const cuts = [];
for (let h = 0; h < hops.length - 1; h++) {
  const b = h * 100, t0 = Date.now(), begins = L.count("conc.begin");
  for (let n = 0; n < 4; n++) await L.send([{ name: "test/sleep", data: { n: b + n, secs: 45 } }]);
  for (let n = 10; n < 12; n++) await L.send([{ name: "test/sleep", data: { n: b + n, secs: 240 } }]);
  await L.send([{ id: `rem-${h}`, name: "reminder.scheduled", ts: t0 + 60000, data: { rid: `rem-${h}` } }]);
  for (let n = 0; n < 5; n++) await L.send([{ name: n % 2 ? "test/conc-b" : "test/conc-a", data: { n: b + n, ms: 8000 } }]);
  want.sleep += 6; want.rem += 1; want.conc += 5;
  await L.sleep(10000);
  const running = () => L.count("conc.begin") - L.count("conc.end");
  await L.waitFor(() => L.count("conc.begin") > begins && running() === 1, 40000, 100); await L.sleep(1500);
  const killAt = Date.now(), runningAtKill = running(); await L.stop(s, sig); const stopMs = Date.now() - killAt;
  await L.sleep(Number(down)); const bootAt = Date.now(); s = await L.startServer(hops[h + 1], { name });
  cuts.push({ runningAtKill, stopMs, downMs: Date.now() - killAt - stopMs, bootAt });
}
const uniq = (ev, k) => new Set(L.entries().filter((e) => e.ev === ev).map((e) => e[k])).size;
const doneMs = await L.waitFor(() => uniq("sleeper.after", "n") >= want.sleep && uniq("reminder.delivered", "rid") >= want.rem && uniq("conc.end", "n") >= want.conc, 420000, 1000);
await L.sleep(45000);
const per = (ev, k = "n") => { const m = {}; for (const e of L.entries().filter((x) => x.ev === ev)) m[e[k]] = (m[e[k]] ?? 0) + 1; return m; };
const o = { row: "trans3", hops, sig, cuts, want, doneMs, sleepAfter: per("sleeper.after"), rem: per("reminder.delivered", "rid"), concBegin: per("conc.begin"), concEnd: per("conc.end"), maxOverlap: L.maxOverlap(), cron: L.perMinute("cron.tick"),
  st: await L.q("pga", "select status,count(*)::int c from trace_runs group by 1 order by 1") };
L.res(o); console.log(JSON.stringify(o)); await L.stopAll(); process.exit(0);
