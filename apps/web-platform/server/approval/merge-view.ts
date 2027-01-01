/**
 * What the merge card shows (#14893), built from the hashed action alone like every other card (`render.ts`). Fixed texts come from
 * `MERGE_CARD_COPY`; the values are numbers, closed codes, version ids and the names of the repository and its default branch.
 */
import type { ApprovalCardMergeView } from "@/lib/types";
import { MERGE_CARD_COPY as COPY } from "@/lib/approval-copy";
import { MERGE_AREAS, MERGE_NOTICES } from "@/lib/approval-merge";
import { mergeFieldsOf, type CanonicalAction } from "./canonical";
import { pullRequestUrl } from "./merge-refusal";
import { MERGE_PULL_REQUEST_TOOL } from "./tools";
import type { ApprovalView } from "./render";

function mergeDetails(action: CanonicalAction): ApprovalCardMergeView {
  const f = mergeFieldsOf(action);
  const { files, checks } = f;
  const cut = f.notices.includes("files_cut_short");
  const pullUrl = pullRequestUrl({ repo: f.repo, number: f.pull_number, main: f.base });
  const areas = MERGE_AREAS.map((area) => {
    const n = f.areas[area] ?? 0;
    return { ...COPY.area[area], value: COPY.areaValue(n, cut), touched: n > 0 };
  });
  return {
    repo: f.repo,
    number: f.pull_number,
    main: f.base,
    pullUrl,
    filesUrl: `${pullUrl}/files`,
    rows: [
      { label: "REPOSITORY", value: f.repo, code: true, helper: null },
      { label: "PULL REQUEST", value: `#${f.pull_number}`, code: true, helper: null },
      { label: "INTO BRANCH", value: f.base, code: true, helper: COPY.helper.intoBranch },
      { label: "EXACT VERSION", value: f.headSha, code: true, helper: COPY.helper.exactVersion },
      { label: "MAIN BRANCH VERSION", value: f.baseSha, code: true, helper: COPY.helper.baseVersion(f.base) },
      { label: "MERGE METHOD", value: COPY.method[f.method](f.base), code: false, helper: COPY.helper.method },
      { label: "SAVED AS", value: COPY.commitTitle(f.pull_number), code: false, helper: COPY.helper.savedAs },
    ],
    files: COPY.files(files.count, files.added, files.removed),
    areas: [...areas.filter((a) => a.touched), ...areas.filter((a) => !a.touched)],
    checks: {
      value:
        checks.state === "none" ? COPY.checks.none : checks.passed === checks.total ? COPY.checks.passed(checks.total) : COPY.checks.someSkipped(checks.passed, checks.total),
      amber: checks.passed === 0,
    },
    notices: MERGE_NOTICES.filter((n) => f.notices.includes(n)).map((n) => COPY.notice[n]),
  };
}

export function renderMergeView(action: CanonicalAction): ApprovalView {
  const merge = mergeDetails(action);
  const verbPhrase = COPY.verb(merge.number, merge.repo);
  return {
    tool: MERGE_PULL_REQUEST_TOOL,
    title: `Your agent wants to ${verbPhrase}`,
    verbPhrase,
    fields: [
      ...merge.rows.map(({ label, value, code }) => ({ label, value, kind: code ? ("code" as const) : ("text" as const) })),
      { label: "FILES CHANGED", value: merge.files, kind: "text" },
      { label: "AREAS TOUCHED", value: merge.areas.map((a) => `${a.name}: ${a.value}`).join("\n"), kind: "text" },
      { label: "CHECKS", value: merge.checks.value, kind: "text" },
    ],
    consequence: COPY.consequence(merge.main),
    singleUse: "One-time · this exact version",
    noun: "merge",
    approveLabel: "Approve merge",
    denyLabel: "Deny",
    danger: false,
    merge,
  };
}

/** What the inbox calls the request. */
export function mergeInboxPhrase(action: CanonicalAction): string {
  const f = mergeFieldsOf(action);
  return `merge pull request #${f.pull_number} at commit ${f.headSha.slice(0, 7)} into ${f.base} in ${f.repo}`;
}
