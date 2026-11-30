// Single-version rows with server restarts. argv[2]=version
import * as L from "./lib.mjs";
const v = process.argv[2];
const rec = (row, o) => { L.res({ v, row, ...o }); console.log(row, JSON.stringify(o)); };
const H = "http://127.0.0.1:13000/api/inngest";

// H1 swap: PG-A -> empty PG-B, same Redis, then FLUSHALL arm
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500);
let s = await L.startServer(v, { name: "swap" }); await L.registered();
await L.send([{ name: "test/sleep", data: { n: 1, secs: 30 } }]); await L.waitFor(() => L.count("sleeper.before") >= 1, 10000); await L.sleep(2500);
await L.stop(s, "SIGKILL"); const db0 = await L.redis.dbsize();
const tSwap = Date.now(); s = await L.startServer(v, { name: "swap", pgHost: "pgb" }); await L.sleep(75000);
const since = (ev) => L.entries().filter((e) => e.ev === ev && e.t > tSwap).length;
rec("H1-swap-retained-redis", { dbsizeAtSwap: db0, sleeperBeforeAfterSwap: since("sleeper.before"), sleeperAfter: since("sleeper.after"), cronTicks: since("cron.tick"), idemKeys: (await L.redis.keys("*{cs}:a:*")).length, fnsInB: (await L.q("pgb", "select count(*)::int c from functions"))[0].c });
await L.stop(s, "SIGKILL"); await L.redis.flushall(); rec("H1-flush-dbsize", { dbsize: await L.redis.dbsize() });

// H5 wiped Redis, retained Postgres, app unchanged (app process keeps running, same checksum)
const t5 = Date.now(); s = await L.startServer(v, { name: "h5", pgHost: "pgb" }); await L.sleep(135000);
rec("H5-wiped-redis", { cronTicksIn135s: L.entries().filter((e) => e.ev === "cron.tick" && e.t > t5).length, puts: L.entries().filter((e) => e.ev === "http" && e.m === "PUT" && e.t > t5).length, apps: await L.apps("pgb") });
await L.send([{ name: "test/hello", data: { n: 5 } }]); rec("H5-event", { ms: await L.waitFor(() => L.count("hello.done", (e) => e.n === 5) >= 1, 15000) });
await L.stopAll();

// H6 app down at first ping
await L.resetAll(); const tS = Date.now(); s = await L.startServer(v, { name: "h6", poll: 5 }); await L.sleep(12000);
const before = await L.apps(); L.startApp(13000, "A"); const tA = Date.now(); const ok = await L.registered("pga", 9, 40000);
rec("H6-late-app", { before, registeredAfterMs: ok, sinceAppMs: Date.now() - tA, after: await L.apps() });
// H6b app dies then returns WITHOUT a re-PUT: does a clean stored app get re-pinged?
const appP = null; await L.sleep(1000); const putsA = L.count("http", (e) => e.m === "PUT"); await L.sleep(20000);
rec("H6-steady-poll", { putsIn20s: L.count("http", (e) => e.m === "PUT") - putsA });
await L.stopAll();

// H4 sdk-url http private -> https on retained rows
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500); s = await L.startServer(v, { name: "h4" }); await L.registered(); await L.sleep(6000);
const a0 = await L.apps(); await L.stop(s);
const tls = L.startApp(13443, "T", { TLS_KEY: "/work/key.pem", TLS_CERT: "/work/cert.pem", SERVE_ORIGIN: "https://app.spike.test:13443" }); await L.sleep(1500);
const t4 = Date.now(); s = await L.startServer(v, { name: "h4", urls: ["https://app.spike.test:13443/api/inngest"], env: { SSL_CERT_FILE: "/work/cert.pem" } });
await L.sleep(10000); await L.send([{ name: "test/hello", data: { n: 41 } }, { name: "test/hello", data: { n: 42 } }]); await L.sleep(8000);
const a1 = await L.apps(); await L.sleep(130000);
const tk = {}; for (const e of L.entries().filter((x) => x.ev === "cron.tick" && x.t > t4)) { const k = Math.floor((e.t + 1500) / 60000); tk[k] = (tk[k] ?? 0) + 1; }
const tags = (ev, f = () => true) => L.entries().filter((e) => e.ev === ev && e.t > t4 && f(e)).map((e) => e.tag + (e.n ? ":" + e.n : ""));
rec("H4-http-to-https", { a0, a1, hello: tags("hello.done"), cronPerMinute: Object.values(tk), cronTags: [...new Set(tags("cron.tick"))], end: await L.apps(), fns: (await L.q("pga", "select count(*)::int c from functions where archived_at is null"))[0].c });
await L.stop(tls); await L.stopAll();

// R2 cron catch-up: ~3m05s down
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500); s = await L.startServer(v, { name: "r2" }); await L.registered();
await L.waitFor(() => L.count("cron.tick") >= 1, 70000); await L.stop(s); const n0 = L.count("cron.tick"); await L.sleep(185000);
const tr = Date.now(); s = await L.startServer(v, { name: "r2" }); await L.sleep(20000); const burst = L.count("cron.tick") - n0; await L.sleep(60000);
rec("R2-catchup", { missedMinutes: "3", ticksWithin20sOfBoot: burst, total80s: L.count("cron.tick") - n0, bootMs: Date.now() - tr });
await L.stopAll(); process.exit(0);
