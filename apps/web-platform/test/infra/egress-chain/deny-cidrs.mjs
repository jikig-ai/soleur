/** The ranges the injector never dials, as the harness reads them: every row of the gateway's `egress-deny-cidrs.txt` but two (#14436). */
import { readFileSync } from "node:fs";
import { isIP } from "node:net";

/** Loopback is where the injector dials the forwarder. The mapped range can never match: the injector unmaps an address first. */
export const NOT_FOR_THE_INJECTOR = Object.freeze(["127.0.0.0/8", "::ffff:0:0/96"]);

/** @param {string} row */
const isRange = (row) => {
  const [address, bits, ...rest] = row.split("/");
  const family = isIP(address);
  return rest.length === 0 && family !== 0 && /^\d{1,3}$/.test(bits ?? "") && Number(bits) <= (family === 4 ? 32 : 128);
};

/** @param {string} path the file; missing, empty, without the two exceptions or with a row that is no range is an error, never a short list @returns {string[]} */
export function injectorDenyCidrs(path) {
  const rows = readFileSync(path, "utf8").split("\n").map((line) => line.trim()).filter((line) => line !== "" && !line.startsWith("#"));
  const missing = NOT_FOR_THE_INJECTOR.filter((cidr) => !rows.includes(cidr));
  if (missing.length > 0) throw new Error(`${path}: ${rows.length} ranges, without ${missing.join(" and ")}`);
  const odd = rows.filter((row) => !isRange(row));
  if (odd.length > 0) throw new Error(`${path}: not a range: ${odd.join(", ")}`);
  return rows.filter((cidr) => !NOT_FOR_THE_INJECTOR.includes(cidr));
}
