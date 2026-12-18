---
title: "Zot private-network accepted-risk record (#10136)"
status: record
date: 2026-11-05
related: [10136, 10538, 10479, 8624, 6897, 13688, 10205, 12867, 14368]
addenda: ["2026-12-09 owner confirmation in the A7 form (#13688; #10136 comment 7544706876; CLO agent ruling 2026-12-09): see 'Owner confirmation' and the marker under 'What this does not do'", "2026-12-18 void-trigger addendum (#12867, #14368; CLO agent rulings 2026-12-17 (L1, L2) and 2026-12-18 (S-1)): the 'server beyond the five' void fired on 2026-11-28 (soleur-bastion, 10.0.1.70); from 2026-12-17 the bastion is an origin connector on link (2): see 'Addendum — 2026-12-18' and the markers under 'The record' and 'Owner confirmation'"]
---

# Zot private-network accepted-risk record (#10136)

## Provenance

Filed on 2026-11-05 by a Claude Code agent. It is not a human-typed record. The accepted-risk text was
posted by an agent on #10136 for the owner's in-session confirmation — the A7 mechanism, and this
PR's single named operator step. The literal line "SIGNED BY OWNER (human, not an agent)" is not used
and is not claimed.

## The record

- Accepted-risk record: <https://github.com/jikig-ai/soleur/issues/10136#issuecomment-6645392554>
  (agent-posted, 2026-11-05, for owner confirmation). Scope: the two zot links only — (1) web hosts ->
  zot registry (`10.0.1.30:5000`), plain HTTP on the Hetzner private network by design; (2) the GitHub
  Actions runner -> zot registry over the CF Tunnel, whose final leg (origin connector <->
  `10.0.1.30:5000`) is plain HTTP on the private network — the runner<->CF edge and CF
  edge<->origin connector legs are TLS 1.2+.
- Accepted until 2027-01-31 (inside the CLO maximum of 2027-04-24) — the same bound the 2026-10-18
  record set. Voids on a server beyond the five attached to 10.0.1.0/24, a new tenant joining
  10.0.1.0/24, or any public or cross-network exposure of the registry (the issue's own re-evaluation
  triggers).

  > **Superseded 2026-12-18 (#12867), as to "Accepted until 2027-01-31" and "the five attached to 10.0.1.0/24":** the first void trigger fired on 2026-11-28, when a sixth server, soleur-bastion (10.0.1.70), joined 10.0.1.0/24. The acceptance is void from that date. See "Addendum — 2026-12-18" below.

- Prior record: <https://github.com/jikig-ai/soleur/issues/10136#issuecomment-6251081172>
  (agent-posted 2026-10-18T14:28:29Z at the owner's in-session instruction "sign the accepted-risk";
  the rulings it rests on are at comment 6244056425). It was conditional on three compensating-control
  measurements it recorded as NOT YET MEASURED, and this record supersedes it now that all three are
  discharged:
  - **nftables re-read from the host:** discharged by the 2026-10-18 CTO correction itself — the
    registry carries NO nftables rule (`cloud-init-registry.yml` carries none; Hetzner firewalls
    filter only the public interface), so the control is network membership of the five
    Terraform-defined hosts. The two zot ledger rows' compensating-control prose is reworded to say so
    in this change.
  - **Read-only Hetzner enumeration:** measured 2026-11-02 for the A7 record — 5 servers, all
    Jikigai's, on 10.0.1.0/24 (`2026-11-02-a7-leg2-accepted-risk-ledger-inngest-sdk-url-poll.md`). The
    same enumeration is the network-membership read this record relies on.
  - **Ledger reword:** done in this change — the two zot connection rows point at this record and the
    2026-11-05 ruling, carry a concrete `expires_on` of 2027-01-31, and no longer read "pending the
    CLO ruling".
- Ruling basis: **Ruled by CTO agent, 2026-11-05** — the ruled-acceptance path, not a zot-TLS build.
  TLS-terminating zot on the private NIC is a multi-week arc (cert provisioning, rotation, client
  config on every fresh web boot and five CI callers) wholly disproportionate to a link whose only
  exposure is a passive on-net attacker on a 5-server private segment already carrying @sha256
  digest-pinned pulls and a read-only credential. Recorded at
  `knowledge-base/project/specs/feat-one-shot-10390-ci-hygiene-batch/decision-challenges.md`; dissent
  there is moderate (the zot pull credential stays readable by a future on-net peer), bounded by the
  void triggers above.

  > **Superseded 2026-12-18 (#12867), as to "a read-only credential":** see the marker under "Data on the link" below; link (2) also carries the write-scoped push credential.

- Data on the link: image bytes + a read-only pull credential; no user content. Integrity (not
  confidentiality) comes from the @sha256 digest pin on every pull plus the cosign signature check on
  the deploy path; a fresh web boot sends only @sha256-pinned refs.

  > **Superseded 2026-12-18 (#12867), as to "a read-only pull credential" and "a read-only credential":** link (2) is the live registry-push path. It carries the write-scoped push credential (read/create/update) and the pull credential. Link (1) carries the pull credential only. This was not before the 2026-11-05 CTO ruling or the owner.

## Owner confirmation

Pending — the ci-hygiene-batch PR's single named operator step. Per the A7 mechanism (CLO ruling
2026-11-02, quoted at `2026-11-02-a7-leg2-accepted-risk-ledger-inngest-sdk-url-poll.md`):

> an owner's in-session instruction and confirmation suffice for A7; the literal "SIGNED BY OWNER
> (human, not an agent)" line is not used for an agent-posted record.

Until the owner confirms, the ledger rows cite the ruling plus this posted-for-confirmation record.

> **Superseded 2026-12-09 (#13688), as to "Pending" and "Until the owner confirms":** confirmed in the A7 form, as recorded below.

Confirmed in the A7 form (CLO ruling 2026-11-02; precedent #10136 comment 6582099901). CLO agent ruling 2026-12-09:
the A7 bar is met.

- **Relay.** #10136 comment 7544706876, posted by a Claude Code agent at 2026-12-09T08:11:15Z on the owner's
  instruction given in session on 2026-12-09 between 08:05Z and 08:10Z. The owner did not type it into the
  thread. The line "SIGNED BY OWNER (human, not an agent)" is not used and is not claimed.
- **Owner's words, verbatim.** «I confirm the registry private-network risk record». Then, shown the sentence
  below and asked whether to post it as their words, «Yes, post as written».
- **Sentence the owner confirmed unchanged.** Agent-drafted: the CLO agent drafted it on 2026-12-07 (zot-arc
  residuals decision record), and #13688 carried it. Before confirming, the owner was told that it states they
  read the record text.

  > On 2026-11-06 I confirmed the zot accepted-risk record in #10136 comment 6645392554 (two zot links, plain
  > HTTP on the private network, accepted until 2027-01-31). Comment 6680118696 records that confirmation. I read
  > the record text before confirming.

- **What this evidences.** The owner's own words are a confirmation of this record given on 2026-12-09. The
  statements about 2026-11-06 (that the owner confirmed then, and read the text first) are agent-drafted and
  were adopted by the owner on 2026-12-09. No owner words from 2026-11-06 exist, and comment 6680118696 quotes
  none. The relay does not say that the record text was shown again on 2026-12-09.
- **Effect.** The terms are unchanged: two zot links, accepted until 2027-01-31, with the void triggers above.
  The acceptance did not lapse. What was missing was evidence of the confirmation (CLO agent ruling 2026-12-07).
  From 2026-12-09 the record stands confirmed in the owner's own words. For 2026-11-06 it rests on comment
  6680118696 together with the owner's adoption of the sentence above.

  > **Superseded 2026-12-18 (#12867), as to "accepted until 2027-01-31", "The acceptance did not lapse" and "From 2026-12-09 the record stands confirmed":** the acceptance did not lapse for want of evidence, but it was void by its own terms from 2026-11-28, eleven days before this confirmation. That fact was not before the owner or the CLO agent. The confirmation evidences the 2026-11-06 acceptance; it does not accept the six-server state.

## What this does not do

- It does not cover leg 2 of the Inngest channel (the A7 record covers it, until 2026-11-12 and
  extendable to 2026-12-10 only if the #10538 replacement merges by then), the Cloudflare
  flexible-SSL finding (#10479), or any other link.
- It does not close #10136; the issue closes when the owner confirmation lands and the ledger PR
  merges.

  > **Superseded 2026-12-09 (#13688), as to "the issue closes when the owner confirmation lands":** #10136 was closed on 2026-11-06 at 07:58:06Z with comment 6680118696, before the confirmation was evidenced in the A7 form. That evidence is #10136 comment 7544706876 (2026-12-09). The issue stays closed.

## Addendum — 2026-12-18 (sixth server; bastion as link-2 connector, #12867)

Filed on 2026-12-18 by a Claude Code agent, on the CLO agent's rulings of 2026-12-17 (L1, L2) and 2026-12-18 (S-1) (agent rulings, not counsel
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
tunnel path was already in scope. The bastion now carries the link's image bytes and, in HTTP Basic, the zot push credential (read/create/update) and,
for read-only callers such as `registry-zot-inventory.yml`, the pull credential, in cleartext, not only sits on the network.

**(c) What stands.** From 2026-11-28 neither zot link is covered by this record, and the 2026-12-09 confirmation did
not extend it to the six-server state. As defined in Terraform, every server attached to 10.0.1.0/24 is the
controller's own, and integrity still rests on the @sha256 digest pin and the cosign check. Those facts can support
a new acceptance; they are not one. No read-only Hetzner enumeration was made for this addendum. A new acceptance
in the A7 form naming six servers and the bastion as a link-2 connector, or a cure by TLS, is tracked in #14368.
