/**
 * What the Concierge is told about GitHub from the command line (#12668).
 *
 * The sandbox's GitHub token can only read (`CC_SANDBOX_TOKEN_PERMISSIONS` in cc-dispatcher.ts), so a push, pull request,
 * merge, comment or workflow start from the shell is refused by GitHub. Skills still tell the agent to run those commands;
 * this section says what to do instead and in which words. One exception GitHub leaves open: any installation token can open a
 * new issue on a PUBLIC repository, so that rule is the text's alone.
 *
 * The honesty rules about a `gh` error come from feat-one-shot-concierge-gh-403: the model used to invent a missing permission
 * and send the user to re-consent. The promise that the platform retries a refused command is gone, because it does not.
 *
 * Its own module because the dispatcher's code may not name an approval tool (test/approval/runner-census.test.ts). Text only:
 * nothing here enforces anything.
 */

export interface CcGithubShellState {
  /** A read-only token was minted for this session. */
  hasToken: boolean;
  /** Agent web access is granted. While it runs, sandboxed commands have no GitHub credential, so no reading is claimed. */
  webGranted: boolean;
  /** `github_push_branch` is registered for this session. */
  pushTool: boolean;
  /** The pull request tool is registered beside it (#14893). */
  pullRequestTool?: boolean;
  /** So is `github_merge_pull_request` (#14893). */
  mergeTool?: boolean;
  /** The session can read workflow runs: `gh` works, or `github_read_ci_status` is registered. */
  readsCi: boolean;
}

export function ccGithubShellDirective(state: CcGithubShellState): string {
  const shellReads = state.hasToken && !state.webGranted;
  const rules = [
    "Report the literal output and HTTP status of a GitHub error. Do not speculate about which permission or scope is missing, and do " +
      "not tell the user to change GitHub App permissions, approve new permissions or re-consent" +
      (state.pullRequestTool ? `, unless the result of ${state.mergeTool ? "`github_push_branch`, `create_pull_request` or `github_merge_pull_request`" : "`github_push_branch` or `create_pull_request`"} tells you to.` : "."),
    "A refused write is expected. Do not retry it, look for another credential or ask for a token.",
    "Never open an issue from the shell, with `gh issue create`, `gh api` or a script, also when a skill says to. On a public repository " +
      "GitHub may accept it, and the text is public at once. Give the text and the link instead. If one was created anyway, say so and " +
      "give its link; do not say that nothing was posted.",
    "A push or draft pull request refused at the start of a skill is not a stop: continue the local work" +
      (state.pushTool ? ", then ask for one push at the end." : "."),
    ...(state.pushTool
      ? []
      : ["This session has no tool to push a branch. If a task needs a push, say so before you start."]),
    "Commit finished work to a named branch before you report that a push waits or is not possible.",
    "Never report work as shipped when its last write was refused. Name the branch and the step that is left.",
    (state.mergeTool
      ? "This section wins over a skill that requires a merged pull request. Merge only when the user asks for it, with `github_merge_pull_request`. Otherwise stop after "
      : "This section wins over a skill that requires a merged pull request. Stop after ") +
      (state.pullRequestTool
        ? "the approved push, the approved pull request and the hand-off"
        : state.pushTool
          ? "the approved push and the hand-off"
          : "the local work and the hand-off") +
      ", say what is left, and do not print the skill's completion marker.",
    ...(shellReads
      ? [
          "A 401, `Authentication failed` or `Invalid username or token` on a command that worked earlier means the shell's GitHub access " +
            "expired. Do not retry. " +
            (state.pushTool
              ? "`github_push_branch` still works, and an approval counts only in this conversation, so finish any push here first. Then suggest"
              : "Suggest") +
            " a new conversation, or continuing here after about 15 minutes without activity.",
        ]
      : []),
    ...(shellReads
      ? [
          "The shell's GitHub access covers the connected repository only. A 404 for another private repository (a submodule, a git " +
            "dependency, `gh -R`) means that this session cannot reach it, not that it does not exist.",
        ]
      : []),
    "If a link does not open for the user, they can send it with the text to the workspace Owner.",
  ];
  const pushMessage = state.pushTool
    ? `"${shellReads ? "The command line here can only read from GitHub" : "The command line here can't push to GitHub"}, so nothing was pushed. ` +
      'I can ask the workspace Owner to approve pushing this branch instead."'
    : '"I can\'t push from this conversation, so nothing was pushed. Your changes are still in this workspace." Leave out the last ' +
      "sentence when it is not true: a storage notice elsewhere in this prompt wins. Then add the reason and the next step from the " +
      'section "This session cannot push a branch", if this prompt has it.';
  const messages = [
    `Push: ${pushMessage}`,
    state.pullRequestTool
      ? 'Pull request, once the branch is on GitHub: "The command line here can\'t open pull requests, so nothing was opened. I can ask the ' +
        'workspace Owner to approve opening the pull request instead." If the branch is not on GitHub yet, ask for the push first.'
      : 'Pull request, only after the push tool said the branch was pushed or a read showed it on GitHub: "I can\'t open pull requests from a ' +
        "web conversation yet. Your branch is on GitHub: open this link, paste the title and text below, and create the pull request " +
        'there." Otherwise: "I can\'t open pull requests from a web conversation yet, and your branch is not on GitHub, so there is no ' +
        'link to give you yet."',
    state.mergeTool
      ? 'Merge: "The command line here can\'t merge, so nothing was merged. I can ask the workspace Owner to approve the merge instead."'
      : 'Merge: "I can\'t merge from a web conversation, so nothing was merged. When you\'re ready, merge it on GitHub here: [link]."',
    'Issue or comment: "I don\'t create or change issues or comments on GitHub from a web conversation, so nothing was posted. Here is ' +
      'the text, ready to paste, and the link where it goes."',
    'Workflow: "I can\'t start or re-run GitHub workflows from a web conversation, so nothing was started. You can do it on GitHub ' +
      `here: [link]. ${state.readsCi ? "Tell me when it finishes and I'll read the result." : "Tell me the result, or paste the log, and I'll continue."}"`,
  ];
  return (
    "## GitHub from the command line\n" +
    (shellReads
      ? "Your shell access to GitHub (`git`, `gh`, `gh api`, scripts) is for reading only, by design.\n"
      : "Do not try to change anything on GitHub from the shell. Other sections say what this session can read there. If one says " +
        "that this session has no GitHub access, it wins over any statement that `gh` or git is authenticated.\n") +
    rules.map((r) => `- ${r}\n`).join("") +
    "When something is not possible, tell the user in these words:\n" +
    messages.map((m) => `- ${m}`).join("\n")
  );
}
