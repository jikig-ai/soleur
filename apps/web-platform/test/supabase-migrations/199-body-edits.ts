// The reviewed edit list that turns 180's anonymise_approval_request body into 199's (#11534, task 8.1 of #11637).
// Each pair is [180 text, 199 text, count]; applying the pairs to the 180 body must give exactly the 199 body, so a
// change to 199's body that is not listed here (and reviewed) fails 199-approval-request-anonymise-count.test.ts.
// The only behaviour change is the return value: the number of DISTINCT rows anonymised or deleted. 180 returned
// `affected + deleted`, which counts a personal-workspace row twice (once by the scrub UPDATE, once by the DELETE).

import type { BodyEdit } from "./body-edit-helpers";

export const ANONYMISE_EDITS: readonly BodyEdit[] = [
  ["  deleted  integer := 0;\n", "  deleted  integer := 0;\n  v_overlap integer;\n", 1],
  [
    "  UPDATE public.approval_request\n" +
      "     SET requested_by_user_id = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE requested_by_user_id END,\n" +
      "         decided_by           = CASE WHEN decided_by = p_user_id THEN NULL ELSE decided_by END,\n" +
      "         revoked_by           = CASE WHEN revoked_by = p_user_id THEN NULL ELSE revoked_by END,\n" +
      "         canonical_action     = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE canonical_action END\n" +
      "   WHERE requested_by_user_id = p_user_id\n" +
      "      OR decided_by = p_user_id\n" +
      "      OR revoked_by = p_user_id;\n" +
      "  GET DIAGNOSTICS affected = ROW_COUNT;\n",
    "  -- The scrub's own RETURNING says which scrubbed rows sit in the personal workspace (v_overlap): the DELETE below\n" +
      "  -- removes those rows too, and a later SELECT could not find them, their user columns being NULL by then.\n" +
      "  WITH scrubbed AS (\n" +
      "    UPDATE public.approval_request\n" +
      "       SET requested_by_user_id = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE requested_by_user_id END,\n" +
      "           decided_by           = CASE WHEN decided_by = p_user_id THEN NULL ELSE decided_by END,\n" +
      "           revoked_by           = CASE WHEN revoked_by = p_user_id THEN NULL ELSE revoked_by END,\n" +
      "           canonical_action     = CASE WHEN requested_by_user_id = p_user_id THEN NULL ELSE canonical_action END\n" +
      "     WHERE requested_by_user_id = p_user_id\n" +
      "        OR decided_by = p_user_id\n" +
      "        OR revoked_by = p_user_id\n" +
      "    RETURNING workspace_id\n" +
      "  )\n" +
      "  SELECT count(*), count(*) FILTER (WHERE workspace_id = p_user_id)\n" +
      "    INTO affected, v_overlap\n" +
      "    FROM scrubbed;\n",
    1,
  ],
  [
    "    DELETE FROM public.inbox_item WHERE workspace_id = p_user_id AND source = 'approval_required';\n" +
      "  END IF;\n\n  RETURN affected + deleted;\n",
    "    DELETE FROM public.inbox_item WHERE workspace_id = p_user_id AND source = 'approval_required';\n" +
      "    -- Distinct rows: the v_overlap rows were counted by the scrub and deleted here (mig 199, #11534).\n" +
      "    RETURN affected - v_overlap + deleted;\n" +
      "  END IF;\n\n  RETURN affected;\n",
    1,
  ],
];
