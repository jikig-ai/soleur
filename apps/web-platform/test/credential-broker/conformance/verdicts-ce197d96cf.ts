/**
 * The verdict columns of the 17 conformance rows main gained after 87db69acd1, frozen at ce197d96cf (#11637 PR-3e, Guard 3).
 * `verdicts-87db69acd1.ts` ends at row 48b, so without this table a change to one of these rows was compared with nothing.
 *
 * Generated, not hand-written: the rows of `git show ce197d96cf:apps/web-platform/test/credential-broker/conformance/cases.ts`
 * that the first table does not hold, evaluated, one tuple per expected observation. Edit only by regenerating from that commit.
 */
import type { FrozenVerdict } from "./verdicts-87db69acd1";

export const VERDICTS_CE197D96CF: Readonly<Record<string, readonly FrozenVerdict[]>> = Object.freeze({
  "12h": [["inject",null,null,"read",null,true,true,0,0]],
  "12i": [["inject",null,null,"read",null,true,true,0,0]],
  "12j": [["deny","invalid-action","host-mismatch",null,null,false,false,0,0]],
  "12k": [["deny","invalid-action","host-mismatch",null,null,false,false,0,0]],
  "29b": [["deny","approval-unavailable","create-timeout",null,null,false,false,0,0], ["inject",null,null,"read",null,true,true,0,0]],
  "49a": [["deny","not-allowlisted","no-repository",null,null,false,false,0,0]],
  "49b": [["deny","not-allowlisted","no-repository",null,null,false,false,0,0]],
  "49c": [["deny","not-allowlisted","no-repository",null,null,false,false,0,0]],
  "49d": [["deny","not-allowlisted","no-repository",null,null,false,false,0,0]],
  "49e": [["deny","invalid-action","method-override",null,null,false,false,0,0]],
  "49f": [["deny","invalid-action","method-override",null,null,false,false,0,0]],
  "49g": [["deny","invalid-action","method-override",null,null,false,false,0,0]],
  "49h": [["deny","invalid-action","method-override",null,null,false,false,0,0]],
  "49i": [["deny","invalid-action","method-override",null,null,false,false,0,0]],
  "49j": [["deny","unclassified",null,null,null,false,false,0,0]],
  "49k": [["deny","unclassified",null,null,null,false,false,0,0]],
  "49l": [["deny","unclassified",null,null,null,false,false,0,0]],
});
