import * as L from "./lib.mjs";
const v = process.argv[2];
await L.resetAll(); L.startApp(13000, "A"); await L.sleep(1500); await L.startServer(v, { name: "epoch" }); await L.registered();
await L.send([{ name: "test/hello", data: {} }]); await L.sleep(4000);
const R = (lit) => `query { runs(first:1, filter:{from: ${lit}}, orderBy:[{field:QUEUED_AT,direction:DESC}]){ edges{ node{ id } } } }`;
const E = (lit) => `query { eventsV2(first:1, filter:{from: ${lit}}){ edges{ node{ name } } } }`;
for (const lit of ['"1970-01-01T00:00:00Z"', '"1970-01-01T00:00:00.000Z"', '0', '"0"', '"1969-01-01T00:00:00Z"', '"0001-01-01T00:00:00Z"', '"1970-01-01"', '"2026-11-01T00:00:00Z"'])
  for (const [k, f] of [["runs", R], ["eventsV2", E]]) { const r = await L.gql(f(lit)); L.res({ v, row: "epoch", form: "literal", k, lit, out: r.errors ? "ERR " + r.errors[0].message.slice(0, 160) : "ok edges=" + r.data?.[k]?.edges?.length }); }
// variable form, as the host scripts send it
for (const lit of ["1970-01-01T00:00:00Z", 0]) { const r = await L.gql(`query E($f: EventsFilter!){ eventsV2(first:1, filter:$f){ edges{ node{ name } } } }`, { f: { from: lit } }); L.res({ v, row: "epoch", form: "variable", k: "eventsV2", lit, out: r.errors ? "ERR " + r.errors[0].message.slice(0, 160) : "ok" }); }
await L.stopAll(); process.exit(0);
