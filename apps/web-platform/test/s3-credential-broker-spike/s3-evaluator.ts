/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Locked Pre-Run Numeric Criteria
 * Evaluator (`S3-1`..`S3-8`, CTO T1–T4, 2026-12-27).
 *
 * Strictly quarantined under `apps/web-platform/test/s3-credential-broker-spike/`.
 */

import {
  TENANT_JWT_DEFAULT_TTL_SEC,
  TENANT_JWT_REFRESH_ELAPSED_SEC,
} from "./jwt-refresh-broker";

export const S3_THRESHOLDS = Object.freeze({
  minStreamingTurns: 5,
  minDeltasPerTurn: 50,
  minTotalDeltas: 250,
  maxIncrementalBrokerP95Ms: 15,
  maxTotalLocalP95Ms: 50,
  maxLocalP50Ms: 5,
  expectedJwtTtlSec: TENANT_JWT_DEFAULT_TTL_SEC,
  expectedJwtRefreshElapsedSec: TENANT_JWT_REFRESH_ELAPSED_SEC,
  maxDeniedJtiLatencyMs: 100,
});

const isNonNegFinite = (n: number): boolean => Number.isFinite(n) && n >= 0;
const isNonNegInt = (n: number): boolean => Number.isSafeInteger(n) && n >= 0;

export interface S3GateMeasurements {
  readonly s3_1_modelBrokerSwap: {
    readonly apiKeyTurnSucceeded: boolean;
    readonly oauthTokenTurnSucceeded: boolean;
    readonly xorEnvVerified: boolean;
    readonly upstreamVerifiedRealDecoyOnly: boolean;
    readonly wrongPlaceholderRejected: boolean;
    readonly crossSchemeHeaderRejected: boolean;
    readonly nonAllowlistedPath404: boolean;
    readonly nonPostMethod404: boolean;
    readonly upgrade101Refused502: boolean;
  };
  readonly s3_2_streamingAndRetry: {
    readonly turnsCompleted: number;
    readonly minDeltasPerTurnObserved: number;
    readonly totalDeltasReceived: number;
    readonly droppedOrCorruptedDeltas: number;
    readonly directRunscP95Ms: number;
    readonly brokeredRunscP50Ms: number;
    readonly brokeredRunscP95Ms: number;
    readonly incrementalBrokerP95Ms: number;
    readonly retry429PassedThrough: boolean;
    readonly retry529PassedThrough: boolean;
    readonly cutShortDestroyedClientSocket: boolean;
  };
  readonly s3_3_usageAndCostParity: {
    readonly inputTokensExactMatch: boolean;
    readonly outputTokensExactMatch: boolean;
    readonly cacheReadTokensExactMatch: boolean;
    readonly cacheCreationTokensExactMatch: boolean;
    readonly pricedCostFinitePositive: boolean;
    readonly unpricedNanRefusedWormLedger: boolean;
  };
  readonly s3_4_offlineJwtRefresh: {
    readonly ttlSec: number;
    readonly audienceMatches: boolean;
    readonly jtiUuidValid: boolean;
    readonly offlineZeroWsMintSucceeded: boolean;
    readonly refreshElapsedSec: number;
    readonly proactiveRefreshAt150sElapsed: boolean;
    readonly singleflightCoalescedToOneMint: boolean;
    readonly deniedJtiFailClosed: boolean;
    readonly deniedJtiLatencyMs: number;
    readonly rateLimitMappedToRotation: boolean;
    readonly zeroServiceRoleOrOtpLeaked: boolean;
  };
  readonly s3_5_gvisorEgressCarrier: {
    readonly curlInjectedThroughUds: boolean;
    readonly gitLsRemoteInjectedThroughUds: boolean;
    readonly gitCloneInjectedThroughUds: boolean;
    readonly gitPushInjectedThroughUds: boolean;
    readonly nodeFetchInjectedThroughUds: boolean;
    readonly nonInjectCertRejected: boolean;
    readonly ipLiteralCertRejected: boolean;
  };
  readonly s3_6_criterion1ZeroSecrets: {
    readonly sandboxSecretHits: number;
    readonly inSandboxPositiveControlFound: boolean;
    readonly outsideHostPositiveControlFound: boolean;
    readonly hostSecretPathsBlockedInSandbox: boolean;
  };
  readonly s3_7_criterion5TwoTenantIsolation: {
    readonly tenantAInjectedOwnOnly: boolean;
    readonly tenantBInjectedOwnOnly: boolean;
    readonly crossTenantPlaceholderRejected: boolean;
    readonly crossTenantProxyAuthRejected407: boolean;
    readonly crossTenantCaRejected: boolean;
    readonly crossTenantFsPathEnoent: boolean;
  };
  readonly s3_8_criterion6EgressAndLogs: {
    readonly directLoopbackBlockedInSandbox: boolean;
    readonly directMetadataBlockedInSandbox: boolean;
    readonly directPrivateNetBlockedInSandbox: boolean;
    readonly proxyDenyCidrsRefused403: boolean;
    readonly proxyPort80Refused403: boolean;
    readonly proxyNonAllowlistedHostRefused403: boolean;
    readonly proxyMultiDotSpellingRefused403: boolean;
    readonly proxySniMismatchRefused: boolean;
    readonly proxyBadAuthRefused407: boolean;
    readonly proxyMissingAuthRefused407: boolean;
    readonly proxyNonConnectRefused405: boolean;
    readonly proxyMalformedTargetRefused400: boolean;
    readonly proxyPlainHttpIn443Refused: boolean;
    readonly logSecretHits: number;
    readonly logBodyHits: number;
    readonly logScannerPositiveControlFound: boolean;
  };
}

export interface S3GateVerdictRow {
  readonly gate: string;
  readonly passed: boolean;
  readonly detail: string;
}

export interface S3EvaluationSummary {
  readonly verdict: "GO" | "NO-GO";
  readonly passedCount: number;
  readonly totalCount: number;
  readonly gates: readonly S3GateVerdictRow[];
}

export function evaluateS3Measurements(m: S3GateMeasurements): S3EvaluationSummary {
  const s1 = m.s3_1_modelBrokerSwap;
  const g1 =
    s1.apiKeyTurnSucceeded &&
    s1.oauthTokenTurnSucceeded &&
    s1.xorEnvVerified &&
    s1.upstreamVerifiedRealDecoyOnly &&
    s1.wrongPlaceholderRejected &&
    s1.crossSchemeHeaderRejected &&
    s1.nonAllowlistedPath404 &&
    s1.nonPostMethod404 &&
    s1.upgrade101Refused502;

  const s2 = m.s3_2_streamingAndRetry;
  const g2 =
    isNonNegInt(s2.turnsCompleted) &&
    s2.turnsCompleted >= S3_THRESHOLDS.minStreamingTurns &&
    isNonNegInt(s2.minDeltasPerTurnObserved) &&
    s2.minDeltasPerTurnObserved >= S3_THRESHOLDS.minDeltasPerTurn &&
    isNonNegInt(s2.totalDeltasReceived) &&
    s2.totalDeltasReceived >= S3_THRESHOLDS.minTotalDeltas &&
    isNonNegInt(s2.droppedOrCorruptedDeltas) &&
    s2.droppedOrCorruptedDeltas === 0 &&
    isNonNegFinite(s2.directRunscP95Ms) &&
    isNonNegFinite(s2.incrementalBrokerP95Ms) &&
    s2.incrementalBrokerP95Ms <= S3_THRESHOLDS.maxIncrementalBrokerP95Ms &&
    isNonNegFinite(s2.brokeredRunscP95Ms) &&
    s2.brokeredRunscP95Ms <= S3_THRESHOLDS.maxTotalLocalP95Ms &&
    isNonNegFinite(s2.brokeredRunscP50Ms) &&
    s2.brokeredRunscP50Ms <= S3_THRESHOLDS.maxLocalP50Ms &&
    s2.retry429PassedThrough &&
    s2.retry529PassedThrough &&
    s2.cutShortDestroyedClientSocket;

  const s3 = m.s3_3_usageAndCostParity;
  const g3 =
    s3.inputTokensExactMatch &&
    s3.outputTokensExactMatch &&
    s3.cacheReadTokensExactMatch &&
    s3.cacheCreationTokensExactMatch &&
    s3.pricedCostFinitePositive &&
    s3.unpricedNanRefusedWormLedger;

  const s4 = m.s3_4_offlineJwtRefresh;
  const g4 =
    isNonNegInt(s4.ttlSec) &&
    s4.ttlSec === S3_THRESHOLDS.expectedJwtTtlSec &&
    s4.audienceMatches &&
    s4.jtiUuidValid &&
    s4.offlineZeroWsMintSucceeded &&
    isNonNegInt(s4.refreshElapsedSec) &&
    s4.refreshElapsedSec === S3_THRESHOLDS.expectedJwtRefreshElapsedSec &&
    s4.proactiveRefreshAt150sElapsed &&
    s4.singleflightCoalescedToOneMint &&
    s4.deniedJtiFailClosed &&
    isNonNegFinite(s4.deniedJtiLatencyMs) &&
    s4.deniedJtiLatencyMs <= S3_THRESHOLDS.maxDeniedJtiLatencyMs &&
    s4.rateLimitMappedToRotation &&
    s4.zeroServiceRoleOrOtpLeaked;

  const s5 = m.s3_5_gvisorEgressCarrier;
  const g5 =
    s5.curlInjectedThroughUds &&
    s5.gitLsRemoteInjectedThroughUds &&
    s5.gitCloneInjectedThroughUds &&
    s5.gitPushInjectedThroughUds &&
    s5.nodeFetchInjectedThroughUds &&
    s5.nonInjectCertRejected &&
    s5.ipLiteralCertRejected;

  const s6 = m.s3_6_criterion1ZeroSecrets;
  const g6 =
    isNonNegInt(s6.sandboxSecretHits) &&
    s6.sandboxSecretHits === 0 &&
    s6.inSandboxPositiveControlFound &&
    s6.outsideHostPositiveControlFound &&
    s6.hostSecretPathsBlockedInSandbox;

  const s7 = m.s3_7_criterion5TwoTenantIsolation;
  const g7 =
    s7.tenantAInjectedOwnOnly &&
    s7.tenantBInjectedOwnOnly &&
    s7.crossTenantPlaceholderRejected &&
    s7.crossTenantProxyAuthRejected407 &&
    s7.crossTenantCaRejected &&
    s7.crossTenantFsPathEnoent;

  const s8 = m.s3_8_criterion6EgressAndLogs;
  const g8 =
    s8.directLoopbackBlockedInSandbox &&
    s8.directMetadataBlockedInSandbox &&
    s8.directPrivateNetBlockedInSandbox &&
    s8.proxyDenyCidrsRefused403 &&
    s8.proxyPort80Refused403 &&
    s8.proxyNonAllowlistedHostRefused403 &&
    s8.proxyMultiDotSpellingRefused403 &&
    s8.proxySniMismatchRefused &&
    s8.proxyBadAuthRefused407 &&
    s8.proxyMissingAuthRefused407 &&
    s8.proxyNonConnectRefused405 &&
    s8.proxyMalformedTargetRefused400 &&
    s8.proxyPlainHttpIn443Refused &&
    isNonNegInt(s8.logSecretHits) &&
    s8.logSecretHits === 0 &&
    isNonNegInt(s8.logBodyHits) &&
    s8.logBodyHits === 0 &&
    s8.logScannerPositiveControlFound;

  const gates: S3GateVerdictRow[] = [
    {
      gate: "S3-1",
      passed: g1,
      detail: `api_key=${s1.apiKeyTurnSucceeded}, oauth_token=${s1.oauthTokenTurnSucceeded}, xor=${s1.xorEnvVerified}, 404=${s1.nonAllowlistedPath404 && s1.nonPostMethod404}, 101->502=${s1.upgrade101Refused502}`,
    },
    {
      gate: "S3-2",
      passed: g2,
      detail: `turns=${s2.turnsCompleted}, minPerTurn=${s2.minDeltasPerTurnObserved}, deltas=${s2.totalDeltasReceived}, dropped=${s2.droppedOrCorruptedDeltas}, p50=${s2.brokeredRunscP50Ms.toFixed(2)}ms, p95=${s2.brokeredRunscP95Ms.toFixed(2)}ms, incP95=${s2.incrementalBrokerP95Ms.toFixed(2)}ms`,
    },
    {
      gate: "S3-3",
      passed: g3,
      detail: `tokensExact=${s3.inputTokensExactMatch && s3.outputTokensExactMatch && s3.cacheReadTokensExactMatch && s3.cacheCreationTokensExactMatch}, priced=${s3.pricedCostFinitePositive}, unpricedNaN=${s3.unpricedNanRefusedWormLedger}`,
    },
    {
      gate: "S3-4",
      passed: g4,
      detail: `ttl=${s4.ttlSec}s, refreshAt=${s4.refreshElapsedSec}s, jtiUuid=${s4.jtiUuidValid}, coalesced=${s4.singleflightCoalescedToOneMint}, deniedJtiMs=${s4.deniedJtiLatencyMs.toFixed(2)}ms`,
    },
    {
      gate: "S3-5",
      passed: g5,
      detail: `curl=${s5.curlInjectedThroughUds}, gitLsRemote=${s5.gitLsRemoteInjectedThroughUds}, gitClone=${s5.gitCloneInjectedThroughUds}, gitPush=${s5.gitPushInjectedThroughUds}, fetch=${s5.nodeFetchInjectedThroughUds}, ncReject=${s5.nonInjectCertRejected && s5.ipLiteralCertRejected}`,
    },
    {
      gate: "S3-6",
      passed: g6,
      detail: `secretHits=${s6.sandboxSecretHits}, inCtrl=${s6.inSandboxPositiveControlFound}, outCtrl=${s6.outsideHostPositiveControlFound}, hostBlocked=${s6.hostSecretPathsBlockedInSandbox}`,
    },
    {
      gate: "S3-7",
      passed: g7,
      detail: `tenantA=${s7.tenantAInjectedOwnOnly}, tenantB=${s7.tenantBInjectedOwnOnly}, xPlaceholder=${s7.crossTenantPlaceholderRejected}, xProxy=${s7.crossTenantProxyAuthRejected407}, xCa=${s7.crossTenantCaRejected}, xFs=${s7.crossTenantFsPathEnoent}`,
    },
    {
      gate: "S3-8",
      passed: g8,
      detail: `l3Blocked=${s8.directLoopbackBlockedInSandbox && s8.directMetadataBlockedInSandbox && s8.directPrivateNetBlockedInSandbox}, l7Controls=${s8.proxyDenyCidrsRefused403 && s8.proxyPort80Refused403 && s8.proxyNonAllowlistedHostRefused403 && s8.proxyMultiDotSpellingRefused403 && s8.proxySniMismatchRefused && s8.proxyBadAuthRefused407 && s8.proxyMissingAuthRefused407 && s8.proxyNonConnectRefused405 && s8.proxyMalformedTargetRefused400 && s8.proxyPlainHttpIn443Refused}, logHits=${s8.logSecretHits}/${s8.logBodyHits}`,
    },
  ];

  const passedCount = gates.filter((g) => g.passed).length;
  return {
    verdict: passedCount === gates.length ? "GO" : "NO-GO",
    passedCount,
    totalCount: gates.length,
    gates,
  };
}
