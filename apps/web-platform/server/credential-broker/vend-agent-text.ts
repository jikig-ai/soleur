/**
 * What the agent is told when a credential vend is refused (#11637 PR-3a, AC-A6, AC-A20): one entry per `VEND_REASONS`
 * value, so a new reason that has no text fails to compile (and the exhaustiveness test). Copy source: the Agent rows of
 * knowledge-base/product/design/approvals/credential-vend-copy-deck.md; the reasons the deck does not list follow its
 * register. Every "was not used" line is scoped to this push or request (CLO AC-L11): reads use the access without approval.
 *
 * A leaf: no import beyond the reason set and the import-free inject-host tuple. The host-spelling line renders the four
 * hosts from that tuple, so this file carries no archive-host literal (cron-egress-firewall.test.sh census). Nothing here
 * is interpolated from the request: the only variable parts are the kind (push or request), the cap that was hit and the
 * time a deny block lifts.
 *
 * CPO P1 (review of #13848, 2026-12-10): the reasons stay as F85 ruled them; the text is chosen by reason, subreason and
 * session history. `not-allowlisted` reads by `outside-allowlist` / `host-spelling`; `session-restart-required` / `web-off`
 * when web access was never seen on in the session says it is off; the three settings read failures share one retry-once
 * text; a push over the body cap has its own text.
 *
 * CPO P4-P7 (review of #13848 fix round 2, 2026-12-10): `approval-unavailable` / `hash-divergence` has its own text (it repeats
 * on every retry); one `graphql-refused` text covers reads and writes; `invalid-action` / `too-many-updates` has its own push
 * text; every text is printable ASCII (git's GET leg sends no charset). `{owner}/{repo}` in the GraphQL text is literal: gh
 * fills it in from the current repository.
 *
 * CPO P-a, P-b, P-c (#11637 PR-3b2, #13871; 2026-12-10, revised 2026-12-11; CTO G1-G3): reads that work with the broker off
 * and are refused with it on get a text naming the cause. `invalid-action` / `method-override` and `unclassified` pick a read
 * or a write text by `read` (method exactly GET or HEAD); `not-allowlisted` / `no-repository` has one text. Text only: every
 * refusal stays as it was (CLO L1).
 *
 * CPO review P1, P2, P8, P9, P10 (#11637 PR-3b2, 2026-12-11): the read `unclassified` text drops the release-download route
 * (the production sandbox denies the release-asset host); its tarball route rests on B1 (gh trusts the session CA). Every
 * tool is named "if it is in your tool list" and no `create_pull_request` tool is named. An approval covers a retry only if
 * it was not used yet, and never carries over to a new conversation. `host-spelling` names the four inject hosts, archive host included.
 */
import { GITHUB_INJECT_HOSTS } from "./inject-hosts";
import { VEND_CREATE_REFUSED_CODES, type VendReason } from "./vend-audit-keys";

// Bound in tuple order (web, API, uploads, archive), the names egress-policy.ts uses; the sentence puts archive before
// uploads, as the copy deck does. vend-agent-text.test.ts pins the exact sentence, so a reordered tuple fails there.
const [GITHUB_HOST, API_HOST, UPLOADS_HOST, ARCHIVE_HOST] = GITHUB_INJECT_HOSTS;
const HOST_SPELLINGS = `\`${GITHUB_HOST}\`, \`${API_HOST}\`, \`${ARCHIVE_HOST}\` or \`${UPLOADS_HOST}\``;

export interface VendAgentTextContext {
  /** The vend kind. Anything but a git push reads as a request. */
  kind?: "git-push" | "rest";
  /** `denied-recently`: when the block lifts, already formatted ("10:42 UTC"). */
  liftsAt?: string;
  /** The refusal's subreason (the audit's filtered value): picks the text within a reason (CPO P1). */
  subreason?: string;
  /** `session-restart-required` / `web-off`: false when this session never saw web access on (CPO P1). Unset reads as seen. */
  webAccessSeenOn?: boolean;
  /** `no-approval`: the conversation's earlier approval for this action was already used once. */
  afterUsedApproval?: boolean;
  /** `cap`: which pending cap was hit (AP429 conversation, AP430 workspace). Defaults to the workspace cap. */
  capScope?: "conversation" | "workspace";
  /**
   * The request's method is exactly `GET` or `HEAD` (CTO G3, #13871): picks the read text of `method-override` and
   * `unclassified` (CPO P-a, P-c). Unset reads as a write.
   */
  read?: boolean;
}

type Text = (c: VendAgentTextContext, what: "push" | "request") => string;

const NOT_USED = (what: string) => `The Owner's GitHub access was not used for this ${what}.`;

/**
 * CPO review P2 (#11637 PR-3b2, 2026-12-11): the two fixed way-out sentences. A tool is named only "if it is in your tool
 * list" (not every session registers it), and no text names a `create_pull_request` tool: the user opens the pull request.
 */
const PUSH = "For a push, use the `github_push_branch` platform tool if it is in your tool list.";
const OPEN_PR = "To open a pull request, tell the user to open it on GitHub for the pushed branch.";

/** CPO P1: the three settings read failures (`flag-off/read-failed`, `flag-off/fell-back`, `approval-unavailable/web-read-failed`). */
const SETTINGS_READ_FAILED = (what: string) =>
  `Soleur could not read this workspace's GitHub access settings just now. ${NOT_USED(what)} Retry the same command once in a minute; if it fails again, tell the user.`;
const isSettingsReadFailure = (c: VendAgentTextContext) => c.subreason === "read-failed" || c.subreason === "fell-back";

export const VEND_AGENT_TEXT: Readonly<Record<VendReason, Text>> = Object.freeze({
  "flag-off": (c, what) =>
    isSettingsReadFailure(c)
      ? SETTINGS_READ_FAILED(what)
      : `Using the Owner's GitHub access is not turned on for this workspace. Their GitHub access was not used for this ${what}. ${PUSH}`,
  "binding-invalid": (_c, what) =>
    `This conversation could not be matched to its workspace, so the Owner's GitHub access can't be used here. ${NOT_USED(what)} Tell the user and suggest starting a new conversation.`,
  "not-allowlisted": (c, what) => {
    if (c.subreason === "outside-allowlist") {
      return `This conversation can use the Owner's GitHub access only for its own repositories, and this ${what} is not for one of them. This includes public repositories and GitHub dependencies such as \`npm install github:...\`. ${NOT_USED(what)} Do not retry it with another URL, tool or command for the same repository: each is refused the same way. Tell the user which repository you needed and that it can't be reached from this conversation.`;
    }
    if (c.subreason === "no-repository") {
      return `This request does not name one of this conversation's repositories (for example a \`/search\`, \`/user\`, \`/rate_limit\` or \`/repositories/<id>\` address), and the Owner's GitHub access can be used only for those repositories. ${NOT_USED(what)} Do not retry it unchanged, and do not retry it as a search limited with \`repo:\`: that is refused the same way. If it is about one of this conversation's repositories, name the repository in the address instead, for example \`gh api repos/{owner}/{repo}/issues\`, search the checked-out repository with Grep or Read, or use the \`github_read_*\` and \`github_list_*\` tools if they are in your tool list. If you need something outside this conversation's repositories, such as creating a repository or a gist, tell the user it can't be done from here.`;
    }
    if (c.subreason === "host-spelling") {
      return `This ${what} names a GitHub host in a form Soleur does not accept, such as with a port, a user name or a trailing dot. ${NOT_USED(what)} Write the host exactly as ${HOST_SPELLINGS}, with nothing added, and retry once. If it is refused again, tell the user.`;
    }
    return `This kind of GitHub request can't use the Owner's GitHub access. ${NOT_USED(what)} Use a platform tool for this change if one is in your tool list; otherwise tell the user it can't be made from here.`;
  },
  "graphql-refused": (_c, what) =>
    `GitHub's GraphQL API can't be used with the Owner's GitHub access in this conversation, for reads or for writes, so commands such as \`gh pr create\`, \`gh pr view\` and \`gh pr list\` are refused here. ${NOT_USED(what)} Do not retry through GraphQL. To read, use the REST API instead, for example \`gh api repos/{owner}/{repo}/pulls\`. ${OPEN_PR}`,
  "read-not-supported": (_c, what) =>
    `This read can't use the Owner's GitHub access through this path. ${NOT_USED(what)} Use a \`github_read_*\` or \`github_list_*\` tool if one is in your tool list; otherwise tell the user.`,
  unclassified: (c, what) =>
    c.read === true
      ? `Soleur has no rule for this kind of GitHub read, so it can't use the Owner's GitHub access. ${NOT_USED(what)} Do not retry it unchanged. For a source archive, use \`gh api repos/{owner}/{repo}/tarball/<ref>\` instead of an \`/archive/\` URL. Release files and Git LFS files can't be downloaded with the Owner's GitHub access yet; tell the user if you need one. For anything else, read the checked-out repository with Grep or Read, or use a GitHub read tool such as \`github_read_pr\` if it is in your tool list.`
      : `Soleur could not tell what this GitHub request would change, so it can't use the Owner's GitHub access. ${NOT_USED(what)} Do not retry it unchanged. Git LFS can't be used with the Owner's GitHub access yet, for downloads or uploads; if this was a Git LFS request, tell the user. ${PUSH} ${OPEN_PR} Otherwise tell the user this change can't be made from here.`,
  "invalid-action": (c, what) => {
    if (c.subreason === "too-many-updates") {
      return "This push updates more than 100 refs at once, the most one approval can cover. The Owner's GitHub access was not used for this push. Do not retry it with `--tags`, `--all` or `--mirror`. Push only the branches and tags the user asked for, at most 100 refs per push, for example `git push origin <branch>` or `git push origin <tag1> <tag2>`, and tell the user each push needs its own approval.";
    }
    if (c.subreason === "method-override") {
      return c.read === true
        ? `This read has \`_method\` in its query, or a method-override header, and Soleur refuses both because they can turn a read into a write. \`_method\` counts anywhere in the query, including inside a value such as a search term, a branch name or a file path. ${NOT_USED(what)} Do not retry it unchanged: it is refused the same way. Rephrase the query so it does not contain \`_method\`, or read from the checked-out repository with Grep or Read instead, for example after \`git fetch\`.`
        : `This request asks GitHub to treat it as a different method, through \`_method\` in its query or a method-override header. Soleur refuses method overrides. ${NOT_USED(what)} Do not retry it unchanged. ${PUSH} ${OPEN_PR} Otherwise tell the user this change can't be made from here.`;
    }
    if (c.subreason === "body-not-showable") {
      return `The Owner's approval card can show only a plain UTF-8 JSON object for this request, so no new approval card was shown. A pull request takes \`title\`, \`head\`, \`base\` and optionally \`body\`, \`draft\` and \`maintainer_can_modify\`; a comment takes \`body\` only. Each member may appear once, as text (true or false for \`draft\` and \`maintainer_can_modify\`). \`title\` must be one line of 1 to 256 characters, not only spaces, with no tab, line break or other control character; a title read from a file often ends with a line break, so remove it. \`head\` and \`base\` must be printable ASCII without spaces; if the branch's real name is not, do not retry. ${NOT_USED("request")} Tell the user. If the request needs any other member, do not drop it and do not retry. Otherwise correct the request and retry once; if it is refused again, stop.`;
    }
    return `This request is not in a form an approval can cover exactly, so it can't use the Owner's GitHub access. ${NOT_USED(what)} Do not retry it unchanged; tell the user what you were trying to do.`;
  },
  "approval-unavailable": (c, what) => {
    if (c.subreason === "web-read-failed") return SETTINGS_READ_FAILED(what);
    if (c.subreason === "hash-divergence") {
      return `Soleur could not match this ${what} to the Owner's approval, so the approval was not used, even if the Owner's card shows it as approved. ${NOT_USED(what)} Do not retry it: each retry is refused the same way. Tell the user the approval could not be used and that this needs a fix on Soleur's side. ${PUSH}`;
    }
    return `The approval check did not answer in time. ${NOT_USED(what)} Retry the same command once in a minute; if it fails again, tell the user.`;
  },
  "no-approval": (c) =>
    c.afterUsedApproval
      ? "The Owner's approval for this exact request was already used once. It does not cover a second attempt. If GitHub rejected the first attempt, do not retry it: tell the user what GitHub said and stop. Otherwise a new approval card is now in this conversation; tell the user it is waiting for the Owner and stop. Retry the same command unchanged only after the Owner decides."
      : "This needs the workspace Owner's approval to use their GitHub access. An approval card is now in this conversation. Tell the user it is waiting for the Owner and stop; do not retry in a loop. Retry the exact same command only after the Owner decides. Do not amend, rebase or add commits: any change makes it a new request.",
  "ambiguous-approval": (_c, what) =>
    `More than one approval in this conversation matches this exact request, so none of them was used. ${NOT_USED(what)} Tell the user; they can revoke the extra approvals in this conversation.`,
  // The deck's "requester is a member" row is superseded (CPO P1, 2026-12-10): no producer; this row names the Owner as the decider.
  pending: () =>
    "An approval for this exact request is still waiting for the workspace Owner. Tell the user and stop; do not retry in a loop. Retry the same command unchanged only after they decide. Do not amend, rebase or add commits: a new commit changes the request and needs a new approval.",
  "consume-failed": (_c, what) =>
    `The approval for this exact request could not be used: it expired, was revoked, was already used, or no longer matches. ${NOT_USED(what)} Retrying the same command shows the Owner a new approval card if one is needed. If it fails again for the same command, stop and tell the user.`,
  internal: (_c, what) =>
    `Something went wrong on Soleur's side while checking this request. ${NOT_USED(what)} Retry once; if it fails again, tell the user.`,
  cap: (c, what) =>
    c.capScope === "conversation"
      ? `This conversation already has 5 requests to use the Owner's GitHub access waiting for a decision, so no new card was shown. ${NOT_USED(what)} Ask the user to decide the waiting requests in their inbox, then retry.`
      : `This workspace already has 20 requests to use the Owner's GitHub access waiting for a decision, so no new card was shown. ${NOT_USED(what)} Ask the user to decide the waiting requests in their inbox, then retry.`,
  "denied-recently": (c, what) =>
    `The workspace Owner denied or revoked this exact request less than an hour ago, so no new approval card was shown. Their GitHub access was not used for this ${what}. ${
      c.liftsAt ? `You can ask again after ${c.liftsAt}.` : "You can ask again in an hour at most."
    } Ask the user what they want instead.`,
  "body-too-large": (c, what) =>
    // #13872: REST only (a push has its own cap and text), so the push branch stays first.
    what === "push"
      ? "This push sends more than 3 MiB, the most one approval can cover. The Owner's GitHub access was not used for this push. Do not amend, squash or rebase to make it smaller. Push fewer new commits at a time, for example an earlier commit first with `git push origin <commit>:refs/heads/<branch>`, and tell the user each push needs its own approval. Or use the `github_push_branch` platform tool if it is in your tool list. If one commit alone is over 3 MiB, tell the user it can't be pushed from here."
      : c.subreason === "body-over-card-cap"
        ? `This request's JSON body is larger than 64 KiB, the most the Owner's approval card can show in full, so no new approval card was shown. The size includes JSON escaping: some tools write each \`<\`, \`>\` and \`&\` as a six-character code, which makes the body larger. ${NOT_USED(what)} Tell the user. Shorten the text and retry once; if it is refused again, stop. Do not split it into several requests unless the user asks.`
        : `This request's body is larger than 3 MiB, the most one approval can cover. ${NOT_USED(what)} Split the change into smaller requests.`,
  "session-restart-required": (c, what) =>
    c.subreason === "web-off" && c.webAccessSeenOn === false
      ? `Agent web access is off for this workspace, so this conversation can't reach GitHub with the Owner's GitHub access. ${NOT_USED(what)} Do not retry in a loop. Tell the user that a workspace Owner can turn on Agent web access in the workspace settings, then start a new conversation and retry there. ${PUSH}`
      : `GitHub access settings for this workspace changed during this conversation. ${NOT_USED(what)} Ask the user to start a new conversation, then retry there. An approval the Owner gave in this conversation does not carry over to the new conversation. ${PUSH}`,
  // CPO P-d (#11637 PR-3b2, 2026-12-10): the dead chain's 503 body (the forwarder's latched route); the session-level notice
  // is a separate text (Phase 6). Cause-neutral (R22).
  "chain-dead": (_c, what) =>
    `The connection this session uses to reach GitHub is down and does not come back in this session. ${NOT_USED(what)} Do not retry in a loop. Tell the user that GitHub can't be reached with the Owner's GitHub access from this conversation right now. For a push, use the \`github_push_branch\` platform tool if it is in your tool list; after the push, the user opens the pull request for that branch on GitHub. If the user asks again later, retry the same command unchanged once. An approval the Owner gave that was not used yet still covers it until 1 hour after it was requested; otherwise the Owner must approve again. If that retry is refused the same way, suggest starting a new conversation; an approval the Owner gave in this conversation does not carry over to it.`,
});

/** The agent's text for a refusal. */
export function vendAgentText(reason: VendReason, c: VendAgentTextContext): string {
  return VEND_AGENT_TEXT[reason](c, c.kind === "git-push" ? "push" : "request");
}

/**
 * The refusal of `create_vend_approval_request` (mig 198), by SQLSTATE (AC-A28): a cap is `cap`, a recent deny is
 * `denied-recently`, never a paging reason. A refusal of the call itself (a bad argument 22023, a user identity 42501, a
 * plain RAISE P0001) is `binding-invalid` (CTO F58): retrying cannot help. Anything else means the approval store did not
 * answer as expected.
 */
export function vendCreateRefusalReason(
  code: string,
):
  | { reason: "cap"; capScope: "conversation" | "workspace" }
  | { reason: "denied-recently" }
  | { reason: "binding-invalid" }
  | { reason: "approval-unavailable" } {
  if (code === "AP429") return { reason: "cap", capScope: "conversation" };
  if (code === "AP430") return { reason: "cap", capScope: "workspace" };
  if (code === "AP431") return { reason: "denied-recently" };
  if ((VEND_CREATE_REFUSED_CODES as readonly string[]).includes(code)) return { reason: "binding-invalid" };
  return { reason: "approval-unavailable" };
}

/**
 * The live chain's prompt section (#11637 PR-3b2 review CPO P6; moved here from b1-seam.ts by review R-B). The dispatcher
 * appends it ONLY when the session's broker chain is live, as the last GitHub section, after the baseline prompt, the kb-sync
 * held line and the GitHub-read addendum, so its first paragraph overrides the earlier GitHub statements it names (CPO
 * fix-round P2, P3: the no-push rule, the "never run `git push`" held-line text and GH_403's automatic-retry promise). It
 * overrides nothing else: `ccPushPromptAddendum` stays authoritative for `github_push_branch` ("the only way to push a
 * branch" when that tool is listed), which the push bullet below agrees with. The
 * dispatcher reaches it through the B-1 seam's re-export; it is not in cc-dispatcher.ts because the approval runner census
 * reads any quoted tool name there as a registration. Every bullet is a pre-flag-on measurement item on #13946.
 */
export const BROKER_LIVE_PROMPT_ADDENDUM =
  "## GitHub access in this session\n" +
  "`gh` and git commands work in this session for this conversation's GitHub repositories. This replaces any earlier " +
  "statement in this prompt that `gh` and git network commands do not work here, fail at AUTH or carry no GitHub " +
  "credentials, that GitHub reads are limited to public repositories, that you must not run `git push` or that pushing or " +
  "publishing code changes is not available, or that the platform retries a refused `gh` command automatically.\n" +
  "- Reads such as `git fetch`, `git clone` and `gh api repos/{owner}/{repo}/...` work without an approval.\n" +
  "- Every push needs the workspace Owner's approval. To push, use the `github_push_branch` tool if it is in your tool " +
  "list; otherwise use `git push origin <branch>`. Push to a feature branch only, and never force-push.\n" +
  "- If a command is refused, follow the reason and next step in its output, if there is one. If it says an approval card " +
  "is waiting, tell the user and stop; retry the exact same command only after the Owner decides.\n" +
  "- `gh` commands that use GitHub's GraphQL API, such as `gh pr create`, `gh pr view` and `gh pr list`, are refused. " +
  "Read with `gh api repos/{owner}/{repo}/...` instead. To open a pull request, tell the user to open it on GitHub for " +
  "the pushed branch.\n" +
  "- Other repositories, release files, Git LFS files and workflow logs can't be reached this way.\n" +
  "- This access lasts about 1 hour per session. When it ends, a Soleur notice tells you.\n" +
  "- If a command fails with a certificate error, do not turn off certificate checks or change certificate settings; " +
  "tell the user.";
