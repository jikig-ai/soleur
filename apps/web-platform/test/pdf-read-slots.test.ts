// #14980: how many PDFs are read at once in this process. Without memory the server stops for everybody.

import { expect, it } from "vitest";

import { withPdfReadSlot } from "@/server/pdf-read-slots";
import { flushMicrotasks } from "./helpers/soleur-go-fixtures";

/** Asks for a place. `end` ends the read, or makes it fail. */
function read(name: string, started: string[]) {
  let end!: (error?: Error) => void;
  const ended = new Promise<void>((resolve, reject) => (end = (error) => (error ? reject(error) : resolve())));
  const result = withPdfReadSlot(async (waitedMs) => {
    started.push(name);
    await ended;
    return waitedMs;
  });
  return { result, end };
}

it("three at once, the others in the order they came; a read that fails gives its place back", async () => {
  const started: string[] = [];
  const [a, b, c, d, e] = ["a", "b", "c", "d", "e"].map((name) => read(name, started));
  await flushMicrotasks(5);
  expect(started).toEqual(["a", "b", "c"]);
  b.end(new Error("unreadable"));
  await expect(b.result).rejects.toThrow("unreadable");
  await flushMicrotasks(5);
  expect(started).toEqual(["a", "b", "c", "d"]);
  a.end();
  expect(await a.result).toBeLessThan(1_000);
  await flushMicrotasks(5);
  expect(started).toEqual(["a", "b", "c", "d", "e"]);
  for (const r of [c, d, e]) r.end();
  await Promise.all([c, d, e].map((r) => r.result));

  // All places are free again.
  const again: string[] = [];
  const more = ["f", "g", "h", "i"].map((name) => read(name, again));
  await flushMicrotasks(5);
  expect(again).toEqual(["f", "g", "h"]);
  for (const r of more) r.end();
  await Promise.all(more.map((r) => r.result));
});
