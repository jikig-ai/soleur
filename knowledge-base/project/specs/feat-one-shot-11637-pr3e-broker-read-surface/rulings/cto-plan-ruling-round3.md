# CTO third-round ruling, 2026-12-26 (O1 to O6)

CTO rulings O1 to O6 for PR-3e: O1 and O3 adopted, O2 replaced by a small script, O4 adopted with a different refusal, O5 cut, O6 already safe.

**O1: Ruled by CTO agent, 2026-12-26: install git-lfs off PATH, as proposed - git itself behaves the same either way, so PATH would only add risk.**
- Measured with 3.6.1: with no filter config, clone, checkout, `add` and `status` on an LFS repository are identical with and without git-lfs on PATH. No hooks appear.
- Measured: when the storage host is denied, the client prints the whole signed URL. Your leak is real.
- **Danger to guard:** Debian's postinst runs `git lfs install --skip-repo --system`. A leftover `required` filter with the binary off PATH makes checkout fail (measured, rc 128). The `filter.*` check is therefore load-bearing.
- Dockerfile step, `runner` stage (not built by me):
```
RUN apt-get update && apt-get install -y --no-install-recommends git-lfs && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /usr/local/lib/soleur/git-lfs && mv /usr/bin/git-lfs /usr/local/lib/soleur/git-lfs/git-lfs \
    && { git config --system --remove-section filter.lfs || true; } \
    && [ -z "$(git config --system --get-regexp '^filter\.')" ] && [ -z "$(git config --global --get-regexp '^filter\.')" ] \
    && ! command -v git-lfs && test -s /usr/share/doc/git-lfs/copyright \
    && /usr/local/lib/soleur/git-lfs/git-lfs version | grep -q '^git-lfs/3\.6\.1 '
COPY --chmod=0755 infra/lfs-get.sh /usr/local/lib/soleur/lfs-get
```
- Test: these checks, plus in `runner-build` a clone and checkout of a repository with `filter=lfs` in `.gitattributes`. Flip: a server path needs `git lfs`.
- Residual: a flag-off agent that finds the absolute path can still run the binary. No text names it.

**O2: Ruled by CTO agent, 2026-12-26: yes, avoid paths altogether - the prompt calls one image script with the pointer's oid and size. This replaces N1's command.**
- You are right about migration 099. "Needs one approval" is wrong; strike it.
- Prompt command: `/usr/local/lib/soleur/lfs-get <oid> <size> <ext>`. It prints the file's path. Open it with `Read`, then `rm` it when done. Neither command is blocked or must-ask.
- Oid and size are in the pointer, so there is no quoting, comma or same-name problem. Output is `<git common dir>/lfs-files/<oid>.<ext>`, one copy.
- Do not use TMPDIR for storage: `/tmp` is a 256 MB tmpfs in production. Do not set `GIT_CONFIG_COUNT`: `agent-env.ts` uses it for the `safe.bareRepository` pin.
- The script refuses unless `GIT_INSTALLATION_TOKEN` is a stand-in, so it does nothing in flag-off sessions.
- `apps/web-platform/infra/lfs-get.sh`, tested against real 3.6.1, shellcheck and dash clean:
```
#!/bin/sh
# lfs-get <oid> <size> [ext]: one Git LFS object of the current repository, by the two values in its pointer file.
# Prints the path of the file. Installs no hook, keeps one copy, and never prints a storage link.
set -eu
PATH="${LFS_DIR:-/usr/local/lib/soleur/git-lfs}:/usr/local/bin:/usr/bin:/bin"
fail() { echo "lfs-get: $1" >&2; exit 1; }
oid=${1:-} size=${2:-} ext=${3:-bin}
case $oid in *[!0-9a-f]*) fail "bad oid" ;; esac
[ "${#oid}" -eq 64 ] || fail "bad oid"
case $size in '' | *[!0-9]*) fail "bad size" ;; esac
case $ext in '' | *[!A-Za-z0-9]*) fail "bad extension" ;; esac
case ${GIT_INSTALLATION_TOKEN:-} in soleur-stand-in-*) ;; *) fail "not available in this conversation" ;; esac
dir=$(git rev-parse --path-format=absolute --git-common-dir)/lfs-files
mkdir -p "$dir"
tmp=$(mktemp -d "$dir/.tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
if ! printf 'version https://git-lfs.github.com/spec/v1\noid sha256:%s\nsize %s\n' "$oid" "$size" |
  git -c core.hooksPath=/dev/null -c "lfs.storage=$tmp/store" -c lfs.fetchinclude= -c lfs.fetchexclude= lfs smudge >/dev/null 2>"$tmp/err"; then
  sed -E -e 's#(https?://[^/[:space:]"]+)[^[:space:]"]*#\1/...#g' -e '/^Errors logged to /d' -e '/lfs logs last/d' "$tmp/err" >&2
  fail "download failed"
fi
got=$tmp/store/objects/$(printf %s "$oid" | cut -c1-2)/$(printf %s "$oid" | cut -c3-4)/$oid
[ -f "$got" ] && [ "$(sha256sum <"$got" | cut -c1-64)" = "$oid" ] || fail "download failed"
mv -f "$got" "$dir/$oid.$ext"
echo "$dir/$oid.$ext"
```
- Smudge is safe here, unlike in N1: hooks go to `/dev/null`, its output is discarded, and the sha256 is checked. Each test below passed in scratch except the last two.
- Tests, `test/infra/lfs-get.test.ts`: `returns the exact bytes and one copy`, `installs no hook and leaves status clean`, `ignores fetchexclude in .lfsconfig`, `works from a linked worktree`, `a later commit keeps the pointer`, `refuses a malformed oid, size or extension`, `refuses without a stand-in`, `shows a broker refusal message`, `never prints or stores a signed link when storage is denied`, `leaves nothing behind on failure`. Session row: `lfs-get-through-chain`. Command check: `isBashCommandBlocked` false.
- Residuals: a SIGKILL leaves a `.tmp.*` directory, and there is no size cap. Flip: the session row fails in the real sandbox.
- Tell the CPO that live item 6 changes: new command, "delete it when done", and refusal text now visible.

**O3: Ruled by CTO agent, 2026-12-26: allow exactly those five sequences, lowercase hex.**
- The real client sent `\u0026`, `\u003c`, `\u003e` and `\u2028` for such branch names.
- Final rule: `!body.replace(/\\u(?:0026|003[ce]|202[89])/g, "").includes("\\")`. The rest of E9's body rule stays.
- It cannot hide a second `"operation"` key, because none of the five encodes a letter or a quote. `\\u0026` is still refused.
- A branch name with a double quote is legal in git and stays refused (`\"`). Accept that.
- Tests: pass all five; refuse `\\u0026`, `\u006fperation`, `\"`, `\u003C`. Flip: a real client sends another escape.

**O4: Ruled by CTO agent, 2026-12-26: a forwarded GET or HEAD needs an empty body, but do not use `unclassified` - a request with a body is not eligible to forward and keeps today's refusal.**
- So the reason stays `outside-allowlist`, `no-repository` or `unclassified`, whichever main gives. Nothing enters `PR3E_CHANGES`.
- Own-repository injected reads are unchanged.
- Tests: a foreign GET, a repository-less GET and a HEAD, each with a one-byte body, keep main's verdict; mutation: drop the check. Flip: a real client sends such a body.

**O5: Ruled by CTO agent, 2026-12-26: cut it - the Cloudflare adapter gets an explicit `case "forward"` that rejects with fault `unsupported-outcome`.**
- Confirmed: only tests import it, and the bundle script builds only the iron-proxy entry.
- The shared table already supports this. Add a test-side name `forward` to `TableCapability` and `TABLE_ONLY_CAPABILITIES`: true for core and iron-proxy, false for Cloudflare. Tag every row whose expected outcome includes a forward.
- Guard 9 then runs those rows through Cloudflare and requires them to fail. Update the pinned lists in `run.test.ts`.
- AC 1 changes to "in the core and iron-proxy harnesses; the Cloudflare harness rejects each". This amends E1.
- Record in the ADR-325 amendment and on #9842: that adapter needs a forward arm before any production use.
- Test: a handler test that a forward verdict yields a reject and the fault. Flip: the adapter gains a production importer.

**O6: Ruled by CTO agent, 2026-12-26: not readable, so there is nothing to fix here and no new flag-on condition.**
- Modes do not protect it: files are 0600 in 0700 directories, but every session runs as uid 1001.
- The mount does. The SDK argv puts `--dev /dev` after `--ro-bind / /`, which mounts an empty `/dev/shm`. I reproduced that: the file is absent, and readable in the control without `--dev`. The outer wrap and the OpenCode launcher also pass `--dev /dev`.
- The `bwrap-chain-dir` session row already proves this without `denyRead`, which is the flag-off posture, for the token, the CA key and any decoy text. `denyRead` is a second layer.
- Add to that row, since the config now holds the stand-in: `READ_CONFIG=no` for `injector.yaml` and `READ_SOCK=no` for the hook socket, with both visible in the outside control.
- Not covered: repository cron jobs run with the sandbox off under the same uid. They run no tenant session and this PR does not change them. Add one line to #13946 as an existing residual.
- Flip: an SDK bump moves or drops `--dev`; the canary argv fixture reds.

**Your settled items:** no objection. Two consequences:
- Guard 1 row 7 now belongs to `harness-iron-proxy.ts`, not `world.ts`.
- The Phase 2 session rows need #14744's harness fix first.
