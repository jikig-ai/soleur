# shellcheck shell=bash
set -euo pipefail
# (d) runtime-hijack refusal: one row per class — the class's alternative removed from the regex
# lets its representative name through (both sites). Plus the bare-NAME and leading-blank forms,
# and the two exceptions (a legitimate NODE_ENV / GIT_DATA_* must NOT be refused).
gak_hijack_rows "${GAK_HIJACK_CLASSES[@]:0:GAK_HIJACK_CUT}"
