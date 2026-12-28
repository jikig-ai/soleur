# injector-image-cve.jq: the one reading of a Grype report on the iron-proxy image. Used by the daily
# watcher (scripts/egress-injector-watch.sh) and by the build's scan (scripts/iron-proxy-build.sh).
#
# Call: jq -rn --slurpfile report <grype json> --slurpfile listing <cyclonedx json> \
#          --arg binary <path of the shipped binary> --arg go <X.Y.Z, or "" for any> -f <this file>
#
# Prints one line and never an advisory ID, a package name, a version or a path:
#   refused <invalid_json|distro_unknown|listing_invalid>
#   read <problem,problem|-> <total> <critical> <high> <medium> <low> <negligible> <unknown>
#        <fixable critical> <fixable high> <fixable unknown> <unclassified>
#        <gating binary> <gating userland> <go modules listed> <system packages listed>
# A finding gates when it is fixable and critical, high or of unknown severity. Binary is a Go module
# found only in the shipped binary; userland is a package of the image's system (apk or deb); any other row
# is unclassified, which is a problem: this file then needs an update. The listing proves that the scanner
# could read the image, because a report on an unreadable one also has no findings.
# Problems: unclassified_rows, severity_sum_mismatch, fix_state_unknown (a fix state this file does not know,
# which must not read as "no fix"), ignored_findings (a setting, or the scanner by itself, hid findings), system_alert
# (the scanner has poor data for this system, such as one past its end of life), gating, no_go_modules,
# no_system_packages, go_version.
# An empty fix state is a problem too. Grype writes one for a finding that only NVD lists on an Alpine package
# with no fix, so such a row turns the check red until it is read by hand (strict on purpose, CTO ruling, 2026-12-27).
def sev: (.vulnerability.severity // "" | ascii_downcase | if . == "" then "unknown" else . end);
def fix_state: (.vulnerability.fix.state // "" | ascii_downcase);
def place:
  if (.artifact.type | IN("apk", "deb")) then "userland"
  elif .artifact.type == "go-module"
    and ((.artifact.locations // []) | length > 0 and all(.[]; .path == $binary)) then "binary"
  else "unclassified" end;

# Exactly one document each: a second one could hide a finding.
if ($report | length) != 1 or ($report[0] | type != "object" or (.matches | type) != "array") then "refused invalid_json"
# Grype uses no advisory of the image's own system when it cannot name that system and its version, and still exits 0.
elif ([$report[0].distro | .name, .version] | all(.[]; type == "string" and test("\\A[a-z0-9._-]+\\z"))) | not then "refused distro_unknown"
elif ($listing | length) != 1 or ($listing[0] | type != "object" or (.components | type) != "array") then "refused listing_invalid"
else
  ($report[0].matches | length) as $total
  | [$report[0].matches[] | {sev: sev, fixable: (fix_state == "fixed"), fix_known: (fix_state | IN("fixed", "not-fixed", "wont-fix", "unknown")), place: place}]
  | map(.gating = (.fixable and (.sev | IN("critical", "high", "unknown")))) as $rows
  | [$listing[0].components[] | .purl // "" | strings] as $purls
  | def count(f): [$rows[] | select(f)] | length;
    def listed(re): [$purls[] | select(test(re))] | length;
    {
      total: $total,
      sev: [("critical", "high", "medium", "low", "negligible", "unknown") as $s | count(.sev == $s)],
      fix: [("critical", "high", "unknown") as $s | count(.fixable and .sev == $s)],
      unclassified: count(.place == "unclassified"),
      split: [("binary", "userland") as $p | count(.gating and .place == $p)],
      modules: listed("\\Apkg:golang/(?!stdlib@)"),
      system: listed("\\Apkg:(apk|deb)/"),
      stdlib: [$purls[] | select(startswith("pkg:golang/stdlib@"))]
    }
  | [
      (if .unclassified > 0 then "unclassified_rows" else empty end),
      (if (.sev | add) != .total then "severity_sum_mismatch" else empty end),
      (if any($rows[]; .fix_known | not) then "fix_state_unknown" else empty end),
      (if ($report[0].ignoredMatches // []) != [] then "ignored_findings" else empty end),
      (if ($report[0].alertsByPackage // []) != [] then "system_alert" else empty end),
      (if (.fix | add) > 0 then "gating" else empty end),
      (if .modules == 0 then "no_go_modules" else empty end),
      (if .system == 0 then "no_system_packages" else empty end),
      (if (.stdlib | length) == 0 or ($go != "" and .stdlib != ["pkg:golang/stdlib@" + $go]) then "go_version" else empty end)
    ] as $problems
  | "read \($problems | if length == 0 then "-" else join(",") end) "
    + ([.total, .sev[], .fix[], .unclassified, .split[], .modules, .system] | map(tostring) | join(" "))
end
