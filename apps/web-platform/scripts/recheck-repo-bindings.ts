#!/usr/bin/env bun
// scripts/recheck-repo-bindings.ts
//
// Read-only post-deploy re-check for the authorization hardening on the
// repo-setup path. Delegates to the shared read-only core in
// `server/repo-binding-recheck.ts` (which runs `checkBindingAuthority` with
// owner/repo from `parseGithubOwnerRepoStrict` against every workspace whose
// repo_url and github_installation_id are both set). A binding PASSES when any
// of its owners yields `owned` with the stored installation id.
//
// Output contract:
//   - stdout: exactly `TOTAL=<n> PASS=<n> FAIL=<n> INDETERMINATE=<n>`, plus
//     ` LIMIT=<n>` on a --limit run. Counts only, never ids, logins or URLs.
//   - per-binding lines (hashed workspace id, class, INDETERMINATE stage) go
//     only to --detail-out <path>: a new file under the OS temp directory,
//     created exclusively with mode 0600, first line "delete by <date>".
//   - exit 0: TOTAL > 0, no limit (FAIL > 0 still exits 0: counts are data).
//     exit 1: a precondition or argument failure, or TOTAL == 0.
//     exit 2: the App-JWT preflight failed (APP_AUTH=failed) or the selection
//     read failed (SELECT=failed). exit 3: a --limit run. exit 4: a crash.
//
// Nothing is written to the database, a repository or an installation,
// whatever the outcome (Guard 1, test/recheck-repo-bindings.test.ts). The
// installation-token mints inside the shipped helpers are the only POSTs.
//
// Usage (from apps/web-platform):
//   DETAIL="$(mktemp -d)/recheck-detail.txt"
//   doppler run -p soleur -c dev -- env LOG_LEVEL=silent NODE_ENV=production \
//     SENTRY_DSN= NODE_NO_WARNINGS=1 \
//     bun scripts/recheck-repo-bindings.ts --limit 5 --detail-out "$DETAIL"

import { openSync, writeSync, closeSync, realpathSync } from "node:fs";
import { dirname, resolve, sep } from "node:path";
import { tmpdir } from "node:os";
import { checkBindingAuthority } from "@/server/reachable-installations";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import { checkAppAuth } from "@/server/github-app";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import { createServiceClient } from "@/lib/supabase/service";
import {
  runRepoBindingRecheck,
  type BindingVerdict,
} from "@/server/repo-binding-recheck";

const DETAIL_RETENTION_DAYS = 30;

function formatBindingVerdict(verdict: BindingVerdict): string {
  switch (verdict.verdict) {
    case "PASS":
      return "PASS";
    case "FAIL":
      return `FAIL ${verdict.cls}`;
    case "INDETERMINATE":
      return `INDETERMINATE ${verdict.stage}`;
    default: {
      const unreachable: never = verdict;
      return unreachable;
    }
  }
}

type ServiceClient = ReturnType<typeof createServiceClient>;

export interface RecheckDeps {
  createServiceClient: () => ServiceClient;
  checkAppAuth: () => Promise<boolean>;
  checkBindingAuthority: typeof checkBindingAuthority;
  parseGithubOwnerRepoStrict: typeof parseGithubOwnerRepoStrict;
  hashUserIdValue: typeof hashUserIdValue;
  tmpdir: () => string;
  now: () => Date;
}

export const defaultDeps: RecheckDeps = {
  createServiceClient,
  checkAppAuth: () => checkAppAuth("customer"),
  checkBindingAuthority,
  parseGithubOwnerRepoStrict,
  hashUserIdValue,
  tmpdir,
  now: () => new Date(),
};

export interface MainArgs {
  argv: string[];
  env: Record<string, string | undefined>;
  stdout: { write: (chunk: string) => unknown };
  deps?: Partial<RecheckDeps>;
}

interface ParsedArgs {
  limit: number | null;
  detailOut: string | null;
}

function parseArgs(argv: string[]): ParsedArgs | null {
  let limit: number | null = null;
  let detailOut: string | null = null;
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i];
    const value = argv[i + 1];
    if (flag === "--limit") {
      if (value === undefined || !/^[0-9]+$/.test(value)) return null;
      const n = Number(value);
      if (!Number.isSafeInteger(n) || n < 1) return null;
      limit = n;
      i++;
    } else if (flag === "--detail-out") {
      if (value === undefined || value.length === 0) return null;
      detailOut = value;
      i++;
    } else {
      return null;
    }
  }
  return { limit, detailOut };
}

/** Open the detail file: its directory must resolve under the OS temp directory; never overwrite. */
function openDetailFile(path: string, tmp: string): number | null {
  try {
    const root = realpathSync(tmp);
    const dir = realpathSync(dirname(resolve(path)));
    if (dir !== root && !dir.startsWith(root + sep)) return null;
    return openSync(path, "wx", 0o600);
  } catch {
    return null;
  }
}

function deleteByLine(now: Date): string {
  const due = new Date(now.getTime() + DETAIL_RETENTION_DAYS * 24 * 60 * 60 * 1000);
  return `delete by ${due.toISOString().slice(0, 10)}\n`;
}

export async function main({ argv, env, stdout, deps: overrides }: MainArgs): Promise<number> {
  const deps: RecheckDeps = { ...defaultDeps, ...overrides };
  const emit = (line: string) => {
    stdout.write(line + "\n");
  };

  // Preconditions, before any read: no log line or Sentry event may carry a
  // per-binding detail, and the detail file's ids must be pseudonymous.
  if (env.LOG_LEVEL !== "silent" || (env.SENTRY_DSN ?? "") !== "") {
    emit("PRECONDITION=failed");
    return 1;
  }
  if (deps.hashUserIdValue("recheck-precondition") === "pepper_unset") {
    emit("PRECONDITION=failed");
    return 1;
  }
  const args = parseArgs(argv);
  if (!args) {
    emit("ARGS=invalid");
    return 1;
  }
  let detailFd: number | null = null;
  if (args.detailOut !== null) {
    detailFd = openDetailFile(args.detailOut, deps.tmpdir());
    if (detailFd === null) {
      emit("DETAIL_OUT=invalid");
      return 1;
    }
  }

  try {
    if (detailFd !== null) writeSync(detailFd, deleteByLine(deps.now()));

    if (!(await deps.checkAppAuth())) {
      emit("APP_AUTH=failed");
      return 2;
    }

    const service = deps.createServiceClient();
    const result = await runRepoBindingRecheck(
      {
        service,
        checkBindingAuthority: deps.checkBindingAuthority,
        parseGithubOwnerRepoStrict: deps.parseGithubOwnerRepoStrict,
        now: () => deps.now().getTime(),
      },
      {
        limit: args.limit,
        concurrency: 1,
        quiet: true,
        onVerdict:
          detailFd === null
            ? undefined
            : (row, verdict) => {
                writeSync(
                  detailFd,
                  `${deps.hashUserIdValue(row.id)} ${formatBindingVerdict(verdict)}\n`,
                );
              },
      },
    );

    if (result.status === "select-failed") {
      emit("SELECT=failed");
      return 2;
    }

    let summary = `TOTAL=${result.total} PASS=${result.pass} FAIL=${result.fail} INDETERMINATE=${result.indeterminate}`;
    if (args.limit !== null) summary += ` LIMIT=${args.limit}`;
    emit(summary);
    if (result.status === "empty-selection" || result.total === 0) return 1;
    return args.limit !== null ? 3 : 0;
  } finally {
    if (detailFd !== null) closeSync(detailFd);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  // A crash prints one fixed line: an error message could carry a URL or login.
  const crash = () => {
    process.stdout.write("RECHECK=crashed\n");
    process.exit(4);
  };
  process.on("uncaughtException", crash);
  process.on("unhandledRejection", crash);
  main({ argv: process.argv.slice(2), env: process.env, stdout: process.stdout }).then(
    (code) => process.exit(code),
    crash,
  );
}
