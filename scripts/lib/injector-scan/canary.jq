# canary.jq: did the scanner find each known-vulnerable package of canary.purl? One package per kind that an
# iron-proxy image can hold (a Go module, a Debian and an Alpine package), so a database that lost one of them
# does not read as a clean image. Call: jq -es -f <this file> <grype json>; true, exit 0, only when all are found.
length == 1 and (["apk", "deb", "go-module"] - [.[0].matches[].artifact.type] == [])
