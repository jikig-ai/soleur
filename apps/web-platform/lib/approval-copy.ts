/**
 * Copy deck for durable approval requests (#4672). The home of the fixed strings the approval surfaces and the
 * notifications use. The per-tool consequence lines (what an approval covers) live with the card view model in
 * server/approval/render.ts (PHRASES), a merge's in `MERGE_CARD_COPY` below. It is a pure leaf (types only) so client components, the server
 * render module and `server/notifications.ts` can all read it without crossing the client/server import boundary.
 *
 * Source of truth: knowledge-base/product/design/approvals (copy deck screenshot 09, after the Phase 0.2 wireframe delta).
 *
 * Rules the string test (test/approval/copy-deck.test.ts) enforces over every constant here:
 *   - no OUTCOME word (sent, ran, executed, delivered): slice 1 records only that a request was released to the
 *     agent, never what the agent did next. `MERGE_CARD_COPY` has a test of its own: a merge's result is known;
 *   - "Released to your agent" is present;
 *   - the notification copy (push and email) never names an action type, a recipient, a repository, a branch, a
 *     document, a subject line or any value from the bound payload. Only {first_name}, {workspace_name} and the
 *     expiry date-time may be interpolated, and only in the email.
 */

import type { MergeNotice } from "./approval-merge";

/** Minutes the agent waits in-session for a decision. Lockstep with `DEFAULT_WAIT_MS` in server/approval/waiters.ts (pinned by a test). */
export const AGENT_WAIT_MINUTES = 5;

/**
 * Days a finished request keeps its action text before the retention scrub removes it. Lockstep with the
 * `sweep_approvals()` interval in migration 180 (pinned by a test that reads the SQL).
 */
export const APPROVAL_RETENTION_DAYS = 30;

/**
 * Requester labels (#9601). `REQUESTER_SELF` is the literal the server sends to the verified requester; `REQUESTER_FALLBACK`
 * is what an Owner sees when the requester is unknown (erased account), no longer a member, or the stored address is
 * unusable. The labeler only ever returns an address of one `@` and no whitespace, so a real label never equals either.
 */
export const REQUESTER_SELF = "you";
export const REQUESTER_FALLBACK = "a workspace member";
/**
 * The longest requester label on the wire (64 local part + "@" + 255 domain). Shared by the wire schema and the labeler so
 * the two cannot drift; the labeler additionally requires exactly one "@", which is what keeps a real label from ever
 * equalling the in-band literals above (neither contains an "@").
 */
export const REQUESTER_LABEL_MAX_LENGTH = 320;

/** Card, state and landing-page strings (in-app, behind sign-in). */
export const APPROVAL_COPY = {
  releasedBadge: "Released to your agent",
  releasedTitle: "Released, your agent is continuing",
  /** No word about the agent's wait (the landing page; the chat with its socket down): what the server can honestly say about a consumed request. */
  releasedTitleNeutral: "Released. If your agent is still waiting it will continue.",
  approvedLate: "Approved. Ask your agent again.",
  /**
   * The landing page, and the chat with its socket down: nobody knows whether the agent is still inside its wait. State-neutral, no
   * numeric claim. A push-notified Owner often opens the page within seconds, while the agent is still waiting.
   */
  approvedLateNeutral: "Approved. If your agent is still waiting it will continue; if not, ask it again in this conversation.",
  /** Approved, but the approval can no longer be applied (its decider is no longer an Owner, or the requester left): never "ask again". */
  approvedUnusable: "Approved, but this approval can no longer be used",
  /** A revoke that lost the race to the agent's repeat: the approval was already consumed. */
  revokeTooLate: "Your revoke came too late: your agent had already used this approval",
  revoke: "Revoke approval",
  revokedTitle: "Approval revoked",
  /** The inbox line, but not for a push, a workflow start or a merge, whose repeat can be another request. The card uses `approvedThenExpired`: there the agent can have been waiting, and another Owner can have approved. */
  approvedNeverAsked: "You approved this, but your agent never asked again",
  approvedThenExpired: "This was approved, but it expired before your agent used it",
  resolvedNothing: "This request ran nothing. Saved for your agent. Asking again with the same arguments is allowed.",
  newerRequestBanner: "A newer request from your agent exists",
  newerRequestBannerDetail: "Check which one you mean to approve.",
  nonOwnerWaiting: "Waiting for the workspace Owner",
  /** The requester line on an Owner's card. */
  requestedBy: (label: string) => `Requested by ${label}`,
  /** A member who may not see the action (neither an Owner nor the requester): waiting, with no action text. */
  memberWaitingRedacted: "An action in this conversation is waiting for an Owner's approval.",
  /** The verified requester's own card. */
  memberWaitingOwn: "You requested this. Waiting for an Owner's approval.",
  /** A card whose action is withheld from the viewer and whose status is no longer pending (the gate's `approval_status` frame to the proposing user, after a reattach redacted their card, settles it). */
  withheldSettledTitle: "This request is no longer waiting",
  conversationClosed: "This conversation is closed",
  detailsRemoved: "Details removed per retention policy",
  pendingSubline: (minutes: number) => `Your agent stopped waiting after ${minutes} minutes`,
  requestCount: (n: number) => `The agent asked again, request ${n}`,
  alreadyDecided: (name: string, role: string) => `Already decided by ${name} (${role})`,
  alreadyDecidedByAnotherOwner: "Already decided by another Owner",
} as const;

/** In-card state copy beyond the shared strings above (copy deck section C, wireframe 04). */
export const APPROVAL_STATE_COPY = {
  badge: {
    pending: "Approval needed",
    waitingForOwner: "Waiting for owner",
    released: "Released to your agent",
    approvedLate: "Approved · ask again",
    /** When nobody can tell whether the agent still waits: no "ask again". */
    approvedNeutral: "Approved",
    approvedUnusable: "Approved · unusable",
    denied: "Denied",
    revoked: "Revoked",
    expired: "Expired",
    expiredAfterApproval: "Expired after approval",
    alreadyDecided: "Already decided",
    notRecorded: "Not recorded",
    detailsRemoved: "Details removed",
    /** A withheld card whose status moved on. */
    withheldSettled: "Not waiting",
  },
  deniedTitle: (noun: string) => `You denied this ${noun}`,
  /** For a viewer who did not decide: the requester, or another Owner (#14596). */
  deniedTitleNeutral: (noun: string) => `This ${noun} was denied`,
  expiredTitle: "Nobody decided in time",
  expiredLine: (noun: string) => `This request expired and ran nothing. Ask your agent again if you still want this ${noun}.`,
  expiredAfterApprovalLine:
    "This request ran nothing. This appears in your inbox and thread only: no push, no email. Ask your agent again if you still want this.",
  approvedLateLine: (minutes: number) =>
    `Saved for your agent. Asking again with the same arguments is allowed. Your agent stopped waiting after ${minutes} minutes, so ask it again in this conversation.`,
  /** Approved row that can never be consumed: ask the Owner to revoke it or let it expire, then start a new request. */
  approvedUnusableLine:
    "Workspace membership or roles changed after it was approved, so your agent cannot use it. Ask a workspace Owner to revoke it, or wait for it to expire, then start a new request.",
  /** A workflow request approved before approvals covered a commit (#14595): no agent call can use it. */
  approvedNoCommitLine:
    "This approval does not cover a commit, so this version of Soleur does not accept it. To start the workflow, ask your agent again; that needs a new approval.",
  /** Variant of `approvedLateLine` with no wait duration, for a page that cannot see the agent's wait. */
  approvedLateNeutralLine: "Saved for your agent. Asking again with the same arguments is allowed.",
  /** Pending sub-line for a page that cannot tell whether the agent is still inside its wait. */
  pendingSublineNeutral: "If your agent has stopped waiting, ask it again in this conversation once you have decided.",
  /** Offered on an approved request the agent has not used yet; the deny decision on an approved request is a revoke. */
  revokeHint: "Changed your mind? Revoking stops your agent from using this approval.",
  revoking: "Revoking",
  revokedLine: "Revoked. Your agent cannot use this approval.",
  releasedLine: "What your agent does next is up to your agent; this card does not report an outcome.",
  memberLine: "Only the workspace Owner can approve or deny this. Waiting for the workspace Owner. If nobody decides in time, this expires and the request runs nothing.",
  memberRoleLine: "Workspace Owner · only they can decide",
  // Neutral on purpose: the wire does not say WHO decided first (a second Owner, or this viewer's own earlier tap).
  alreadyDecidedAnonymous: "Already decided",
  alreadyDecidedLine:
    "This request was already decided before your tap. Your decision was not recorded, and nothing changes for your agent.",
  /** A second Owner repeated the decision that was already recorded. */
  alreadyDecidedSameLine: "Another Owner recorded the same decision before your tap. Nothing changes for your agent.",
  closedLine: (noun: string) =>
    `Your approval was not recorded because this conversation is closed. Ask your agent again in a new conversation if you still want this ${noun}.`,
  /** Scheduled retention removal (the row is at least `days` past its end). */
  detailsRemovedLine: (days: number) =>
    `The action details were removed ${days} days after this request ended. We keep the kind of action, its status and its times, and, unless that person's account has been erased, who asked and who decided.`,
  /** Removal whose reason the UI cannot tell from the row (e.g. early, on the requester's account erasure): no day count. */
  detailsRemovedNeutralLine:
    "The action details have been removed. We keep the kind of action, its status and its times, and, unless that person's account has been erased, who asked and who decided.",
  approving: "Approving",
  denying: "Denying",
  recordingDecision: "Recording your decision…",
  /** Static: a decide failure never shows an optimistic state (the reply may have been lost, so it does not claim nothing was recorded). */
  decideFailed: "We couldn't confirm your decision. Reload to see this request's current state, then try again if it still needs you.",
  /** Shown instead of `decideFailed` when the Owner must sign in again: this decision was refused before it was recorded. */
  signInAgain: { before: "Your last click was not recorded. ", link: "Sign in again", after: " to see this request's current state.", newTab: " (opens in a new tab)" },
  /** The expiry line for a stored request; the countdown itself is formatted by `formatExpiry`. */
  expired: "Expired",
} as const;

/** Away-user landing page strings (wireframe 07). */
export const APPROVAL_LANDING_COPY = {
  pageTitle: "Approval request",
  /** Fixed header line: the conversation title is agent-influenceable text and is never shown here. */
  fromAgent: "From your agent",
  /** Shown instead of the buttons when the stored text cannot be verified against the bound hash. */
  unverifiable: "This request cannot be shown right now. Nothing was approved. Ask your agent again.",
} as const;

const plural = (n: number, one: string, many: string): string => `${n} ${n === 1 ? one : many}`;
const LOOK_FIRST = "Look at the change on GitHub first, or ask your agent how it tested it.";
const SPENT = "Your approval can't be used again.";
const IF_PUBLISHED = (main: string) => `If your site or app is published from ${main}`;

/**
 * Merge card copy (#14893). Source of truth: section 11 of knowledge-base/project/specs/feat-merge-only-approval/texts.md, every row
 * read by the CLO agent: change a word there first. A text that changes what the Owner agrees to also raises `MERGE_CARD_TEXT_VERSION`.
 */
export const MERGE_CARD_COPY = {
  verb: (n: number, repo: string) => `merge pull request #${n} in ${repo}`,
  subline: "A pull request is a set of proposed changes. Merging adds them to your project.",
  boxHeading: "What Soleur found, and how it will merge",
  boxIntro: "Read by Soleur from GitHub, not from your agent's words.",
  helper: {
    intoBranch: "A branch is a line of work. This is the main one in this repository.",
    exactVersion: "The version ID (commit ID), in full. Your approval covers only this version.",
    baseVersion: (main: string) => `The version of ${main} when this card was made. If ${main} changes before the merge, you need to approve again.`,
    method: "Your approval covers only this method.",
    /** Second to fourth sentence: binding (CLO K5). Always visible, above the buttons. */
    savedAs:
      "Soleur writes this text, not your agent. If you approve, the merge commit will carry an approval number. It contains no name. Soleur cannot remove it later. Anyone who can open the repository can read both.",
    areas: "Soleur guesses this from file names and folders, so it can miss something.",
    checks:
      "Automatic tests your repository runs on GitHub. Some results may be hidden from Soleur. A pass does not mean that a person has looked at the change.",
  },
  method: {
    squash: (_main: string) => "All the work is combined into one saved change (a squash merge).",
    merge: (main: string) => `Each saved step is kept, and one more joins them to ${main} (a merge commit).`,
  },
  commitTitle: (n: number) => `Merge pull request #${n}, approved in Soleur`,
  files: (k: number, added: number, removed: number) => `${plural(k, "file", "files")}. ${plural(added, "line", "lines")} added, ${removed} removed.`,
  area: {
    sign_in: { name: "Sign-in", hint: "who can get in" },
    payments: { name: "Payments", hint: "taking money" },
    data: { name: "Data", hint: "stored information" },
    dependencies: { name: "Dependencies", hint: "outside code" },
    deployment: { name: "Deployment", hint: "going online, and automatic workflows" },
  },
  areaValue: (k: number, cut: boolean) =>
    k > 0 ? `${plural(k, "file", "files")}${cut ? " or more" : ""}` : cut ? "None found in the listed files" : "None found",
  checks: {
    passed: (k: number) => `${k} of ${k} passed for this exact version`,
    someSkipped: (p: number, k: number) => `${p} of ${k} passed for this exact version. The others were skipped or gave no result.`,
    unnamed: "Passed, says GitHub. It does not tell Soleur which checks those were.",
    none: "None found for this version",
  },
  /** One per code of `MERGE_NOTICES`: the approval records which of them were shown (CLO K2). */
  notice: {
    /** Binding (CLO K1). */
    workflow_files_changed: {
      heading: null,
      body: "This pull request changes automatic steps on GitHub (workflows). After the merge, they may be able to change, merge or release code without asking you.",
    },
    workflow_files_unknown: {
      heading: null,
      body: "Soleur can't tell whether this pull request changes automatic steps on GitHub (workflows). If it does, they may be able to change, merge or release code without asking you after the merge.",
    },
    no_tests: {
      heading: "Soleur found no automatic tests for this version",
      body: `GitHub can run automatic tests before a merge. Some results may be hidden from Soleur. You can still approve it. ${LOOK_FIRST}`,
    },
    no_check_passed: { heading: "No automatic test passed for this version", body: `The checks were skipped or gave no result. ${LOOK_FIRST}` },
    workflows_none_ran: { heading: "This repository has automatic workflows, but none ran for this version.", body: LOOK_FIRST },
    skip_marker: { heading: null, body: "The latest commit asks GitHub to skip automatic tests, so they may not have run." },
    other_author: { heading: null, body: "Some commits carry a name other than Soleur Agent. Soleur did not check who wrote them." },
    commits_cut_short: {
      heading: null,
      body: "This pull request has more commits than GitHub lists for Soleur. Some may carry a name other than Soleur Agent.",
    },
    files_cut_short: {
      heading: null,
      body: "This pull request changes more files than GitHub lists for Soleur. The notes about what it touches may be incomplete.",
    },
  } satisfies Record<MergeNotice, { heading: string | null; body: string }>,
  liveHeading: "This may go live immediately",
  liveBody: (main: string) => `${IF_PUBLISHED(main)}, your customers can see this change as soon as it is merged. Soleur can't tell whether it is.`,
  undo: (n: number) =>
    `To undo it, ask your agent to reverse pull request #${n}. That is a new change, and its merge needs your approval too. It puts the code back, not things that already happened, such as payments.`,
  notChecked: "Soleur has not checked that this change is right. You may be the first person to look at it.",
  consequence: (main: string) =>
    `If you approve, this exact version can be merged once, in this conversation only. Soleur checks GitHub again just before the merge. If it finds that the pull request or ${main} has changed, nothing is merged and you need to approve again.`,
  link: {
    files: "See the changed files on GitHub",
    pull: (n: number) => `Open pull request #${n} on GitHub`,
    newTab: " (opens in a new tab)",
  },
  aria: {
    approve: (n: number) => `Approve merge of pull request #${n}`,
    deny: (n: number) => `Deny merge of pull request #${n}`,
  },
  staleBody:
    "This card is out of date: the request changed after you saw it, or this page is running an older version of Soleur. This request has merged nothing. Reload to see the current request, then decide again.",
  badge: { approved: "Approved · one use", merged: "Merged", notMerged: "Not merged", alreadyMerged: "Already merged", unknown: "Not confirmed" },
  approved: {
    title: "Approved. The merge has not started yet.",
    line: "Soleur checks GitHub once more before it merges. If something has changed, nothing is merged.",
  },
  waiting: {
    title: "Approved. Waiting for GitHub to confirm the merge.",
    line: "Not confirmed yet. If GitHub gives no clear answer, this card will say so. Check the pull request before you ask again.",
  },
  noResult: { title: "Released. This card does not show the result.", line: "Open the pull request on GitHub to see whether it was merged." },
  merged: {
    title: (n: number, main: string) => `Pull request #${n} is merged into ${main}`,
    line: (main: string, time: string) => `GitHub confirmed the merge at ${time}. ${IF_PUBLISHED(main)}, the change may already be live.`,
    undo: (n: number) => `To undo it, ask your agent to reverse pull request #${n}. That is a new change, and its merge needs your approval too.`,
  },
  notMergedTitle: (n: number) => `This request did not merge pull request #${n}`,
  notMergedByGithub: `You approved it, but GitHub did not merge it. ${SPENT} Open the pull request on GitHub to see why, or ask your agent to look. A new try needs a new approval.`,
  notMergedBySoleur: `You approved it, but Soleur did not start the merge. The reason is in the conversation. ${SPENT} A new try needs a new approval.`,
  stoppedLine: `You approved it, but it was stopped before the merge started. ${SPENT} A new try needs a new approval.`,
  alreadyMerged: {
    title: (n: number) => `Pull request #${n} was already merged`,
    line: "You approved it, but it was merged before Soleur started. This request merged nothing, and you don't need a new approval.",
  },
  unknown: {
    title: "Soleur can't tell yet whether this was merged",
    line: "The merge started, but GitHub gave no clear answer. If it was merged, the change may already be live. Soleur will look again later, but it will not try the merge again by itself. Look at the pull request before you ask again.",
  },
  approvedLateLine:
    "This request has merged nothing yet. Your agent stopped waiting before you approved. Ask it again in this conversation, and it can merge this exact version once, if nothing has changed on GitHub.",
  approvedLateNeutralLine: "Your approval covers this exact version, once, if nothing has changed on GitHub.",
  deniedLine:
    "This request merged nothing. Denying does not close the pull request. If you still want the merge, ask your agent again. That needs a new approval.",
  revokedLine: "Your agent can't use this approval. This request merged nothing.",
  expiredLine: "This request expired and merged nothing. Ask your agent again if you still want this merge.",
  expiredAfterApprovalLine:
    "This request merged nothing. This appears in your inbox and thread only: no push, no email. Ask your agent again if you still want this merge.",
} as const;

/** What a vend approval covers, as one word in the copy: a git push or a REST request. */
export type VendWhat = "push" | "request";

/**
 * Credential vend card copy (#11637 PR-3a, AC-A6, AC-A19, AC-A21). Source of truth:
 * knowledge-base/product/design/approvals/credential-vend-copy-deck.md; every string here is a row of that deck, verbatim
 * apart from the `{placeholders}`. A title or warning that carries a branch, a path or a repository is assembled by
 * server/approval/render.ts from these fragments, so the value renders in a code font as its own text node and never
 * becomes part of a sentence the card parses. First mention on a surface: "the GitHub access you connected to Soleur";
 * later mentions: "your GitHub access". Same outcome-word rules as the deck above (test/approval/copy-deck.test.ts).
 */
export const VEND_CARD_COPY = {
  subLine: "Your agent is asking to use the GitHub access you connected to Soleur once, for exactly what is shown below.",
  title: {
    pushTo: "Push to",
    createBranch: "Create branch",
    deleteBranch: "Delete branch",
    pushSeveral: (n: number) => `Push changes to ${n} branches`,
    in: "in",
    /** POST only: the REST allowlist (CTO F52) admits no other method. */
    restVerb: { POST: "Create" },
  },
  label: {
    repository: "Repository",
    host: "Host",
    branchChanges: (n: number) => `Branch changes (${n})`,
    capabilities: "Capabilities",
    pushOptions: "Push options",
    request: "Request",
    query: "Query",
    body: "Body",
    prTitle: "Title",
    prHead: "From branch",
    prBase: "Into branch",
    prDraft: "Draft",
    prMaintainerEdits: "Let maintainers edit",
    prDescription: "Description",
    comment: "Comment",
  },
  helper: {
    repository: "The project on GitHub this change goes into.",
    host: "The GitHub address your access is used at.",
    branchChanges:
      "A branch is a named line of work. Each change moves a branch from one saved version (old) to another (new). The long codes are version IDs, shown in full because your approval covers exactly these.",
    capabilities: "Technical settings git attaches to every push. Your approval covers them too.",
    pushOptions: "Extra instructions attached to this push, shown in full.",
    request: "The action (method chip) and the GitHub address it changes, exactly as your agent will send them.",
    method: "POST creates something new: a pull request or a comment.",
    query: "Extra details added to the address.",
    body: "Not shown. Your approval covers only a body with this fingerprint:",
    bodyFootnote: "A different body needs a new approval.",
    bodyFingerprint: "An approval covers only a body with the fingerprint above.",
  },
  /**
   * #13872: the content of a REST write, shown whole under the bound rows. Copy deck rows "REST content (#13872)" (pinned by
   * test/approval/copy-deck.test.ts). `intro` must never say that only people who can open the repository can read it (CLO L13).
   */
  bodyBlock: {
    heading: "What your agent asked to post",
    intro:
      "Written by your agent and shown as plain text. A hidden character appears as a code such as <U+200B>. Anyone who can open this repository on GitHub can read what is posted there.",
    prScope: "This approval covers opening the pull request only. It does not review the changes on the branch, and the branch can still change.",
    yes: "Yes",
    no: "No",
    notSet: "Not set. GitHub decides.",
    descriptionAbsent: "No description in this request.",
    descriptionEmpty: "The description is included but empty.",
    commentEmpty: "The comment is empty.",
    size: (lines: number, chars: number) =>
      `${lines} ${lines === 1 ? "line" : "lines"}, ${chars} ${chars === 1 ? "character" : "characters"} in total. If the text is longer than the box, scroll inside it to read the rest.`,
    headOwner: "The part before the colon is the GitHub account or organization this branch comes from.",
    missing:
      "This card can't show what your agent asked to post, so it can't be approved here. Reload to try again. If this message stays, let the request expire and ask your agent again.",
  },
  chip: { updates: "UPDATES BRANCH", creates: "CREATES BRANCH", deletes: "DELETES BRANCH", forcePush: "FORCE-PUSH" },
  none: "none",
  zeroSha: "(none)",
  old: "old",
  new: "new",
  showMore: (n: number) => `Show ${n} more lines`,
  warning: {
    forcePushTitle: "Overwrites the history of",
    forcePushBody:
      "This is a force-push. Instead of adding to the branch, it replaces what is on GitHub now. Work on this branch that your agent's version does not include will no longer be on the branch.",
    /** `fast_forward: "unknown"` (CTO F51): the same warning, plus this line. */
    forcePushUnconfirmed: "Soleur could not confirm this keeps the branch history, so it is shown as a force-push.",
    branchDeleteTitle: "Deletes the branch",
    branchDeleteBody: (repository: string) =>
      `This removes the branch from ${repository}. Work that exists only on this branch will no longer appear in the repository.`,
  },
  info: {
    push: "If you approve, your GitHub access can be used once, for these exact branch changes, in this conversation only.",
    request: "If you approve, your GitHub access can be used once, for this exact request, in this conversation only.",
  },
  singleUse: { push: "One-time · these exact branch changes", request: "One-time · this exact request" },
  stale: {
    title: "Your approval was not recorded",
    body: (what: VendWhat) =>
      `This card is out of date: the request changed after you saw it, or this page is running an older version of Soleur. Your GitHub access was not used for this ${what}. Reload to see the current request, then decide again.`,
    reload: "Reload request",
    footer: "Approve returns after a reload",
  },
  /**
   * #11637 PR-3b2 (AC-B16; CPO P-e and Q1, copywriter C4 2026-12-11): approving a vend request while the credential broker is
   * off for the workspace, or its flag could not be read. Copy deck rows "Approving unavailable" (pinned by
   * test/approval/copy-deck.test.ts). `alert` shares the out-of-date alert's slot and title; `pendingNote`, `approvedTitle` and
   * `approvedLine` are the landing page's render-time states (`canApprove` false). `time` is the approval's expiry.
   */
  brokerOff: {
    title: "Your approval was not recorded",
    body: (what: VendWhat) =>
      `Approving requests to use your GitHub access isn't available for this workspace right now. Your GitHub access was not used for this ${what}. You can still deny it, or let it expire on its own.`,
    pendingNote: (what: VendWhat) =>
      `Approving isn't available for this workspace right now, so this page shows only Deny. Your GitHub access was not used for this ${what}. If you do nothing, the request expires on its own.`,
    // CPO review P7 (2026-12-11, supersedes Q1): no retry claim (with the flag off a retry is not refused); the approval is
    // usable once, for this exact push or request, only in this same conversation.
    approvedTitle: (_what: VendWhat) => "Approved. This approval can't be used right now.",
    approvedLine: (what: VendWhat, time: string) =>
      `Approving requests to use your GitHub access isn't available for this workspace right now, so this approval can't be used yet and has not been used. If approving becomes available again before this approval expires at ${time}, your agent can use it once, for this exact ${what}, but only in this same conversation. Revoke the approval to stop that.`,
  },
  badge: { approved: "Approved · one use", used: "Used once" },
  approvedTitle: (what: VendWhat) => `Approved. This ${what} can use your GitHub access once.`,
  approvedLine: (what: VendWhat) =>
    `Your GitHub access can be used once, for this exact ${what}, when your agent retries it. This card does not report whether GitHub accepted it.`,
  approvedLateNeutral: (what: VendWhat) =>
    `Approved. If your agent is still waiting it will continue; if not, ask it to try the same ${what} again in this conversation.`,
  revokeHint: (what: VendWhat) =>
    `Changed your mind? Revoking stops your GitHub access from being used for this ${what}, if it has not been used yet. The same ${what} is then refused in this conversation for 1 hour.`,
  usedLine: (what: VendWhat) => `Your GitHub access was used once for this ${what}. This card does not report whether GitHub accepted it.`,
  revokeTooLate: (what: VendWhat) => `Your revoke came too late: your GitHub access was already used once for this ${what}.`,
  deniedLine: (what: VendWhat) =>
    `Your GitHub access was not used for this ${what}. The same ${what} is refused in this conversation for 1 hour; after that your agent can ask again.`,
  revokedLine: (what: VendWhat) =>
    `Your GitHub access can't be used for this ${what}. The same ${what} is refused in this conversation for 1 hour; after that your agent can ask again.`,
  expiredLine: (what: VendWhat) =>
    `This request expired. Your GitHub access was not used for this ${what}. Ask your agent again if you still want this ${what}.`,
  /** Inbox row titles (copy deck "Inbox" rows). Plain text: the inbox renders a text node, so no code font. */
  inbox: {
    pushWhat: (n: number, repository: string) => `push to ${n} ${n === 1 ? "branch" : "branches"} in ${repository}`,
    restWhat: (verb: string, path: string, repository: string) => `${verb.toLowerCase()} ${path} in ${repository}`,
    pending: (what: string) => `Approval needed: ${what} with the GitHub access you connected to Soleur`,
    // The item belongs to the workspace, so another Owner may have decided: no "You" (copywriter, 2026-12-26).
    approved: (what: string) => `Approved for one use of your GitHub access: ${what}`,
    rejected: (what: string) => `Denied, so your GitHub access was not used: ${what}`,
    revoked: (what: string) => `Approval revoked, so your GitHub access can't be used: ${what}`,
    consumed: (what: string) => `Your GitHub access was used once: ${what}`,
    expired: (what: string, kind: VendWhat) => `Approval expired: ${what}. Your GitHub access was not used for this ${kind}.`,
    expiredAfterApproval: (what: string, kind: VendWhat) =>
      `Approved, but your agent never asked again: ${what}. Your GitHub access was not used for this ${kind}.`,
  },
} as const;

/**
 * PROVISIONAL (needs CPO and CLO sign-off before `approval-queue` is ON for anyone but a Jikigai canary).
 *
 * The workspace-autonomy card changes what every future approval looks like, so its wording is a product and a legal
 * statement, not a UI string. Wireframe 03 note 3: "Copy for this row needs CPO/CLO sign-off before build." Until the
 * sign-off is recorded this constant is the only place the wording lives, `PROVISIONAL` is true, and a test fails the
 * moment the sign-off flag is flipped without the reviewer fields being filled in. Do not edit the wording without them.
 */
export const AUTONOMOUS_CARD_COPY_PROVISIONAL = {
  PROVISIONAL: true,
  signOff: { cpo: null as string | null, clo: null as string | null },
  settingOn: "Agent approval: Ask first → Autonomous",
  settingOff: "Agent approval: Autonomous → Ask first",
  appliesTo: "All agents, all members, all connected accounts",
  consequenceExtraOn: "Once switched on, agents here stop asking you before they act on supported actions.",
  consequenceExtraOff: "Once switched, agents here ask you before they act on supported actions.",
} as const;

/** Push and email copy (copy deck sections A and B). Fixed strings; the email may interpolate only the three named values. */
export const APPROVAL_NOTIFY_COPY = {
  requested: {
    pushTitle: "Approval needed",
    pushBody: "A request needs your decision. Open to review.",
    emailSubject: "Soleur: a request needs your decision",
    emailHeading: "A request needs your decision",
    emailCta: "Open request",
  },
  expired: {
    pushTitle: "Approval request expired",
    pushBody: "A request expired before it was decided. It ran nothing.",
    emailSubject: "Soleur: a request expired without being run",
    emailHeading: "A request expired",
    emailCta: "Open Soleur",
  },
} as const;

export type ApprovalNotifyKind = keyof typeof APPROVAL_NOTIFY_COPY;

export interface ApprovalEmailValues {
  firstName?: string | null;
  workspaceName?: string | null;
  /** ISO timestamp; formatted as an unambiguous UTC date-time. */
  expiresAt?: string | null;
}

/** "Wed 29 Oct, 10:42 UTC": the one interpolated date-time ({expiry_date_time_tz}). Empty for an unparseable value. */
export function formatExpiryDateTimeTz(iso: string | null | undefined): string {
  if (!iso) return "";
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return "";
  const d = new Date(t);
  const day = new Intl.DateTimeFormat("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" }).format(d);
  const time = new Intl.DateTimeFormat("en-GB", { hour: "2-digit", minute: "2-digit", hour12: false, timeZone: "UTC" }).format(d);
  return `${day}, ${time} UTC`;
}

/**
 * The email body as plain-text lines (the HTML sink escapes each line). The ONLY interpolations are `firstName`,
 * `workspaceName` and the expiry date-time; callers sanitize them before passing them in.
 */
export function approvalEmailLines(kind: ApprovalNotifyKind, v: ApprovalEmailValues): string[] {
  const hi = v.firstName ? `Hi ${v.firstName},` : "Hi,";
  const ws = v.workspaceName ? v.workspaceName : "your workspace";
  if (kind === "expired") {
    return [
      hi,
      `A request from one of your agents in ${ws} expired before it was decided.`,
      "This request ran nothing. If you still want it done, ask your agent again in Soleur.",
    ];
  }
  const when = formatExpiryDateTimeTz(v.expiresAt);
  return [
    hi,
    `A request from one of your agents in ${ws} needs your decision. Open Soleur to see exactly what it would do, then approve or deny. If you do nothing, it expires${when ? ` on ${when}` : ""} and the request runs nothing.`,
  ];
}

export function approvalEmailFootnote(workspaceName?: string | null): string {
  const ws = workspaceName ? workspaceName : "your workspace";
  return `You are receiving this because you are the Owner of ${ws}. Request details are left out of this email on purpose.`;
}

/**
 * Countdown chip text ("Expires in 23h 41m"). `now` is injected so the chip is testable. Past the expiry the chip reads
 * "Expired": the server decides (a late decide is refused and flips the row), the chip never hides the buttons.
 */
export function formatExpiry(expiresAtIso: string, nowMs: number): { text: string; urgent: boolean; past: boolean } {
  const t = Date.parse(expiresAtIso);
  if (Number.isNaN(t)) return { text: "", urgent: false, past: false };
  const ms = t - nowMs;
  if (ms <= 0) return { text: APPROVAL_STATE_COPY.expired, urgent: true, past: true };
  const totalMin = Math.floor(ms / 60_000);
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  // Under one hour the chip turns amber (urgent) and drops the hours.
  if (h === 0) return { text: `Expires in ${Math.max(m, 1)}m`, urgent: true, past: false };
  return { text: `Expires in ${h}h ${m}m`, urgent: false, past: false };
}
