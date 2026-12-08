# J-log evidence (#12867, Phase 1 of the J-log plan)

Measured 2026-12-07 in a throwaway `ubuntu:24.04` container booted with systemd 255 and OpenSSH 9.6p1
(`SSH-2.0-OpenSSH_9.6p1 Ubuntu-3`), sshd configured as the bastion's `02-jump.conf` shapes it
(`AllowUsers soleur-jump`, publickey only, `PermitOpen` a fixed set). Addresses, ports, key fingerprints,
cursors and boot ids below are **synthesized**; only the message SHAPES are the captured ones. No SSH to any
real host was used.

## sshd message shapes (INFO, `_SYSTEMD_UNIT=ssh.service`, `_TRANSPORT=syslog`; the emitter selects by `_EXE`, see below)

| Event | Captured shape | Emitter maps to |
|---|---|---|
| accept | `Accepted publickey for soleur-jump from <ip> port <n> ssh2: ED25519 SHA256:<43 b64>` | `accept src= key_fp= pid=` (`_PID`) |
| wrong key | `Connection closed by authenticating user soleur-jump <ip> port <n> [preauth]` — **no `Failed publickey` line at INFO** | `failed reason=publickey` |
| invalid user | `Invalid user <name> from <ip> port <n>`, then `Connection closed by invalid user <name> <ip> port <n> [preauth]` | first → `failed reason=invalid_user`; second skipped |
| root / other | `User root from <ip> not allowed because not listed in AllowUsers`, then `Connection closed by invalid user root <ip> port <n> [preauth]` | `failed reason=not_allowed` (enum addition vs the plan); second skipped |
| preauth drop | `error: kex_exchange_identification: read: Connection reset by peer`, `Connection reset by <ip> port <n>` (no `[preauth]`) | first skipped; second `failed reason=preauth` |
| forward outside PermitOpen | `Received request from <ip> port <n> to connect to host <host> port <p>, but the request was denied.` | `denied src=` (no dst: review D2) |
| allowed forward, connect fails | `error: connect_to <ip> port <p>: failed.` | skipped |
| session | `pam_unix(sshd:session): session opened/closed …` | skipped |

`<name>` and `<host>` are client-supplied: the emitter never posts them. The source address is read
anchored at the message END (`… from <ip> port <n>$`), so a user name containing ` from 1.2.3.4` cannot
supply it (row `injection` in `bastion-jump-log.test.sh`).

## journal facts (systemd 255)

- `-o export` field order: `__CURSOR` first, then `__REALTIME_TIMESTAMP`, `__MONOTONIC_TIMESTAMP`,
  `__SEQNUM`, `__SEQNUM_ID`, `_BOOT_ID`, …, `MESSAGE`. With `--output-fields=` the four `__` fields and
  `_BOOT_ID` are always emitted, the requested ones follow; `__CURSOR` is still first.
- `_BOOT_ID` equals `/proc/sys/kernel/random/boot_id` with the dashes removed.
- `_SYSTEMD_UNIT=ssh.service + _TRANSPORT=kernel` selects the union (OR), measured 20 entries for the
  probe's sshd plus kernel lines.
- A malformed cursor: `--after-cursor` exits 1, `Failed to seek to cursor: Invalid argument`.
- A **well-formed but rotated-away cursor** (or one from another seqnum id): exit 0, journalctl seeks
  silently to the nearest entry. It does NOT signal a gap.
- Gap detection that works: `journalctl --cursor=<C> -o export --output-fields=__CURSOR` and compare the
  first returned `__CURSOR` with `<C>`. Present → equal (`SAME`); rotated → a different cursor. Measured.
- `--test-cursor` does not exist in v255.
- Nothing after the last cursor: exit 0, zero bytes.
- A field value with a control character is emitted in export's binary form: the field NAME alone on a
  line (no `=`), then a 64-bit little-endian length and the raw bytes. The emitter refuses that entry
  (`refused`), advances past it and ends the run (bash cannot resync the stream).

## UNKNOWN until a replace boots J-log

- The kernel line of the log-only nft row (`log prefix "soleur-jump-open "`): nf_log is disabled in a
  non-init network namespace, so it cannot be produced in a container. The emitter parses ` DST=<ip> ` and
  ` DPT=22 ` from the standard nf_log format and posts `refused unit=kernel` for any other shape, so an
  unexpected format fails loud in the Logs source, never silently. Confirmed by the first boot that runs it.

## nft (task 1.3)

`bastion.test.sh` row `egress 7: the rendered ruleset parses under nft -c` ran with `NFT_RAN=1` on the real
render, which carries the log-only row directly above the jump accept row: nft 1.x accepted
`… tcp dport 22 ct state new limit rate 30/minute burst 10 packets log prefix "soleur-jump-open " level info`.

## Design additions made while building (beyond the plan's grammar)

- `failed reason=not_allowed` (the `User root … not listed in AllowUsers` line), measured above.
- `event=alive`, posted when no line has been delivered for an hour (re-ruled by the CTO in the review of #13671,
  D1: a pull-side coverage line, not a monitor; posted only after a complete journal read). Without it the reader cannot tell an
  idle hour from an emitter that stopped, which P8 requires. Reader rule: lines at most 2 h apart across the
  window, edges included.
- `close` stays dropped (as planned); the session-close lines are skipped.

## UNKNOWN: journald's suppression notice (review D7)

`MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e` (journald's "Suppressed N messages from <unit>"; the systemd catalog
names it "Messages from a service have been suppressed". The first cut of this row used `fe6faa94…`, which is the
OOM-killer message: caught by review) is selected, and the
emitter maps it only when `_TRANSPORT=driver` and the text names `ssh.service` (bare or under `/system.slice/`). The
transport journald stamps on its own notice, and the exact unit spelling in the text, were not measured in the
container; the J-log boot rehearsal measures them. If either differs, the notice is skipped (no false gap), and
the residual is the one ADR-327's 2026-12-07 addendum names.

Also unmeasured in the container (no logind there): on a real host logind moves an authenticated sshd session into
`session-N.scope`, so the forward-refusal line (`denied`) may carry that unit and not `ssh.service`, and then is
not selected. Not a false CLEAN (the `accept` is logged under `ssh.service` before the session starts), but the
probe evidence is lost. Measured on the J-log boot rehearsal.

Under systemd a service starts with SIGPIPE ignored, so `sed …;q` does not end the cursor lookup's journalctl: it
reads to the end of the journal (measured by review on systemd 262: about 1 s for 122k entries). Both journalctl
calls run under `env --default-signal=PIPE`; a suite row runs the emitter with SIGPIPE ignored and pins it.

## Live read (task 3.4), read-only, 2026-12-07

`doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since <now - 1 day>`
returned `SOLEUR_JUMP_LOG_VERDICT outcome=not-flowing events=0 holes=1 gaps=0 refused=0 rows=0` (exit 2): the
query reached source 2868384 and found no jump rows, as expected before a replace boots J-log. (That was the
reader before the review of #13671; its verdict line now carries `reason=` and places lines by `ts`.)

## Budget (AC: stored bytes under 32,768 B)

`bastion.test.sh` (429 assertions, PASS), 2026-12-07: raw 78,471 B, stored 31,528 B, headroom 1,240 B.
With the emitter's comments in, the stored render was 32,724 B (44 B headroom), so the emitter ships without
comments and its contract is in `bastion-jump-log.test.sh`'s header.

After the review fixes of #13671 (jump-set parse removed, D7 notice added, reader unchanged in user_data),
2026-12-07: raw 77,795 B, stored 31,268 B, headroom 1,500 B (`bastion.test.sh`, 429 assertions, PASS).
After the second review round (sshd by `_EXE`, `env --default-signal=PIPE`, the kernel-missed notice, `alive`
stamped before the read), 2026-12-07: raw 77,994 B, stored 31,412 B, headroom 1,356 B (`bastion.test.sh`, 429
assertions, PASS).
