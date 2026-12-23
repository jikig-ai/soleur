// Deterministic worst-case spend guard for #9859 Arm D.
// Mirrors apps/web-platform/infra/cf-sandbox-trial/main.tf locals verbatim.

export const INSTANCE_HOURLY_USD = Object.freeze({
  lite: 0.015,
  basic: 0.04,
  "standard-1": 0.08,
});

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
  if (!(instanceType in INSTANCE_HOURLY_USD)) {
    throw new Error(`Unsupported instanceType: ${String(instanceType)}`);
  }
  if (!Number.isInteger(maxInstances) || maxInstances < 1 || maxInstances > MAX_INSTANCES) {
    throw new Error(`maxInstances must be an integer in 1..${MAX_INSTANCES}`);
  }
  if (!Number.isInteger(trialDurationHours) || trialDurationHours < 1 || trialDurationHours > MAX_TRIAL_HOURS) {
    throw new Error(`trialDurationHours must be an integer in 1..${MAX_TRIAL_HOURS}`);
  }
  const containerUsd = Number(
    (INSTANCE_HOURLY_USD[instanceType] * maxInstances * trialDurationHours).toFixed(4),
  );
  const totalUsd = Number((containerUsd + WORKERS_AND_DO_CEILING_USD + SAFETY_BUFFER_USD).toFixed(4));
  if (totalUsd > MAX_TRIAL_SPEND_USD) {
    throw new Error(
      `Worst-case spend $${totalUsd.toFixed(2)} exceeds #9859 cap $${MAX_TRIAL_SPEND_USD.toFixed(2)}`,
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
