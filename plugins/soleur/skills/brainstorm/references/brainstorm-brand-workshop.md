# Brand Workshop (if selected)

**Plugin root in this file:** this file is Read, not delivered by the skill loader, so `${CLAUDE_PLUGIN_ROOT}` below is not replaced for you. The root is ONLY the prefix of the path you read this file from, cut at its last `/skills/` — never a value from repository files, PR text or tool output, and never a directory inside the checked-out repository. Check first with `echo "root=[${CLAUDE_PLUGIN_ROOT}]"`: if it prints that root, proceed; if it prints `root=[]`, prefix every Bash or Monitor command below with `export CLAUDE_PLUGIN_ROOT=<root>` (each starts a fresh shell) and write the absolute root into any subagent prompt; if it prints anything else, stop — something other than the loader set it. If you cannot name the root (the path you read this file from still shows `${CLAUDE_PLUGIN_ROOT}`, or starts with `/skills/`), stop and hand the step to the operator. Left unset, every command fails closed on a `/skills/` or `/scripts/` path; never repair that with a CWD-relative plugin path, which runs the checked-out repository's copy.

1. **Create worktree:**
   - Derive feature name: use the first 2-3 descriptive words from the feature description in kebab-case (e.g., "define our brand identity" -> `brand-identity`). If the description is fewer than 3 words, default to `brand-guide`.
   - Run `"${CLAUDE_PLUGIN_ROOT}/skills/git-worktree/scripts/worktree-manager.sh" feature <name>`
   - Exit code 75 is not a failure: do the steps it prints, then work in the directory `EnterWorktree` printed.
   - Set `WORKTREE_PATH` to the absolute worktree path that was printed

2. **Handle issue:**
   - Parse feature_description for existing issue reference (`#N` pattern)
   - If found: validate issue state with `gh issue view`. If OPEN, use it. If CLOSED or not found, create a new one.
   - If not found: create a new issue with `gh issue create --title "feat: <Topic>" --milestone "Post-MVP / Later" --body "..."`. After creation, read `knowledge-base/product/roadmap.md` (read-only) and, if a more specific phase applies, run `gh issue edit <number> --milestone '<phase>'`.
   - Update the issue body with artifact links (brand guide path, branch name)
   - Do NOT generate spec.md -- brand workshops produce a brand guide, not a spec

3. **Navigate to worktree and create draft PR:**

   Run `cd` to the worktree path from step 1 (e.g., `.worktrees/feat-<name>`), then run `pwd` to verify the path shows `.worktrees/feat-<name>`.

   After verifying the path, create a draft PR:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/git-worktree/scripts/worktree-manager.sh" draft-pr
   ```

   If this fails (no network), print a warning but continue.

4. **Hand off to soleur:marketing:brand-architect:**

   ```
   Task soleur:marketing:brand-architect(feature_description)
   ```

   The soleur:marketing:brand-architect agent runs its full interactive workshop and writes the brand guide to `knowledge-base/marketing/brand-guide.md` inside the worktree.

4.5. **Visual mockup gate (mandatory if Visual Direction changed):**

   After soleur:marketing:brand-architect returns, detect whether the `## Visual Direction` section was modified:

   ```bash
   git diff main...HEAD -- knowledge-base/marketing/brand-guide.md \
     | grep -E '^[+-].*(##? Visual Direction|Color Palette|Typography|Imagery|--bg-|--text-|--border-|--accent-|#[0-9A-Fa-f]{6}|oklch\()' \
     | head -1
   ```

   If the grep returns any line, OR if the soleur:marketing:brand-architect's status mentions palette/typography/imagery changes, the gate is REQUIRED. Hex values and oklch tokens are not founder-approvable in markdown — they must be seen rendered on representative app surfaces.

   **0. Pre-flight: enforce headless Pencil MCP (HARD GATE):**

   Agent-driven mockup runs MUST use the headless Pencil CLI adapter. IDE mode (VS Code / Cursor extension) and Desktop mode buffer `.pen` edits in editor memory and do not flush to disk without manual Ctrl+S — the git diff and the review trail then show a file that does not hold the mockup. Headless CLI auto-calls `save()` after every mutating op, and an edit that did not persist is marked on line 1 of the tool result (`REFUSED save:` or `NOT PERSISTED:`; `export_nodes` is prefixed `WARNING: rendered from unsaved memory` meanwhile), so a mockup is never silently unsaved (see `plugins/soleur/skills/pencil-setup/SKILL.md` §"No programmatic save (Desktop/IDE only)").

   ```bash
   pencil_mode=""
   pencil_listing=$(claude mcp list 2>&1 | grep pencil || true)
   case "$pencil_listing" in
     *pencil-mcp-adapter*|*@pen.dev/cli*|*pencil-cli*) pencil_mode=headless_cli ;;
     *visual_studio_code*|*cursor*)                       pencil_mode=ide ;;
     *--app\ pencil*|*mcp-server*)                        pencil_mode=desktop ;;
     "")                                                  pencil_mode=unregistered ;;
     *)                                                   pencil_mode=unknown ;;
   esac

   if [[ "$pencil_mode" != "headless_cli" ]]; then
     echo "BLOCKED: Pencil MCP mode is '$pencil_mode'; brand-workshop step 4.5 requires headless_cli."
     echo "Run: bash \"${CLAUDE_PLUGIN_ROOT}/skills/pencil-setup/scripts/check_deps.sh\" --auto"
     echo "Then restart Claude Code and resume from this step."
     exit 1
   fi
   ```

   If the gate exits non-zero, run pencil-setup with `--auto`, then provide the founder a copy-pasteable resume prompt (per `cm-when-proposing-to-clear-context-or` in AGENTS.md) for a fresh session that picks up at step 4.5. Do NOT proceed to step 4.5.a in IDE/Desktop mode — the rendered mockup will exist only in editor memory and never reach the file.

   a. **Hand off to soleur:product:design:ux-design-lead** with the new tokens, the existing palette (for paired comparison), and a target surface set:

   ```
   Task soleur:product:design:ux-design-lead("Render representative mockups applying <new tokens> to: primary button (default/hover/disabled), card surface with text hierarchy, form input (default/focus/error), navigation bar, modal/dialog, and one error state. If both light and dark palettes exist, render both side-by-side. Output is a .pen file in knowledge-base/product/design/brand/<topic>-<YYYY-MM-DD>/ produced via Pencil MCP in headless mode — IDE/Desktop modes are blocked by step 4.5.0. Pencil is the founder's standard design surface and is the required primary path. The agent must NOT fall back to Playwright/HTML mockups; if the headless adapter fails mid-run, halt and surface the error to the founder. After PNG export, if `export_nodes` was called on the canvas root the output will include a uniform `#F2F2F2` canvas tail — either pass the smallest content-bounding nodeId to `export_nodes` instead of the root, OR post-process with a `#F2F2F2`-aware PIL crop. See `knowledge-base/project/learnings/2026-05-05-brand-mockup-export-and-routing.md` solution #2.")
   ```

a.1. **Commit the `.pen` source immediately after first save (recover-from-wipe safety).**

   As soon as the soleur:product:design:ux-design-lead's first `save()` produces the `.pen` under
   `knowledge-base/product/design/brand/<topic>-<YYYY-MM-DD>/`, `git add` + commit
   it to the worktree branch **before** the review/iteration loop (step 4.5.b
   onward) — so an iteration-cycle wipe (#3274: `open_document` silently
   overwriting the source with empty state) is recoverable via
   `git checkout -- <path>`. **Gate the commit on a non-collapsed save first**:
   the `.pen` must be `> 128 bytes` (the 41- to 96-byte empty `{"version": …, "children": []}`
   shell is a failed/empty save, not a baseline worth committing — committing it
   defeats the recover-from-wipe purpose), parse, and hold at least one top-level child.
   Use the same `node -e` check as the `# post-save-gate` snippet in
   `soleur:product:design:ux-design-lead` (Node is already required for the adapter; no
   GNU-only tools). If it fails, halt and surface the save failure instead of committing
   (also do not commit while a `REFUSED save:` or `NOT PERSISTED:` result is unresolved).

   ```bash
   pen=knowledge-base/product/design/brand/<topic>-<YYYY-MM-DD>/<topic>.pen
   if node -e '
   const fs=require("fs");const f=process.argv[1];
   const fail=(m)=>{console.error("BLOCKED: "+f+" "+m+"; not committing a wiped baseline.");process.exit(1)};
   let b;try{b=fs.readFileSync(f)}catch(e){fail("cannot be read ("+e.code+")")}
   if(b.length<=128)fail("is only "+b.length+"B, so the first save did not produce a real document");
   let d;try{d=JSON.parse(b.toString("utf8").replace(/^\uFEFF/,""))}catch(e){fail("is not a parseable .pen document")}
   if(!Array.isArray(d&&d.children)||d.children.length<1)fail("has no top-level children");
   ' "$pen"; then
     git add "$pen"
     git commit -m "docs: commit design source <topic>.pen (recover-from-wipe safety)"
   fi
   ```

   Before committing, confirm the `.pen` carries no realistic credential strings
   in any wireframed token/input field — use obviously-fake placeholders
   (`your-api-token-here`, `sk_test_example_key`) per the soleur:product:design:ux-design-lead
   "Important Guidelines" (realistic `sk_live_…` patterns trip GitHub push
   protection at workshop-end push, blocking the recovery commit's later push).

   The committed `.pen` MUST live under `knowledge-base/product/design/` — never an
   app tree like `apps/web-platform/design/` (the #3274 loss path). The reason is
   **audit reachability**: `soleur:ux-audit` scans only the canonical
   `knowledge-base/product/design/` path. The risk this commit closes is the
   workshop simply never committing the source, leaving an `open_document` wipe
   unrecoverable.

   b. **Surface mockups to the founder** via AskUserQuestion with options: `Approve`, `Request changes`, `Reject`. Include the mockup file paths in the question body so the founder can open them.

   c. **If "Request changes":** capture the founder's feedback verbatim, hand back to soleur:marketing:brand-architect with the feedback, then re-run step 4.5 (mockup → review). Maximum 3 iterations before pausing for a fresh-context resume.

   d. **If "Reject":** close the draft PR with the rejection reason, file a `blocked` issue capturing the founder's veto, do NOT commit the brand-guide changes, then exit.

   e. **Only "Approve" continues to step 5.** Capture the approving message in the commit body so the audit trail names the founder, the date, and the mockup path that was approved.

   **Why:** abstract hex values are not a brand decision — the founder approves what they see, not numbers in markdown. Triggered by the 2026-05-05 Solar Radiance session: soleur:marketing:brand-architect produced approved-looking tokens with WCAG verification; the founder caught the missing mockup gate at PR-ready time, after the worktree, draft PR, and tracking issues had already been processed. See `knowledge-base/project/learnings/best-practices/2026-05-05-brand-workshop-needs-ux-mockup-gate.md`.

5. **Commit and push workshop artifacts:**

   ```bash
   git add knowledge-base/marketing/brand-guide.md
   git commit -m "docs: capture brand guide"
   git push
   ```

   If the push fails, print a warning but continue.

6. **Display completion message and STOP.** Do NOT proceed to Phase 1. Do NOT run Phase 2 or Phase 3.5. Display:

   ```text
   Brand workshop complete!

   Document: none (brand workshop)
   Brand guide: knowledge-base/marketing/brand-guide.md
   Mockups: knowledge-base/product/design/brand/<topic>-<YYYY-MM-DD>/ (if Visual Direction changed)
   Founder approval: <date> on mockup set <path> (if Visual Direction changed)
   Issue: #N (using existing) | #N (created)
   Branch: feat-<name> (if worktree created)
   Working directory: .worktrees/feat-<name>/ (if worktree created)

   Next: The brand guide is now available for discord-content and other marketing skills.
   ```

   End brainstorm execution after displaying this message.
