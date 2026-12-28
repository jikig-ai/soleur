# Builds the iron-proxy image from an unmodified upstream commit. Used only by
# scripts/iron-proxy-build.sh, which passes both images by digest from the recipe next to this file.
# The build only compiles: nothing here generates, runs or tests upstream code, and nothing is mounted
# (Guard B1 in apps/web-platform/test/infra/iron-proxy-image-pin.test.ts).
ARG GO_IMAGE
ARG BASE_IMAGE
FROM ${GO_IMAGE} AS build
ARG VERSION
ARG SOURCE_DATE_EPOCH
ENV CGO_ENABLED=0 GOOS=linux GOARCH=amd64 GOAMD64=v1 GOTOOLCHAIN=local GOFLAGS=-mod=readonly GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org
WORKDIR /src
COPY --from=src . .
RUN git config --global --add safe.directory /src && go mod download && go mod verify
# The last command gives every staged file one fixed time: BuildKit's rewrite-timestamp only lowers
# newer times, so an older checkout would otherwise change the digest.
RUN go build -trimpath -buildvcs=true -ldflags "-s -w -X github.com/ironsh/iron-proxy/internal/version.Version=${VERSION}" -o /out/usr/local/bin/iron-proxy ./cmd/iron-proxy \
 && install -D -m 0644 LICENSE /out/usr/share/licenses/iron-proxy/LICENSE \
 && find /out -type d -exec chmod 0755 {} + && chmod 0755 /out/usr/local/bin/iron-proxy \
 && find /out -exec touch -h -d "@${SOURCE_DATE_EPOCH}" {} +

FROM ${BASE_IMAGE}
COPY --from=build --chown=0:0 /out/ /
ENTRYPOINT ["/usr/local/bin/iron-proxy"]
