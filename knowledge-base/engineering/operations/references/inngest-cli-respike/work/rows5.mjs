// Production-shaped launch, constraints, throttle, cancel timing, streaming control, many crons. argv: version
import * as L from "./lib.mjs";
import fs from "node:fs";
const v = process.argv[2], rec = (row, o) => { L.res({ v, row, ...o }); console.log(row, JSON.stringify(o)); };
const before = new Set(L.tcpBinds());
await L.resetAll(); let app = L.startApp(13000, "A", { CRONS: "20" }); await L.sleep(1500);
let s = await L.startServer(v, { name: "rows5", prodLaunch: true }); await L.registered("pga", 34); await L.sleep(8000);
rec("prod-launch", { newBinds: L.tcpBinds().filter((x) => !before.has(x)), functions: (await L.q("pga", "select count(*)::int c from functions where archived_at is null"))[0].c });
const st = async (p, h = {}) => (await fetch(L.BASE + p, { headers: h })).status;
const bearer = { authorization: "Bearer signkey-prod-" + L.HEX };
for (const p of ["/api/v2/account", "/v2/envs", "/api/v2/operations", "/v2/operations", "/v1/runs/01ARZ3NDEKTSV4RRFFQ69G5FAV"]) rec("v2-access", { p, plain: await st(p), signed: await st(p, bearer) });

// 20 short runs behind one account-wide slot
const evalsha = async () => Number((await L.redis.info("commandstats")).match(/cmdstat_evalsha:calls=(\d+)/)?.[1] ?? 0);
let backends = 0; const iv = setInterval(async () => { try { backends = Math.max(backends, (await L.q("pga", "select count(*)::int c from pg_stat_activity where datname='ing'"))[0].c - 1); } catch {} }, 1000);
const e0 = await evalsha(), tb = Date.now();
for (let n = 0; n < 10; n++) { await L.send([{ name: "test/conc-a", data: { n, ms: 300 } }]); await L.send([{ name: "test/conc-b", data: { n: 100 + n, ms: 300 } }]); }
const drainMs = await L.waitFor(() => L.count("conc.end") >= 20, 240000, 100);
rec("account-limit", { drainMs, begins: L.count("conc.begin"), ends: L.count("conc.end"), maxOverlap: L.maxOverlap(), evalsha: (await evalsha()) - e0, elapsedMs: Date.now() - tb });
const t1 = Date.now(); for (let n = 0; n < 6; n++) await L.send([{ name: "test/throttled", data: { n } }]);
await L.sleep(300000); clearInterval(iv);
rec("throttle-retry", { limit: "3/1m", sent: 6, at: L.entries().filter((e) => e.ev === "throttled").map((e) => [Math.round((e.t - t1) / 1000), e.n, e.attempt]) });
const hwm = Number(fs.readFileSync(`/proc/${s.pid}/status`, "utf8").match(/VmHWM:\s+(\d+)/)[1]);
rec("resources", { vmHwmMiB: Math.round(hwm / 1024), maxBackends: backends, redisMiB: Math.round(Number((await L.redis.info("memory")).match(/used_memory:(\d+)/)[1]) / 1048576) });

// Cancel must settle well before the 20 s finish timeout
await L.send([{ name: "test/target", data: { mode: "cancel" } }]); await L.waitFor(() => L.count("target.step") >= 1, 15000); await L.sleep(1500);
const tr = L.entries().find((e) => e.ev === "target.start");
const cx = await L.gql(`mutation C($r: ULID!){ cancelRun(runID:$r){ id status } }`, { r: tr.runId }); const tc = Date.now();
await L.waitFor(() => L.count("settle.ran", (e) => e.orphan === tr.runId) >= 1, 40000, 100);
rec("cancel-timing", { data: cx.data, err: cx.errors?.map((e) => e.message), settleAfterCancelMs: (L.entries().find((e) => e.ev === "settle.ran" && e.orphan === tr.runId)?.t ?? 0) - tc });

// Streaming control: same step, streaming on then off
const slowPosts = () => L.entries().filter((e) => e.ev === "post" && /spike-app-slow&/.test(e.u + "&") && e.doneMs > 7000).map(({ status, headMs, doneMs }) => ({ status, headMs, doneMs }));
await L.send([{ name: "test/slow", data: {} }]); await L.waitFor(() => L.count("slow.end") >= 1, 30000); await L.sleep(3000); const on = slowPosts();
await L.stop(app); app = L.startApp(13000, "A", { CRONS: "20", STREAMING: "0" }); await L.sleep(3000);
await L.send([{ name: "test/slow", data: {} }]); await L.waitFor(() => L.count("slow.end") >= 2, 30000); await L.sleep(3000);
rec("stream-control", { on, off: slowPosts().slice(on.length) });

// 20 crons after a wiped Redis
await L.stop(s); await L.redis.flushall(); const tf = Date.now(); s = await L.startServer(v, { name: "rows5", prodLaunch: true }); await L.sleep(60000 - (Date.now() % 60000) + 125000);
const m = {}; for (const e of L.entries().filter((x) => x.ev === "many" && x.t > tf)) { const k = new Date(e.t).toISOString().slice(11, 16); (m[k] ??= []).push(e.i); }
rec("many-crons-after-wipe", { perMinute: Object.fromEntries(Object.entries(m).map(([k, a]) => [k, { ticks: a.length, distinct: new Set(a).size }])) });
await L.stopAll(); process.exit(0);
