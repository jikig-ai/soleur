# shellcheck shell=bash
# Guard 1 (#14288, plan 2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls): every
# docker/setup-buildx-action step bootstraps BuildKit only from the pinned mirror.gcr.io image,
# never from anonymous Docker Hub.
#
# check_buildx_pins <root> <file>...
#   <file> paths are relative to <root> (an absolute path under <root> is accepted and reported
#   relative). Prints one line per violation, then `<N> setup-buildx steps checked`.
#   rc 0 = no violation and N >= 1; rc 1 = at least one violation (an empty file list or a tree
#   with no setup-buildx step IS a violation: the step total floor); rc 2 = usage error.
#
# Sourced by plugins/soleur/test/ci-buildx-mirror-pin.test.sh (synthetic trees) and
# plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh (the tracked tree). Declarations only at
# source time: no `set` change, no side effect. Bash >= 4 (mapfile, ${x,,}).
#
# The clauses (property text: the plan's Guard Contract, Guard 1). Line-based and deny-by-default,
# no YAML parser (CTO ruling G1). A line whose first non-space character is `#` is ignored by every
# clause.
#   1  STEP-SCOPED. A setup-buildx step is found from a line matching BX_USES_RE (case-insensitive).
#      It starts at the nearest line at or above that line which is a list item (`- `) indented
#      LESS than the `uses:` key, and ends before the next non-blank line indented at or below that
#      dash -- never at every dash-space line, which would cut a step at a `- ` inside a `run: |`
#      block. Each step holds exactly one BX_PIN_RE line, and every `driver-opts:` line of a
#      scanned workflow/action file sits inside such a step.
#   2  every `driver-opts:` line is exactly the single-line pinned form (no block scalar, no list,
#      no extra option such as network=host).
#   3  the set of full image= values has exactly one member, and the step total is >= 1.
#   4  a file holding a setup-buildx step holds no driver/append/endpoint/buildkitd-* key, nor the
#      deprecated aliases config/config-inline.
#   5  no file outside knowledge-base/ and BX_CREATE_ALLOWED matches `buildx[[:space:]]+create`,
#      after trailing-backslash continuation lines are joined.
#   6  no file under .github/ outside .github/scripts/test/fixtures-* matches BX_RELAX_RE.
#
# The tag inside the pin is informational (the digest decides the image); nothing offline can
# check that the tag belongs to the digest, so the rotation runbook does that at rotation time.

BX_RUNBOOK="knowledge-base/engineering/operations/runbooks/build-image-pin-rotation.md"
# For "not identical", Expected: names this file's value (failure-message contract).
BX_REFERENCE_FILE=".github/workflows/reusable-release.yml"

# Clause 5 allowlist -- EXACT paths, never a directory prefix (a `docker buildx create` in any
# other plugins/soleur/test/ file must stay RED, mutation row 13).
#   - this guard's own three files: the checker names the pattern and the unit suite's fixtures
#     carry `docker buildx create` as mutation data.
#   - apps/web-platform/scripts/buildkit-cache-ab.sh and its suite: the operator-only pre-merge
#     cache A/B tool (plan Phase 4b). It never runs in CI; it creates a throwaway docker-container
#     builder whose image is the A/B arm's own pinned BuildKit reference (control or treatment),
#     passed explicitly on its command line -- that pin IS the thing under test, so it cannot be a
#     setup-buildx step input.
BX_CREATE_ALLOWED=(
  "plugins/soleur/test/lib/check-buildx-pins.sh"
  "plugins/soleur/test/ci-buildx-mirror-pin.test.sh"
  "plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh"
  "apps/web-platform/scripts/buildkit-cache-ab.sh"
  "apps/web-platform/scripts/buildkit-cache-ab.test.sh"
)

BX_USES_RE="uses:[[:space:]]*['\"]?[^'\"#[:space:]]*setup-buildx-action@"
BX_PIN_RE='^[[:space:]]*driver-opts:[[:space:]]*image=(mirror\.gcr\.io/moby/buildkit:v[0-9]+\.[0-9]+\.[0-9]+@sha256:[0-9a-f]{64})[[:space:]]*$'
BX_DOPTS_RE='(^|[^A-Za-z0-9_-])driver-opts[[:space:]]*:'
BX_DASH_RE='^([[:space:]]*)-([[:space:]]|$)'
BX_KEY_RE="^[[:space:]]*(-[[:space:]]+)?['\"]?(driver|append|endpoint|buildkitd-config|buildkitd-config-inline|buildkitd-flags|config|config-inline)['\"]?[[:space:]]*:"
BX_CREATE_RE='buildx[[:space:]]+create'
BX_RELAX_RE='buildkitd\.default\.toml|BUILDX_CONFIG|insecure-registries|registry-mirrors'
BX_COMMENT_RE='^[[:space:]]*#'
BX_PLACEHOLDER='mirror.gcr.io/moby/buildkit:vX.Y.Z@sha256:<64 lowercase hex>'

# _bx_trim <text> -> text without leading/trailing whitespace, capped at 160 characters.
_bx_trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  (( ${#s} > 160 )) && s="${s:0:157}..."
  printf '%s' "$s"
}

check_buildx_pins() {
  local root="${1-}"
  if [[ -z "$root" || ! -d "$root" ]]; then
    printf 'check_buildx_pins: usage: check_buildx_pins <root> <file>... (root %s is not a directory)\n' "${root:-<empty>}" >&2
    return 2
  fi
  shift
  if (( BASH_VERSINFO[0] < 4 )); then
    printf 'check_buildx_pins: bash >= 4 required (have %s)\n' "$BASH_VERSION" >&2
    return 2
  fi
  root="${root%/}"

  local -a out=()        # violation lines
  local -a pin_file=() pin_line=() pin_val=()
  local steps=0 scanned_wf=0
  local f rel abs
  local -a L

  _bx_v() { out+=("$1:$2: $3 (found: $4). Expected: $5. Fix: $6. Rotation: $BX_RUNBOOK"); }

  for f in "$@"; do
    rel="${f#"$root"/}"
    rel="${rel#./}"
    abs="$root/$rel"
    [[ -f "$abs" ]] || continue

    # ---- clauses 1-4: workflow and composite-action YAML, recursive, .yml and .yaml ----
    if [[ ( "$rel" == .github/workflows/* || "$rel" == .github/actions/* ) && ( "$rel" == *.yml || "$rel" == *.yaml ) ]]; then
      scanned_wf=$((scanned_wf + 1))
      if grep -qiE 'setup-buildx-action@|driver-opts' "$abs"; then
        mapfile -t L < "$abs"
        local n=${#L[@]} i j k line lower pre col ind
        local -a st_start=() st_end=() st_uses=()
        for (( i = 0; i < n; i++ )); do
          line="${L[i]}"
          [[ "$line" =~ $BX_COMMENT_RE ]] && continue
          lower="${line,,}"
          [[ "$lower" =~ $BX_USES_RE ]] || continue
          pre="${lower%%uses:*}"
          col=${#pre}
          local start=-1 dash=-1
          for (( j = i; j >= 0; j-- )); do
            [[ "${L[j]}" =~ $BX_COMMENT_RE ]] && continue
            if [[ "${L[j]}" =~ $BX_DASH_RE ]] && (( ${#BASH_REMATCH[1]} < col )); then
              start=$j; dash=${#BASH_REMATCH[1]}; break
            fi
          done
          if (( start < 0 )); then
            _bx_v "$rel" $((i + 1)) "setup-buildx uses: line is not inside a step list item" \
              "$(_bx_trim "$line")" "the uses: key inside a '- name:' step" \
              "move the setup-buildx uses: into a workflow step"
            continue
          fi
          local end=$n
          for (( k = start + 1; k < n; k++ )); do
            [[ "${L[k]}" =~ ^[[:space:]]*$ ]] && continue
            [[ "${L[k]}" =~ $BX_COMMENT_RE ]] && continue
            ind="${L[k]%%[![:space:]]*}"
            if (( ${#ind} <= dash )); then end=$k; break; fi
          done
          st_start+=("$start"); st_end+=("$end"); st_uses+=("$i")
        done

        local s nst=${#st_start[@]} cnt lines
        for (( s = 0; s < nst; s++ )); do
          steps=$((steps + 1))
          cnt=0; lines=""
          for (( k = st_start[s]; k < st_end[s]; k++ )); do
            [[ "${L[k]}" =~ $BX_COMMENT_RE ]] && continue
            if [[ "${L[k]}" =~ $BX_PIN_RE ]]; then cnt=$((cnt + 1)); lines+="${lines:+,}$((k + 1))"; fi
          done
          if (( cnt == 0 )); then
            _bx_v "$rel" $((st_uses[s] + 1)) "setup-buildx step (lines $((st_start[s] + 1))-${st_end[s]}) has no pinned driver-opts line, so BuildKit is pulled from anonymous Docker Hub" \
              "0 pin lines" "driver-opts: image=@REF@ under this step's with:" \
              "add the pin line to this step's with:, identical to every other setup-buildx step"
          elif (( cnt > 1 )); then
            _bx_v "$rel" $((st_uses[s] + 1)) "setup-buildx step (lines $((st_start[s] + 1))-${st_end[s]}) has $cnt pinned driver-opts lines; exactly one is allowed" \
              "pin lines $lines" "one driver-opts: image=@REF@ line per step" \
              "keep exactly one pin line in this step"
          fi
        done

        for (( k = 0; k < n; k++ )); do
          line="${L[k]}"
          [[ "$line" =~ $BX_COMMENT_RE ]] && continue
          [[ "$line" =~ $BX_DOPTS_RE ]] || continue
          local inside=0
          for (( s = 0; s < nst; s++ )); do
            if (( k >= st_start[s] && k < st_end[s] )); then inside=1; break; fi
          done
          if (( inside == 0 )); then
            _bx_v "$rel" $((k + 1)) "driver-opts line is outside every setup-buildx step" \
              "$(_bx_trim "$line")" "driver-opts: image=@REF@ only inside a docker/setup-buildx-action step" \
              "move the pin into the setup-buildx step it belongs to"
          fi
          if [[ "$line" =~ $BX_PIN_RE ]]; then
            if (( inside == 1 )); then
              pin_file+=("$rel"); pin_line+=($((k + 1))); pin_val+=("${BASH_REMATCH[1]}")
            fi
          else
            _bx_v "$rel" $((k + 1)) "driver-opts is not the single-line pinned mirror form (a block scalar, a list, an extra option, a non-mirror or tag-only image are all refused)" \
              "$(_bx_trim "$line")" "driver-opts: image=@REF@" \
              "write exactly that one line, with no other driver option"
          fi
        done

        if (( nst > 0 )); then
          for (( k = 0; k < n; k++ )); do
            line="${L[k]}"
            [[ "$line" =~ $BX_COMMENT_RE ]] && continue
            if [[ "$line" =~ $BX_KEY_RE ]]; then
              _bx_v "$rel" $((k + 1)) "key '${BASH_REMATCH[2]}' in a file that sets up buildx can bypass or replace the pinned BuildKit builder" \
                "$(_bx_trim "$line")" "no driver/append/endpoint/buildkitd-*/config keys in a file with a setup-buildx step" \
                "remove the key (or rename an unrelated key of that name)"
            fi
          done
        fi
        unset st_start st_end st_uses
      fi
    fi

    # ---- clause 5: no hand-rolled builder anywhere outside knowledge-base/ and the allowlist ----
    local allowed=0 a
    [[ "$rel" == knowledge-base/* ]] && allowed=1
    for a in "${BX_CREATE_ALLOWED[@]}"; do [[ "$rel" == "$a" ]] && allowed=1; done
    if (( allowed == 0 )) && grep -qI 'buildx' "$abs"; then
      mapfile -t L < "$abs"
      local n5=${#L[@]} q buf="" bstart=0 cur
      for (( q = 0; q <= n5; q++ )); do
        if (( q == n5 )); then
          cur=""
          [[ -n "$buf" ]] || break
        else
          cur="${L[q]}"
          if [[ "$cur" =~ $BX_COMMENT_RE ]]; then
            [[ -z "$buf" ]] && continue
            cur=""
          elif [[ "$cur" == *\\ ]]; then
            [[ -z "$buf" ]] && bstart=$q
            buf+="${cur%\\} "
            continue
          fi
        fi
        [[ -z "$buf" ]] && bstart=$q
        buf+="$cur"
        if [[ "$buf" =~ $BX_CREATE_RE ]]; then
          _bx_v "$rel" $((bstart + 1)) "hand-rolled 'buildx create' builder bypasses the pinned setup-buildx BuildKit image" \
            "$(_bx_trim "$buf")" "BuildKit only via docker/setup-buildx-action with driver-opts: image=@REF@" \
            "use a setup-buildx step instead of buildx create"
        fi
        buf=""
      done
    fi

    # ---- clause 6: no registry-TLS / BuildKit-config override under .github/ ----
    if [[ "$rel" == .github/* && "$rel" != .github/scripts/test/fixtures-* ]] && grep -qIE "$BX_RELAX_RE" "$abs"; then
      local hl hn ht
      while IFS= read -r hl; do
        hn="${hl%%:*}"; ht="${hl#*:}"
        [[ "$ht" =~ $BX_COMMENT_RE ]] && continue
        _bx_v "$rel" "$hn" "BuildKit registry/config override (buildkitd.default.toml, BUILDX_CONFIG, insecure-registries, registry-mirrors) outside the setup-buildx inputs" \
          "$(_bx_trim "$ht")" "no BuildKit config override under .github/; BuildKit configured only by driver-opts: image=@REF@" \
          "remove the override"
      done < <(grep -nE "$BX_RELAX_RE" "$abs")
    fi
  done

  # ---- clause 3: one pinned value; step-total floor ----
  local ref="" ref_at="" p
  for (( p = 0; p < ${#pin_val[@]}; p++ )); do
    if [[ "${pin_file[p]}" == "$BX_REFERENCE_FILE" ]]; then ref="${pin_val[p]}"; ref_at="${pin_file[p]}:${pin_line[p]}"; break; fi
  done
  if [[ -z "$ref" && ${#pin_val[@]} -gt 0 ]]; then ref="${pin_val[0]}"; ref_at="${pin_file[0]}:${pin_line[0]}"; fi
  for (( p = 0; p < ${#pin_val[@]}; p++ )); do
    if [[ "${pin_val[p]}" != "$ref" ]]; then
      _bx_v "${pin_file[p]}" "${pin_line[p]}" "pinned BuildKit image is not identical to the other setup-buildx steps (2+ distinct values)" \
        "${pin_val[p]}" "image=$ref (the value at $ref_at)" \
        "make every setup-buildx pin byte-identical; rotate all of them together"
    fi
  done
  if (( steps == 0 )); then
    _bx_v ".github/workflows" 0 "no docker/setup-buildx-action step found in $scanned_wf scanned workflow/action file(s); the guard would pass vacuously" \
      "0 steps" "at least one setup-buildx step carrying driver-opts: image=@REF@" \
      "check the file list handed to check_buildx_pins (or the uses: matcher), do not loosen this floor"
  fi

  local v show="${ref:-$BX_PLACEHOLDER}"
  for v in ${out[@]+"${out[@]}"}; do printf '%s\n' "${v//@REF@/$show}"; done
  printf '%s setup-buildx steps checked\n' "$steps"
  unset -f _bx_v
  (( ${#out[@]} == 0 && steps >= 1 )) && return 0
  return 1
}
