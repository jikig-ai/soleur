#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
sum() { case "$1" in
  v1.53.0) printf '%s\n' '9d65fd6968d077ac7350da6260bd7e866b01fe11a5b5493f86d0a28aa79ab0f8  inngest_1.53.0_linux_amd64.tar.gz' '71107537849881dc460d526f0850c6fdc63505f4df71006e9c063cbccf97f4b6  inngest_1.53.0_linux_arm64.tar.gz';;
  v1.45.1) printf '%s\n' '52c07d837088a6712acd15b8edd4191f961b69884541f468a3c1b9bb4348a4e5  inngest_1.45.1_linux_amd64.tar.gz' '58db59dbe39afd7472c7c59bd7cc9f82f5da5810dabdac40b2bde3a8338aa7b5  inngest_1.45.1_linux_arm64.tar.gz';;
esac; }
for v in v1.45.1 v1.53.0; do
  mkdir -p dl/$v; ( cd dl/$v
  for a in amd64 arm64; do curl -fsSL --retry 3 -O "https://github.com/inngest/inngest/releases/download/$v/inngest_${v#v}_linux_$a.tar.gz"; done
  sum $v | sha256sum -c -; tar xzf "inngest_${v#v}_linux_amd64.tar.gz" inngest; INNGEST_NO_UPDATE_NOTIFIER=1 ./inngest version )
done
