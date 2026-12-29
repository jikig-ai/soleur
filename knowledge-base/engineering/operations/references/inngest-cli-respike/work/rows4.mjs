// H5 per-minute, H6c app down across a server restart. argv: version
import * as L from "./lib.mjs";
const v = process.argv[2]; const rec = (row, o) => { L.res({ v, row, ...o }); console.log(row, JSON.stringify(o)); };
const ticks = (since) => { const m = {}; for (const e of L.entries().filter((x) => x.ev === "cron.tick" && x.t > since)) { const k = new Date(Math.floor((e.t + 1500) / 60000) * 60000).toISOString().slice(11, 16); m[k] = (m[k] ?? 0) + 1; } return m; };
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500); let s = await L.startServer(v, { name: "r4" }); await L.registered("pga", 11); await L.sleep(4000);
const ck0 = await L.q("pga", "select name,checksum from apps where name<>''");
await L.stop(s); await L.redis.flushall(); await L.sleep(60000 - (Date.now() % 60000) + 5000);
const t = Date.now(); s = await L.startServer(v, { name: "r4" }); await L.sleep(190000);
rec("H5-per-minute", { ticks: ticks(t), bootMinute: new Date(t).toISOString().slice(11, 19), puts: L.count("http", (e) => e.m === "PUT" && e.t > t), checksumSame: JSON.stringify(ck0) === JSON.stringify(await L.q("pga", "select name,checksum from apps where name<>''")) });
await L.stopAll();
await L.resetAll(); let a = L.startApp(13000, "A"); await L.sleep(1500); s = await L.startServer(v, { name: "r4c" }); await L.registered("pga", 11); await L.sleep(4000);
await L.stop(s); await L.stop(a, "SIGKILL"); s = await L.startServer(v, { name: "r4c" }); await L.sleep(20000);
const down = await L.apps(); const t2 = Date.now(); a = L.startApp(13000, "A"); const ms = await L.waitFor(() => L.count("http", (e) => e.m === "PUT" && e.t > t2) >= 1, 30000);
await L.sleep(8000); const up = await L.apps(); await L.send([{ name: "test/hello", data: { n: 77 } }]); const hello = await L.waitFor(() => L.count("hello.done", (e) => e.n === 77) >= 1, 15000); await L.sleep(75000);
rec("H6c-app-down-over-restart", { down, pingedAfterMs: ms, up, hello, ticks: ticks(t2) });
await L.stopAll(); process.exit(0);
