// KB Concierge document-context resolver. Mirrors the legacy
// `agent-runner.ts § "Inject artifact context"` injection (~lines 590-635
// in that file): caller-provided content wins; PDFs get a Read directive
// (no body read); text files are read server-side under the
// workspace-validation guard.
//
// Extracted from `cc-dispatcher.ts` so the orchestration layer doesn't
// own filesystem responsibilities on top of SDK Query construction, MCP
// wiring, BYOK token resolution, bash-approval, and rate-limiting. The
// cc-dispatcher's `realSdkQueryFactory` re-imports `fetchUserWorkspacePath`
// from this module so the document resolver and the agent sandbox cwd share
// one source of truth for the active-workspace path.

import path from "path";

import * as Sentry from "@sentry/nextjs";
import {
  getFreshTenantClient,
  RuntimeAuthError,
} from "@/lib/supabase/tenant";
import { createChildLogger } from "./logger";
import { reportSilentFallback, mirrorWithDebounce } from "./observability";
import { resolveActiveWorkspacePath } from "./workspace-resolver";
import { readKbFile } from "./kb-open";
import { isPathInWorkspace } from "./sandbox";
import {
  extractPdfText,
  extractPdfOutline,
  CONCIERGE_TEXT_TIMEOUT_MS,
  MAX_OPENED_PDF_BYTES,
  PDF_FEATURE_TAGS,
  type ChapterIndex,
  type PdfExtractErrorClass,
  type PdfTextExtractResult,
} from "./pdf-text-extract";
import { PdfReadWaitError, withPdfReadSlot } from "./pdf-read-slots";
import { pdfDigest } from "./pdfjs-input";
import { hashUserIdValue } from "./userid-pseudonymize";

const log = createChildLogger("kb-document-resolver");

/** The pages (1-based, from page 1) whose text is in `documentContent`. */
export interface OpeningPages {
  last: number;
  /** The text stops inside `last`. */
  partial: boolean;
}

/**
 * What is known about a PDF besides its text. `openingPages` is there when the text was cut. `chapters` never comes without the
 * hash of the bytes they were read from: the runner reads the file again for each chapter, and must see that it is the same one.
 */
export type DocumentExtractMeta = {
  numPages?: number;
  /** Label the outline and chapter text as data in the prompt (#10194). Set by the dispatcher from the flag, never by the resolver. */
  labelAsData?: boolean;
} & (
  | { openingPages: OpeningPages; chapters: ChapterIndex[]; sha256: string }
  | { openingPages?: OpeningPages; chapters?: undefined; sha256?: undefined }
);

/** Per-conversation cap on inlined document body. Mirrors the legacy
 *  `agent-runner.ts MAX_INLINE_BYTES` (~12-15K tokens). Source of truth
 *  for the cc path. */
export const CONCIERGE_INLINE_CAP_BYTES = 50_000;

/** Cap on the text of one chapter in the leader path (`agent-runner.ts`). */
export const FULL_TEXT_CAP_BYTES = 5 * 1024 * 1024;

// PR-C §2.7 (#3244): module-level service-role lazy singleton retired;
// `getFreshTenantClient(userId)` has its own per-userId TTL cache, so
// per-call mint cost is bounded.

/**
 * Resolve the on-disk workspace path the Concierge document resolver and the
 * agent sandbox cwd should operate against.
 *
 * ADR-044 (#4543) cutover: this resolves the caller's ACTIVE workspace
 * (`<WORKSPACES_ROOT>/<active_workspace_id>`, computed) — the SAME source the
 * UI KB file tree renders from (`resolveActiveWorkspaceKbRoot`). It no longer
 * reads the legacy `users.workspace_path` column, which is stale/empty for
 * invited members and for users provisioned after the `users → workspaces`
 * relocation — the divergence that left the agent blind to the document the
 * user has open (agent-native parity bug). The membership self-heal inside
 * `resolveActiveWorkspacePath` fails closed to the solo workspace (never a
 * sibling), preserving cross-workspace read containment.
 *
 * No value cache: unlike the legacy column (immutable per user), the active
 * workspace can change within a session (workspace switch), so a userId-keyed
 * memo would serve a stale path after a switch. The underlying reads are a
 * single indexed `user_session_state` lookup (+ one membership probe only when
 * the active workspace is non-solo), and `getFreshTenantClient` already TTL-
 * caches the client itself.
 *
 * RLS: the tenant client scopes `user_session_state` to `auth.uid() = user_id`.
 * `RuntimeAuthError` from `getFreshTenantClient` is the load-bearing "workspace
 * not provisioned" signal; callers catch it and mirror via
 * `reportSilentFallback`.
 */
export async function fetchUserWorkspacePath(
  userId: string,
  // ADR-044 PR-1: the dispatch path resolves `resolveActiveWorkspace` ONCE and
  // threads the membership-verified id here so the agent CWD keys to the SAME
  // workspace as the repo/install consumers + the self-heal (no second divergent
  // resolve — the #4767 clone-target divergence this PR kills). Omitted by the
  // non-dispatch readers (leader/ws-handler), which resolve their own.
  preResolvedActiveWorkspaceId?: string,
): Promise<string> {
  let tenant;
  try {
    tenant = await getFreshTenantClient(userId);
  } catch (err) {
    if (err instanceof RuntimeAuthError) {
      throw new Error("Workspace not provisioned", { cause: err });
    }
    throw err;
  }
  return resolveActiveWorkspacePath(userId, tenant, preResolvedActiveWorkspaceId);
}

/**
 * Test seam retained for import-site stability. The per-process workspace-path
 * value cache was removed in the ADR-044 cutover (the active workspace is
 * mutable per session), so there is nothing to drain — this is now a no-op.
 * Kept so the document-resolver test suite that calls it between cases keeps
 * compiling without a cross-file sweep.
 */
export function _resetWorkspacePathCacheForTests(): void {
  // no-op — value cache removed (see fetchUserWorkspacePath doc-comment).
}

/** For a PDF whose text was cut: which pages it has and, when the table of contents is usable, the chapters (#14980). */
async function longPdfMeta(userId: string, buffer: Buffer, text: PdfTextExtractResult, waitedMs: number): Promise<DocumentExtractMeta> {
  const outline = await extractPdfOutline(buffer, { userId });
  if (!outline.ok && outline.reason === "parse_error") {
    mirrorWithDebounce(
      null,
      {
        feature: PDF_FEATURE_TAGS.CONCIERGE,
        op: "extractPdfOutline",
        message: "the table of contents of a PDF could not be read, although its text could",
        extra: { userId, errorName: outline.errorName },
      },
      userId,
      "extractPdfOutline.parse_error",
    );
  }
  // A normal event, not a fault. At level warn because the log shipper drops info lines (`app_container_warn_filter` in
  // infra/vector.toml). An id and numbers only: no title, file name or text.
  log.warn(
    {
      userIdHash: hashUserIdValue(userId),
      pages: text.pageCount,
      megabytes: Math.round(buffer.length / 2 ** 20),
      outcome: outline.ok ? "chapters" : outline.reason,
      entries: outline.ok ? outline.outline.length : (outline.entries ?? 0),
      dropped: outline.dropped ?? 0,
      full: outline.ok && outline.full,
      errorName: outline.ok ? undefined : outline.errorName,
      lastPage: text.lastPage,
      textChars: text.text.length,
      timedOut: text.timedOut,
      waitedMs,
    },
    "long-pdf",
  );
  const pages = { numPages: text.pageCount, openingPages: { last: text.lastPage, partial: text.lastPagePartial } };
  if (!outline.ok) return pages;
  return { ...pages, chapters: outline.outline, sha256: pdfDigest(buffer) };
}

/**
 * Resolve a KB document's context for the Concierge system prompt.
 *
 * Returns an empty object on path-traversal rejection or on a path that
 * escapes the `knowledge-base/` subtree. Read errors degrade gracefully
 * to a kind-only result so the runner injects an instruction-shaped
 * Read directive without the body.
 */
export async function resolveConciergeDocumentContext(args: {
  userId: string;
  contextPath: string | null | undefined;
  providedContent?: string | null;
}): Promise<{
  artifactPath?: string;
  documentKind?: "pdf" | "text";
  documentContent?: string;
  /**
   * Set when the in-process PDF extractor returned a typed failure
   * (`oversized_buffer | lazy_import_failed | encrypted | corrupted |
   * parse_error | empty_text | read_failed`). Threaded into the runner so
   * the system prompt picks the correct directive factory (gated /
   * unreadable). Never `too_many_pages`: that is the leader's (#14980).
   */
  documentExtractError?: PdfExtractErrorClass;
  /** Set when the text of a PDF was cut: the pages it has and, with a usable table of contents, its chapters. */
  documentExtractMeta?: DocumentExtractMeta;
}> {
  const { userId, contextPath, providedContent } = args;
  if (!contextPath || contextPath.length === 0) return {};

  // Defense-in-depth: scope every Concierge document read to the
  // `knowledge-base/` subtree even though `isPathInWorkspace` already
  // blocks parent-traversal. Without this guard, a UI bug (or malicious
  // client) could request `attachments/<otherConvId>/secret.txt`,
  // `.git/**`, or any other workspace-relative file via a Concierge
  // start_session — `validateConversationContext` only blocks `..` /
  // null-bytes, while `validateContextPath` (used for `resumeByContextPath`)
  // already enforces the same prefix. This brings the two paths to parity.
  if (!contextPath.startsWith("knowledge-base/")) {
    return {};
  }

  const isPdf = contextPath.toLowerCase().endsWith(".pdf");
  // Caller-provided content wins (legacy parity). Skip the read entirely.
  if (providedContent && providedContent.length > 0) {
    if (isPdf) {
      // PDFs aren't usefully inlined as text; let the agent Read it.
      return { artifactPath: contextPath, documentKind: "pdf" };
    }
    return {
      artifactPath: contextPath,
      documentKind: "text",
      documentContent: providedContent.slice(0, CONCIERGE_INLINE_CAP_BYTES),
    };
  }

  let workspacePath: string;
  try {
    workspacePath = await fetchUserWorkspacePath(userId);
  } catch (err) {
    // Per `cq-silent-fallback-must-mirror-to-sentry`: a missing workspace
    // path here means a degraded Concierge experience (no document body
    // injected) and we MUST be able to see this in Sentry.
    reportSilentFallback(err, {
      feature: "kb-concierge-context",
      op: "fetchUserWorkspacePath",
      extra: { userId, pathBasename: path.basename(contextPath) },
    });
    // Surface the path AND the kind so the runner emits the correct
    // assertive directive (gated PDF Read vs text Read). Without the kind,
    // emitConciergeDocumentResolutionBreadcrumb fires its suspicious-skip
    // warning on a path that's actually well-formed — just unfetchable.
    return {
      artifactPath: contextPath,
      documentKind: isPdf ? "pdf" : "text",
    };
  }

  const fullPath = path.join(workspacePath, contextPath);
  if (!isPathInWorkspace(fullPath, workspacePath)) {
    // Path-traversal attempt — drop the path entirely (do not leak it
    // back into the prompt) and fall through to the bare router prompt.
    return {};
  }
  // The same rule as for the page that shows this document.
  const readDocument = () => readKbFile(path.join(workspacePath, "knowledge-base"), path.relative("knowledge-base", contextPath));

  if (isPdf) {
    // #3338 — server-side PDF text extraction. Read raw bytes (NOT utf-8)
    // and hand to the in-process pdfjs-dist parser. On success, inline the
    // body via documentContent so the agent never has to call Read (which
    // is the proximate cause of the apt-get/find Bash modal cascade). On
    // failure, fall through to the existing Read-directive branch and
    // mirror to Sentry so operators see the failure class.
    let waitedMs = 0;
    try {
      const { result, meta } = await withPdfReadSlot(async () => {
        const buffer = await readDocument();
        const result = await extractPdfText(buffer, CONCIERGE_INLINE_CAP_BYTES, {
          featureTag: PDF_FEATURE_TAGS.CONCIERGE,
          maxBytes: MAX_OPENED_PDF_BYTES,
          timeoutMs: CONCIERGE_TEXT_TIMEOUT_MS,
          reportExtra: { userId },
        });
        const cut = !("error" in result) && result.truncated;
        return { result, meta: cut ? await longPdfMeta(userId, buffer, result, waitedMs) : undefined };
      }, (ms) => {
        waitedMs = ms;
      });
      // #3338 Phase 5.1 — observability breadcrumb. Captures the extractor's
      // outcome on every cold-Query construction so operators can correlate
      // PDF-summary-quality with extraction shape (page count, truncation,
      // body size). PII redaction: log basename only — KB paths can carry
      // user-identifying directory hierarchy. The 2026-05-06 follow-up adds
      // `errorClass` so a future Sentry event names the failure class
      // directly without breadcrumb hunting.
      if ("error" in result) {
        // Extraction failed (over 40 MB, corrupted, encrypted, lazy-import
        // failure, parse error, OR empty_text). Mirror to Sentry tagged with
        // the failure class so operators see WHICH shape fired without
        // parsing breadcrumbs. `empty_text` gets a distinct `op` so
        // Hypothesis B (scanned PDFs) is filterable from Hypothesis A
        // (oversized) in the Sentry UI.
        Sentry.addBreadcrumb({
          category: "cc-pdf-extractor",
          message: "extractPdfText completed",
          level: "info",
          data: {
            ok: false,
            errorClass: result.error,
            pageCount: result.pageCount ?? null,
            truncated: null,
            textBytes: 0,
            pathBasename: path.basename(contextPath),
          },
        });
        const op =
          result.error === "empty_text"
            ? "extractPdfText.empty_text"
            : "extractPdfText";
        // #3369: route through mirrorWithDebounce so a misconfigured prod
        // looping on the same PDF for one user cannot flood Sentry. The
        // 5-min TTL key is `${userId}:extractPdfText.${result.error}`, with
        // `timed_out` for a read that was stopped by its limit —
        // distinct per failure class so empty_text vs oversized_buffer
        // are observable independently.
        mirrorWithDebounce(
          new Error(`extractPdfText ${result.error}`),
          {
            feature: "kb-concierge-context",
            op,
            extra: {
              userId,
              pathBasename: path.basename(contextPath),
              errorClass: result.error,
              timedOut: result.timedOut === true,
              waitedMs,
              ...(result.pageCount !== undefined
                ? { pageCount: result.pageCount }
                : {}),
            },
          },
          userId,
          `extractPdfText.${result.timedOut ? "timed_out" : result.error}`,
        );

        return {
          artifactPath: contextPath,
          documentKind: "pdf",
          documentExtractError: result.error,
        };
      }
      Sentry.addBreadcrumb({
        category: "cc-pdf-extractor",
        message: "extractPdfText completed",
        level: "info",
        data: {
          ok: true,
          errorClass: null,
          pageCount: result.pageCount,
          truncated: result.truncated,
          textBytes: result.text.length,
          pathBasename: path.basename(contextPath),
        },
      });
      if (result.text.length > 0) {
        return {
          artifactPath: contextPath,
          documentKind: "pdf",
          documentContent: result.text,
          ...(meta ? { documentExtractMeta: meta } : {}),
        };
      }
      // Unreachable under the current extractor contract: an empty text
      // body is now classified as `{ error: "empty_text" }` upstream and
      // handled in the failure branch above. Keep this terminal return as
      // a tight type-narrowing guard so a future contract regression
      // (extractor reverts to returning `{ text: "" }` on success) cannot
      // produce a literal-undefined `documentContent`.
      return { artifactPath: contextPath, documentKind: "pdf" };
    } catch (err) {
      // 2026-05-06 follow-up to #3353 — Bug B in plan
      // 2026-05-06-fix-sidebar-pdf-summarize-out-of-boundary-plan.md.
      // Pre-fix this catch returned a bare `{ artifactPath, documentKind:
      // "pdf" }` (no `documentExtractError`), which routed the runner to
      // `buildPdfGatedDirective`. The agent then called
      // `Read({ file_path: contextPath })` with a workspace-relative
      // path; the sandbox-hook resolved it against the Next.js process
      // CWD, denied with "outside workspace boundary", and the model
      // paraphrased that to the end user (#3376 reproduction).
      //
      // Surface the typed `read_failed` class so the runner picks
      // `buildPdfUnreadableDirective` (content-grounded "I can't read
      // this PDF" reply) instead. Mirror to Sentry per
      // `cq-silent-fallback-must-mirror-to-sentry` — `read_failed` IS
      // alarming when it fires (real upload-vs-context_path drift).
      const errno = (err as NodeJS.ErrnoException)?.code ?? null;
      const basename = path.basename(contextPath);
      Sentry.addBreadcrumb({
        category: "cc-pdf-extractor",
        message: "readFile failed before extractPdfText",
        level: "warning",
        data: {
          ok: false,
          errorClass: "read_failed",
          errno,
          pathBasename: basename,
        },
      });
      // Per `cq-silent-fallback-must-mirror-to-sentry`'s "first-time
      // 404" exemption (perf review #3384 P2-1): an ENOENT here is the
      // expected "user deleted/renamed the file while sidebar was open"
      // case — it produces a graceful `read_failed` reply, not a
      // production incident. Keep the breadcrumb (free, in-process) so
      // an event captured later in the same scope retains the context;
      // skip the Sentry event so a deletion sweep doesn't quota-storm.
      // EACCES / EIO / EBUSY etc. ARE alarming and still mirror.
      if (errno !== "ENOENT") {
        // #3369: debounce per `${userId}:extractPdfText.read_failed` so a
        // misconfigured prod retrying the same unreadable PDF cannot
        // flood Sentry.
        mirrorWithDebounce(
          err,
          {
            feature: "kb-concierge-context",
            op: "extractPdfText.readFile",
            extra: {
              userId,
              pathBasename: basename,
              errorClass: "read_failed",
              errno,
              waitedMs,
            },
          },
          userId,
          // Apart, because a crowd must not hide a file that cannot be read, or the other way round.
          err instanceof PdfReadWaitError ? "extractPdfText.no_place" : "extractPdfText.read_failed",
        );
      }
      return {
        artifactPath: contextPath,
        documentKind: "pdf",
        documentExtractError: "read_failed",
      };
    }
  }

  try {
    const content = (await readDocument()).toString("utf-8");
    if (content.length <= CONCIERGE_INLINE_CAP_BYTES) {
      return {
        artifactPath: contextPath,
        documentKind: "text",
        documentContent: content,
      };
    }
    // Too large to inline — let the agent Read it directly.
    return { artifactPath: contextPath, documentKind: "text" };
  } catch (err) {
    // 2026-05-06 follow-up to #3353 — text-file twin of Bug B.
    // Pre-fix this catch returned `{ artifactPath, documentKind: "text" }`
    // which routed the runner to a text Read directive injecting the
    // workspace-relative path; the agent's Read attempt tripped the same
    // sandbox-deny path Bug A1+A2 covered for PDFs. Drop to no-context
    // (`{}`) instead — the runner emits the bare router prompt and the
    // model produces a generic "I can't find that document" reply
    // without leaking sandbox internals. Text files don't have an
    // apt-get-cascade analog, so a parallel `text_read_failed` directive
    // would be ROI-negative.
    reportSilentFallback(err, {
      feature: "kb-concierge-context",
      op: "readFile",
      // PII redaction: KB paths can carry user-identifying data
      // (`knowledge-base/customers/jane-doe.md`). Default Sentry
      // scrubbing matches on field NAMES (password / email / ssn) — it
      // does NOT scrub a `path` value. Log only the basename so the
      // failure is traceable without leaking the directory hierarchy.
      extra: {
        userId,
        pathBasename: path.basename(contextPath),
        errno: (err as NodeJS.ErrnoException)?.code ?? null,
      },
    });
    return {};
  }
}
