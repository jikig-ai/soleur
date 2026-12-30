// #14980: how many PDFs are read at once in this process. Without memory the server stops for everybody.

import { afterEach, expect, it, vi } from "vitest";

import { withPdfReadSlot } from "@/server/pdf-read-slots";
import { flushMicrotasks } from "./helpers/soleur-go-fixtures";

afterEach(() => vi.useRealTimers());

/** Asks for a place. `end` ends the read, or makes it fail. */
function read(name: string, started: string[]) {
  let end!: (error?: Error) => void;
  const ended = new Promise<void>((resolve, reject) => (end = (error) => (error ? reject(error) : resolve())));
  const waited = vi.fn();
  const result = withPdfReadSlot(async () => {
    started.push(name);
    await ended;
    return waited.mock.lastCall![0] as number;
  }, waited);
  return { result, end, waited };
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

it("says how long a read waited; after a minute it fails, and its turn goes to the next one in line", async () => {
  vi.useFakeTimers();
  const started: string[] = [];
  const [a, b, c, d] = ["a", "b", "c", "d"].map((name) => read(name, started));
  await vi.advanceTimersByTimeAsync(1_000);
  a!.end();
  await vi.advanceTimersByTimeAsync(0);
  d!.end();
  expect([await a!.result, await d!.result]).toEqual([0, 1_000]);

  const x = read("x", started);
  const late = read("e", started);
  const e = expect(late.result).rejects.toThrow("no place to read a PDF became free in time");
  await vi.advanceTimersByTimeAsync(30_000);
  const f = read("f", started);
  await vi.advanceTimersByTimeAsync(30_000);
  await e;
  expect(late.waited.mock.calls).toEqual([[60_000]]);
  b!.end();
  await vi.advanceTimersByTimeAsync(0);
  expect(started).toEqual(["a", "b", "c", "d", "x", "f"]);
  for (const r of [c!, x, f]) r.end();
  expect(await f.result).toBe(30_000);
  await x.result;
});
