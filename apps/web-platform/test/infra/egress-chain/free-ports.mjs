// Loopback ports for the injector's listeners in the scripts that start it themselves (#14436). Plain Node ESM, zero dependencies.
// From the range the production chain draws from (`INJECTOR_PORT_MIN` in server/egress-chain.ts, held equal by
// test/infra/held-burst.test.ts): below the ports the kernel gives an outgoing connection, so none of a script's own takes one.
import { randomInt } from "node:crypto";
import net from "node:net";

export const PORT_MIN = 20_000;
export const PORT_END = 32_768;
const DRAWS = 256;
/** Every port tried in this process. A port goes in before the first wait, so two callers at the same time do not share one either. */
const given = new Set();

/** @param {number} port @returns {Promise<boolean>} */
const isFree = (port) =>
  new Promise((resolve) => {
    const server = net.createServer();
    server.once("error", () => resolve(false));
    server.listen(port, "127.0.0.1", () => server.close(() => resolve(true)));
  });

/**
 * @param {number} n
 * @param {() => number} [draw]
 * @param {(port: number) => Promise<boolean>} [free]
 * @returns {Promise<number[]>} n distinct ports that were free a moment ago
 */
export async function freePorts(n, draw = () => randomInt(PORT_MIN, PORT_END), free = isFree) {
  /** @type {number[]} */
  const ports = [];
  for (let i = 0; ports.length < n && i < DRAWS; i++) {
    const port = draw();
    if (given.has(port)) continue;
    given.add(port);
    if (await free(port)) ports.push(port);
  }
  if (ports.length < n) throw new Error(`${ports.length} of ${n} ports after ${DRAWS} draws`);
  return ports;
}
