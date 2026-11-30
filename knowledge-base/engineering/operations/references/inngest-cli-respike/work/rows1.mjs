// Single-version rows. argv[2]=version
import * as L from "./lib.mjs";
import fs from "node:fs";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
const v = process.argv[2], out = { v };
const rec = (row, o) => { L.res({ v, row, ...o }); console.log(row, JSON.stringify(o)); };
const run = (args, env = {}) => { try { return { rc: 0, out: execFileSync(`/ing/${v}/inngest`, args, { env: { PATH: "/usr/bin:/bin", HOME: "/tmp", ...env }, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], timeout: 8000 }) }; } catch (e) { return { rc: e.status, out: String(e.stdout) + String(e.stderr) }; } };

// CLI surface
rec("pause-help", { pause: run(["pause", "--help"]).out.slice(0, 120), resume: run(["resume", "--help"]).out.slice(0, 120) });
rec("prefixed-key", { r: run(["start", "--signing-key", "signkey-prod-" + L.HEX, "--event-key", L.EVK]).out.slice(0, 160) });
rec("tls-flag", { hits: run(["start", "--help"]).out.split("\n").filter((l) => /tls|ssl|cert/i.test(l)) });
rec("R7-api-help", { has: run(["api", "--help"]).out.split("\n").filter((l) => /pause|resume|cancel/i.test(l)).map((s) => s.trim().slice(0, 100)) });
rec("pool-validate", { open1: run(["start", "--signing-key", L.HEX, "--event-key", L.EVK, "--postgres-max-open-conns", "1", "--postgres-uri", "postgres://x@pga:5432/none"]).out.slice(-160) });

// Boot, route-once with two urls
await L.resetAll();
L.startApp(13000, "A"); L.startApp(13001, "B"); await L.sleep(1500);
let s = await L.startServer(v, { urls: ["http://127.0.0.1:13000/api/inngest", "http://127.0.0.1:13001/api/inngest"], name: "rows1" });
await L.registered(); await L.sleep(8000);
rec("listeners", { binds: L.tcpBinds().filter((x) => /50052|50053|8289|8288/.test(x)) });
rec("apps-two-urls", { apps: await L.apps() });
for (let n = 0; n < 4; n++) { await L.send([{ name: "test/hello", data: { n } }]); await L.sleep(300); }
await L.waitFor(() => L.count("hello.done") >= 4, 20000);
rec("route-once", { A: L.count("hello.done", (e) => e.tag === "A"), B: L.count("hello.done", (e) => e.tag === "B") });

// Cron + GQL shapes
await L.waitFor(() => L.count("cron.tick") >= 1, 70000);
const from = new Date(Date.now() - 3600e3).toISOString();
const fl = { from, timeField: "QUEUED_AT" };
const rq = await L.gql(`query R($f: RunsFilterV2!){ runs(first:20, filter:$f, orderBy:[{field:QUEUED_AT,direction:DESC}]){ edges{ node{ id functionID status queuedAt startedAt endedAt cronSchedule eventName } } } }`, { f: fl });
const nodes = (rq.data?.runs?.edges ?? []).map((e) => e.node);
rec("runs-v2", { errors: rq.errors?.map((e) => e.message), n: nodes.length, haveStarted: nodes.filter((x) => x.startedAt).length, cron: nodes.filter((x) => x.cronSchedule).slice(0, 1), hello: nodes.filter((x) => !x.cronSchedule).slice(0, 1), ulid: nodes.every((x) => /^[0-9A-HJKMNP-TV-Z]{26}$/.test(x.id)) });
const intro = await L.gql(`{ a: __type(name:"FunctionRunV2"){fields{name}} b: __type(name:"RunsFilterV2"){inputFields{name}} c: __type(name:"EventsFilter"){inputFields{name}} }`);
rec("introspect", { run: intro.data?.a?.fields.map((x) => x.name).sort(), filter: intro.data?.b?.inputFields.map((x) => x.name).sort(), ev: intro.data?.c?.inputFields.map((x) => x.name).sort(), err: intro.errors?.map((e) => e.message) });
const ep = await L.gql(`query R($f: RunsFilterV2!){ runs(first:1, filter:$f, orderBy:[{field:QUEUED_AT,direction:DESC}]){ edges{ node{ id } } } }`, { f: { from: "1970-01-01T00:00:00Z" } });
rec("epoch-runs", { status: ep.status, err: ep.errors?.map((e) => e.message), data: ep.data });
const evq = `query E($f: EventsFilter!){ eventsV2(first:50, filter:$f){ edges{ node{ name receivedAt occurredAt raw runs{ status } } } } }`;
const ep2 = await L.gql(evq, { f: { from: "1970-01-01T00:00:00Z" } });
rec("epoch-events", { status: ep2.status, err: ep2.errors?.map((e) => e.message), data: ep2.data ? "present" : null });
const future = Date.now() + 3600e3;
await L.send([{ id: "rid-future-1", name: "reminder.scheduled", ts: future, data: { rid: "rid-future-1" } }]); await L.sleep(3000);
const e2 = await L.gql(evq, { f: { from, includeInternalEvents: true } });
const en = (e2.data?.eventsV2?.edges ?? []).map((e) => e.node);
const rem = en.find((x) => x.name === "reminder.scheduled");
rec("eventsV2", { err: e2.errors?.map((e) => e.message), names: [...new Set(en.map((x) => x.name))], rem: rem && { runs: rem.runs, rawTsMatches: JSON.parse(rem.raw).ts === future, rawKeys: Object.keys(JSON.parse(rem.raw)).sort(), occurredAt: rem.occurredAt, receivedAt: rem.receivedAt } });
const e3 = await L.gql(evq, { f: { from, eventNames: ["reminder.scheduled"] } });
rec("eventsV2-filtered", { n: e3.data?.eventsV2?.edges.length, err: e3.errors?.map((e) => e.message) });
const fq = await L.gql(`{ functions { id name slug } }`);
rec("gql-functions", { n: fq.data?.functions?.length, err: fq.errors?.map((e) => e.message) });

// REST
const raw = "signkey-prod-" + L.HEX, hashed = "signkey-prod-" + createHash("sha256").update(L.HEX, "hex").digest("hex");
const g = async (p, h = {}) => { const r = await fetch(L.BASE + p, { headers: h }); return `${r.status} ${(await r.text()).slice(0, 60).trim()}`; };
const rid = nodes[0]?.id;
rec("rest", { fns: await g("/v1/functions"), fnsAuth: await g("/v1/functions", { authorization: "Bearer " + raw }), runNoAuth: await g(`/v1/runs/${rid}`), runRaw: await g(`/v1/runs/${rid}`, { authorization: "Bearer " + raw }), runHashed: await g(`/v1/runs/${rid}`, { authorization: "Bearer " + hashed }), runWrong: await g(`/v1/runs/${rid}`, { authorization: "Bearer signkey-prod-" + "0".repeat(64) }), eventsHashed: (await g(`/v1/events?limit=1`, { authorization: "Bearer " + hashed })).slice(0, 4), health: await g("/health") });

// H2 lifecycle: fail / finish timeout / cancel
for (const mode of ["fail", "timeout", "cancel"]) await L.send([{ name: "test/target", data: { mode } }]);
await L.waitFor(() => L.count("target.start") >= 3, 15000);
const started = {}; for (const e of L.entries().filter((x) => x.ev === "target.start")) started[e.mode] ??= e.runId;
await L.sleep(2500);
const cx = await L.gql(`mutation C($r: ULID!){ cancelRun(runID:$r){ id status } }`, { r: started.cancel });
await L.sleep(45000);
const by = (r) => ({ settle: L.count("settle.ran", (e) => e.orphan === r), onFailure: L.count("target.onFailure", (e) => e.failedRun === r), name: L.entries().find((e) => e.ev === "settle.ran" && e.orphan === r)?.name, fid: L.entries().find((e) => e.ev === "settle.ran" && e.orphan === r)?.fid });
rec("H2-lifecycle", { cancelErr: cx.errors?.map((e) => e.message), fail: by(started.fail), timeout: by(started.timeout), cancel: by(started.cancel), settleTotal: L.count("settle.ran") });

// H7 streaming
await L.send([{ name: "test/slow", data: {} }]); await L.waitFor(() => L.count("slow.end") >= 1, 20000); await L.sleep(3000);
const sr = await L.gql(`query R($f: RunsFilterV2!){ runs(first:5, filter:$f, orderBy:[{field:QUEUED_AT,direction:DESC}]){ edges{ node{ status function{ slug } } } } }`, { f: fl });
rec("H7-stream", { begin: L.count("slow.begin"), end: L.count("slow.end"), latest: sr.data?.runs?.edges.map((e) => e.node.status + ":" + e.node.function?.slug).filter((x) => /slow/.test(x)), unsignedPosts: L.count("http", (e) => e.m === "POST" && !e.sig) });

// R3 batch partial
const b = await L.send([{ name: "test/leaf", data: { n: 1 }, id: "l1" }, { name: "", data: { n: 2 } }, { name: "test/leaf", data: { n: 3 }, id: "l3" }]);
await L.sleep(4000); rec("R3-batch-partial", { resp: b, leaves: L.entries().filter((e) => e.ev === "leaf").map((e) => e.n) });
const b2 = await L.send([{ name: "test/leaf", data: { n: 11 } }, { name: "inngest/x", data: { n: 12 } }, { name: "test/leaf", data: { n: 13 } }]);
await L.sleep(4000); rec("R3-batch-reserved", { resp: b2, leaves: L.entries().filter((e) => e.ev === "leaf").map((e) => e.n) });
const b3 = await L.send([{ name: "test/leaf", data: { n: 21 } }, { name: "test/leaf", data: { n: 22 } }, { name: "test/leaf", data: { n: 23 } }]);
await L.sleep(4000); rec("batch-good", { status: b3.status, n: L.entries().filter((e) => e.ev === "leaf" && e.n > 20).map((e) => e.n) });

// R4 early cancel
for (let k = 0; k < 10; k++) await Promise.all([L.send([{ name: "test/cancellable", data: { k } }]), L.send([{ name: "test/cancel", data: { k } }])]);
for (let k = 100; k < 105; k++) { await L.send([{ name: "test/cancellable", data: { k } }, { name: "test/cancel", data: { k } }]); }
await L.sleep(14000); rec("R4-early-cancel", { ran: L.entries().filter((e) => e.ev === "cancellable.ran").map((e) => e.k).sort() });
const slog = fs.readFileSync(`/out/rows1-${v}.log`, "utf8");
rec("boot-needles", Object.fromEntries(["initialized database", "ran database migrations", "using external redis", "starting event stream"].map((n) => [n, slog.includes(n)])));
rec("error-lines", { n: slog.split("\n").filter((l) => /"level":"error"|level=ERROR/.test(l)).length, sample: slog.split("\n").filter((l) => /"level":"error"|level=ERROR/i.test(l)).slice(0, 4).map((l) => l.slice(0, 220)) });
await L.stopAll(); process.exit(0);
