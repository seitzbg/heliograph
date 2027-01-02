# Build the static smoked + smoke-agent binaries, then ship them on a small base that carries
# the external tools some probes shell out to (fping; irtt is optional and skipped if absent).
# One image, two entrypoints: `smoked` is the default; a federation vantage overrides the
# entrypoint to `smoke-agent` (see the compose the Vantages panel generates). ICMP via fping
# needs CAP_NET_RAW at runtime (see compose).
# Build image pinned by digest for reproducibility. Bump the tag + digest together on a refresh
# (Renovate keeps these current — see renovate.json); a pinned Go toolchain trades automatic patch
# uptake for a reviewable, reproducible build. CODE_REVIEW M4/L7.
FROM golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
# VERSION defaults to "dev" so a build that doesn't pass it (e.g. a bare `docker build .`)
# doesn't claim a release; CI passes the real `git describe` (see .github/workflows/ci.yml). CODE_REVIEW M8.
ARG VERSION=dev
RUN CGO_ENABLED=0 go build -trimpath -ldflags "-X main.version=${VERSION}" -o /out/smoked ./cmd/smoked \
 && CGO_ENABLED=0 go build -trimpath -ldflags "-X main.version=${VERSION}" -o /out/smoke-agent ./cmd/smoke-agent

# Runtime base pinned by digest to a SUPPORTED Alpine branch (3.20 reached end of
# normal security support 2026-04-01). Bump the tag + digest together on a refresh
# (get the digest with `docker buildx imagetools inspect alpine:<ver>`). CODE_REVIEW M4.
FROM alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f AS runtime
# Grant fping just CAP_NET_RAW via a file capability (needs NET_RAW in the
# container's bounding set — see compose cap_add), so the collector can drop to a
# non-root user instead of running as root for ICMP. libcap is only needed to run
# setcap, so install it in a throwaway virtual package and remove it after.
# Floor openssl and busybox at the first patched apks on v3.22/main: the alpine:3.22 base image
# above still ships libcrypto3/libssl3 3.5.9-r0 (CVE-2026-124709, CVE-2026-107494, both QUIC DoS)
# and busybox/ssl_client 1.37.0-r20 (CVE-2026-140044, CVE-2026-124747, CVE-2026-38754). Verify with
# `docker run --rm alpine:3.22 sh -c 'apk update -q; apk version -l "<"'`. A `>=` floor, not an
# exact `=` pin: Alpine's repo carries only the newest revision of a package, so an exact pin breaks
# every fresh build the moment a newer revision is published. Drop a floor once the base ships the
# fix and bump the digest instead. CI rebuilds this stage without the layer cache (no-cache-filters
# in ci.yml), because a cached layer would keep serving the apks it was first built with.
# Stay on 3.22 until a newer branch carries that fix: as of 2026-11-29 v3.23 and v3.24 main offer
# only 3.5.9-r1, which lacks it (compare the openssl secfixes in
# https://secdb.alpinelinux.org/v3.24/main.json against v3.22).
RUN apk add --no-cache --upgrade 'libcrypto3>=3.5.10-r0' 'libssl3>=3.5.10-r0' \
      'busybox>=1.37.0-r24' 'busybox-binsh>=1.37.0-r24' 'ssl_client>=1.37.0-r24' \
 && apk add --no-cache fping ca-certificates tzdata \
 && apk add --no-cache --virtual .setcap libcap \
 && setcap cap_net_raw+ep "$(command -v fping)" \
 && apk del .setcap \
 && adduser -D -H -u 10001 smoked \
 && mkdir -p /var/lib/smoke-agent/spool \
 && chown smoked /var/lib/smoke-agent/spool
COPY --from=build /out/smoked /usr/local/bin/smoked
COPY --from=build /out/smoke-agent /usr/local/bin/smoke-agent
COPY web /web
COPY config.example.yaml /etc/heliograph/config.yaml
# Ship the MIT license notice inside the image (the source is MIT; a distributed
# binary artifact should carry it too). CODE_REVIEW carried-forward.
COPY LICENSE /LICENSE
USER smoked
EXPOSE 8087
ENTRYPOINT ["smoked"]
CMD ["-serve", "-addr", ":8087", "-webdir", "/web"]
