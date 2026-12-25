// Deterministic worst-case spend guard for #9859 Arm D.
// Mirrors apps/web-platform/infra/cf-sandbox-trial/main.tf locals verbatim.

export const INSTANCE_HOURLY_USD = Object.freeze(
  Object.assign(Object.create(null), {
    lite: 0.015,
    basic: 0.04,
    "standard-1": 0.08,
  }),
);

export const WORKERS_AND_DO_CEILING_USD = 5.0;
export const SAFETY_BUFFER_USD = 5.0;
export const MAX_TRIAL_SPEND_USD = 50.0;
export const MAX_TRIAL_HOURS = 336;
export const MAX_INSTANCES = 2;

/**
 * Computes conservative worst-case spend assuming 100% container utilization for the full trial.
 * Throws if any bound violates the #9859 / ADR-325 constraints.
 */
export function assertTrialSpendWithinCap({
  instanceType = "basic",
  maxInstances = 2,
  trialDurationHours = MAX_TRIAL_HOURS,
} = {}) {
  if (typeof instanceType !== "string" || !Object.hasOwn(INSTANCE_HOURLY_USD, instanceType)) {
    throw new Error(`Unsupported instanceType: ${String(instanceType)}`);
  }
  if (!Number.isInteger(maxInstances) || maxInstances < 1 || maxInstances > MAX_INSTANCES) {
    throw new Error(`maxInstances must be an integer in 1..${MAX_INSTANCES}`);
  }
  if (!Number.isInteger(trialDurationHours) || trialDurationHours < 1 || trialDurationHours > MAX_TRIAL_HOURS) {
    throw new Error(`trialDurationHours must be an integer in 1..${MAX_TRIAL_HOURS}`);
  }
  const rate = INSTANCE_HOURLY_USD[instanceType];
  const containerUsd = Number((rate * maxInstances * trialDurationHours).toFixed(4));
  const totalUsd = Number((containerUsd + WORKERS_AND_DO_CEILING_USD + SAFETY_BUFFER_USD).toFixed(4));
  if (!Number.isFinite(totalUsd) || totalUsd > MAX_TRIAL_SPEND_USD) {
    throw new Error(
      `Worst-case spend $${Number.isFinite(totalUsd) ? totalUsd.toFixed(2) : "NaN"} exceeds #9859 cap $${MAX_TRIAL_SPEND_USD.toFixed(2)}`,
    );
  }
  return {
    instanceType,
    maxInstances,
    trialDurationHours,
    containerUsd,
    workersAndDoCeilingUsd: WORKERS_AND_DO_CEILING_USD,
    safetyBufferUsd: SAFETY_BUFFER_USD,
    totalUsd,
    withinCap: true,
  };
}

/**
 * Parses and bounds TRIAL_MAX_INSTANCES fail-closed to an integer in 1..MAX_INSTANCES.
 */
export function parseMaxInstances(raw) {
  const s = typeof raw === "number" ? String(raw) : typeof raw === "string" ? raw.trim() : "";
  if (!/^[1-9]\d*$/.test(s)) {
    const err = new Error(`invalid_max_instances: ${String(raw)}`);
    err.code = "invalid_max_instances";
    throw err;
  }
  const n = Number(s);
  if (!Number.isInteger(n) || n < 1 || n > MAX_INSTANCES) {
    const err = new Error(`invalid_max_instances: ${n} outside 1..${MAX_INSTANCES}`);
    err.code = "invalid_max_instances";
    throw err;
  }
  return n;
}

export function slotNames(maxInstances) {
  const cap = parseMaxInstances(maxInstances);
  const out = [];
  for (let i = 1; i <= cap; i++) out.push(`trial-slot-${i}`);
  return out;
}

/**
 * Bounds concurrent TrialSandbox Durable Objects to at most `maxInstances` fixed slots
 * (`trial-slot-1` .. `trial-slot-<cap>`), making >cap concurrent containers structurally impossible.
 */
export async function startBoundedSession({
  maxInstances,
  getSlot,
  sessionId,
  tenantId,
  decoyCredential,
}) {
  const names = slotNames(maxInstances);
  for (const name of names) {
    const slot = getSlot(name);
    const active = await slot.activeSession();
    if (active === sessionId) {
      const err = new Error("session_already_running");
      err.code = "session_already_running";
      throw err;
    }
  }
  for (const name of names) {
    const slot = getSlot(name);
    try {
      const started = await slot.startSession({ sessionId, tenantId, decoyCredential });
      return { ...started, slot: name };
    } catch (err) {
      if (err?.code === "slot_busy" || err?.message === "slot_busy") {
        continue;
      }
      throw err;
    }
  }
  const err = new Error("max_instances_reached");
  err.code = "max_instances_reached";
  throw err;
}

export async function stopBoundedSession({ maxInstances, getSlot, sessionId }) {
  const names = slotNames(maxInstances);
  for (const name of names) {
    const slot = getSlot(name);
    const res = await slot.stopSession(sessionId);
    if (res?.stopped) {
      return { stopped: true, slot: name };
    }
  }
  return { stopped: false };
}

export async function execBoundedSession({ maxInstances, getSlot, sessionId, probeId }) {
  const names = slotNames(maxInstances);
  for (const name of names) {
    const slot = getSlot(name);
    const active = await slot.activeSession();
    if (active === sessionId) {
      const res = await slot.execProbe(sessionId, probeId);
      return { ...res, slot: name };
    }
  }
  const err = new Error("session_not_found");
  err.code = "session_not_found";
  throw err;
}
