#!/bin/sh
# soleur-bastion: the host-key + ML-KEM-first hybrid-PQ KEX proof and the ssh.service start gate (#12867 PR B, #12880, #13771, #13777).
#
# Installed by bastion-cloud-init.yml write_files to /usr/local/sbin/bastion-hostkey-proof.sh
# (root:root 0700). POSIX sh (dash), no `set -e`. Two callers:
#   proof  runcmd stage ssh_hostkey: runs bastion_hostkey_proof then bastion_kex_proof (requires
#          mlkem768x25519-sha256 first; Wave-1 sntrup761*-first now returns kex_not_pq); prints one
#          word (ok | hostkey_* | kex_not_pq | sshd_t_failed | ssh_keygen_absent); rc 0 ok | 1 FATAL | 2 could-not-measure.
#   gate   ssh.service ExecStartPre and ExecReload: refuses (exit 1, verdict written) unless the
#          armed marker exists, the printed input chain is exactly the closed chain (policy drop
#          header first, then the four accept rows, the connector row last), and the proof passes.
#          Success removes the verdict file.
# Loaded with the argument `lib` it only defines functions (the suites source it that way). With no
# argument, or any other argument, it exits 64 however it is invoked (a renamed or symlinked copy
# included), so an ExecStartPre that lost or misspelt its mode fails closed.
#
# Every production path and binary below is a fixed absolute path: ssh.service carries
# EnvironmentFile=-/etc/default/ssh and that environment reaches ExecStartPre, so no variable may
# select a path, and PATH is reset here, outside the parity-checked function.
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
LC_ALL=C
export LC_ALL
unset GREP_OPTIONS

# bastion_hostkey_proof <sshd -T dump> <Terraform public key>
# A byte copy of git_data_hostkey_proof (cloud-init-git-data.yml) with only the name changed;
# bastion-hostkey-proof-parity.test.sh holds the two equal. Do not edit one without the other.
bastion_hostkey_proof() {
  _hk_n=$(printf '%s\n' "$1" | grep -ci '^hostkey ') || true
  if [ "$_hk_n" != 1 ]; then echo hostkey_count; return 1; fi
  if ! command -v ssh-keygen >/dev/null 2>&1; then echo ssh_keygen_absent; return 2; fi
  _hk_path=$(printf '%s\n' "$1" | grep -i '^hostkey ' | cut -d' ' -f2-)
  _hk_want=$(printf '%s\n' "$2" | ssh-keygen -lf - 2>/dev/null | cut -d' ' -f2)
  _hk_got=$(ssh-keygen -y -f "$_hk_path" 2>/dev/null | ssh-keygen -lf - 2>/dev/null | cut -d' ' -f2)
  if [ -z "$_hk_want" ] || [ "$_hk_want" != "$_hk_got" ]; then echo hostkey_mismatch; return 1; fi
  echo ok
}

# bastion_kex_proof <sshd -T dump>
bastion_kex_proof() {
  if printf '%s\n' "$1" | LC_ALL=C awk '
    { sub(/\r$/, "") }
    tolower($1) == "kexalgorithms" {
      n++
      if (NF == 2) {
        split(tolower($2), a, ",")
        if (a[1] == "mlkem768x25519-sha256") ok = 1
      }
    }
    END { exit !(n == 1 && ok == 1) }
  '; then
    echo ok
  else
    echo kex_not_pq
    return 1
  fi
}

# bastion_proof <sshd> <pin-file>
bastion_proof() {
  install -d -m 0755 /run/sshd 2>/dev/null || :
  _bp_dump=$("$1" -T 2>/dev/null) || { echo sshd_t_failed; return 2; }
  _bp_pin=$(cat "$2" 2>/dev/null) || _bp_pin=
  _bp_hk=$(bastion_hostkey_proof "$_bp_dump" "$_bp_pin") || { _bp_rc=$?; echo "$_bp_hk"; return "$_bp_rc"; }
  bastion_kex_proof "$_bp_dump"
}

# _bastion_ipv4 <value>: a dotted quad of digits only (the env file is parsed, never sourced).
_bastion_ipv4() {
  case $1 in
    ''|*[!0-9.]*|.*|*.|*..*|*.*.*.*.*) return 1 ;;
    *.*.*.*) return 0 ;;
    *) return 1 ;;
  esac
}

# _bastion_gate_check <nft> <sshd> <armed> <pin> <gate_env>: prints the verdict word.
# The printed chain must equal the closed chain line for line (each line trimmed): no extra accept row
# (a runcmd append to the baseline), no header smuggled in a multi-line comment, no wider connector row.
_bastion_gate_check() {
  [ -e "$3" ] || { echo not_armed; return 1; }
  _bg_chain=$("$1" list chain inet soleur_bastion input 2>/dev/null) || { echo chain_absent; return 1; }
  _bg_src=; _bg_dst=
  if [ -r "$5" ]; then
    while IFS= read -r _bg_l || [ -n "$_bg_l" ]; do
      case $_bg_l in
        SSH_SOURCE_IP=*) _bg_src=${_bg_l#SSH_SOURCE_IP=} ;;
        BASTION_PRIVATE_IP=*) _bg_dst=${_bg_l#BASTION_PRIVATE_IP=} ;;
      esac
    done < "$5"
  fi
  if ! _bastion_ipv4 "$_bg_src" || ! _bastion_ipv4 "$_bg_dst"; then echo gate_env_invalid; return 1; fi
  _bg_want="table inet soleur_bastion {
chain input {
type filter hook input priority filter; policy drop;
iif \"lo\" accept comment \"soleur-egress: nftables.service\"
ct state established,related accept comment \"soleur-egress: nftables.service\"
udp sport 67 udp dport 68 accept comment \"soleur-egress: systemd-networkd\"
ip saddr $_bg_src ip daddr $_bg_dst tcp dport 22 accept comment \"soleur-egress: ssh.service\"
}
}"
  _bg_got=$(printf '%s\n' "$_bg_chain" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  [ "$_bg_got" = "$_bg_want" ] || { echo chain_not_closed; return 1; }
  _bg_word=$(bastion_proof "$2" "$4") || { echo "$_bg_word"; return 1; }
  echo "$_bg_word"
}

# bastion_gate <nft> <sshd> <armed> <pin> <gate_env> <verdict-file>
# The verdict is one non-secret word, written 0644 (the heartbeat reads it as root with no capabilities).
# The directory is created here, not by RuntimeDirectory= (systemd deletes that when the unit
# stops, erasing the verdict exactly when ssh failed).
bastion_gate() {
  install -d -m 0755 "${6%/*}" 2>/dev/null || :
  _bg_out=$(_bastion_gate_check "$1" "$2" "$3" "$4" "$5")
  _bg_rc=$?
  if [ "$_bg_rc" -eq 0 ]; then
    rm -f "$6"
    return 0
  fi
  ( umask 022; printf '%s\n' "$_bg_out" > "$6.tmp" && mv -f "$6.tmp" "$6" ) 2>/dev/null || :
  printf 'bastion-ssh-gate: refused: %s\n' "$_bg_out" >&2
  return 1
}

case ${1-} in
  lib) : ;;
  proof) bastion_proof /usr/sbin/sshd /etc/soleur/bastion-ssh-pin; exit $? ;;
  gate)
    bastion_gate /usr/sbin/nft /usr/sbin/sshd /var/lib/soleur/ssh-armed /etc/soleur/bastion-ssh-pin \
      /etc/soleur/bastion-ssh-gate.env /run/soleur/ssh-gate.verdict
    exit $?
    ;;
  *) printf 'bastion-hostkey-proof.sh: unknown or missing mode [%s] (proof|gate)\n' "${1-}" >&2; exit 64 ;;
esac
