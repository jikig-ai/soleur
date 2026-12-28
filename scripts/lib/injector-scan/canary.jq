# canary.jq: did the scanner find each known-vulnerable package of canary.purl? One package per kind that an
# iron-proxy image can hold (a Go module, Go's own library, a Debian and an Alpine package), so a database that lost
# one of them does not read as a clean image. The scanner matches Go's own library in another way than a module.
# Call: jq -es -f <this file> <grype json>; true, exit 0, only when all are found.
length == 1 and (["apk", "deb", "go-module", "stdlib"] - [.[0].matches[].artifact | if .name == "stdlib" then "stdlib" else .type end] == [])
