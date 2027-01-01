import { readFileSync } from "node:fs";
import { join } from "node:path";
import { expect, it } from "vitest";
import { callSites } from "./approval/source-scan";
import { alertReference, allSentryTf, APP_ROOT, canonGroups, frequencies, groupAdmits, issueAlertsTf, parseRule, referenceGroups, shapeViolations } from "./helpers/sentry-alert-rule";

// #15006: nobody tells the user that new files in `knowledge-base/` are not saved (#15115), so this e-mail is the only notice.
// The tags come from the call in server/session-sync.ts, so a new name on either side is red.
const LABEL = "kb_sync_other_repository_left_out";
const NAME = "kb-sync-other-repository-left-out";
const rule = parseRule(issueAlertsTf(), LABEL);
const source = readFileSync(join(APP_ROOT, "server/session-sync.ts"), "utf8");
const emitted = callSites(source, "server/session-sync.ts", "mirrorWarnWithDebounce")
  .flatMap((c) => c.args.map((a) => a.props))
  .filter((p) => p.op?.includes("other-repository"))
  .map((p) => ({ feature: p.feature?.replace(/"/g, ""), op: p.op?.replace(/"/g, "") }));

it("the auto-commit sends the event at one place, and the rule admits it", () => {
  expect(emitted).toHaveLength(1);
  expect(rule!.groups).toHaveLength(1);
  expect(groupAdmits(rule!.groups[0], emitted[0])).toBe(true);
  expect(groupAdmits(rule!.groups[0], { ...emitted[0], op: "kb-sync.side-push-transient" })).toBe(false);
  expect(groupAdmits(rule!.groups[0], { ...emitted[0], feature: "other" })).toBe(false);
});

it("it e-mails at every event that Sentry lets through, at most once in 181 minutes, a value that no other rule has", () => {
  expect(shapeViolations(rule, LABEL, { name: NAME, frequency: 181 })).toEqual([]);
  expect(frequencies(allSentryTf()).filter((f) => f === 181)).toHaveLength(1);
});

it("alert-reference.json has the same rule", () => {
  const reference = alertReference()[NAME];
  expect(reference).toMatchObject({ enabled: true, frequency: 181, triggerConditions: [], triggerLogicType: "single" });
  expect(canonGroups(referenceGroups(reference))).toEqual(canonGroups(rule!.groups));
});
