import { spawn } from "node:child_process";
import fs from "node:fs";
import pg from "pg";
import Redis from "ioredis";
export const HEX = "a1b2c3d4".repeat(8);
export const EVK = "0123456789abcdef".repeat(2);
export const BASE = "http://127.0.0.1:8288";
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const LOG = "/out/app.jsonl";
export const redis = new Redis({ host: "redis", lazyConnect: false, maxRetriesPerRequest: 3 });
export async function resetAll() {
  for (const h of ["pga", "pgb"]) {
    const c = new pg.Client({ host: h, user: "postgres", database: "postgres" });
    await c.connect();
    await c.query("drop database if exists ing with (force)");
    await c.query("create database ing");
    await c.end();
  }
  await redis.flushall();
  fs.rmSync(LOG, { force: true });
  fs.writeFileSync(LOG, "");
}
export async function q(h, sql) {
  const c = new pg.Client({ host: h, user: "postgres", database: "ing" });
  await c.connect();
  try { return (await c.query(sql)).rows; } finally { await c.end(); }
}
export const entries = () => fs.readFileSync(LOG, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
export const count = (ev, f = () => true) => entries().filter((e) => e.ev === ev && f(e)).length;
let procs = [];
export function startApp(port, tag, env = {}) {
  const p = spawn("node", ["/work/app.mjs", String(port)], {
    env: { PATH: process.env.PATH, APP_TAG: tag, LOG, INNGEST_SIGNING_KEY: "signkey-prod-" + HEX, INNGEST_EVENT_KEY: EVK, INNGEST_BASE_URL: BASE, NODE_ENV: "production", ...env },
    stdio: ["ignore", fs.openSync(`/out/app-${tag}.log`, "a"), fs.openSync(`/out/app-${tag}.log`, "a")],
  });
  procs.push(p); return p;
}
export async function startServer(ver, { pgHost = "pga", urls = ["http://127.0.0.1:13000/api/inngest"], poll = 5, env = {}, redisOn = true, name = "srv", wait = true, prodLaunch = false } = {}) {
  const out = fs.openSync(`/out/${name}-${ver}.log`, "a");
  const args = ["start", "--host", prodLaunch ? "0.0.0.0" : "127.0.0.1", "--port", "8288", "--sqlite-dir", "/tmp/sq"];
  const keys = prodLaunch ? { INNGEST_SIGNING_KEY: HEX, INNGEST_EVENT_KEY: EVK } : {};
  if (!prodLaunch) args.push("--signing-key", HEX, "--event-key", EVK);
  if (redisOn) args.push("--postgres-max-open-conns", "5", "--postgres-max-idle-conns", "2", "--postgres-conn-max-idle-time", "1");
  args.push("--poll-interval", String(poll));
  for (const u of urls) args.push("--sdk-url", u);
  const p = spawn(`/ing/${ver}/inngest`, args, {
    env: { PATH: "/usr/bin:/bin", HOME: "/tmp", INNGEST_NO_UPDATE_NOTIFIER: "1", ...keys, ...(redisOn ? { INNGEST_POSTGRES_URI: `postgres://postgres@${pgHost}:5432/ing?sslmode=disable`, INNGEST_REDIS_URI: "redis://redis:6379" } : {}), ...env },
    stdio: ["ignore", out, out],
  });
  procs.push(p);
  if (wait) for (let i = 0; i < 120; i++) {
    if (p.exitCode !== null) throw new Error("server exited " + p.exitCode);
    try { const r = await fetch(BASE + "/health"); if (r.ok) return p; } catch {}
    await sleep(500);
  }
  if (wait) throw new Error("server not healthy");
  return p;
}
export async function stop(p, sig = "SIGTERM") {
  if (!p || p.exitCode !== null || p.signalCode) return;
  p.kill(sig);
  for (let i = 0; i < 60 && p.exitCode === null && !p.signalCode; i++) await sleep(500);
  if (p.exitCode === null && !p.signalCode) { p.kill("SIGKILL"); await sleep(500); }
}
export async function stopAll() { for (const p of procs) await stop(p, "SIGKILL"); procs = []; await sleep(500); }
export async function send(events) {
  const r = await fetch(`${BASE}/e/${EVK}`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(events) });
  return { status: r.status, body: await r.text() };
}
export async function gql(query, variables = {}) {
  const r = await fetch(`${BASE}/v0/gql`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ query, variables }) });
  return { status: r.status, ...(await r.json()) };
}
export async function apps(h = "pga") { return q(h, "select name,url,method,status,coalesce(error,'') as error,archived_at is not null as archived from apps order by created_at"); }
export async function waitFor(fn, ms, every = 500) { const t = Date.now(); while (Date.now() - t < ms) { if (await fn()) return Date.now() - t; await sleep(every); } return -1; }
export async function registered(h = "pga", n = 9, ms = 40000) {
  return waitFor(async () => (await q(h, "select count(*)::int c from functions where archived_at is null"))[0].c >= n, ms);
}
export const res = (o) => fs.appendFileSync("/out/results.jsonl", JSON.stringify(o) + "\n");
export function tcpBinds() {
  const rows = [];
  for (const f of ["/proc/net/tcp", "/proc/net/tcp6"]) for (const l of fs.readFileSync(f, "utf8").split("\n").slice(1)) {
    const c = l.trim().split(/\s+/); if (c[3] !== "0A") continue;
    const [ip, port] = c[1].split(":"); rows.push(`${/^0+$/.test(ip) ? "*" : "lo"}:${parseInt(port, 16)}`);
  }
  return [...new Set(rows)].sort();
}
// Concurrent step invocations, from conc.begin/conc.end.
export function maxOverlap() {
  let cur = 0, max = 0;
  for (const e of entries().filter((x) => /^conc\.(begin|end)$/.test(x.ev)).sort((a, b) => a.t - b.t)) { cur += e.ev === "conc.begin" ? 1 : -1; max = Math.max(max, cur); }
  return max;
}
export function perMinute(ev) { const m = {}; for (const e of entries().filter((x) => x.ev === ev)) { const k = new Date(e.t).toISOString().slice(11, 16); m[k] = (m[k] ?? 0) + 1; } return m; }
