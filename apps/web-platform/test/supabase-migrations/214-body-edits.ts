// The reviewed edit list that turns 198's create_vend_approval_request into 214's (#13618, #11637). Each pair is
// [198 text, 214 text, count]; applying the pairs to 198's function must give exactly 214's, so a change to 214 that is
// not listed here (and reviewed) fails 214-approval-request-vend-used-before.test.ts.
// The only behaviour change is one new key in the answer, `used_before`; `previous_status` and everything else stay.

import type { BodyEdit } from "./body-edit-helpers";

export const VEND_USED_BEFORE_EDITS: readonly BodyEdit[] = [
  ["CREATE FUNCTION public.create_vend_approval_request(", "CREATE OR REPLACE FUNCTION public.create_vend_approval_request(", 1],
  ["  v_prev    text;\n", "  v_prev    text;\n  v_used    boolean;\n", 1],
  [
    "   ORDER BY created_at DESC, id DESC\n   LIMIT 1;\n",
    "   ORDER BY created_at DESC, id DESC\n   LIMIT 1;\n\n" +
      "  -- Whether ANY earlier request for this exact action was already used, however many cards were settled since. An EXISTS is\n" +
      "  -- never NULL. Served by approval_request_conv_hash_idx.\n" +
      "  v_used := EXISTS (\n" +
      "    SELECT 1 FROM public.approval_request\n" +
      "     WHERE conversation_id = p_conversation_id\n" +
      "       AND action_sha256 = p_action_sha256\n" +
      "       AND tool_name = 'mcp__soleur_platform__credential_vend'\n" +
      "       AND status = 'consumed'\n" +
      "  );\n",
    1,
  ],
  ["'previous_status', v_prev);", "'previous_status', v_prev,\n                            'used_before', v_used);", 1],
];
