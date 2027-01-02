// The reviewed edit list that turns 198's approval_request_guard and decide_approval into 217's (#14893). Each pair is
// [198 text, 217 text, count]; applying the pairs to 198's function must give exactly 217's, so a change to 217 that is
// not listed here (and reviewed) fails 217-approval-request-merge.test.ts. The only behaviour change: what 198 asks of a
// credential vend row (the shown hash), 217 also asks of a merge row.

import type { BodyEdit } from "./body-edit-helpers";

const VEND = "'mcp__soleur_platform__credential_vend'";
const BOTH = `(${VEND}, 'mcp__soleur_platform__github_merge_pull_request')`;

export const MERGE_GUARD_EDITS: readonly BodyEdit[] = [
  [
    "  -- shown_action_sha256 (mig 198): set once, from NULL, only with pending -> approved on a credential vend row, and never\n" +
      "  -- changed afterwards. It is NOT in the write-once identity list above: that would refuse every vend approve.\n",
    "  -- shown_action_sha256 (mig 198, 217): set once, from NULL, only with pending -> approved on a credential vend or merge\n" +
      "  -- row, and never changed afterwards. It is NOT in the write-once identity list above: that would refuse every such approve.\n",
    1,
  ],
  [`          OR NEW.tool_name <> ${VEND}) THEN\n`, `          OR NEW.tool_name NOT IN ${BOTH}) THEN\n`, 1],
  ["with pending -> approved on a credential vend row' USING", "with pending -> approved on a credential vend or merge row' USING", 1],
];

export const MERGE_DECIDE_EDITS: readonly BodyEdit[] = [
  ["CREATE FUNCTION public.decide_approval(", "CREATE OR REPLACE FUNCTION public.decide_approval(", 1],
  [
    "  -- A shown hash is sent only for a credential vend row; on any other row it is a malformed call, whatever the decision.\n" +
      `  IF p_shown_action_sha256 IS NOT NULL AND v_row.tool_name <> ${VEND} THEN\n` +
      "    RAISE EXCEPTION 'approval: a shown action hash applies to credential vend requests only' USING ERRCODE = '22023';\n",
    "  -- A shown hash is sent only for a credential vend or merge row; on any other row it is a malformed call, whatever the\n" +
      "  -- decision.\n" +
      `  IF p_shown_action_sha256 IS NOT NULL AND v_row.tool_name NOT IN ${BOTH} THEN\n` +
      "    RAISE EXCEPTION 'approval: a shown action hash applies to credential vend and merge requests only' USING ERRCODE = '22023';\n",
    1,
  ],
  ["  -- A credential vend row is approved only with the hash", "  -- A credential vend or merge row is approved only with the hash", 1],
  // No `tool_name IN (...)` here: the parity test of 189 reads the newest file's one such list as the approval set.
  [
    `  IF p_decision = 'approve' AND v_row.tool_name = ${VEND}\n`,
    `  IF p_decision = 'approve' AND v_row.tool_name = ANY (ARRAY[${VEND}, 'mcp__soleur_platform__github_merge_pull_request'])\n`,
    1,
  ],
];
