# CLO agent ruling, 2026-12-17 (#12867 PR 1): the #10136 zot accepted-risk void

Agent ruling, not counsel advice. Requested during planning of #12867 PR 1 after a status-flip sweep (learning
`2026-09-27-a-status-flip-sweep-must-include-the-legal-registers-that-state-the-mechanism.md`) found the #10136
record's void trigger. Recorded verbatim in substance so the work phase has a durable source. In the drafted text,
`<D>` is the UTC date at edit time (the CLO drafted it as 2026-12-18) and `<ISSUE>` is the tracking issue filed in
plan Phase 1.1.

## L1: the void fired on 2026-11-28; C-b did not fire a second trigger

- The trigger "a server beyond the five attached to 10.0.1.0/24" counts servers; ownership is the separate "new
  tenant" trigger, which has not fired. `network.tf` attaches five (web-1, web-2, git-data, registry, inngest);
  `hcloud_server_network.bastion` in `bastion.tf` adds a sixth at 10.0.1.70, born 2026-11-28 (run 46196464336).
  `grok_dogfood` has a public IP only. By its own wording the acceptance is void since 2026-11-28.
- The 2026-12-09 confirmation did not cure it: written 11 days after the trigger fired, with the sixth server not
  before the owner or the CLO agent. It evidences the 2026-11-06 acceptance; it is not an informed acceptance of six
  servers.
- C-b (2026-12-17) made the bastion an origin connector for `registry.`, so link (2)'s cleartext final leg now also
  starts on a host outside the five. No other trigger fires (no public or cross-network exposure; the tunnel path was
  already in scope).
- The 2026-11-17 Inngest leg-2 renewal carried the same trigger; it was live on 2026-11-28 and ended at PR #13479's
  merge (2026-12-04T05:51:57Z). The leg-2 poll ran as plain HTTP with no acceptance covering it in that interval.

## L2: what PR 1 does

(a) Append-only markers and an addendum in this PR, on record 1 and on the 2026-11-17 renewal, plus in-place ledger
cell corrections. (b) One tracked issue, filed first, non-blocking. (c) Nothing for the 2026-11-02 and 2026-11-13
records (windows ended 11-12 and 11-20, before the bastion existed), the breach-register 2026-11-17 row (tied to the
2026-11-17T17:04Z enumeration; its window is 2026-11-16, before the bastion), or the Article 30 register (zot links
carry no personal data; no server count stated).

> **Superseded 2026-12-18 (L4), as to "or the Article 30 register (zot links carry no personal data; no server count stated)":** the register states no server count, but two copies of the PR #13531 marker text say "accepted to 2027-01-31, #10136", which has been false since 2026-11-28. Both get `<D>` markers (L4). The breach register and the 2026-11-02 and 2026-11-13 records remain untouched.

### Record 1: `knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md`

1. Frontmatter: add `12867, <ISSUE>` to `related`. Append to `addenda`:
   `"<D> void-trigger addendum (#12867, #<ISSUE>; CLO agent ruling <D>): the 'server beyond the five' void fired on 2026-11-28 (soleur-bastion, 10.0.1.70); from 2026-12-17 the bastion is an origin connector on link (2): see 'Addendum — <D>' and the markers under 'The record' and 'Owner confirmation'"`
2. Under the "Accepted until 2027-01-31 … Voids on …" bullet:

   > **Superseded <D> (#12867), as to "Accepted until 2027-01-31" and "the five attached to 10.0.1.0/24":** the first void trigger fired on 2026-11-28, when a sixth server, soleur-bastion (10.0.1.70), joined 10.0.1.0/24. The acceptance is void from that date. See "Addendum — <D>" below.

3. Under the "Effect." bullet:

   > **Superseded <D> (#12867), as to "The acceptance did not lapse" and "From 2026-12-09 the record stands confirmed":** the acceptance did not lapse for want of evidence, but it was void by its own terms from 2026-11-28, eleven days before this confirmation. That fact was not before the owner or the CLO agent. The confirmation evidences the 2026-11-06 acceptance; it does not accept the six-server state.

4. Append at the end of the file:

```markdown
## Addendum — <D> (sixth server; bastion as link-2 connector, #12867)

Filed on <D> by a Claude Code agent, on the CLO agent's ruling of <D> (agent ruling, not counsel
advice). It is not a signature. The record above stays as filed.

**(a) The void fired on 2026-11-28.** soleur-bastion, a controller-owned server defined in Terraform
(`hcloud_server.bastion` and `hcloud_server_network.bastion` in `apps/web-platform/infra/bastion.tf`), was born on
2026-11-28 (run 46196464336) and attached to 10.0.1.0/24 at 10.0.1.70, a sixth server on the network. The trigger
"a server beyond the five attached to 10.0.1.0/24" counts servers; ownership is the separate "new tenant" trigger,
which has not fired. By its own terms the acceptance is void from 2026-11-28. This was not recorded at the time and
was not before the owner or the CLO agent at the 2026-12-09 confirmation.

**(b) From 2026-12-17 the bastion is a party to link (2).** On 2026-12-17 the bastion became the second live
connector of the Cloudflare tunnel (`var.tunnel_connector_holders = ["web-2", "bastion"]`; #12867 comment
7821190344; connector census run 50144948389, count=2). Its connector serves registry., so the final leg of link (2),
origin connector to 10.0.1.30:5000 over plain HTTP on the private network, now also runs from a host outside the
five this record names. No further trigger fires: the registry is not exposed publicly or across networks, and the
tunnel path was already in scope. The bastion now carries the link's image bytes and the read-only pull credential
in cleartext, not only sits on the network.

**(c) What stands.** From 2026-11-28 neither zot link is covered by this record, and the 2026-12-09 confirmation did
not extend it to the six-server state. As defined in Terraform, every server attached to 10.0.1.0/24 is the
controller's own, and integrity still rests on the @sha256 digest pin and the cosign check. Those facts can support
a new acceptance; they are not one. No read-only Hetzner enumeration was made for this addendum. A new acceptance
in the A7 form naming six servers and the bastion as a link-2 connector, or a cure by TLS, is tracked in #<ISSUE>.
```

### Record 2: `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`

1. Frontmatter: append to `addenda`:
   `"<D> void marker (#12867): the 'server beyond the five' void fired on 2026-11-28; see the marker under 'Addendum — 2026-12-03' (a)"`
2. Under paragraph (a) of "Addendum — 2026-12-03" (its sentence "Until that merge, the acceptance above stands on its
   own terms." is wrapped across two lines in the file):

   > **Superseded <D> (#12867), as to "Until that merge, the acceptance above stands on its own terms":** by those terms it did not stand from 2026-11-28. The void "A server beyond the five attached to 10.0.1.0/24" fired that day, when soleur-bastion (10.0.1.70) joined the network. From then until the merge of PR #13479 (2026-12-04T05:51:57Z) the leg-2 poll ran as plain HTTP with no acceptance covering it. The gap is recorded here, not cured: no acceptance can be given now for an interval that has ended. The added peer was the controller's own Terraform-defined host; no personal-data breach is indicated (CLO agent ruling <D>), and no breach-register row follows.

### Ledger: `scripts/encryption-posture-ledger.json`

1. Both zot rows ("web hosts -> zot registry (10.0.1.30:5000)" and "GitHub Actions runner -> zot registry over the CF
   Tunnel ..."). Append to `exception.justification`:
   ` SUPERSEDED <D> (#12867), as to "5-server private segment" and the acceptance's standing: a sixth server, soleur-bastion (10.0.1.70), joined 10.0.1.0/24 on 2026-11-28, firing the void "a server beyond the five"; the acceptance is void from that date and the 2026-12-09 confirmation did not extend it (addendum <D> to knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md). New acceptance or TLS cure: #<ISSUE>.`
   - Runner row also: ` From 2026-12-17 the bastion is also an origin connector on this row's final leg (#12867 C-b).`
   - Append to `exception.reevaluate_when` on both: ` FIRED 2026-11-28 (soleur-bastion, sixth server); see justification.`
   - Leave `expires_on` unchanged (changing it would rewrite a confirmed term; the issue decides it).
2. "bastion cloudflared connector -> Cloudflare edge" row, `does_not_defend`: replace
   `while zot :5000 stays private-net cleartext under #10136` with
   `while zot :5000 stays private-net cleartext; the #10136 acceptance of that leg is void from 2026-11-28 (sixth server) and awaits a new acceptance or a TLS cure (#<ISSUE>)`.

Run the ledger lint and its tests after these edits (they may check the exception block).

## S-1 (2026-12-18, review): link (2) carries the push credential

Ruled by CLO agent, 2026-12-18. Supersedes the drafted addendum (b) wording above ("the read-only pull credential"): link (2) is the live registry-push path, so the bastion carries the zot push credential (read/create/update) and, for read-only callers, the pull credential. Correct addendum (b), add a Superseded marker under "Data on the link", update the link-2 ledger `does_not_defend` and justification note, and require #14368 to name the push credential.

## L2(b): the tracking issue (non-blocking for PR 1)

- Title: `legal(#10136): zot private-network acceptance void since 2026-11-28 (sixth server, soleur-bastion) — re-accept on six-server scope with bastion as link-2 connector, or cure by TLS, before 2027-01-31`
- It must decide: (1) a new A7 acceptance of both zot links on a fresh read-only Hetzner enumeration, with the void
  count reset to "beyond the six" and the bastion named as a link-2 connector, or zot TLS on the private network card
  instead; (2) the new term, inside the CLO maximum of 2027-04-24; (3) a workflow fix so that any new
  `hcloud_server_network` attachment, or any birth route, re-reads every accepted-risk record that counts servers.
- Merge: does not block PR 1; the void exists whether or not PR 1 merges.

## L3: one operator item, outside PR 1

When the tracking issue's record is drafted, the owner confirms in session, in the A7 form, a new zot accepted-risk
record naming six servers and the bastion as a link-2 connector (or the issue chooses a TLS cure). Until then both
zot links run without an acceptance. Nothing for the owner on the Inngest leg-2 gap: that interval has ended and is
recorded only.

## L4 (2026-12-18, deepen-plan): the 2026-12-04 counsel review and the Article 30 register

Ruled by CLO agent, 2026-12-18: add append-only markers under premise 8 of the #12742 counsel review and in its
Artifact 5 row, and on both live copies of the PR #13531 marker text in the Article 30 register. The void does not
change the review's DISCHARGED disposition or any public wording it approved: the kept sentences claim no TLS for the
private-network links and say TLS is being evaluated, which remains true. No re-evaluation trigger of the review fires,
nothing in `docs/legal/` or its published mirror changes, and no frontmatter edit is needed (the in-cell
`*(Superseded …)*` note follows the file's own #13544 precedent).

### Record 3: `knowledge-base/legal/audits/2026-12-counsel-review-12742.md`

**Marker 1.** Append inside the Verdict cell of premise 8 (the row starting `| 8 | The registry link is plain HTTP, accepted to 2027-01-31 |`), after `TRUE`, before the closing ` |`:

```text
*(Superseded <D> (#12867), as to "accepted to 2027-01-31": TRUE against the ledger fields checked, not against the acceptance's own terms. Its void "a server beyond the five attached to 10.0.1.0/24" fired on 2026-11-28, when soleur-bastion (10.0.1.70) joined the network, six days before this review was signed; that fact was not before the CLO agent. "Plain HTTP" stands. No verdict, disposition or approved wording rested on the acceptance: the kept sentences claim no TLS for the private-network links and say TLS is being evaluated, which remains true. New acceptance or TLS cure: #<ISSUE>. See the <D> addendum to knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md.)*
```

**Marker 2.** Append inside the Verdict cell of the Artifact 5 row starting `| "Other private-network links stay as recorded, including the plain-HTTP registry pulls (accepted to 2027-01-31, #10136)"` (its Verdict is `TRUE`), after `TRUE`, before the closing ` |`:

```text
*(Superseded <D> (#12867), as to "accepted to 2027-01-31, #10136": the premise 8 note applies. Both register copies, at Processing Activity 13 (g)(14) and in the Cross-Cutting encryption-in-transit block, carry their own <D> markers.)*
```

### Record 4: `knowledge-base/legal/article-30-register.md`

**Marker 3.** Processing Activity 13 `**(g) TOMs (Art. 32)**` row. Anchor (unique):
`(accepted to 2027-01-31, #10136). See Privacy Policy Section 11. This marker fires on the merge of PR #13531.]**`
(the bare `This marker fires on the merge of PR #13531.]**` occurs 11 times; never anchor on it alone). Insert after
that anchor and before the row's closing ` |`:

```text
 **[Superseded <D> (#12867), as to "the plain-HTTP registry pulls (accepted to 2027-01-31, #10136)" in the 2026-12-04 marker above: the pulls are still plain HTTP, but the #10136 acceptance has been void since 2026-11-28, when a sixth server, soleur-bastion (10.0.1.70), joined 10.0.1.0/24 (void "a server beyond the five"). No acceptance covers them until a new acceptance or a TLS cure (#<ISSUE>). See the <D> addendum to knowledge-base/legal/audits/2026-11-05-zot-private-network-accepted-risk-10136.md.]**
```

**Marker 4.** Cross-Cutting "Encryption in transit" block: a new line directly after the line starting
`  > **Superseded 2026-12-04 (#12742)**`, same two-space indent:

```text
  > **Superseded <D> (#12867)**, as to "accepted to 2027-01-31, #10136" in the 2026-12-04 note above: the registry pulls are still plain HTTP, but the #10136 acceptance has been void since 2026-11-28 (a sixth server, soleur-bastion, 10.0.1.70, joined 10.0.1.0/24). No acceptance covers them until a new acceptance or a TLS cure (#<ISSUE>). See Processing Activity 13 (g)(14).
```

Edit footprint: in-place appends with no removed words, on two lines of the counsel review and one line of the
register, plus one new register line. The register is shared with draft PR #8626: add text only at the end of an
existing marker or on a new line, to keep any rebase conflict at line level.
