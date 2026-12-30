# The projection and the comment writer of scripts/pr-stateless-plan.sh (#14331, ADR-241 amendment 2026-12-28).
#
#   jq -n --arg mode project --slurpfile base B --slurpfile head H -f <this file>
#       B and H each hold one `terraform show -json` document, or nothing for a side that has no plan. The plan JSON holds
#       every value in clear text, so this program returns NAMES only: addresses of managed resources and names of their
#       top-level attributes. Never a value, never a key below the top level (a map key can be a secret), never a data source.
#   jq -rn --arg mode render --slurpfile facts F -f <this file>
#       writes the PR comment. Every string of F passes `safe` in ONE walk before any text is built, so a new field cannot
#       skip the filter. Do not read the facts anywhere else.
#
# Guard: apps/web-platform/infra/pr-stateless-plan.test.sh (Guard 1 runs without Terraform, in the required `test` check).

# ---- project ---------------------------------------------------------------------------------------------------------

def object: if type == "object" then . else {} end;

# An address without its [0] and ["key"] indexes, which is how the configuration names it.
def unindexed: gsub("\\[(\"([^\"\\\\]|\\\\.)*\"|[0-9]+)\\]"; "");

# Stream of {key: <address without indexes>, value: [<attribute the code sets>]} for a module and its children.
def settings($prefix):
  ((.resources // [])[] | select(.mode == "managed")
    | {key: ($prefix + .type + "." + .name), value: (.expressions | object | keys)}),
  ((.module_calls // {}) | to_entries[] | .key as $name | (.value.module // {}) | settings($prefix + "module." + $name + "."));

# One plan document (or null) -> {address: {after, unknown, set}}.
def side:
  if . == null then {} else
    ([(.configuration.root_module // {}) | settings("")] | from_entries) as $set
    | reduce ((.resource_changes // [])[] | select(.mode == "managed")) as $r ({};
        .[$r.address] = {
          after: ($r.change.after | object),
          unknown: ($r.change.after_unknown | object),
          set: ($set[$r.address | unindexed] // [])
        })
  end;

# Names of the top-level attributes that differ. Known on one side and unknown on the other also differs.
def changed_names($b; $h):
  [ ([$b.after, $b.unknown, $h.after, $h.unknown] | map(keys_unsorted) | add | unique)[] as $name
    | select($b.after[$name] != $h.after[$name] or ($b.unknown[$name] // null) != ($h.unknown[$name] // null))
    | $name ];

# Names the code sets whose value is unknown on both sides, wholly or in part: nothing to compare there.
def uncompared_names($b; $h; $changed):
  [ $h.set[] as $name
    | select(any($h.unknown[$name] | ..; . == true))
    | select(($changed | index($name)) == null)
    | $name ];

def project($base; $head):
  ($base | side) as $b | ($head | side) as $h
  | ([($b | keys)[] | select($h[.] != null)]) as $both
  | [$both[] as $a | {address: $a, attributes: changed_names($b[$a]; $h[$a])}] as $compared
  | {
      base_count: ($b | length),
      head_count: ($h | length),
      added: [($h | keys)[] | select($b[.] == null)],
      removed: [($b | keys)[] | select($h[.] == null)],
      changed: [$compared[] | select(.attributes | length > 0)],
      unknown: [$compared[] | .address as $a
        | {address: $a, attributes: uncompared_names($b[$a]; $h[$a]; .attributes)}
        | select(.attributes | length > 0)]
    };

# ---- render ----------------------------------------------------------------------------------------------------------

# Cut first: the filter is slow on a very long name.
def safe: (if length > 2000 then .[0:2000] + "..." else . end) | gsub("[^A-Za-z0-9_.\\-\\[\\]\"/: ]"; "?");
def clipped($n): if length > $n then .[0:$n] + "..." else . end;
def named: .address + ": " + (.attributes | join(", "));

# A list in a code fence, cut to a character budget. It says how many entries it left out. No entry, no output.
def fenced($budget):
  (reduce .[] as $line ({used: 0, lines: []};
    ($line | clipped(900)) as $l
    | if .full or .used + ($l | length) + 1 > $budget then .full = true
      else .used += ($l | length) + 1 | .lines += [$l] end)) as $kept
  | (length - ($kept.lines | length)) as $left
  | "```text\n" + ($kept.lines | join("\n")) + "\n```"
    + (if $left > 0 then "\n" + ($left | tostring) + " more not listed. See the run log." else "" end);
def listed($title; $budget):
  if length == 0 then empty else "**" + $title + " (" + (length | tostring) + ")**\n\n" + fenced($budget) end;
def folded($title; $budget):
  if length == 0 then empty
  else "<details>\n<summary>" + $title + " (" + (length | tostring) + ")</summary>\n\n" + fenced($budget) + "\n\n</details>" end;

def headline:
  if .case == "compared" then
    .projection as $p
    | if ($p.added + $p.removed + $p.changed | length) > 0 then
        "Added \($p.added | length), removed \($p.removed | length), changed \($p.changed | length)."
      else
        "No address was added or removed, and no compared attribute of a managed resource changed."
        + (if (.files | length) > 0 then " The files below may still change a host." else "" end)
      end
  elif .case == "base_unplanned" then "Comparison not available: the base does not plan. The head's addresses are listed below."
  elif .case == "deleted_unplanned" then "Root deleted; its base does not plan."
  elif .case == "head_unplanned" then "The head does not plan without state. See the run log."
  else "The comparison did not finish. See the run log." end;

def counted($p):
  if .case == "compared" then
    "base \(.base_id): \($p.base_count) resources, head \(.head_id): \($p.head_count) resources"
  elif .case == "base_unplanned" then "base \(.base_id): not planned, head \(.head_id): \($p.head_count) resources"
  else "base \(.base_id), head \(.head_id)" end;

def body:
  (.projection // {added: [], removed: [], changed: [], unknown: []}) as $p
  | [ "### Terraform comparison: `\(.root)`",
      "**Not compared with live state. Replace and destroy are not shown here.** The apply on main refuses an unacknowledged destroy only for the addresses it plans. A resource that only a manual dispatch applies, such as a host, can have a replace pending while that apply is green.",
      headline,
      counted($p) + (if .run_url == "" then "" else " ([run log](\(.run_url)))" end),
      (if .case == "compared" then
        ($p.added | listed("Added"; 11000)),
        ($p.removed | listed("Removed"; 11000)),
        ($p.changed | map(named) | listed("Changed, names of attributes only"; 11000))
      elif .case == "base_unplanned" then
        ($p.added | listed("Addresses at the head"; 20000))
      else empty end),
      (if .case == "compared" or .case == "base_unplanned" then
        (.files | folded("Changed files. Only attributes of managed resources are compared"; 6000)),
        ($p.unknown | map(named) | folded("Attributes unknown until apply, wholly or in part. Only a known part is compared"; 14000)),
        (.imports | folded("Import blocks left out"; 3000)),
        (.nested | listed("Changed but not compared here"; 2000)),
        "Not shown: drift, replacements, outputs, provisioners, lifecycle, provider and backend settings, data sources, remote-state reads, and preconditions on values unknown until apply (for example the size of a server's user_data). A moved block shows as one address removed and one added. A resource that the values in tests/pr-plan-inert.tfvars switch off is not compared."
      elif .case == "head_unplanned" then
        "Terraform's error is in the run log. A new variable without a default needs an inert line in the variables file that the log names. A root that cannot plan cold needs a `.pr-plan-skip` with its reason."
      else empty end)
    ] | join("\n\n");

if $ARGS.named.mode == "project" then project($ARGS.named.base[0]; $ARGS.named.head[0])
elif $ARGS.named.mode == "render" then ($ARGS.named.facts[0] | walk(if type == "string" then safe else . end) | body)
else error("unknown mode") end
