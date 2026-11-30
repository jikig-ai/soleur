import * as L from "./lib.mjs";
for (const v of ["v1.45.1", "v1.53.0"]) {
  await L.resetAll();
  L.startApp(13000, "A"); await L.sleep(1500);
  const s = await L.startServer(v);
  console.log(v, "registered in", await L.registered(), await L.apps());
  console.log(await L.send([{ name: "test/hello", data: { n: 1 } }]));
  console.log("done?", await L.waitFor(() => L.count("hello.done") >= 1, 20000));
  console.log(L.entries().slice(0, 12));
  console.log(L.tcpBinds());
  await L.stopAll();
}
process.exit(0);
