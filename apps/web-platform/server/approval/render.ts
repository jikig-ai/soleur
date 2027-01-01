/**
 * Approval card view model (#4672). Built ONLY from the canonical object (canonical.ts), the same object that is
 * hashed, so what the Owner reads cannot disagree with what is consumed (P6, Guard 1 mutation row 6). The function
 * takes one argument on purpose: no tool input, no preview text, no model prose can reach the card.
 *
 * Copy follows the operator-approved wireframe delta (knowledge-base/product/design/approvals, copy deck section C):
 * fixed verb phrases, fixed "Approve" label, a consequence line that says what the agent CAN do once released and
 * never claims an outcome. No value is truncated (a card never shows "+N more").
 */

import { isZeroCommitSha, vendRestTemplate, type CanonicalAction, type CanonicalValue, type VendCanonicalAction } from "./canonical";
import { CREDENTIAL_VEND_TOOL, GITHUB_PUSH_BRANCH_TOOL, GITHUB_TRIGGER_WORKFLOW_TOOL, MERGE_PULL_REQUEST_TOOL, isToolCallApprovalTool, type ApprovalRequiredName, type ApprovalToolName } from "./tools";
import { APPROVAL_COPY, AUTONOMOUS_CARD_COPY_PROVISIONAL as AUTONOMOUS, VEND_CARD_COPY as VEND, type VendWhat } from "@/lib/approval-copy";
import { revealInvisible } from "@/lib/approval-card-state";
import { isSupersededWorkflowAction } from "./superseded";
import { parseVendRestBody } from "./vend-rest-body";
import { mergeInboxPhrase, renderMergeView } from "./merge-view";
import type { ApprovalCardMergeView, ApprovalCardVendBody, ApprovalCardVendBodyEntry } from "@/lib/types";

export interface ApprovalViewRow {
  label: string;
  value: string;
  /** `block` = long free text (scrolls inside the card, never ellipsised); `code` = identifier-like. */
  kind: "text" | "code" | "block";
}

/** A run of title or warning text; `code` runs are bound values (a branch, a path) and render in a code font. */
export interface ApprovalViewSpan {
  text: string;
  code: boolean;
}

/** One destructive-action warning (frame 06): one block per risk, in the order the changes appear. */
export interface VendViewWarning {
  kind: "force-push" | "branch-delete";
  title: ApprovalViewSpan[];
  body: ApprovalViewSpan[];
  /** The force-push warning of an update whose history could not be confirmed (`fast_forward: "unknown"`, CTO F51). */
  note: string | null;
}

/** One git ref update, every bound value in full. */
export interface VendViewChange {
  chip: string;
  /** A non-fast-forward update, or one whose history could not be confirmed (CTO F51). */
  forcePush: boolean;
  /** The ref without `refs/heads/` (a ref outside `refs/heads/` keeps its full name). */
  branch: string;
  ref: string;
  old: string;
  new: string;
  oldNone: boolean;
  newNone: boolean;
}

/** A labelled row of the vend bound block. `lines` are shown in full; the card folds a long list behind an expand control. */
export interface VendViewRow {
  label: string;
  helper: string | null;
  lines: string[];
  /** Short set values (capabilities) on one wrapped line, separated by a dot. */
  inline: boolean;
  /** The REST method, shown as a chip before the path. */
  methodChip: string | null;
  notes: string[];
}

/** The credential vend card (#11637 PR-3a, AC-A6): built only from the hashed vend action. */
export interface VendView {
  kind: "git-push" | "rest";
  what: VendWhat;
  title: ApprovalViewSpan[];
  subLine: string;
  warnings: VendViewWarning[];
  changes: VendViewChange[];
  changesLabel: string | null;
  changesHelper: string | null;
  rows: VendViewRow[];
  /**
   * What a newer request is compared on (plan item 3): the repository, then the set of refs of a push (sorted, no duplicate,
   * CTO F59), or the repository, method and path of a request. Never the hash: an amended commit is a new hash for the same branch.
   */
  targets: string[];
  /** What a REST write posts, member by member (#13872). Present on every `rest` view, never on a push. */
  body?: ApprovalCardVendBody;
}

export interface ApprovalView {
  tool: ApprovalRequiredName;
  /** Card title: "Your agent wants to {verb phrase}". */
  title: string;
  verbPhrase: string;
  fields: ApprovalViewRow[];
  consequence: string;
  /**
   * "One-time · this exact {noun}" only where every part of the noun is bound by the hash (or pinned by the execution
   * grant); otherwise it names just what IS bound (see `Phrase.bound`).
   */
  singleUse: string;
  /** The request as one noun ("email", "commits"); the card's titles read it instead of parsing `singleUse`. */
  noun: string;
  approveLabel: "Approve" | "Approve merge";
  denyLabel: "Deny";
  /** Workspace autonomy changes what every future approval looks like, and so does a vend warning: danger-tinted card. */
  danger: boolean;
  /** Present exactly on a credential vend card: the card renders it instead of `fields`. */
  vend?: VendView;
  /** The same for a merge card (#14893). */
  merge?: ApprovalCardMergeView;
}

interface Phrase {
  verb: string;
  noun: string;
  /**
   * What the single-use line names when "this exact {noun}" would claim more than is bound: the approval binds
   * identifiers (a path, branch names, a workflow id, its branch or tag and the commit that name pointed to), not the content a handler re-reads at execution
   * (ADR-309 § Bound versus executed). Absent = the noun is fully bound.
   */
  bound?: string;
  extra?: string;
}

/** The tools with the common card. A merge has its own (`merge-view.ts`). */
type PhraseToolName = Exclude<ApprovalToolName, typeof MERGE_PULL_REQUEST_TOOL>;

const PHRASES: Record<PhraseToolName, Phrase> = {
  mcp__soleur_platform__email_send: { verb: "send this email", noun: "email" },
  mcp__soleur_platform__email_reply: { verb: "send this reply", noun: "email" },
  mcp__soleur_platform__email_suppress: { verb: "block this address", noun: "address" },
  // The commit is pinned: the push executes exactly the commit shown (grants.ts), whatever HEAD does while the card waits.
  mcp__soleur_platform__github_push_branch: { verb: "push these commits", noun: "commits", bound: "this exact commit" },
  mcp__soleur_platform__create_pull_request: {
    verb: "open this pull request",
    noun: "pull request",
    bound: "these two branch names",
    extra: "Nothing is merged by this approval. Opens a pull request between these branches. This approval covers opening the pull request only; it does not review the changes on the branch.",
  },
  mcp__soleur_platform__github_trigger_workflow: {
    verb: "start this workflow",
    noun: "workflow run",
    bound: "this workflow, branch or tag, and commit",
    extra:
      "Starts the workflow by branch or tag name, not by commit. The commit shown is the saved version of your code that name pointed to when your agent asked. Soleur checks it again just before the start: if the name points to another commit, or the check cannot be made, nothing starts and your agent has to ask you again. After the start, Soleur tries to read from GitHub which commit the run used, and gives the result to your agent to report in the conversation where the request was made. The workflow's steps are not shown here.",
  },
  mcp__soleur_platform__kb_share_create: {
    verb: "create this link",
    noun: "link",
    bound: "this document path",
    extra:
      "Anyone who gets the link could read this document without signing in. Creates a public link to this file as it is when your agent creates the link. The file's contents are not shown here.",
  },
  mcp__soleur_platform__workspace_set_autonomous: {
    verb: "switch this setting",
    noun: "setting",
    // PROVISIONAL wording (needs CPO and CLO sign-off): lives in lib/approval-copy.ts AUTONOMOUS_CARD_COPY_PROVISIONAL.
    extra: AUTONOMOUS.consequenceExtraOn,
  },
};

/** A workflow request saved before the approval covered a commit (#14595): the current phrase would say that a commit was approved. */
const WORKFLOW_WITHOUT_COMMIT: Phrase = {
  verb: "start this workflow",
  noun: "workflow run",
  bound: "this workflow and ref",
  extra: "Runs the workflow as it exists on this branch or tag when it starts.",
};

const str = (v: CanonicalValue | undefined): string => (typeof v === "string" ? v : v === undefined || v === null ? "" : String(v));

function row(label: string, value: string, kind: ApprovalViewRow["kind"] = "text"): ApprovalViewRow {
  return { label, value, kind };
}

function optionalRows(f: { [k: string]: CanonicalValue }): ApprovalViewRow[] {
  const rows: ApprovalViewRow[] = [row("JURISDICTION", str(f.jurisdiction), "code")];
  if (typeof f.postalAddress === "string") rows.push(row("POSTAL ADDRESS", f.postalAddress, "block"));
  if (typeof f.optOut === "string") rows.push(row("OPT-OUT LINE", f.optOut, "block"));
  if (typeof f.ftcDisclosure === "string") rows.push(row("FTC DISCLOSURE", f.ftcDisclosure, "block"));
  const a = f.art14;
  if (a && typeof a === "object" && !Array.isArray(a)) {
    const labels: Array<[string, string]> = [
      ["identity", "ART. 14 IDENTITY"],
      ["purpose", "ART. 14 PURPOSE"],
      ["legalBasis", "ART. 14 LEGAL BASIS"],
      ["dataSource", "ART. 14 DATA SOURCE"],
      ["retention", "ART. 14 RETENTION"],
      ["rights", "ART. 14 RIGHTS"],
    ];
    for (const [key, label] of labels) {
      const v = (a as { [k: string]: CanonicalValue })[key];
      if (typeof v === "string") rows.push(row(label, v, "block"));
    }
  }
  return rows;
}

function fieldRows(action: CanonicalAction, tool: PhraseToolName): ApprovalViewRow[] {
  const f = action.fields;
  switch (tool) {
    case "mcp__soleur_platform__email_send":
      return [
        row("TO", str(f.to), "code"),
        ...(typeof f.replyTo === "string" ? [row("REPLY-TO", f.replyTo, "code")] : []),
        row("SUBJECT", str(f.subject)),
        row("BODY", str(f.body), "block"),
        ...optionalRows(f),
      ];
    case "mcp__soleur_platform__email_reply":
      return [
        row("IN REPLY TO", str(f.messageId), "code"),
        row("TO", str(f.recipient), "code"),
        row("SUBJECT", str(f.subject)),
        row("BODY", str(f.body), "block"),
        ...optionalRows(f),
      ];
    case "mcp__soleur_platform__email_suppress":
      return [
        row("ADDRESS", str(f.recipient), "code"),
        row("REASON", str(f.reason), "code"),
        row("APPLIES TO", "Every agent and every email in this workspace"),
        row("EFFECT", "Agents cannot email this address until the block is removed"),
      ];
    case "mcp__soleur_platform__github_push_branch":
      return [
        row("REPOSITORY", str(f.repo), "code"),
        row("BRANCH", str(f.branch), "code"),
        row("COMMIT", str(f.headSha), "code"),
        row("FORCE PUSH", f.force === true ? "Yes, overwrites the remote branch" : "No"),
      ];
    case "mcp__soleur_platform__create_pull_request":
      return [
        row("REPOSITORY", str(f.repo), "code"),
        row("FROM", str(f.head), "code"),
        row("INTO", str(f.base), "code"),
        row("TITLE", str(f.title)),
        row("DESCRIPTION", typeof f.body === "string" ? f.body : "(none)", "block"),
      ];
    case "mcp__soleur_platform__github_trigger_workflow": {
      const inputs = f.inputs && typeof f.inputs === "object" && !Array.isArray(f.inputs) ? (f.inputs as { [k: string]: CanonicalValue }) : null;
      // Each name and value is JSON-escaped, so a newline inside a value cannot start a fake "name = value" row.
      const lines = inputs ? Object.keys(inputs).sort().map((k) => `${JSON.stringify(k)} = ${JSON.stringify(str(inputs[k]))}`) : [];
      return [
        row("REPOSITORY", str(f.repo), "code"),
        row("WORKFLOW ID", str(f.workflow_id), "code"),
        row("ON REF", str(f.ref), "code"),
        isSupersededWorkflowAction(action) ? row("COMMIT", "Not recorded") : row("COMMIT", str(f.headSha), "code"),
        row("INPUTS", lines.length > 0 ? lines.join("\n") : "(none)", "block"),
      ];
    }
    case "mcp__soleur_platform__kb_share_create":
      return [
        row("DOCUMENT", str(f.documentPath), "code"),
        row("VISIBLE TO", "Anyone with the link, no sign-in needed"),
        row("ACCESS", "Read only"),
        row("LINK EXPIRES", "Never"),
      ];
    case "mcp__soleur_platform__workspace_set_autonomous":
      return [
        row("SETTING", f.value === true ? AUTONOMOUS.settingOn : AUTONOMOUS.settingOff),
        row("APPLIES TO", AUTONOMOUS.appliesTo),
      ];
  }
}

// ---------------------------------------------------------------------------
// The credential vend card (#11637 PR-3a, CTO F28): a sibling of PHRASES that does not widen the nine-name type. Every
// string comes from VEND_CARD_COPY (copy deck); every value comes from the hashed vend action, in full.
// ---------------------------------------------------------------------------

const span = (text: string, code = false): ApprovalViewSpan => ({ text, code });
const plain = (spans: ApprovalViewSpan[]): string => spans.map((x) => x.text).join(" ");
const branchOf = (ref: string): string => (ref.startsWith("refs/heads/") ? ref.slice("refs/heads/".length) : ref);
const strList = (v: CanonicalValue | undefined): string[] => (Array.isArray(v) ? v.map((x) => str(x)) : []);
/** The REST title verb, shared by the card and the inbox row (CTO F52: POST is the only vend REST method). */
const restVerb = (method: string): string => (VEND.title.restVerb as Record<string, string>)[method] ?? method;

interface VendUpdate {
  ref: string;
  old: string;
  new: string;
  fastForward: string | undefined;
}

function vendUpdates(f: { [k: string]: CanonicalValue }): VendUpdate[] {
  if (!Array.isArray(f.updates)) return [];
  return f.updates.map((u) => {
    const o = u && typeof u === "object" && !Array.isArray(u) ? (u as { [k: string]: CanonicalValue }) : {};
    return { ref: str(o.ref), old: str(o.old), new: str(o.new), fastForward: typeof o.fast_forward === "string" ? o.fast_forward : undefined };
  });
}

/** Agent text in its own box. The size line counts code points and line feeds of the text as sent, before any marker. */
const textBox = (label: string, text: string): ApprovalCardVendBodyEntry => ({
  kind: "box",
  label,
  text,
  helper: VEND.bodyBlock.size(text.split("\n").length, [...text].length),
});

/**
 * The content of a REST write, from the hashed body text through the one parser the classifier and the schema use (#13872).
 * Every member the parser accepts has an entry, also one that was not sent. A body the parser refuses cannot be in a hashed
 * action; if one ever is, this throws a fixed message, so no card is shown and no body text reaches a log.
 */
function vendBody(method: string, path: string, repository: string, text: string): ApprovalCardVendBody {
  const { label: L, bodyBlock: B } = VEND;
  const template = vendRestTemplate(method, path, repository);
  const body = template === null ? null : parseVendRestBody(template, text);
  if (body === null) throw new Error("the REST body of a credential vend cannot be shown");
  const note = (label: string, fixed: string): ApprovalCardVendBodyEntry => ({ kind: "note", label, text: fixed });
  // `unshown`, here and below: a field added to `VendRestBody` without an entry fails the build.
  if (body.endpoint === "issue-comment") {
    const { endpoint, body: comment, ...unshown } = body;
    unshown satisfies Record<string, never>;
    return { endpoint, entries: [comment === "" ? note(L.comment, B.commentEmpty) : textBox(L.comment, comment)] };
  }
  const line = (label: string, value: string, helper: string | null = null): ApprovalCardVendBodyEntry => ({ kind: "line", label, text: value, helper });
  const flag = (label: string, v: boolean | undefined) => (v === undefined ? note(label, B.notSet) : line(label, v ? B.yes : B.no));
  const { endpoint, title, head, base, body: description, draft, maintainerCanModify, ...unshown } = body;
  unshown satisfies Record<string, never>;
  return {
    endpoint,
    entries: [
      line(L.prTitle, title),
      line(L.prHead, head, head.includes(":") ? B.headOwner : null),
      line(L.prBase, base),
      flag(L.prDraft, draft),
      flag(L.prMaintainerEdits, maintainerCanModify),
      description === undefined
        ? note(L.prDescription, B.descriptionAbsent)
        : description === ""
          ? note(L.prDescription, B.descriptionEmpty)
          : textBox(L.prDescription, description),
    ],
  };
}

function renderVendView(action: VendCanonicalAction): ApprovalView {
  const f = action.fields;
  const repository = str(f.repository);
  const host = str(f.host);
  const warnings: VendViewWarning[] = [];
  const rows: VendViewRow[] = [];
  const flat: ApprovalViewRow[] = [];
  let title: ApprovalViewSpan[];
  let changes: VendViewChange[] = [];
  let what: VendWhat;
  let body: ApprovalCardVendBody | undefined;

  if (f.kind === "git-push") {
    what = "push";
    const updates = vendUpdates(f);
    changes = updates.map((u) => {
      const created = isZeroCommitSha(u.old);
      const deleted = isZeroCommitSha(u.new);
      const forcePush = !created && !deleted && u.fastForward !== "yes";
      const branch = branchOf(u.ref);
      if (forcePush) {
        warnings.push({
          kind: "force-push",
          title: [span(VEND.warning.forcePushTitle), span(branch, true)],
          body: [span(VEND.warning.forcePushBody)],
          note: u.fastForward === "unknown" ? VEND.warning.forcePushUnconfirmed : null,
        });
      }
      if (deleted) {
        warnings.push({
          kind: "branch-delete",
          title: [span(VEND.warning.branchDeleteTitle), span(branch, true)],
          body: [span(VEND.warning.branchDeleteBody(repository))],
          note: null,
        });
      }
      return {
        chip: created ? VEND.chip.creates : deleted ? VEND.chip.deletes : VEND.chip.updates,
        forcePush,
        branch,
        ref: u.ref,
        old: u.old,
        new: u.new,
        oldNone: created,
        newNone: deleted,
      };
    });
    const only = changes.length === 1 ? changes[0] : null;
    const lead = !only
      ? VEND.title.pushSeveral(changes.length)
      : only.oldNone
        ? VEND.title.createBranch
        : only.newNone
          ? VEND.title.deleteBranch
          : VEND.title.pushTo;
    title = only ? [span(lead), span(only.branch, true), span(`${VEND.title.in} ${repository}`)] : [span(`${lead} ${VEND.title.in} ${repository}`)];
    const caps = strList(f.capabilities);
    const options = strList(f.push_options);
    rows.push(
      { label: VEND.label.repository, helper: VEND.helper.repository, lines: [repository], inline: false, methodChip: null, notes: [] },
      { label: VEND.label.host, helper: VEND.helper.host, lines: [host], inline: false, methodChip: null, notes: [] },
      { label: VEND.label.capabilities, helper: VEND.helper.capabilities, lines: caps.length > 0 ? caps : [VEND.none], inline: true, methodChip: null, notes: [] },
      { label: VEND.label.pushOptions, helper: VEND.helper.pushOptions, lines: options.length > 0 ? options : [VEND.none], inline: false, methodChip: null, notes: [] },
    );
    flat.push(
      row("REPOSITORY", repository, "code"),
      row("HOST", host, "code"),
      ...changes.map((c) =>
        row(c.chip, `${c.ref}\nold ${c.old}${c.oldNone ? ` ${VEND.zeroSha}` : ""}\nnew ${c.new}${c.newNone ? ` ${VEND.zeroSha}` : ""}${c.forcePush ? `\n${VEND.chip.forcePush}` : ""}`, "block"),
      ),
      row("CAPABILITIES", caps.length > 0 ? caps.join(" · ") : VEND.none, "code"),
      row("PUSH OPTIONS", options.length > 0 ? options.join("\n") : VEND.none, "block"),
    );
  } else {
    what = "request";
    const method = str(f.method);
    const path = str(f.path);
    const query = str(f.query);
    title = [span(restVerb(method)), span(path, true), span(`${VEND.title.in} ${repository}`)];
    rows.push(
      { label: VEND.label.request, helper: VEND.helper.request, lines: [path], inline: false, methodChip: method, notes: [VEND.helper.method] },
      { label: VEND.label.host, helper: null, lines: [host], inline: false, methodChip: null, notes: [] },
      { label: VEND.label.repository, helper: null, lines: [repository], inline: false, methodChip: null, notes: [] },
      { label: VEND.label.query, helper: VEND.helper.query, lines: [query === "" ? VEND.none : query], inline: false, methodChip: null, notes: [] },
      { label: VEND.label.body, helper: VEND.helper.bodyFingerprint, lines: [`sha256 ${str(f.body_sha256)}`], inline: false, methodChip: null, notes: [VEND.helper.bodyFootnote] },
    );
    flat.push(
      row("REQUEST", `${method} ${path}`, "code"),
      row("HOST", host, "code"),
      row("REPOSITORY", repository, "code"),
      row("QUERY", query === "" ? VEND.none : query, "code"),
      row("BODY SHA-256", str(f.body_sha256), "code"),
    );
    body = vendBody(method, path, repository, str(f.body));
  }

  const text = plain(title);
  return {
    tool: CREDENTIAL_VEND_TOOL,
    title: text,
    verbPhrase: text,
    fields: flat,
    consequence: VEND.info[what],
    singleUse: VEND.singleUse[what],
    noun: what,
    approveLabel: "Approve",
    denyLabel: "Deny",
    danger: warnings.length > 0,
    vend: {
      kind: f.kind === "git-push" ? "git-push" : "rest",
      what,
      title,
      subLine: VEND.subLine,
      warnings,
      changes,
      changesLabel: f.kind === "git-push" ? VEND.label.branchChanges(changes.length) : null,
      changesHelper: f.kind === "git-push" ? VEND.helper.branchChanges : null,
      rows,
      // CTO F59: the refs are a set (sorted by code unit, de-duplicated); the repository stays first.
      targets:
        f.kind === "git-push"
          ? [repository, ...[...new Set(changes.map((c) => c.ref))].sort()]
          : [repository, str(f.method), str(f.path)],
      ...(body ? { body } : {}),
    },
  };
}

const isVendAction = (action: CanonicalAction | VendCanonicalAction): action is VendCanonicalAction => action.tool === CREDENTIAL_VEND_TOOL;

export function renderApprovalView(action: CanonicalAction | VendCanonicalAction): ApprovalView {
  if (isVendAction(action)) return renderVendView(action);
  if (!isToolCallApprovalTool(action.tool)) throw new Error("approval card: no card exists for this action");
  const { tool } = action;
  if (tool === MERGE_PULL_REQUEST_TOOL) return renderMergeView(action);
  const phrase = isSupersededWorkflowAction(action) ? WORKFLOW_WITHOUT_COMMIT : PHRASES[tool];
  const base = `Your agent can ${phrase.verb} once, if you ask it to try again. Valid in this conversation only.`;
  // The autonomy extra only applies to switching ON; switching OFF restores the ask-first behaviour.
  const extra =
    action.tool === "mcp__soleur_platform__workspace_set_autonomous" && action.fields.value !== true
      ? AUTONOMOUS.consequenceExtraOff
      : phrase.extra;
  return {
    tool: action.tool,
    title: `Your agent wants to ${phrase.verb}`,
    verbPhrase: phrase.verb,
    fields: fieldRows(action, tool),
    consequence: extra ? `${base} ${extra}` : base,
    singleUse: `One-time · ${phrase.bound ?? `this exact ${phrase.noun}`}`,
    noun: phrase.noun,
    approveLabel: "Approve",
    denyLabel: "Deny",
    danger: action.tool === "mcp__soleur_platform__workspace_set_autonomous",
  };
}

// ---------------------------------------------------------------------------
// Inbox row text (wireframe 06). Built from the same canonical object as the card. The inbox does not build the card,
// so that a named action also has one rests on `verifyStoredApproval` (view-model.ts): the hash of every stored action and the
// exact shape of a vend action. Plain text only: the inbox row renders it as a React text node.
// ---------------------------------------------------------------------------

export type ApprovalInboxState = "pending" | "approved" | "rejected" | "revoked" | "consumed" | "expired" | "expired_after_approval";

const sha7 = (v: CanonicalValue | undefined): string => str(v).slice(0, 7);

/**
 * "send email to a@b.c, subject “…”": the verb and the primary target in full; this function never shortens a value.
 * The inbox row passes approval titles through the display sanitizer WITHOUT its default 200-character cap
 * (components/inbox/inbox-item-row.tsx), so the row shows the whole text too.
 */
function summarizeApprovalAction(action: CanonicalAction): string {
  const f = action.fields;
  switch (action.tool) {
    case "mcp__soleur_platform__email_send":
      return `send email to ${str(f.to)}, subject “${str(f.subject)}”`;
    case "mcp__soleur_platform__email_reply":
      return `send reply to ${str(f.recipient)}, subject “${str(f.subject)}”`;
    case "mcp__soleur_platform__email_suppress":
      return `block address ${str(f.recipient)}`;
    case "mcp__soleur_platform__github_push_branch":
      return `push commit ${sha7(f.headSha)} to branch ${str(f.branch)} in ${str(f.repo)}`;
    case "mcp__soleur_platform__create_pull_request":
      return `open pull request ${str(f.head)} into ${str(f.base)} in ${str(f.repo)}`;
    case "mcp__soleur_platform__github_merge_pull_request":
      return mergeInboxPhrase(action);
    case "mcp__soleur_platform__github_trigger_workflow": {
      const at = isSupersededWorkflowAction(action) ? "" : ` at commit ${sha7(f.headSha)}`;
      return `start workflow ${str(f.workflow_id)} on ${str(f.ref)}${at} in ${str(f.repo)}`;
    }
    case "mcp__soleur_platform__kb_share_create":
      return `create a public link for ${str(f.documentPath)}`;
    case "mcp__soleur_platform__workspace_set_autonomous":
      return f.value === true ? "switch this workspace to autonomous" : "switch this workspace back to ask first";
  }
}

/** The vend inbox row (copy deck "Inbox" rows): what the request does, and whether it is a push or a request. */
function vendInboxTitle(action: VendCanonicalAction, state: ApprovalInboxState): string {
  const f = action.fields;
  const repository = str(f.repository);
  const kind: VendWhat = f.kind === "git-push" ? "push" : "request";
  const what = revealInvisible(
    kind === "push" ? VEND.inbox.pushWhat(vendUpdates(f).length, repository) : VEND.inbox.restWhat(restVerb(str(f.method)), str(f.path), repository),
  );
  switch (state) {
    case "pending":
      return VEND.inbox.pending(what);
    case "approved":
      return VEND.inbox.approved(what);
    case "rejected":
      return VEND.inbox.rejected(what);
    case "revoked":
      return VEND.inbox.revoked(what);
    case "consumed":
      return VEND.inbox.consumed(what);
    case "expired":
      return VEND.inbox.expired(what, kind);
    case "expired_after_approval":
      return VEND.inbox.expiredAfterApproval(what, kind);
  }
}

const COMMIT_BOUND_TOOLS: ReadonlySet<string> = new Set([GITHUB_PUSH_BRANCH_TOOL, GITHUB_TRIGGER_WORKFLOW_TOOL, MERGE_PULL_REQUEST_TOOL]);

/** The inbox row title. `null` canonical (details removed) falls back to the static, content-free stored title. */
export function renderApprovalInboxTitle(action: CanonicalAction | VendCanonicalAction | null, state: ApprovalInboxState, fallback: string): string {
  if (!action) return fallback;
  if (isVendAction(action)) return vendInboxTitle(action, state);
  // The inbox title is plain text from stored values: make direction/zero-width controls visible, as the card does.
  const what = revealInvisible(summarizeApprovalAction(action));
  const nothing = `This request ${action.tool === MERGE_PULL_REQUEST_TOOL ? "merged" : "ran"} nothing.`;
  switch (state) {
    case "pending":
      return `Approval needed: ${what}`;
    case "approved":
      return `You approved: ${what}`;
    case "rejected":
      return `You denied: ${what}`;
    case "revoked":
      return `You revoked: ${what}`;
    case "consumed":
      return `Released to your agent: ${what}`;
    case "expired":
      return `Approval expired: ${what}. ${nothing}`;
    case "expired_after_approval":
      // A push, a workflow start and a merge are bound to a commit: when it moves, the agent's repeat is another request, so "never
      // asked again" can be untrue for this one.
      return `${COMMIT_BOUND_TOOLS.has(action.tool) ? APPROVAL_COPY.approvedThenExpired : APPROVAL_COPY.approvedNeverAsked}: ${what}. ${nothing}`;
  }
}
