// The reviewed edit list that turns 203's check_credential_broker_b1_admission into 216's (#13946, #11637). Each pair is
// [203 text, 216 text, count]; applying the pairs to 203's function must give exactly 216's, so a change to 216 that is not
// listed here (and reviewed) fails 216-credential-broker-b1-admission-list-first.test.ts.
// One insertion: a workspace that is not on the list is answered before the statement that reads members, personnel and
// notices. No answer changes.

import type { BodyEdit } from "./body-edit-helpers";

const SNAPSHOT_COMMENT = "  -- Steps 1-4 in one single-statement MVCC snapshot";

export const LIST_FIRST_EDITS: readonly BodyEdit[] = [
  [
    SNAPSHOT_COMMENT,
    "  -- Step 0 (216): a workspace that is not on the list is answered from the list alone, before any member, personnel or\n" +
      "  -- notice row is read. STABLE makes this read and the statement below use one snapshot (that of the calling query), so\n" +
      "  -- the function must stay STABLE. The statement below checks the list again on purpose: if the function ever stops being\n" +
      "  -- STABLE, a workspace taken off the list between the two reads still gets this answer and cannot reach step 5 without a\n" +
      "  -- repository list. Do not remove it as dead code.\n" +
      "  IF NOT EXISTS (\n" +
      "    SELECT 1\n" +
      "      FROM public.credential_broker_b1_workspaces w\n" +
      "     WHERE w.workspace_id = p_workspace_id\n" +
      "  ) THEN\n" +
      "    RETURN jsonb_build_object('admit', false, 'condition', 'workspace-not-listed');\n" +
      "  END IF;\n\n" +
      SNAPSHOT_COMMENT,
    1,
  ],
];
