"use client";

import {
  CONNECT_NOT_ELIGIBLE_CODE,
  GITHUB_IDENTITY_REQUIRED_CODE,
  INSTALLATION_NOT_BOUND_CODE,
  QUIET_WINDOW_CODE,
  REPO_ACCESS_DENIED_CODE,
  WORKSPACE_OWNER_REQUIRED_CODE,
  isAccountIneligibleCode,
} from "@/lib/repo-connect-codes";
import {
  connectFunnelGoal,
  type ConnectFunnelStage,
} from "@/lib/connect-funnel";
import { useState, useEffect, useRef, useCallback } from "react";
import { useSearchParams } from "next/navigation";

import { track } from "@/lib/analytics-client";
import { safeReturnTo } from "@/lib/safe-return-to";
import { usePendingAction } from "@/hooks/use-pending-action";
import type { Repo, SetupStep } from "@/components/connect-repo/types";
import type { ProjectHealthSnapshot } from "@/server/project-scanner";
import { ChooseState } from "@/components/connect-repo/choose-state";
import { CreateProjectState } from "@/components/connect-repo/create-project-state";
import { GitHubRedirectState } from "@/components/connect-repo/github-redirect-state";
import { SelectProjectState } from "@/components/connect-repo/select-project-state";
import { NoProjectsState } from "@/components/connect-repo/no-projects-state";
import { SettingUpState } from "@/components/connect-repo/setting-up-state";
import { ReadyState } from "@/components/connect-repo/ready-state";
import {
  CREATE_FAILED_ERROR_CODE,
  FailedState,
} from "@/components/connect-repo/failed-state";
import { InterruptedState } from "@/components/connect-repo/interrupted-state";
import { GitHubResolveState } from "@/components/connect-repo/github-resolve-state";

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------
type State =
  | "choose"
  | "create_project"
  | "github_redirect"
  | "github_resolve"
  | "select_project"
  | "no_projects"
  | "setting_up"
  | "ready"
  | "failed"
  | "interrupted";

type PreRedirectDecision =
  | "allow"
  | "refused"
  | "github_resolve"
  | "non_owner";

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------
const DEFAULT_GITHUB_APP_SLUG = "soleur-customer";
// Paired with `PRE_REDIRECT_ELIGIBILITY_DEADLINE_MS` (5_000 ms) in
// `server/repo-connect-responses.ts` so the server finishes before client abort.
const CLIENT_ELIGIBILITY_TIMEOUT_MS = 6_000;

// Create-route codes that keep their own FailedState copy. Every other create
// failure shows the create-flow escape hatch (CREATE_FAILED_ERROR_CODE).
const CREATE_PASS_THROUGH_CODES: ReadonlySet<string> = new Set([
  QUIET_WINDOW_CODE,
  REPO_ACCESS_DENIED_CODE,
]);

function passThroughCreateCode(code: unknown): string {
  return typeof code === "string" && CREATE_PASS_THROUGH_CODES.has(code)
    ? code
    : CREATE_FAILED_ERROR_CODE;
}

/** Drop a stored "Start Fresh" intent so it can neither block auto-detect nor fire on a later install callback. */
function clearCreateIntent(): void {
  try {
    sessionStorage.removeItem("soleur_create_project");
    sessionStorage.removeItem("soleur_create_flow");
  } catch { /* sessionStorage unavailable */ }
}

const SETUP_STEPS_TEMPLATE: SetupStep[] = [
  { label: "Cloning repository", status: "pending" },
  { label: "Scanning project", status: "pending" },
  { label: "Preparing your team", status: "pending" },
];

// ---------------------------------------------------------------------------
// Main Page Component
// ---------------------------------------------------------------------------
export default function ConnectRepoPage() {
  const searchParams = useSearchParams();

  const [state, setState] = useState<State>(() => {
    if (typeof window !== "undefined") {
      const params = new URLSearchParams(window.location.search);
      // Returning from GitHub App install callback
      const action = params.get("setup_action");
      if (params.get("installation_id") && (action === "install" || action === "update")) {
        return "github_redirect";
      }
    }
    return "choose";
  });
  const [repos, setRepos] = useState<Repo[]>([]);
  const [reposLoading, setReposLoading] = useState(false);
  const [connectedRepoName, setConnectedRepoName] = useState("");
  const [setupSteps, setSetupSteps] = useState<SetupStep[]>(SETUP_STEPS_TEMPLATE);
  const [setupError, setSetupError] = useState<string | null>(null);
  const [setupErrorCode, setSetupErrorCode] = useState<string | null>(null);
  // feat-repo-connect-block-offer-join: the caller's OWN workspace id, surfaced
  // only on the switch outcome (409 workspace_switch_required) so FailedState's
  // switch CTA can call set_current_workspace_id.
  const [existingWorkspaceId, setExistingWorkspaceId] = useState<string | null>(
    null,
  );
  const [healthSnapshot, setHealthSnapshot] = useState<ProjectHealthSnapshot | null>(null);
  const [syncConversationId, setSyncConversationId] = useState<string | null>(null);
  const [pendingCreate, setPendingCreate] = useState<{
    name: string;
    isPrivate: boolean;
  } | null>(null);
  const [appSlug, setAppSlug] = useState(DEFAULT_GITHUB_APP_SLUG);
  const [eligibilityPending, setEligibilityPending] = useState(false);
  const resolveError = searchParams.get("resolve_error") === "1";

  const pollRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const stepTimerRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const stateRef = useRef<State>(state);
  const setupErrorCodeRef = useRef<string | null>(setupErrorCode);
  const loadingRef = useRef(false);
  const detectAttemptedRef = useRef(false);
  const installCallbackAttemptedRef = useRef(false);
  const eligibilityInFlightRef = useRef(false);
  // Monotonic epoch incremented on navigation/leave/bfcache/reset so stale
  // in-flight eligibility responses are dropped without bricking future clicks
  // after bfcache restore.
  const eligibilityEpochRef = useRef(0);
  // Strictly in-memory funnel state (zero cookies / localStorage / sessionStorage
  // for analytics per ePrivacy Art. 5(3) and CTO T4).
  const emittedFunnelStagesRef = useRef<Set<ConnectFunnelStage>>(new Set());
  const suppressAbandonmentRef = useRef(false);

  const emitConnectFunnel = useCallback((stage: ConnectFunnelStage): void => {
    if (emittedFunnelStagesRef.current.has(stage)) return;
    emittedFunnelStagesRef.current.add(stage);
    void track(connectFunnelGoal(stage));
  }, []);

  const isAbandonmentExempt = useCallback((): boolean => {
    return (
      emittedFunnelStagesRef.current.has("refusal") ||
      emittedFunnelStagesRef.current.has("apply") ||
      setupErrorCodeRef.current === WORKSPACE_OWNER_REQUIRED_CODE ||
      stateRef.current === "ready" ||
      stateRef.current === "setting_up"
    );
  }, []);

  const persistReturnTo = useCallback((): void => {
    try {
      const returnTo = searchParams.get("return_to");
      const validated = safeReturnTo(returnTo);
      // Persist only a valid, non-default return path; safeReturnTo returns
      // null for rejected/absent params.
      if (validated && validated !== "/dashboard") {
        sessionStorage.setItem("soleur_return_to", validated);
      }
    } catch {
      // sessionStorage unavailable
    }
  }, [searchParams]);

  const clearPendingCreateFlow = useCallback((): void => {
    clearCreateIntent();
    setPendingCreate(null);
    if (stepTimerRef.current) {
      clearInterval(stepTimerRef.current);
      stepTimerRef.current = null;
    }
    if (pollRef.current) {
      clearInterval(pollRef.current);
      pollRef.current = null;
    }
  }, []);

  const showInstallationNotBound = useCallback(
    (code: string = INSTALLATION_NOT_BOUND_CODE): void => {
      clearPendingCreateFlow();
      if (isAccountIneligibleCode(code)) {
        emitConnectFunnel("refusal");
      }
      // Server messages stay in logs; the client constant owns the displayed copy.
      setSetupError(null);
      setSetupErrorCode(code);
      setExistingWorkspaceId(null);
      setState("failed");
    },
    [clearPendingCreateFlow, emitConnectFunnel],
  );

  const runPreRedirectEligibility = useCallback(async (): Promise<PreRedirectDecision> => {
    try {
      const res = await fetch("/api/repo/eligibility", {
        method: "POST",
        signal: AbortSignal.timeout(CLIENT_ELIGIBILITY_TIMEOUT_MS),
      });
      const rawData: unknown = await res.json().catch(() => null);
      const data =
        rawData !== null && typeof rawData === "object" && !Array.isArray(rawData)
          ? (rawData as Record<string, unknown>)
          : null;
      if (res.status === 403) {
        if (data?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
          return "github_resolve";
        }
        if (data?.code === WORKSPACE_OWNER_REQUIRED_CODE) {
          return "non_owner";
        }
        // Fail open on untyped 403s (e.g. CSRF/proxy) instead of falsely blaming workspace role.
        return "allow";
      }
      if (!res.ok) return "allow";
      if (data?.eligible === false && data?.code === CONNECT_NOT_ELIGIBLE_CODE) {
        return "refused";
      }
      return "allow";
    } catch {
      // Fail open on timeout or network fault — POST /api/repo/install stays fail-closed.
      return "allow";
    }
  }, []);

  const applyPreRedirectDecision = useCallback(
    (
      decision: PreRedirectDecision,
      expectedEpoch: number,
      refusalCode: string = CONNECT_NOT_ELIGIBLE_CODE,
    ): boolean => {
      // Drop stale in-flight responses superseded by Skip, pagehide, reset, or
      // bfcache restore without blocking new clicks after bfcache recovery.
      if (
        expectedEpoch !== eligibilityEpochRef.current ||
        suppressAbandonmentRef.current
      ) {
        return false;
      }
      switch (decision) {
        case "allow":
          return true;
        case "refused":
          showInstallationNotBound(refusalCode);
          return false;
        case "github_resolve":
          clearCreateIntent();
          setState("github_resolve");
          return false;
        case "non_owner":
          clearPendingCreateFlow();
          suppressAbandonmentRef.current = true;
          setupErrorCodeRef.current = WORKSPACE_OWNER_REQUIRED_CODE;
          setSetupError(null);
          setSetupErrorCode(WORKSPACE_OWNER_REQUIRED_CODE);
          setExistingWorkspaceId(null);
          setState("failed");
          return false;
        default: {
          const _exhaustive: never = decision;
          return _exhaustive;
        }
      }
    },
    [clearPendingCreateFlow, showInstallationNotBound],
  );

  // ---------------------------------------------------------------------------
  // On mount: fetch dynamic app slug and check for GitHub callback params
  // ---------------------------------------------------------------------------
  useEffect(() => {
    fetch("/api/repo/app-info")
      .then((res) => (res.ok ? res.json() : null))
      .then((data) => { if (data?.slug) setAppSlug(data.slug); })
      .catch(() => { /* retain env var fallback */ });
  }, []);

  // ---------------------------------------------------------------------------
  // On mount (no callback): auto-detect existing installation to break loop
  // ---------------------------------------------------------------------------
  useEffect(() => {
    // Skip if returning from GitHub callback (handled by the next useEffect)
    if (searchParams.get("installation_id")) return;
    if (detectAttemptedRef.current) return;
    detectAttemptedRef.current = true;

    // Guard: skip auto-detect when user is in the create flow
    try {
      if (sessionStorage.getItem("soleur_create_flow") === "true") return;
    } catch { /* sessionStorage unavailable */ }

    // Clear stale state to prevent flash of old repo list on remount
    setRepos([]);
    setReposLoading(false);

    (async () => {
      // Guard: redirect to dashboard if project is already ready
      try {
        const statusRes = await fetch("/api/repo/status");
        if (statusRes.ok) {
          const statusData = await statusRes.json();
          if (statusData.status === "ready") {
            // GAP E (ADR-067 staleTimes): hard-nav into /dashboard so the App
            // Router Router Cache is wiped — a soft push could serve a prior
            // principal's warm RSC shell on this device.
            suppressAbandonmentRef.current = true;
            window.location.assign("/dashboard");
            return;
          }
        }
      } catch { /* continue to auto-detect */ }

      try {
        const res = await fetch("/api/repo/detect-installation", {
          method: "POST",
        });
        const data = await res.json().catch(() => null);
        if (
          data?.code === INSTALLATION_NOT_BOUND_CODE ||
          data?.reason === INSTALLATION_NOT_BOUND_CODE
        ) {
          showInstallationNotBound();
          return;
        }
        if (data?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
          clearCreateIntent();
          setState("github_resolve");
          return;
        }
        if (!res.ok) return;
        if (data.installed && data.repos) {
          if (data.repos.length > 0) {
            setRepos(data.repos);
            setState("select_project");
          } else {
            setState("no_projects");
          }
        }
      } catch {
        // Silent — user can still proceed manually via choose screen
      }
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    const installationId = searchParams.get("installation_id");
    const setupAction = searchParams.get("setup_action");

    if (!installationId || (setupAction !== "install" && setupAction !== "update")) return;
    if (installCallbackAttemptedRef.current) return;
    installCallbackAttemptedRef.current = true;

    // Single atomic effect: register install, then handle pending create or
    // fetch repos. Merging these prevents concurrent useEffect race conditions
    // where stale sessionStorage could overwrite the install callback state.
    (async () => {
      try {
        // Step 1: Register the installation
        const installRes = await fetch("/api/repo/install", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ installationId: Number(installationId) }),
        });
        if (!installRes.ok) {
          // Every failed install callback drops a pending "Start Fresh" create,
          // so it neither blocks auto-detect nor fires later on an unrelated
          // install callback.
          clearCreateIntent();
          // A caller with no verified GitHub identity must sign in with GitHub
          // first; the install is refused until then (fail closed server-side).
          // The OAuth round trip returns to a bare /connect-repo, where the
          // auto-detect effect re-finds the install.
          const refusal: { code?: unknown } | null = await installRes
            .json()
            .catch(() => null);
          if (refusal?.code === INSTALLATION_NOT_BOUND_CODE) {
            showInstallationNotBound();
            return;
          }
          if (refusal?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
            setState("github_resolve");
          } else {
            setState("interrupted");
          }
          return;
        }

        // Step 2: Check for pending create (from "Start Fresh" flow)
        let pendingCreateData: { name: string; isPrivate: boolean } | null =
          null;
        try {
          const raw = sessionStorage.getItem("soleur_create_project");
          if (raw) {
            pendingCreateData = JSON.parse(raw);
            sessionStorage.removeItem("soleur_create_project");
          }
        } catch {
          // sessionStorage unavailable
        }

        if (pendingCreateData) {
          const createRes = await fetch("/api/repo/create", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              name: pendingCreateData.name,
              private: pendingCreateData.isPrivate,
            }),
          });
          if (!createRes.ok) {
            const data = await createRes.json().catch(() => null);
            if (data?.code === INSTALLATION_NOT_BOUND_CODE) {
              showInstallationNotBound();
              return;
            }
            if (data?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
              clearCreateIntent();
              setState("github_resolve");
              return;
            }
            if (createRes.status === 429) {
              showRetryableError(retryableErrorMessage(createRes, data?.error));
              return;
            }
            setSetupError(data?.error ?? "Failed to create repository");
            setSetupErrorCode(passThroughCreateCode(data?.code));
            setState("failed");
            return;
          }
          const data = await createRes.json();
          startSetup(data.repoUrl, data.fullName, "start_fresh");
        } else {
          // SessionStorage may have been lost. Check if project is already ready
          // before falling through to the import screen.
          try {
            const statusRes = await fetch("/api/repo/status");
            if (statusRes.ok) {
              const statusData = await statusRes.json();
              if (statusData.status === "ready") {
                // GAP E (ADR-067 staleTimes): hard-nav wipes the Router Cache.
                suppressAbandonmentRef.current = true;
                window.location.assign("/dashboard");
                return;
              }
            }
          } catch { /* fall through to fetchRepos */ }
          await fetchRepos();
        }
      } catch {
        setState("interrupted");
      }
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // ---------------------------------------------------------------------------
  // Cleanup polling on unmount
  // ---------------------------------------------------------------------------
  useEffect(() => {
    return () => {
      if (pollRef.current) clearInterval(pollRef.current);
      if (stepTimerRef.current) clearInterval(stepTimerRef.current);
    };
  }, []);

  // Keep stateRef and setupErrorCodeRef in sync for use in event listeners
  useEffect(() => {
    stateRef.current = state;
  }, [state]);

  useEffect(() => {
    setupErrorCodeRef.current = setupErrorCode;
  }, [setupErrorCode]);

  // Funnel abandonment on pagehide + bfcache pageshow suppression reset (CTO T4).
  useEffect(() => {
    function handlePageHide() {
      eligibilityEpochRef.current += 1;
      if (suppressAbandonmentRef.current || isAbandonmentExempt()) {
        return;
      }
      emitConnectFunnel("abandonment");
    }

    function handlePageShow(event: PageTransitionEvent) {
      if (event.persisted) {
        eligibilityEpochRef.current += 1;
        if (!isAbandonmentExempt()) {
          suppressAbandonmentRef.current = false;
        }
      }
    }

    window.addEventListener("pagehide", handlePageHide);
    window.addEventListener("pageshow", handlePageShow);
    return () => {
      window.removeEventListener("pagehide", handlePageHide);
      window.removeEventListener("pageshow", handlePageShow);
    };
  }, [emitConnectFunnel, isAbandonmentExempt]);

  // ---------------------------------------------------------------------------
  // Fetch repos
  // ---------------------------------------------------------------------------
  const fetchRepos = useCallback(async () => {
    setReposLoading(true);
    try {
      const res = await fetch("/api/repo/repos");
      const data = await res.json().catch(() => null);
      if (data?.code === INSTALLATION_NOT_BOUND_CODE) {
        showInstallationNotBound();
        return;
      }
      if (data?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
        clearCreateIntent();
        setState("github_resolve");
        return;
      }
      if (!res.ok) throw new Error("Failed to fetch repos");
      if (data.repos && data.repos.length > 0) {
        setRepos(data.repos);
        setState("select_project");
      } else {
        setState("no_projects");
      }
    } catch {
      setState("interrupted");
    } finally {
      setReposLoading(false);
    }
  }, [showInstallationNotBound]);

  // ---------------------------------------------------------------------------
  // Refresh repos (error-safe — keeps current state on failure)
  // ---------------------------------------------------------------------------
  const refreshRepos = useCallback(async () => {
    if (loadingRef.current) return;
    const currentState = stateRef.current;
    if (currentState !== "select_project" && currentState !== "no_projects") return;
    loadingRef.current = true;
    setReposLoading(true);
    try {
      const res = await fetch("/api/repo/repos");
      if (!res.ok) return;
      const data = await res.json();
      if (data.repos && data.repos.length > 0) {
        setRepos(data.repos);
        setState("select_project");
      } else {
        setState("no_projects");
      }
    } catch {
      // Silently keep current state — don't transition to interrupted
    } finally {
      loadingRef.current = false;
      setReposLoading(false);
    }
  }, []);

  // ---------------------------------------------------------------------------
  // Auto-refresh on tab focus
  // ---------------------------------------------------------------------------
  useEffect(() => {
    function handleVisibilityChange() {
      if (document.visibilityState === "visible") {
        refreshRepos();
      }
    }
    document.addEventListener("visibilitychange", handleVisibilityChange);
    return () => document.removeEventListener("visibilitychange", handleVisibilityChange);
  }, [refreshRepos]);

  // ---------------------------------------------------------------------------
  // Start setup + polling
  // ---------------------------------------------------------------------------
  const startSetup = useCallback(
    async (repoUrl: string, repoName: string, source?: "start_fresh" | "connect_existing") => {
      setConnectedRepoName(repoName);
      setState("setting_up");

      // Reset steps
      const steps = SETUP_STEPS_TEMPLATE.map((s) => ({ ...s }));
      steps[0].status = "active";
      setSetupSteps(steps);

      // Animate steps forward over time (visual polish)
      let currentStep = 0;
      stepTimerRef.current = setInterval(() => {
        currentStep++;
        if (currentStep >= steps.length) {
          if (stepTimerRef.current) clearInterval(stepTimerRef.current);
          return;
        }
        setSetupSteps((prev) =>
          prev.map((s, i) => ({
            ...s,
            status:
              i < currentStep ? "done" : i === currentStep ? "active" : "pending",
          })),
        );
      }, 2000);

      // Kick off setup
      try {
        const res = await fetch("/api/repo/setup", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ repoUrl, source: source ?? "connect_existing" }),
        });
        if (!res.ok) {
          if (stepTimerRef.current) clearInterval(stepTimerRef.current);
          const data = await res.json().catch(() => null);
          if (data?.code === INSTALLATION_NOT_BOUND_CODE) {
            showInstallationNotBound(
              repos.length > 0 ? REPO_ACCESS_DENIED_CODE : INSTALLATION_NOT_BOUND_CODE,
            );
            return;
          }
          // No verified GitHub identity: the existing GitHub sign-in step.
          if (data?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
            clearCreateIntent();
            setState("github_resolve");
            return;
          }
          if (res.status === 429) {
            showRetryableError(retryableErrorMessage(res, data?.error));
            return;
          }
          setSetupError(
            typeof data?.error === "string" ? data.error : "Failed to start project setup",
          );
          // Connect-time block (409): `code` selects the switch/decline copy in
          // FailedState; `existingWorkspaceId` (switch only) drives its CTA.
          setSetupErrorCode(data?.code ?? null);
          setExistingWorkspaceId(data?.existingWorkspaceId ?? null);
          setState("failed");
          return;
        }
      } catch {
        if (stepTimerRef.current) clearInterval(stepTimerRef.current);
        setState("failed");
        return;
      }

      // Poll status (max 60 attempts = 2 minutes before timeout)
      let pollAttempts = 0;
      const MAX_POLL_ATTEMPTS = 60;

      pollRef.current = setInterval(async () => {
        pollAttempts++;
        if (pollAttempts > MAX_POLL_ATTEMPTS) {
          if (pollRef.current) clearInterval(pollRef.current);
          if (stepTimerRef.current) clearInterval(stepTimerRef.current);
          setState("failed");
          return;
        }

        try {
          const res = await fetch("/api/repo/status");
          if (!res.ok) return;
          const data = await res.json();
          if (data.status === "ready") {
            if (pollRef.current) clearInterval(pollRef.current);
            if (stepTimerRef.current) clearInterval(stepTimerRef.current);
            // Mark all steps done
            setSetupSteps((prev) =>
              prev.map((s) => ({ ...s, status: "done" as const })),
            );
            setConnectedRepoName(data.repoName ?? repoName);
            if (data.healthSnapshot) setHealthSnapshot(data.healthSnapshot);
            setSyncConversationId(data.syncConversationId ?? null);
            // Brief delay so user sees the completed checklist
            setTimeout(() => setState("ready"), 800);
          } else if (data.status === "error") {
            if (pollRef.current) clearInterval(pollRef.current);
            if (stepTimerRef.current) clearInterval(stepTimerRef.current);
            setSetupError(data.errorMessage ?? null);
            setSetupErrorCode(data.errorCode ?? null);
            setState("failed");
          }
        } catch {
          // Network blip — keep polling
        }
      }, 2000);
    },
    [repos, showInstallationNotBound],
  );

  // ---------------------------------------------------------------------------
  // Handlers
  // ---------------------------------------------------------------------------
  function showRetryableError(message?: unknown) {
    setupErrorCodeRef.current = null;
    setSetupErrorCode(null);
    setExistingWorkspaceId(null);
    setSetupError(typeof message === "string" ? message : null);
    setState("failed");
  }

  function retryableErrorMessage(res: Response, bodyError: unknown): string | null {
    const serverMessage = typeof bodyError === "string" ? bodyError : null;
    if (res.status === 429) {
      const retryAfterRaw = res.headers?.get?.("retry-after");
      const retryAfterSec = retryAfterRaw ? Number(retryAfterRaw) : NaN;
      if (Number.isFinite(retryAfterSec) && retryAfterSec > 0) {
        const waitText =
          retryAfterSec >= 60
            ? `about ${Math.ceil(retryAfterSec / 60)} minute${Math.ceil(retryAfterSec / 60) === 1 ? "" : "s"}`
            : `${Math.ceil(retryAfterSec)} second${Math.ceil(retryAfterSec) === 1 ? "" : "s"}`;
        return `Too many requests. Please wait ${waitText} before trying again.`;
      }
      return serverMessage ?? "Too many requests. Please wait before trying again.";
    }
    return serverMessage;
  }

  async function handleConnectExisting() {
    if (loadingRef.current || navPending) return;
    loadingRef.current = true;
    setReposLoading(true);
    try {
      try {
        // 1. Try repos directly (installation already registered)
        const res = await fetch("/api/repo/repos");
        if (res.ok) {
          const data = await res.json();
          if (data.repos && data.repos.length > 0) {
            setRepos(data.repos);
            setState("select_project");
          } else {
            setState("no_projects");
          }
          return;
        }

        const reposError = await res.json().catch(() => null);
        if (reposError?.code === INSTALLATION_NOT_BOUND_CODE) {
          showInstallationNotBound();
          return;
        }
        if (reposError?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
          clearCreateIntent();
          setState("github_resolve");
          return;
        }
        if (res.status >= 500 || res.status === 429) {
          showRetryableError(retryableErrorMessage(res, reposError?.error));
          return;
        }

        // 2. Try auto-detection (app installed on GitHub but not registered in DB)
        const detectRes = await fetch("/api/repo/detect-installation", {
          method: "POST",
        });
        const detectData = await detectRes.json().catch(() => null);
        if (
          detectData?.code === INSTALLATION_NOT_BOUND_CODE ||
          detectData?.reason === INSTALLATION_NOT_BOUND_CODE
        ) {
          showInstallationNotBound();
          return;
        }
        if (
          detectData?.code === GITHUB_IDENTITY_REQUIRED_CODE ||
          detectData?.reason === "no_github_identity"
        ) {
          clearCreateIntent();
          setState("github_resolve");
          return;
        }
        if (detectRes.status >= 500 || detectRes.status === 429) {
          showRetryableError(retryableErrorMessage(detectRes, detectData?.error));
          return;
        }
        if (detectRes.ok) {
          if (detectData.installed && detectData.repos) {
            if (detectData.repos.length > 0) {
              setRepos(detectData.repos);
              setState("select_project");
            } else {
              setState("no_projects");
            }
            return;
          }
        }
      } catch {
        // Network error — show retryable recovery instead of "Install GitHub App" (#14377).
        showRetryableError(null);
        return;
      }

      // 3. Not installed — check pre-redirect eligibility before GitHub redirect
      const eligibilityEpoch = eligibilityEpochRef.current;
      const decision = await runPreRedirectEligibility();
      if (!applyPreRedirectDecision(decision, eligibilityEpoch)) return;
      setState("github_redirect");
    } finally {
      loadingRef.current = false;
      setReposLoading(false);
    }
  }

  /** Read and clear the stored return path from sessionStorage. */
  function consumeReturnTo(): string {
    try {
      const stored = sessionStorage.getItem("soleur_return_to");
      if (stored) {
        sessionStorage.removeItem("soleur_return_to");
        return safeReturnTo(stored) ?? "/dashboard";
      }
    } catch {
      // sessionStorage unavailable
    }
    return "/dashboard";
  }

  // feat-ui-action-feedback: every user-triggered hard nav on this funnel
  // (external GitHub OAuth installs AND terminal /dashboard hops) routes
  // through one latched pending episode — feedback during the nav gap and a
  // synchronous double-fire guard. `navPending` is drilled to the state
  // screens' CTAs.
  const hardNav = usePendingAction(async (url: string) => {
    hardNav.latch();
    window.location.assign(url);
  });
  const navPending = hardNav.pending;

  function handleSkip() {
    eligibilityEpochRef.current += 1;
    if (!suppressAbandonmentRef.current && !isAbandonmentExempt()) {
      emitConnectFunnel("abandonment");
    }
    suppressAbandonmentRef.current = true;
    let returnPath = consumeReturnTo();
    if (returnPath === "/dashboard") {
      // Also check URL param directly (no GitHub redirect happened)
      returnPath = safeReturnTo(searchParams.get("return_to")) ?? "/dashboard";
    }
    // GAP E (ADR-067 staleTimes): terminal entry into /dashboard (or a
    // safeReturnTo-sanitized invite target) — hard-nav to wipe the Router Cache.
    hardNav.run(returnPath);
  }

  function redirectToGitHubInstall() {
    emitConnectFunnel("install");
    suppressAbandonmentRef.current = true;
    persistReturnTo();
    hardNav.run(`https://github.com/apps/${appSlug}/installations/new`);
  }

  async function handleCreateSubmit(name: string, isPrivate: boolean) {
    // Try creating directly — skip GitHub redirect if already installed
    try {
      const createRes = await fetch("/api/repo/create", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name, private: isPrivate }),
      });
      if (createRes.ok) {
        const data = await createRes.json();
        startSetup(data.repoUrl, data.fullName, "start_fresh");
        return;
      }
      const errorData = await createRes.json().catch(() => null);
      if (errorData?.code === INSTALLATION_NOT_BOUND_CODE) {
        showInstallationNotBound();
        return;
      }
      if (errorData?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
        clearCreateIntent();
        setState("github_resolve");
        return;
      }
      if (createRes.status === 429) {
        showRetryableError(retryableErrorMessage(createRes, errorData?.error));
        return;
      }
      // 400 with "not installed" → try auto-detection before GitHub redirect
      if (createRes.status === 400) {
        const detectRes = await fetch("/api/repo/detect-installation", {
          method: "POST",
        });
        const detectData = await detectRes.json().catch(() => null);
        if (
          detectData?.code === INSTALLATION_NOT_BOUND_CODE ||
          detectData?.reason === INSTALLATION_NOT_BOUND_CODE
        ) {
          showInstallationNotBound();
          return;
        }
        if (
          detectData?.code === GITHUB_IDENTITY_REQUIRED_CODE ||
          detectData?.reason === "no_github_identity"
        ) {
          clearCreateIntent();
          setState("github_resolve");
          return;
        }
        if (detectRes.status >= 500 || detectRes.status === 429) {
          showRetryableError(retryableErrorMessage(detectRes, detectData?.error));
          return;
        }
        if (detectRes.ok) {
          if (detectData.installed && detectData.bound !== false) {
            // Installation found and bound to the active workspace — retry create
            const retryRes = await fetch("/api/repo/create", {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({ name, private: isPrivate }),
            });
            if (retryRes.ok) {
              const data = await retryRes.json();
              startSetup(data.repoUrl, data.fullName, "start_fresh");
              return;
            }
            // The installation exists, so a failed retry is an answer, never a
            // reason to send the user through the GitHub install again.
            const retryData = await retryRes.json().catch(() => null);
            if (retryData?.code === INSTALLATION_NOT_BOUND_CODE) {
              showInstallationNotBound();
              return;
            }
            if (retryData?.code === GITHUB_IDENTITY_REQUIRED_CODE) {
              clearCreateIntent();
              setState("github_resolve");
              return;
            }
            if (retryRes.status === 429) {
              showRetryableError(retryableErrorMessage(retryRes, retryData?.error));
              return;
            }
            setSetupError(retryData?.error ?? "Failed to create repository");
            setSetupErrorCode(passThroughCreateCode(retryData?.code));
            setState("failed");
            return;
          }
        }
        // Fall through to pre-redirect eligibility check below
      } else {
        // Other errors → show failed state with the create-flow escape hatch
        setSetupError(errorData?.error ?? "Failed to create repository");
        setSetupErrorCode(passThroughCreateCode(errorData?.code));
        setState("failed");
        return;
      }
    } catch {
      // Network error — show retryable recovery instead of "Install GitHub App" (#14377).
      showRetryableError(null);
      return;
    }
    const eligibilityEpoch = eligibilityEpochRef.current;
    const decision = await runPreRedirectEligibility();
    if (!applyPreRedirectDecision(decision, eligibilityEpoch)) return;
    setPendingCreate({ name, isPrivate });
    setState("github_redirect");
  }

  function handleGitHubRedirectContinue() {
    if (pendingCreate) {
      // Create flow: redirect to GitHub, then after callback create the repo
      // Store intent in sessionStorage so we know to create after callback
      try {
        sessionStorage.setItem(
          "soleur_create_project",
          JSON.stringify(pendingCreate),
        );
      } catch {
        // sessionStorage unavailable — proceed anyway
      }
    }
    redirectToGitHubInstall();
  }

  function handleGitHubRedirectBack() {
    if (pendingCreate) {
      setPendingCreate(null);
      setState("create_project");
    } else {
      setState("choose");
    }
  }

  function handleSelectProject(repo: Repo) {
    startSetup(`https://github.com/${repo.fullName}`, repo.fullName, "connect_existing");
  }

  function handleUpdateAccess() {
    redirectToGitHubInstall();
  }

  function handleRetry() {
    // Back to the choice screen: a finished or refused create flow must not
    // keep suppressing auto-detect or resurrect stale create intent.
    eligibilityEpochRef.current += 1;
    clearCreateIntent();
    setupErrorCodeRef.current = null;
    setSetupError(null);
    setSetupErrorCode(null);
    setExistingWorkspaceId(null);
    setState("choose");
  }

  async function handleResume() {
    if (eligibilityInFlightRef.current || navPending) return;
    const eligibilityEpoch = eligibilityEpochRef.current;
    eligibilityInFlightRef.current = true;
    setEligibilityPending(true);
    let decision: PreRedirectDecision = "allow";
    try {
      decision = await runPreRedirectEligibility();
    } finally {
      eligibilityInFlightRef.current = false;
      setEligibilityPending(false);
    }
    const refusalCode = searchParams.get("installation_id")
      ? INSTALLATION_NOT_BOUND_CODE
      : CONNECT_NOT_ELIGIBLE_CODE;
    if (!applyPreRedirectDecision(decision, eligibilityEpoch, refusalCode)) return;
    redirectToGitHubInstall();
  }

  function handleStartOver() {
    eligibilityEpochRef.current += 1;
    clearCreateIntent();
    setPendingCreate(null);
    setState("choose");
  }

  function handleOpenDashboard() {
    suppressAbandonmentRef.current = true;
    try {
      sessionStorage.removeItem("soleur_create_flow");
    } catch { /* sessionStorage unavailable */ }
    // GAP E (ADR-067 staleTimes): terminal entry into /dashboard — hard-nav.
    hardNav.run(consumeReturnTo());
  }

  function handleViewKb() {
    suppressAbandonmentRef.current = true;
    // GAP E (ADR-067 staleTimes): terminal entry into /dashboard/kb — hard-nav.
    hardNav.run("/dashboard/kb");
  }

  function handleApplyBeta() {
    emitConnectFunnel("apply");
    suppressAbandonmentRef.current = true;
  }

  function handleTerminalNav() {
    suppressAbandonmentRef.current = true;
  }

  // ---------------------------------------------------------------------------
  // Render
  // ---------------------------------------------------------------------------
  return (
    <main className="flex min-h-screen items-center justify-center p-4">
      <div className="w-full max-w-3xl">
        {state === "choose" && (
          <>
            {resolveError && (
              <div className="mb-4 rounded-lg border border-red-800/50 bg-red-950/30 px-4 py-3 text-sm text-red-300">
                GitHub connection failed. Please try again.
              </div>
            )}
            <ChooseState
              onConnectExisting={handleConnectExisting}
              onSkip={handleSkip}
              navPending={navPending}
              connecting={reposLoading}
            />
          </>
        )}
        {state === "create_project" && (
          <CreateProjectState
            onBack={() => setState("choose")}
            onSubmit={handleCreateSubmit}
          />
        )}
        {state === "github_redirect" && (
          <GitHubRedirectState
            onContinue={handleGitHubRedirectContinue}
            onBack={handleGitHubRedirectBack}
            navPending={navPending}
          />
        )}
        {state === "github_resolve" && (
          <GitHubResolveState
            onContinue={() => {
              suppressAbandonmentRef.current = true;
              persistReturnTo();
              hardNav.run("/api/auth/github-resolve");
            }}
            onBack={() => setState("choose")}
            navPending={navPending}
          />
        )}
        {state === "select_project" && (
          <SelectProjectState
            repos={repos}
            loading={reposLoading}
            onSelect={handleSelectProject}
            onBack={() => setState("choose")}
            onRefresh={refreshRepos}
          />
        )}
        {state === "no_projects" && (
          <NoProjectsState
            onUpdateAccess={handleUpdateAccess}
            onBack={() => setState("choose")}
            onRefresh={refreshRepos}
            navPending={navPending}
          />
        )}
        {state === "setting_up" && <SettingUpState steps={setupSteps} />}
        {state === "ready" && (
          <ReadyState
            repoName={connectedRepoName}
            onContinue={handleOpenDashboard}
            onViewKb={handleViewKb}
            navPending={navPending}
            healthSnapshot={healthSnapshot}
            syncConversationId={syncConversationId}
          />
        )}
        {state === "failed" && (
          <FailedState
            onRetry={handleRetry}
            onSkip={handleSkip}
            onApply={handleApplyBeta}
            onTerminalNav={handleTerminalNav}
            navPending={navPending}
            errorMessage={setupError}
            errorCode={setupErrorCode}
            existingWorkspaceId={existingWorkspaceId}
          />
        )}
        {state === "interrupted" && (
          <InterruptedState
            onResume={handleResume}
            onStartOver={handleStartOver}
            navPending={navPending || eligibilityPending}
          />
        )}
      </div>
    </main>
  );
}
