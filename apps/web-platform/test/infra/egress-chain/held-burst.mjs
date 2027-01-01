// Large request bodies held open at the same time: the load behind the memory rows `injector-rss` (premise-probe.mjs) and
// `rss-budget` (session-rows.ts). Test path only; plain Node ESM, zero dependencies. test/infra/held-burst.test.ts drives it.
//
// The stub upstream answers no body until all of them have arrived, so every copy the injector keeps of a request is in
// memory at once. Sent one after the other, the same bodies cost the memory of one.

/** The injector keeps copies of request bodies up to this many bytes in total, so the load fills it. */
const KEPT_COPIES_BYTES = 32 * 1024 * 1024;
export const HELD_BODIES = 11;
/** 11 of exactly 3 MiB would leave the last one outside the kept copies, so each is one eleventh of them. */
export const HELD_BODY_BYTES = Math.floor(KEPT_COPIES_BYTES / HELD_BODIES);
/** Below the injector's 30 s limit for an upstream's first answer: a slow runner then reads "held 9 of 11", not a refusal. */
export const HOLD_LIMIT_MS = 25_000;
/** How long all of them stay held once the last one is in, so the readings are of a full house. */
const FULL_HOUSE_MS = 500;

/**
 * Counts the bodies an upstream has received whole and not answered.
 * @param {{ want?: number, whenFull?: () => void, whileFull?: () => void }} [o] - `whenFull` runs when the last body is in, `whileFull`
 *   just before the release.
 */
export function createHold({ want = HELD_BODIES, whenFull = () => {}, whileFull = () => {} } = {}) {
  /** @type {(() => void)[]} */
  let waiting = [];
  /** @type {number[]} */
  const bytes = [];
  let most = 0;
  /** @type {"no" | "all-arrived" | "time-limit"} */
  let released = "no";
  /** @type {NodeJS.Timeout | null} */
  let limit = null;
  /** @param {"all-arrived" | "time-limit"} why */
  const release = (why) => {
    if (released !== "no") return;
    if (limit) clearTimeout(limit);
    if (why === "all-arrived") whileFull();
    released = why;
    for (const answer of waiting) answer();
    waiting = [];
  };
  return {
    /**
     * One body is in. `answer` sends the upstream's reply, at the release.
     * @param {number} bodyBytes
     * @param {() => void} answer
     */
    arrive(bodyBytes, answer) {
      bytes.push(bodyBytes);
      if (released !== "no") {
        answer();
        return;
      }
      waiting.push(answer);
      most = Math.max(most, waiting.length);
      if (waiting.length === 1) limit = setTimeout(() => release("time-limit"), HOLD_LIMIT_MS);
      if (waiting.length === want) {
        whenFull();
        setTimeout(() => release("all-arrived"), FULL_HOUSE_MS);
      }
    },
    result: () => ({ arrived: bytes.length, smallestBody: bytes.length ? Math.min(...bytes) : 0, heldAtOnce: most, released }),
  };
}

/** How many chains one server holds at once: `MAX_CONCURRENT_EGRESS_CHAINS` for the scripts that cannot import TypeScript. */
export const CHAINS_AT_ONCE = 2;

/** The container's memory cap in production, in MiB (`PROD_MEMORY_CAP` in `infra/ci-deploy.sh`). */
export const CONTAINER_MIB = 4096;

/**
 * One chain's share for its hook and injector together (R16), in kB: what the container's cap leaves beside the app's heap
 * ceiling of 3072 MiB, by the number of chains. It moves only with those values (`infra/ci-deploy.sh`, held equal by
 * held-burst.test.ts), never to make a row pass.
 * @param {number} chains
 */
export const chainBudgetKb = (chains) => Math.floor(((CONTAINER_MIB - 3072) * 1024) / chains);

/**
 * What makes a burst no measurement, as short texts; empty when it is one.
 * @param {{ sent: number, statuses: readonly number[], hold: ReturnType<ReturnType<typeof createHold>["result"]> }} burst
 */
export function burstProblems({ sent, statuses, hold }) {
  const problems = [];
  if (sent < HELD_BODIES) problems.push(`sent ${sent} bodies, fewer than ${HELD_BODIES}`);
  if (hold.heldAtOnce < HELD_BODIES) problems.push(`held ${hold.heldAtOnce} of ${HELD_BODIES}`);
  if (hold.arrived !== sent) problems.push(`${hold.arrived} of ${sent} bodies arrived`);
  if (hold.smallestBody < HELD_BODY_BYTES) problems.push(`a body of ${hold.smallestBody} bytes, not ${HELD_BODY_BYTES}`);
  if (hold.released !== "all-arrived") problems.push(`released: ${hold.released}`);
  if (statuses.length !== sent || statuses.some((s) => s !== 200)) problems.push(`statuses ${statuses.join(",")}`);
  return problems;
}

/**
 * Why the peaks do not fit the budget, as short texts; empty when they do. A peak that was not read is a problem, not a zero.
 * @param {Record<string, number>} peaksKb
 * @param {number} budgetKb
 */
export function peakProblems(peaksKb, budgetKb) {
  const unread = Object.entries(peaksKb).filter(([, kb]) => !(kb > 0)).map(([name]) => `no peak read for ${name}`);
  const sum = Object.values(peaksKb).reduce((a, b) => a + b, 0);
  return sum > budgetKb ? [...unread, `${sum} kB is over the budget of ${budgetKb} kB`] : unread;
}
