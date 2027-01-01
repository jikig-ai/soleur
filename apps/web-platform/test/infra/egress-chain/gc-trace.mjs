// The Go collector's own log (`GODEBUG=gctrace=1`), as row `injector-rss` reports it (#14436). Plain Node ESM, zero dependencies.

/** `gc 7 @1.2s 3%: 0.1+2.3+0.04 ms clock, 0.8+1.1/2.2/3.3+0.3 ms cpu, 40->44->30 MB, ...`: the third of the slashed numbers is
 *  marking on processors with nothing else to do, so it is counted apart. */
const LINE = /^gc \d+ @\S+ \d+%: \S+ ms clock, ([\d.]+)\+([\d.]+)\/([\d.]+)\/([\d.]+)\+([\d.]+) ms cpu, \d+->\d+->(\d+) MB/gm;

/** @param {string} log @returns {{ liveMb: number, cpuMs: number, idleMs: number }[]} one entry per finished collection, in order */
export function collections(log) {
  return [...log.matchAll(LINE)].map((m) => ({ liveMb: Number(m[6]), cpuMs: [m[1], m[2], m[3], m[5]].reduce((sum, ms) => sum + Number(ms), 0), idleMs: Number(m[4]) }));
}

/**
 * What the collections that ended between two moments cost.
 * @param {{ liveMb: number, cpuMs: number, idleMs: number }[]} during
 * @param {number} wallMs
 */
export const collectorCost = (during, wallMs) => ({
  collections: during.length,
  cpuMs: Math.round(during.reduce((sum, c) => sum + c.cpuMs, 0)),
  idleMs: Math.round(during.reduce((sum, c) => sum + c.idleMs, 0)),
  wallMs: Math.round(wallMs),
});
