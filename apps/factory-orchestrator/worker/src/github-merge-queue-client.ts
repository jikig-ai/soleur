/**
 * Gate 2 production GitHub App HTTP client implementing `GitHubMergeQueuePort`.
 *
 * Security & architecture invariants:
 * - Authenticates strictly via short-lived GitHub App installation token provider
 *   (`hr-github-app-auth-not-pat`; rejects personal/OAuth/user/refresh tokens
 *   `ghp_`/`github_pat_`/`gho_`/`ghu_`/`ghr_` and control characters).
 * - Pins `redirect: "error"`, HTTPS `api.github.com` (explicit allowlist only,
 *   forbidding embedded credentials/search/hash), `AbortSignal.timeout(30_000)`,
 *   and bounded `readCapped` response reads (`<= 2 MB`).
 * - Validates `branch` (no `.`/`..` traversal or control chars), `prNumber`
 *   (positive safe int), and `head.sha` (`SHA_RE`) before URL interpolation.
 * - Deduplicates check-run re-runs by highest numeric `id` so a stale passing
 *   check-run never overwrites a newer failure.
 */

import {
  CONTROL_OR_SEP_RE,
  GuardRefusalError,
  SHA_RE,
  UTF8_DECODER,
  isRecord,
  readCapped,
  type TelemetrySink,
} from "./contracts.ts";
import type { CheckRunPayload, GitHubMergeQueuePort, QueuedPrInfo } from "./merge-service.ts";
import type { TunnelFetcher } from "./workflow.ts";

const OWNER_REPO_RE = /^[a-zA-Z0-9._-]{1,100}$/;
const FORBIDDEN_TOKEN_PREFIX_RE = /^(ghp_|github_pat_|gho_|ghu_|ghr_)/;
const DEFAULT_ALLOWED_HOSTS: ReadonlySet<string> = new Set(["api.github.com"]);
const MAX_GITHUB_RESPONSE_BYTES = 2 * 1024 * 1024;
const DEFAULT_REQUEST_TIMEOUT_MS = 30_000;

export interface GitHubAppTokenProvider {
  getInstallationToken(): Promise<string>;
}

export interface GitHubAppMergeQueueClientDeps {
  readonly owner: string;
  readonly repo: string;
  readonly tokenProvider: GitHubAppTokenProvider;
  readonly fetcher: TunnelFetcher;
  readonly apiBaseUrl?: string;
  readonly allowedApiHosts?: ReadonlyArray<string>;
  readonly timeoutMs?: number;
  readonly telemetry?: TelemetrySink;
}

function assertValidGitHubName(value: string, label: string): string {
  if (!OWNER_REPO_RE.test(value) || value === "." || value === "..") {
    throw new GuardRefusalError("invalid_segment_id", 400, `Invalid GitHub ${label}`);
  }
  return value;
}

function assertValidBranchName(branch: string): string {
  if (
    branch.length === 0 ||
    branch.length > 255 ||
    branch === "." ||
    branch === ".." ||
    branch.includes("..") ||
    CONTROL_OR_SEP_RE.test(branch)
  ) {
    throw new GuardRefusalError("invalid_segment_id", 400, "Invalid GitHub branch name");
  }
  return branch;
}

function assertPositivePrNumber(prNumber: number): number {
  if (!Number.isSafeInteger(prNumber) || prNumber <= 0) {
    throw new GuardRefusalError("invalid_envelope_value", 400, "PR number must be a positive safe integer");
  }
  return prNumber;
}

function assertValidApiBaseUrl(rawUrl: string, allowedHosts: ReadonlySet<string>): string {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    throw new GuardRefusalError("invalid_url_scheme", 400, "Invalid GitHub API base URL");
  }
  if (parsed.protocol !== "https:") {
    throw new GuardRefusalError("invalid_url_scheme", 400, "GitHub API base URL must use https://");
  }
  if (
    parsed.username !== "" ||
    parsed.password !== "" ||
    parsed.search !== "" ||
    parsed.hash !== "" ||
    (parsed.port !== "" && parsed.port !== "443")
  ) {
    throw new GuardRefusalError(
      "invalid_url_scheme",
      400,
      "GitHub API base URL must not carry credentials, query, hash, or non-443 port",
    );
  }
  const host = parsed.hostname.toLowerCase().replace(/\.+$/, "");
  if (!allowedHosts.has(host)) {
    throw new GuardRefusalError(
      "invalid_url_scheme",
      403,
      `GitHub API host "${host}" is not in the explicit allowlist`,
    );
  }
  return `${parsed.origin}${parsed.pathname}`.replace(/\/+$/, "");
}

function mapCheckStatus(
  status: unknown,
  conclusion: unknown,
): "queued" | "in_progress" | "success" | "failure" {
  if (status === "queued") return "queued";
  if (status === "in_progress") return "in_progress";
  if (conclusion === "success" || conclusion === "neutral" || conclusion === "skipped") {
    return "success";
  }
  return "failure";
}

export class GitHubAppMergeQueueClient implements GitHubMergeQueuePort {
  private readonly owner: string;
  private readonly repo: string;
  private readonly tokenProvider: GitHubAppTokenProvider;
  private readonly fetcher: TunnelFetcher;
  private readonly apiBaseUrl: string;
  private readonly timeoutMs: number;
  private readonly telemetry: TelemetrySink | undefined;

  constructor(deps: GitHubAppMergeQueueClientDeps) {
    this.owner = assertValidGitHubName(deps.owner, "owner");
    this.repo = assertValidGitHubName(deps.repo, "repo");
    this.tokenProvider = deps.tokenProvider;
    this.fetcher = deps.fetcher;
    const allowedHosts =
      deps.allowedApiHosts !== undefined
        ? new Set(deps.allowedApiHosts.map((h) => h.toLowerCase().replace(/\.+$/, "")))
        : DEFAULT_ALLOWED_HOSTS;
    this.apiBaseUrl = assertValidApiBaseUrl(deps.apiBaseUrl ?? "https://api.github.com", allowedHosts);
    this.timeoutMs = deps.timeoutMs ?? DEFAULT_REQUEST_TIMEOUT_MS;
    this.telemetry = deps.telemetry;
  }

  private async getAppToken(): Promise<string> {
    const token = (await this.tokenProvider.getInstallationToken()).trim();
    if (
      token.length === 0 ||
      CONTROL_OR_SEP_RE.test(token) ||
      FORBIDDEN_TOKEN_PREFIX_RE.test(token)
    ) {
      this.telemetry?.emit({
        event: "github_auth_policy_refusal",
        level: "error",
        reason: "invalid_signature",
        surface: "merge_service",
      });
      throw new GuardRefusalError(
        "invalid_signature",
        401,
        "GitHub App installation token required (PAT/OAuth/user tokens are forbidden)",
      );
    }
    return token;
  }

  private async restJson<T>(
    method: "GET" | "POST" | "PUT",
    path: string,
    body?: unknown,
  ): Promise<{ readonly status: number; readonly data: T | null; readonly message: string }> {
    const token = await this.getAppToken();
    const res = await this.fetcher.fetch(`${this.apiBaseUrl}${path}`, {
      method,
      redirect: "error",
      signal: AbortSignal.timeout(this.timeoutMs),
      headers: {
        accept: "application/vnd.github+json",
        authorization: `Bearer ${token}`,
        "x-github-api-version": "2022-11-28",
        "user-agent": "soleur-factory-orchestrator/gate2",
        ...(body !== undefined ? { "content-type": "application/json" } : {}),
      },
      ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
    });
    const read = await readCapped(res, MAX_GITHUB_RESPONSE_BYTES);
    if (!read.ok) {
      throw new GuardRefusalError("payload_too_large", 502, "GitHub API response exceeded size limit");
    }
    const text = UTF8_DECODER.decode(read.bytes);
    let parsed: unknown = null;
    if (text.length > 0) {
      try {
        parsed = JSON.parse(text);
      } catch {
        parsed = null;
      }
    }
    const msg =
      isRecord(parsed) && typeof parsed["message"] === "string"
        ? parsed["message"]
        : `HTTP ${res.status}`;
    return { status: res.status, data: parsed as T | null, message: msg };
  }

  private async graphql<T>(
    query: string,
    variables: Record<string, unknown>,
  ): Promise<{
    readonly status: number;
    readonly data: T | null;
    readonly errors: ReadonlyArray<{ readonly message: string }>;
  }> {
    const res = await this.restJson<{
      readonly data?: T;
      readonly errors?: ReadonlyArray<{ readonly message?: unknown }>;
    }>("POST", "/graphql", { query, variables });

    const errors: Array<{ readonly message: string }> = [];
    if (res.data !== null && Array.isArray(res.data.errors)) {
      for (const e of res.data.errors) {
        if (typeof e.message === "string") {
          errors.push({ message: e.message });
        }
      }
    }
    if (res.status >= 400 && errors.length === 0) {
      errors.push({ message: res.message });
    }
    return {
      status: res.status,
      data: res.data?.data ?? null,
      errors,
    };
  }

  async getBranchRules(
    _repoId: string,
    branch: string,
  ): Promise<{
    readonly mergeQueueActive: boolean;
    readonly maxEntriesToBuild: number;
    readonly maxEntriesToMerge: number;
  }> {
    const encodedBranch = encodeURIComponent(assertValidBranchName(branch));
    const res = await this.restJson<ReadonlyArray<Record<string, unknown>>>(
      "GET",
      `/repos/${this.owner}/${this.repo}/rules/branches/${encodedBranch}`,
    );
    if (res.status !== 200 || !Array.isArray(res.data)) {
      throw new Error(`GitHub branch rules preflight failed: HTTP ${res.status} (${res.message})`);
    }
    for (const rule of res.data) {
      if (isRecord(rule) && rule["type"] === "merge_queue") {
        const params = isRecord(rule["parameters"]) ? rule["parameters"] : {};
        const maxEntriesToBuild =
          typeof params["max_entries_to_build"] === "number" ? params["max_entries_to_build"] : 0;
        const maxEntriesToMerge =
          typeof params["max_entries_to_merge"] === "number" ? params["max_entries_to_merge"] : 0;
        return {
          mergeQueueActive: true,
          maxEntriesToBuild,
          maxEntriesToMerge,
        };
      }
    }
    return {
      mergeQueueActive: false,
      maxEntriesToBuild: 0,
      maxEntriesToMerge: 0,
    };
  }

  async createOrUpdateCheckRun(record: CheckRunPayload): Promise<void> {
    if (!SHA_RE.test(record.headSha)) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid check-run headSha");
    }
    const payload: Record<string, unknown> = {
      name: record.name,
      head_sha: record.headSha,
      status: record.status,
      external_id: record.externalId,
      output: {
        title: record.name,
        summary: record.summary,
      },
    };
    if (record.conclusion !== undefined) {
      payload["conclusion"] = record.conclusion;
    }
    const res = await this.restJson<unknown>(
      "POST",
      `/repos/${this.owner}/${this.repo}/check-runs`,
      payload,
    );
    if (res.status < 200 || res.status >= 300) {
      throw new Error(`GitHub createOrUpdateCheckRun failed: HTTP ${res.status} (${res.message})`);
    }
  }

  async getMergeGroupChecks(
    prNumber: number,
  ): Promise<Readonly<Record<string, "queued" | "in_progress" | "success" | "failure">>> {
    const cleanPr = assertPositivePrNumber(prNumber);
    const prRes = await this.restJson<Record<string, unknown>>(
      "GET",
      `/repos/${this.owner}/${this.repo}/pulls/${cleanPr}`,
    );
    if (prRes.status !== 200 || !isRecord(prRes.data)) {
      throw new Error(`GitHub PR lookup failed for #${cleanPr}: HTTP ${prRes.status}`);
    }
    const head = isRecord(prRes.data["head"]) ? prRes.data["head"] : null;
    const sha = head !== null && typeof head["sha"] === "string" ? head["sha"] : "";
    if (!SHA_RE.test(sha)) {
      throw new Error(`GitHub PR #${cleanPr} returned invalid head.sha`);
    }

    const checksRes = await this.restJson<{
      readonly check_runs?: ReadonlyArray<Record<string, unknown>>;
    }>("GET", `/repos/${this.owner}/${this.repo}/commits/${sha}/check-runs?per_page=100`);
    if (checksRes.status !== 200 || checksRes.data === null || !Array.isArray(checksRes.data.check_runs)) {
      throw new Error(`GitHub check-runs lookup failed for ${sha}: HTTP ${checksRes.status}`);
    }

    // Deduplicate re-runs by highest numeric `id` so a stale passing check-run
    // cannot overwrite a newer failure.
    const latestByName = new Map<
      string,
      { readonly id: number; readonly status: "queued" | "in_progress" | "success" | "failure" }
    >();
    let fallbackOrder = 0;
    for (const run of checksRes.data.check_runs) {
      if (!isRecord(run) || typeof run["name"] !== "string") continue;
      fallbackOrder += 1;
      const runId = typeof run["id"] === "number" && Number.isFinite(run["id"]) ? run["id"] : fallbackOrder;
      const mapped = mapCheckStatus(run["status"], run["conclusion"]);
      const prev = latestByName.get(run["name"]);
      if (prev === undefined || runId >= prev.id) {
        latestByName.set(run["name"], { id: runId, status: mapped });
      }
    }

    const out: Record<string, "queued" | "in_progress" | "success" | "failure"> = Object.create(
      null,
    ) as Record<string, "queued" | "in_progress" | "success" | "failure">;
    for (const [name, entry] of latestByName.entries()) {
      out[name] = entry.status;
    }
    return out;
  }

  private async resolvePullRequestNodeId(prNumber: number): Promise<string> {
    const cleanPr = assertPositivePrNumber(prNumber);
    const res = await this.graphql<{
      readonly repository?: { readonly pullRequest?: { readonly id?: string } };
    }>(
      `query($owner: String!, $repo: String!, $number: Int!) {
        repository(owner: $owner, name: $repo) {
          pullRequest(number: $number) { id }
        }
      }`,
      { owner: this.owner, repo: this.repo, number: cleanPr },
    );
    const id = res.data?.repository?.pullRequest?.id;
    if (res.errors.length > 0 || typeof id !== "string" || id.length === 0) {
      throw new Error(
        `GitHub resolvePullRequestNodeId failed for #${cleanPr}: ${res.errors[0]?.message ?? "missing node id"}`,
      );
    }
    return id;
  }

  async enqueuePullRequest(pr: QueuedPrInfo, opts?: { readonly jump?: boolean }): Promise<void> {
    const pullRequestId = await this.resolvePullRequestNodeId(pr.prNumber);
    const res = await this.graphql<unknown>(
      `mutation($input: EnqueuePullRequestInput!) {
        enqueuePullRequest(input: $input) {
          mergeQueueEntry { id }
        }
      }`,
      {
        input: {
          pullRequestId,
          expectedHeadOid: pr.headSha,
          ...(opts?.jump === true ? { jump: true } : {}),
        },
      },
    );
    if (res.errors.length > 0) {
      throw new Error(`GitHub enqueuePullRequest failed: ${res.errors[0]?.message ?? "unknown"}`);
    }
  }

  async listQueuedPullRequests(): Promise<ReadonlyArray<QueuedPrInfo>> {
    const res = await this.graphql<{
      readonly repository?: {
        readonly mergeQueue?: {
          readonly entries?: {
            readonly nodes?: ReadonlyArray<{
              readonly baseCommit?: { readonly oid?: string };
              readonly headCommit?: { readonly oid?: string };
              readonly pullRequest?: {
                readonly number?: number;
                readonly headRefOid?: string;
                readonly labels?: { readonly nodes?: ReadonlyArray<{ readonly name?: string }> };
              };
            }>;
          };
        };
      };
    }>(
      `query($owner: String!, $repo: String!) {
        repository(owner: $owner, name: $repo) {
          mergeQueue {
            entries(first: 100) {
              nodes {
                baseCommit { oid }
                headCommit { oid }
                pullRequest {
                  number
                  headRefOid
                  labels(first: 20) { nodes { name } }
                }
              }
            }
          }
        }
      }`,
      { owner: this.owner, repo: this.repo },
    );
    if (res.errors.length > 0) {
      throw new Error(`GitHub listQueuedPullRequests failed: ${res.errors[0]?.message ?? "unknown"}`);
    }

    const nodes = res.data?.repository?.mergeQueue?.entries?.nodes ?? [];
    const out: QueuedPrInfo[] = [];
    for (const node of nodes) {
      const pr = node.pullRequest;
      if (pr === undefined || typeof pr.number !== "number" || typeof pr.headRefOid !== "string") {
        continue;
      }
      const labels = (pr.labels?.nodes ?? [])
        .map((l) => l.name ?? "")
        .filter((n) => n.length > 0);
      const isRepair = labels.includes("soleur:repair-lane");
      out.push({
        prNumber: pr.number,
        headSha: pr.headRefOid,
        mergeGroupSha: node.headCommit?.oid ?? pr.headRefOid,
        baseSha: node.baseCommit?.oid ?? "",
        lane: isRepair ? "repair" : "normal",
        runId: `pr-${pr.number}`,
      });
    }
    return out;
  }

  async dequeuePullRequest(
    prNumber: number,
  ): Promise<{ readonly ok: true } | { readonly ok: false; readonly status: number; readonly message: string }> {
    const pullRequestId = await this.resolvePullRequestNodeId(prNumber);
    const res = await this.graphql<unknown>(
      `mutation($input: DequeuePullRequestInput!) {
        dequeuePullRequest(input: $input) {
          mergeQueueEntry { id }
        }
      }`,
      { input: { id: pullRequestId } },
    );
    if (res.errors.length === 0) {
      return { ok: true };
    }
    const message = res.errors[0]?.message ?? "dequeue_failed";
    const status = /not currently in a merge queue|LOCKED|422/i.test(message) ? 422 : res.status;
    return { ok: false, status, message };
  }

  async getPullRequestState(prNumber: number): Promise<{
    readonly state: "OPEN" | "MERGED" | "CLOSED";
    readonly mergeable: "MERGEABLE" | "CONFLICTING" | "UNKNOWN";
  }> {
    const cleanPr = assertPositivePrNumber(prNumber);
    const res = await this.graphql<{
      readonly repository?: {
        readonly pullRequest?: {
          readonly state?: "OPEN" | "MERGED" | "CLOSED";
          readonly mergeable?: "MERGEABLE" | "CONFLICTING" | "UNKNOWN";
        };
      };
    }>(
      `query($owner: String!, $repo: String!, $number: Int!) {
        repository(owner: $owner, name: $repo) {
          pullRequest(number: $number) {
            state
            mergeable
          }
        }
      }`,
      { owner: this.owner, repo: this.repo, number: cleanPr },
    );
    const pr = res.data?.repository?.pullRequest;
    if (res.errors.length > 0 || pr === undefined || pr.state === undefined || pr.mergeable === undefined) {
      throw new Error(
        `GitHub getPullRequestState failed for #${cleanPr}: ${res.errors[0]?.message ?? "missing PR state"}`,
      );
    }
    return {
      state: pr.state,
      mergeable: pr.mergeable,
    };
  }

  async mergePullRequest(input: {
    readonly prNumber: number;
    readonly expectedHeadOid: string;
  }): Promise<{ readonly merged: boolean; readonly mergeSha?: string; readonly error?: string }> {
    const cleanPr = assertPositivePrNumber(input.prNumber);
    if (!SHA_RE.test(input.expectedHeadOid)) {
      throw new GuardRefusalError("invalid_envelope_value", 400, "Invalid expectedHeadOid");
    }
    const res = await this.restJson<{
      readonly merged?: boolean;
      readonly sha?: string;
      readonly message?: string;
    }>("PUT", `/repos/${this.owner}/${this.repo}/pulls/${cleanPr}/merge`, {
      sha: input.expectedHeadOid,
      merge_method: "squash",
    });
    if (res.status >= 200 && res.status < 300 && res.data?.merged === true) {
      return {
        merged: true,
        ...(typeof res.data.sha === "string" ? { mergeSha: res.data.sha } : {}),
      };
    }
    return {
      merged: false,
      error: res.message,
    };
  }
}
