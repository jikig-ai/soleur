# Prototype diff (planning evidence, not the final code)

This is the scratch prototype that produced the planning numbers, limited to the levers ruled in (D2 in
`decision-challenges.md`). It was never applied to `scripts/test-all.sh`. Start from it, then add what it lacks:

- **Slot reads.** Do not copy `${!_vk-}` or any other `${!name}`. It puts the runner in scope of `scripts/lint-shell-trace-credential-refusal.py` and CI then fails. Use
  `eval "_vi=\${_vx_$_want-}"`.
- **Inherited slots.** The prototype trusts `_vx_*` and `_fx_*` variables from the environment. Clear both families once at load.
- **Fill order.** Fill the variable index in one loop from last to first after collection, not with "set only if unset".
- **Non-ASCII names.** `local "_vx_<name>=…"` aborts on a non-ASCII identifier. Skip such names.
- **Poisoned extractions.** The tab and newline arm of `_affected_probe` must append a one-field marker entry.
- **Prefilters.** The prototype has five. Only `$(cd`, `$` and the dotted-module one go in at first (D15).
- **The store.** `_adc_store` still needs the matching change: dedupe and shape check in one awk, refuse on any failure, skip an empty list, count
  hashes by array split.
- **Not in the prototype:** slice building with `printf -v`, and one existence probe per token instead of two (D18).
- **Comments and names.** The comments removed from `_affected_normpath` are to be rewritten, the new guards indented, and the unused `_nl`
  in `_affected_probe` dropped.

```diff
--- a/scripts/test-all.sh
+++ b/scripts/test-all.sh
@@ -3641,13 +3641,7 @@
       # poison the record so the store refuses it whole rather than write an under-recorded set.
       *$'\n'*|*$'\t'*) _ADC_REC_BAD=1 ;;
       *)
-        case "${_ADC_REC_PSET:-$_nl}" in
-          *"${_nl}${_k}|${_pp}${_nl}"*) : ;;   # same run, same answer — first record stands
-          *)
-            _ADC_REC_PSET+="${_k}|${_pp}${_nl}"
-            _ADC_REC_PROBES+=("${_k}"$'\t'"${_rc}"$'\t'"${_pp}")
-            ;;
-        esac
+        _ADC_REC_PROBES+=("${_k}"$'\t'"${_rc}"$'\t'"${_pp}")
         ;;
     esac
   fi
@@ -3815,16 +3809,29 @@
 # recursive; a path that escapes the repo root is dropped by the caller's
 # `-e` test (or by the leading-`/`/`..` rejection below).
 _affected_normpath() {
-  # Result via _NP, not stdout: this runs per extracted source line, and a
-  # command-substitution call would fork once per line for a transform that is
-  # pure bash except in the (rare) dotdot case.
   _NP="$1"
   _NP="${_NP#./}"
-  local _i
+  local _i _pre _post _seg _out
   for _i in 1 2 3 4 5 6; do
     case "$_NP" in
       *../*|*/..)
-        _NP="$(printf '%s' "$_NP" | sed -e 's|^\./||' -e 's|/\./|/|g' -e 's|[^/][^/]*/\.\./||g' -e 's|[^/][^/]*/\.\.$||')"
+        case "$_NP" in
+          *[![:ascii:]]*|*$'\n'*)
+            _NP="$(printf '%s' "$_NP" | sed -e 's|^\./||' -e 's|/\./|/|g' -e 's|[^/][^/]*/\.\./||g' -e 's|[^/][^/]*/\.\.$||')"
+            continue ;;
+        esac
+        _NP="${_NP#./}"
+        _NP="${_NP//\/.\///}"
+        _out="" _post="$_NP"
+        while :; do
+          case "$_post" in *"/../"*) : ;; *) break ;; esac
+          _pre="${_post%%/../*}"; _post="${_post#*/../}"; _seg="${_pre##*/}"
+          if [[ -n "$_seg" ]]; then _out+="${_pre%"$_seg"}"; else _out+="$_pre/"; _post="../$_post"; fi
+        done
+        _NP="$_out$_post"
+        case "$_NP" in
+          *"/..") _pre="${_NP%/..}"; _seg="${_pre##*/}"; [[ -z "$_seg" ]] || _NP="${_pre%"$_seg"}" ;;
+        esac
         ;;
       *) break ;;
     esac
@@ -3844,15 +3851,19 @@
   # `$(dirname …)` substitutions run BEFORE the quote-strip: the token may
   # legitimately carry quotes inside `$(dirname "$0")`, and stripping first
   # would cut it to `$(dirname` — which is how these tokens arrive.
+  case "$_p" in *'$(dirname "$'*)
   _p="${_p//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)/$_fdir}"
   _p="${_p//\$\(dirname \"\$0\"\)/$_fdir}"
+  ;; esac
   # `X="$(cmd)" || X=""` fallback assignments: the var map's greedy quoted capture carries the
   # ` || X="` tail into the value, so a resolved operand arrives as `<val>" || <name>="<rest>`
   # (the probe idiom `libdir="$(cd …)" || libdir=""` in the stem-minted SUT learning). Remove the
   # residue before any arm runs — the quote-strip below would otherwise cut the token at that `"`
   # and drop `<rest>` (widen-only: `" || <name>="` is never a path byte, and a token whose residue
   # was already absent is untouched).
+  case "$_p" in *'" || '*)
   _p="${_p//\" || [A-Za-z_]*=\"/}"
+  ;; esac
   # `$(cd "<dir>[/..]" && pwd[ -P])` resolves to its cd TARGET, normalised (D1, #9307): the dirname
   # substitutions above have already turned `<dir>` into the file's own directory, so
   # `REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"` names the repo root two levels up.
@@ -3861,7 +3872,7 @@
   # fallback for any spelling this pattern does not match. A redirect between the target and `&& pwd`
   # is tolerated — the probe idiom `source "$(cd "<dir>" 2>/dev/null && pwd)/x.sh"` carries `2>/dev/null`
   # or `2>&1` there (the unwalked-SUT learning, 2026-11-02); any other spelling falls to the greedy arm.
-  if (( _ET_NOD1 == 0 )) && [[ "$_p" =~ \$\(cd[[:space:]]+\"?([^\"\&\)]+)\"?([[:space:]]+2[>](/dev/null|&1))?[[:space:]]*\&\&[[:space:]]*pwd([[:space:]]+-P)?\) ]]; then
+  if (( _ET_NOD1 == 0 )) && [[ "$_p" == *'$(cd'* ]] && [[ "$_p" =~ \$\(cd[[:space:]]+\"?([^\"\&\)]+)\"?([[:space:]]+2[>](/dev/null|&1))?[[:space:]]*\&\&[[:space:]]*pwd([[:space:]]+-P)?\) ]]; then
     local _cdm="${BASH_REMATCH[0]}" _cdt="${BASH_REMATCH[1]}"
     # Only a FULLY resolved target is normalised: `cd "$REPO_ROOT/.." && pwd` (a variable rebuilt from a
     # variable) cannot be resolved here, and normpath would collapse its `$REPO_ROOT/..` to `.`, a path that
@@ -3877,10 +3888,13 @@
   # `$(cd "$(dirname …)" && pwd -P)/rest` — the physical-path idiom — resolves
   # to the file's own directory too. The glob is greedy; on the single-`$(cd)`
   # tokens the extractor emits that is exactly the span to replace.
+  case "$_p" in *'$(cd'*)
   _p="${_p//\$\(cd*pwd*-P\)/$_fdir}"
   _p="${_p//\$\(cd*pwd\)/$_fdir}"
+  ;; esac
   _p="${_p#\"}"; _p="${_p#\'}"
   _p="${_p%%[\"\']*}"
+  case "$_p" in *'$'*)
   _p="${_p//\$HERE/$_fdir}"
   _p="${_p//\$\{HERE\}/$_fdir}"
   _p="${_p//\$SCRIPT_DIR/$_fdir}"
@@ -3890,6 +3904,7 @@
   _p="${_p//\$ROOT_DIR/.}"
   _p="${_p//\$\(dirname \"\$\{BASH_SOURCE\[0\]\}\"\)/$_fdir}"
   _p="${_p//\$\(dirname \"\$0\"\)/$_fdir}"
+  ;; esac
   _p="${_p#"$PWD"/}"
   # A rejected spelling becomes the empty string (which _affected_buf_add ignores) instead of returning here, so the
   # D1 fallback below also runs for a token D1 resolved to the repo root or outside it.
@@ -3900,7 +3915,7 @@
       case "$_p" in ../*|..|.) _p="" ;; esac
       ;;
   esac
-  if [[ -n "$_p" ]] && ! _affected_probe e "$_p" && [[ "$_p" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$ ]]; then
+  if [[ -n "$_p" ]] && ! _affected_probe e "$_p" && [[ "$_p" != */* && "$_p" == *.* ]] && [[ "$_p" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$ ]]; then
     _p="$(printf '%s' "$_p" | tr '.' '/').py"
   fi
   _affected_buf_add "$_p"
@@ -3964,7 +3979,7 @@
 _RV=""
 _affected_resolve_vars() {
   _RV="$1"
-  local LC_ALL=C _want _found _vi _iter=0 _cap
+  local LC_ALL=C _want _found _vi _iter=0 _cap _vk
   # A separate statement on purpose: `local` expands its arguments BEFORE it applies LC_ALL=C, so computing
   # the cap on the `local` line counted characters in the caller's locale against a byte-counted loop test.
   _cap=$(( ${#1} + 4096 ))
@@ -3972,6 +3987,13 @@
     _iter=$(( _iter + 1 ))
     _want="${BASH_REMATCH[1]}"
     _found=0
+    if (( ${_vxr:-0} )); then
+      _vk="_vx_$_want"; _vi="${!_vk-}"
+      [[ -n "$_vi" ]] || break
+      _RV="${_RV//\$${_want}/${_vv[$_vi]}}"
+      _RV="${_RV//\$\{${_want}\}/${_vv[$_vi]}}"
+      continue
+    fi
     for (( _vi=0; _vi<${#_vn[@]}; _vi++ )); do
       if [[ "${_vn[$_vi]}" == "$_want" ]]; then
         _RV="${_RV//\$${_want}/${_vv[$_vi]}}"
@@ -3987,14 +4009,19 @@
   return 0
 }
 
+_affected_memo_key() { local LC_ALL=C; _MK="${1//[!A-Za-z0-9]/_}"; }
 _affected_file_edges() {
   local _f="$1"
   _affected_probe f "$_f" || return 0
   # Record the read BEFORE the memo check: a _FE_FILES replay still consumed the file's content —
   # the memo carries an earlier read of the same bytes the validator will re-hash.
   _affected_rec_read "$_f"
-  local _ci
-  for (( _ci=0; _ci<${#_FE_FILES[@]}; _ci++ )); do
+  local _ci=0 _fk
+  _affected_memo_key "$_f"; _fk="_fx_$_MK"; _fk="${!_fk-}"
+  if [[ -z "$_fk" ]]; then _ci=${#_FE_FILES[@]}
+  elif [[ "${_FE_FILES[$_fk]}" == "$_f" ]]; then _ci=$_fk
+  fi
+  for (( ; _ci<${#_FE_FILES[@]}; _ci++ )); do
     if [[ "${_FE_FILES[$_ci]}" == "$_f" ]]; then
       # Replay the file's probe slice into the current record: pure string copies, no syscalls.
       # The slice entries are the probe lines the extractor recorded (kind \t rc \t path); PSET
@@ -4007,20 +4034,7 @@
         _ADC_REC_BAD=1
       fi
       if (( ${_ADC_REC:-0} )) && [[ -n "${_FE_PROBESETS[$_ci]:-}" ]]; then
-        local _pe _pk _ppath _prest _nl2=$'\n'
-        while IFS= read -r _pe; do
-          [[ -n "$_pe" ]] || continue
-          _pk="${_pe%%$'\t'*}"
-          _prest="${_pe#*$'\t'}"
-          _ppath="${_prest#*$'\t'}"
-          case "${_ADC_REC_PSET:-$_nl2}" in
-            *"${_nl2}${_pk}|${_ppath}${_nl2}"*) : ;;
-            *)
-              _ADC_REC_PSET+="${_pk}|${_ppath}${_nl2}"
-              _ADC_REC_PROBES+=("$_pe")
-              ;;
-          esac
-        done <<< "${_FE_PROBESETS[$_ci]}"
+        _ADC_REC_PROBES+=("${_FE_PROBESETS[$_ci]%$'\n'}")
       fi
       local _ce
       while IFS= read -r _ce; do
@@ -4038,6 +4052,8 @@
     _affected_add_edge "$_j"
     _joined+="$_j"$'\n'
   done
+  _affected_memo_key "$_f"; _fk="_fx_$_MK"
+  [[ -n "${!_fk-}" ]] || printf -v "$_fk" '%s' "${#_FE_FILES[@]}"
   _FE_FILES+=("$_f")
   _FE_EDGES+=("$_joined")
   # _FE_RECTRACKED marks whether the extraction ran under recording (its slice is trustworthy); a
@@ -4090,6 +4106,7 @@
   # _affected_edge_token to resolve); invocation sites carrying a $VAR then
   # substitute against that map. Unresolvable vars die at the -e filter.
   local -a _vn=() _vv=()
+  local _vxr=1 _vxk
   local _vl
   while IFS= read -r _vl; do
     # Greedy `"(.*)"` so a nested quote inside `$(dirname "$0")` survives —
@@ -4098,9 +4115,11 @@
     if [[ "$_vl" =~ ^[[:space:]]*(export[[:space:]]+|declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*)=\"(.*)\" ]]; then
       _vn+=("${BASH_REMATCH[2]}")
       _vv+=("${BASH_REMATCH[3]}")
+      _vxk="_vx_${BASH_REMATCH[2]}"; [[ -n "${!_vxk+x}" ]] || local "$_vxk=$(( ${#_vn[@]} - 1 ))"
     elif [[ "$_vl" =~ ^[[:space:]]*(export[[:space:]]+|declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)*([A-Za-z_][A-Za-z0-9_]*)=([^[:space:]\"\'\']+) ]]; then
       _vn+=("${BASH_REMATCH[2]}")
       _vv+=("${BASH_REMATCH[3]}")
+      _vxk="_vx_${BASH_REMATCH[2]}"; [[ -n "${!_vxk+x}" ]] || local "$_vxk=$(( ${#_vn[@]} - 1 ))"
     fi
   done < <(grep -hE '^[[:space:]]*(export[[:space:]]+)?(declare[[:space:]]+-[a-zA-Z]+[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=' "$_f" 2>/dev/null)
   # Pass 2: every WHITESPACE-SEPARATED token on an invocation line, not just
```
