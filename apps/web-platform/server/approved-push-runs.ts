/**
 * The registry of approved pushes that run in this process (#14597, ADR-309 9b): who they are, who may prepare at the same
 * time, and what ends one. A leaf without `fs` and without git.
 *
 * An approved pull request of a web conversation (`web-pull-request-tool.ts`, #14893) registers here too, for the end events and the
 * wait at shutdown and at an erasure only: it takes no place, has no directory and no preparation deadline, and its "push started" is
 * the moment its one request is sent.
 *
 * One object on `globalThis` holds the runs, because the custom server bundle and the Next bundle load separate copies of
 * this module (precedent: `workspace-reap-guard.ts`). The run's own uuid, the one in its directory name, is its only key; user,
 * conversation and workspace are fields that an end event matches on, and one event ends EVERY run that matches.
 *
 * Why not the session's `AbortController`: in the cc path it fires only while a Bash question is open or when the write
 * lease is lost, so Stop and a session end would not reach a push that is still preparing.
 *
 * A push that has started is never ended by an event: its outcome would be unknown. `signal` therefore never reaches the
 * push child, and `markPushStarted` is the one place where "not ended" and "started" are decided together.
 *
 * The registry is per process. An event handled on another host reaches a run only through the repository check that runs
 * just before the token is minted.
 */
import { randomUUID } from "node:crypto";

import { isWorkspaceBeingReaped } from "./workspace-reap-guard";

const MIB = 1024 * 1024;
const GIB = 1024 * MIB;

/** The limits of an approved push that the tests and the records refer to. The tests import it; `PrepareOverrides` lowers single values there. */
export const APPROVED_PUSH_LIMITS = {
  /** Bytes read from the workspace store (an object found loose and packed counts twice). */
  maxBytes: 2 * GIB,
  /** Directory entries read. */
  maxEntries: 250_000,
  /** Objects announced by the copied packs plus loose files. Just under the largest count measured in the product image; see ADR-309. */
  maxObjects: 740_000,
  /** Free space that must remain, counted against what every running copy still has to import. */
  freeReserveBytes: GIB,
  /** How often the free space is read during a copy, in bytes of disk space (a small file counts as a whole block). */
  checkpointBytes: 64 * MIB,
  /** `prlimit --data` of every git child that has no token. */
  childDataBytes: 512 * MIB,
  /** Added to the copied bytes for `index-pack --max-input-size` (a delta may be stored whole) and for the free space a run promises. */
  importSlackBytes: 512 * MIB,
  /** From the first open of the workspace to the repository check, in all. */
  prepareMs: 240_000,
  /** The installation token request. */
  mintMs: 60_000,
  /** The push child. */
  pushMs: 120_000,
  /** The wait for a place. */
  queueMs: 300_000,
  /** After SIGKILL, how long a child is waited for. */
  killWaitMs: 2_000,
  /** Runs that prepare at the same time in this process. */
  maxPreparing: 2,
} as const;

/** Where a run is. Closed: it goes into the log line and the events. */
export type ApprovedPushPhase = "queue" | "copy" | "commit" | "import" | "closure" | "repo_check" | "mint" | "push";

/** What ended a run. Closed: it goes into the log line and the events. */
export type ApprovedPushEndedBy =
  | "stop"
  | "session_end"
  | "account_erased"
  | "member_change"
  | "repo_disconnected"
  | "workspace_erased"
  | "lease_lost"
  | "shutdown";

export interface ApprovedPushEndCause {
  readonly endedBy: ApprovedPushEndedBy;
  /** The close reason of a `session_end` (a closed word of the caller). */
  readonly closeReason?: string;
}

/** Why an approved push was refused before it ran. Closed: tag, fingerprint and log field. */
export type ApprovedPushRefusalReason =
  | "sha_invalid"
  | "git_dir_not_plain"
  | "object_store_redirect"
  | "shallow_invalid"
  | "commit_absent"
  | "object_closure_incomplete"
  | "object_store_too_large"
  | "disk_reserve"
  | "prepare_timeout"
  | "object_import_failed"
  | "setup_failed"
  | "env_path_unsafe"
  | "repo_changed"
  | "repo_unverified";

/** A refusal before the push ran. The message is static; `detail` is an errno or another closed word, never a path. */
export class ApprovedPushRefusal extends Error {
  constructor(
    readonly reason: ApprovedPushRefusalReason,
    readonly detail?: string,
    readonly stage?: ApprovedPushPhase,
  ) {
    super("Approved push was refused before it ran");
    this.name = "ApprovedPushRefusal";
  }
}

/** The run was ended (Stop, session end, erasure, ...) before its push started. */
export class ApprovedPushEndedError extends Error {
  readonly endedBy: ApprovedPushEndedBy;
  readonly closeReason: string | undefined;
  constructor(
    cause: ApprovedPushEndCause,
    readonly phase: ApprovedPushPhase,
  ) {
    super("Approved push was ended before it started");
    this.name = "ApprovedPushEndedError";
    this.endedBy = cause.endedBy;
    this.closeReason = cause.closeReason;
  }
}

/** The fields an end event may name. At least one must be a non-empty string, else nothing matches. */
export interface ApprovedPushMatch {
  readonly userId?: string;
  readonly conversationId?: string;
  readonly workspaceId?: string;
}

class Run {
  readonly id = randomUUID();
  readonly startedAt = Date.now();
  readonly userId: string;
  readonly conversationId: string;
  readonly workspaceId: string;
  /** Bytes and objects found in the workspace's store so far, for the log line and the promised bytes. */
  copiedBytes = 0;
  copiedObjects = 0;
  /** A size limit was more than half used: a timeout then says that trying again will not help. */
  overHalf = false;
  /** Set by the owner of the log line; called once, synchronously, at shutdown. */
  onShutdown: (() => void) | undefined;

  private current: ApprovedPushPhase = "queue";
  private enteredAt = performance.now();
  private readonly spentMs: Partial<Record<ApprovedPushPhase, number>> = {};
  private readonly controller = new AbortController();
  private endedError: ApprovedPushEndedError | undefined;
  private started = false;
  private promised = 0;
  private hasProcessPlace = false;
  private hasHolderPlace = false;
  private finished = false;
  private waiting: { grant: () => void; leave: (err: unknown) => void } | undefined;
  private deadline: ReturnType<typeof setTimeout> | undefined;
  private readonly settledPromise: Promise<void>;
  private settle!: () => void;

  constructor(m: Required<ApprovedPushMatch>) {
    this.userId = m.userId;
    this.conversationId = m.conversationId;
    this.workspaceId = m.workspaceId.toLowerCase();
    this.settledPromise = new Promise((r) => (this.settle = r));
  }

  /** Where the run is. Setting it closes the time of the stage before. */
  get phase(): ApprovedPushPhase {
    return this.current;
  }
  set phase(next: ApprovedPushPhase) {
    const now = performance.now();
    this.spentMs[this.current] = (this.spentMs[this.current] ?? 0) + (now - this.enteredAt);
    this.enteredAt = now;
    this.current = next;
  }
  /** Whole milliseconds per stage up to now; a stage the run never reached is absent. */
  stageTimes(): Readonly<Partial<Record<ApprovedPushPhase, number>>> {
    this.phase = this.current;
    const out: Partial<Record<ApprovedPushPhase, number>> = {};
    for (const [k, v] of Object.entries(this.spentMs)) out[k as ApprovedPushPhase] = Math.round(v); // keys were written as phases
    return out;
  }

  /** Aborted by an end event or by the preparation deadline. It never reaches the push child. */
  get signal(): AbortSignal {
    return this.controller.signal;
  }
  get ended(): ApprovedPushEndedError | undefined {
    return this.endedError;
  }
  get pushStarted(): boolean {
    return this.started;
  }
  get settled(): Promise<void> {
    return this.settledPromise;
  }
  get promisedBytes(): number {
    return this.promised;
  }

  /** What to report for `err`: an end event wins, then the deadline, then `err` itself. */
  failure(err: unknown): unknown {
    return this.endedError ?? (this.controller.signal.aborted ? this.controller.signal.reason : err);
  }

  /** Waits for a process-wide place and for the one place of this workspace and of this user, in order of arrival. */
  waitForPlace(): Promise<void> {
    return new Promise((resolve, reject) => {
      if (this.endedError) return reject(this.endedError);
      const timer = setTimeout(
        () => this.waiting?.leave(new ApprovedPushRefusal("prepare_timeout", undefined, "queue")),
        APPROVED_PUSH_LIMITS.queueMs,
      );
      const done = (then: () => void) => {
        clearTimeout(timer);
        this.waiting = undefined;
        const i = state.queue.indexOf(this);
        if (i >= 0) state.queue.splice(i, 1);
        then();
      };
      this.waiting = {
        grant: () => {
          this.hasProcessPlace = true;
          this.hasHolderPlace = true;
          done(resolve);
        },
        leave: (err) => done(() => reject(err)),
      };
      state.queue.push(this);
      serveQueue();
    });
  }

  /** @internal one step of `serveQueue`. */
  grantIfFree(): void {
    let preparing = 0;
    for (const r of state.runs.values()) {
      if (r.hasProcessPlace) preparing++;
      if (r.hasHolderPlace && (r.workspaceId === this.workspaceId || r.userId === this.userId)) return;
    }
    if (preparing < APPROVED_PUSH_LIMITS.maxPreparing) this.waiting?.grant();
  }

  /** The store is sealed: the process-wide place and the promised bytes go back. Idempotent. */
  releaseProcessPlace(): void {
    this.promised = 0;
    if (!this.hasProcessPlace) return;
    this.hasProcessPlace = false;
    serveQueue();
  }

  /** The bytes this run may still write in its import. */
  promise(bytes: number): void {
    this.promised = bytes;
  }

  /** One deadline for everything from the copy to the repository check; it names the stage it fired in. */
  startPreparation(): void {
    this.deadline = setTimeout(() => {
      this.controller.abort(new ApprovedPushRefusal("prepare_timeout", undefined, this.phase));
    }, APPROVED_PUSH_LIMITS.prepareMs);
  }
  stopPreparation(): void {
    clearTimeout(this.deadline);
    this.deadline = undefined;
  }

  /** The last check before the push child: throws when the run was ended, else from here on no event ends it. */
  markPushStarted(): void {
    if (this.controller.signal.aborted) throw this.failure(undefined);
    this.started = true;
    this.phase = "push";
  }

  /** @internal the first cause stays; a started push is left alone. */
  end(cause: ApprovedPushEndCause): boolean {
    if (this.started || this.finished || this.endedError) return false;
    this.endedError = new ApprovedPushEndedError(cause, this.phase);
    this.controller.abort(this.endedError);
    this.waiting?.leave(this.endedError);
    return true;
  }

  /** The run is over and its directory is gone (or its removal failed). Gives everything back. Idempotent. */
  finish(): void {
    if (this.finished) return;
    this.finished = true;
    this.stopPreparation();
    this.promised = 0;
    this.hasProcessPlace = false;
    this.hasHolderPlace = false;
    state.runs.delete(this.id);
    this.settle();
    serveQueue();
  }
}

/** One approved push of this process. Created by `beginApprovedPushRun`, given back by `finish()` in a `finally`. */
export type ApprovedPushRun = Run;

interface RunsState {
  readonly runs: Map<string, Run>;
  readonly queue: Run[];
  shuttingDown: boolean;
}
const RUNS_KEY = Symbol.for("soleur.approvedPushRuns");
const g = globalThis as typeof globalThis & { [RUNS_KEY]?: RunsState };
const state: RunsState = (g[RUNS_KEY] ??= { runs: new Map(), queue: [], shuttingDown: false });

/** A run whose workspace or user holds a place waits, but does not block the ones behind it. */
function serveQueue(): void {
  for (const run of [...state.queue]) run.grantIfFree();
}

/**
 * Registers a run. Throws `ApprovedPushEndedError` when the server is shutting down or the workspace is being erased:
 * the approval is spent either way, and the caller reports it like any other ended run.
 */
export function beginApprovedPushRun(m: Required<ApprovedPushMatch>): ApprovedPushRun {
  if (state.shuttingDown) throw new ApprovedPushEndedError({ endedBy: "shutdown" }, "queue");
  if (isWorkspaceBeingReaped(m.workspaceId)) throw new ApprovedPushEndedError({ endedBy: "workspace_erased" }, "queue");
  const run = new Run(m);
  state.runs.set(run.id, run);
  return run;
}

function matching(m: ApprovedPushMatch): Run[] {
  const workspaceId = m.workspaceId?.toLowerCase();
  if (!m.userId && !m.conversationId && !workspaceId) return [];
  return [...state.runs.values()].filter(
    (r) =>
      (!m.userId || r.userId === m.userId) &&
      (!m.conversationId || r.conversationId === m.conversationId) &&
      (!workspaceId || r.workspaceId === workspaceId),
  );
}

/** Ends every matching run whose push has not started. Returns how many were ended. */
export function endApprovedPushRuns(m: ApprovedPushMatch, cause: ApprovedPushEndCause): number {
  return matching(m).filter((r) => r.end(cause)).length;
}

/** Waits until every matching run has settled, a started push included. `false` when one is left at `maxMs`. */
export async function waitForApprovedPushRuns(m: ApprovedPushMatch, maxMs: number): Promise<boolean> {
  const runs = matching(m);
  if (runs.length === 0) return true;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<false>((r) => (timer = setTimeout(() => r(false), maxMs)));
  try {
    return await Promise.race([Promise.all(runs.map((r) => r.settled)).then(() => true as const), late]);
  } finally {
    clearTimeout(timer);
  }
}

/** Every live run, for the reaper and the wait at shutdown. */
export function liveApprovedPushRuns(): readonly ApprovedPushRun[] {
  return [...state.runs.values()];
}

/** True while the run with this uuid is registered: the reaper leaves its directory alone. */
export function isApprovedPushRunLive(id: string): boolean {
  return state.runs.has(id);
}

/** Bytes that all running copies may still write in their import. */
export function promisedApprovedPushBytes(): number {
  let sum = 0;
  for (const r of state.runs.values()) sum += r.promisedBytes;
  return sum;
}

/**
 * First thing at SIGTERM, synchronous: no run starts from here on, preparing runs end with the cause `shutdown`, and every
 * run reports itself once (the process may be gone before its own `finally` runs).
 */
export function beginApprovedPushShutdown(): void {
  if (state.shuttingDown) return;
  state.shuttingDown = true;
  for (const run of [...state.runs.values()]) {
    run.end({ endedBy: "shutdown" });
    try {
      run.onShutdown?.();
    } catch {
      // One report that throws must not cost the others theirs.
    }
  }
}

/** Test-only: forget every run, waiter and the shutdown mark. */
export function __resetApprovedPushRunsForTests(): void {
  for (const r of [...state.runs.values()]) r.finish();
  state.queue.length = 0;
  state.shuttingDown = false;
}
