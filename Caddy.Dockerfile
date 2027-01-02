# Caddy with DNS-challenge provider plugins compiled in.
#
# The stock `caddy` image ships NO DNS provider modules, so DNS-01 (needed for
# certificates without an inbound port 80, behind NAT, or for wildcards) requires
# a custom build. This bakes in a set of common providers; the operator picks one
# at runtime via CADDY_ACME_DNS (see .env.example). To support another provider,
# add a `--with github.com/caddy-dns/<name>@<version>` line below and rebuild.
#
# The base images are digest-pinned and every DNS plugin is version-pinned so this
# credential-bearing reverse proxy builds reproducibly — the exact binary can't drift between two
# builds of the same source. Bump tags + digests + plugin versions together on a refresh (Renovate
# tracks them — see renovate.json). caddy:2.11-builder / caddy:2.11-alpine. CODE_REVIEW M4/L7.
#
# The builder digest below (refreshed 2026-12) carries Go 1.27.5 and Caddy v2.11.9, clearing the
# stdlib net/http and encoding/json advisories (GO-2026-7052, GO-2026-7051, GO-2026-7049,
# GO-2026-7038) that the prior pin's Go 1.27.4 toolchain had. Caddy 2.11.9's go.mod requires
# golang.org/x/net v0.60.0, so the last `--with` line forces Go's minimal-version-selection to
# v0.64.0, which carries the x/net side of GO-2026-7052 and GO-2026-7051.
# Drop that line once Caddy requires x/net v0.64.0 or later itself. The klauspost/compress floor
# does the same for CVE-2026-116591 (fixed in v1.20.2; Caddy 2.11.9 resolves v1.20.1).
FROM caddy:2.11-builder@sha256:8e55b867a920d1aa86d7889e73a4e06740443d6d8d7c85580f648af860c6169c AS build
RUN xcaddy build \
	--with github.com/caddy-dns/cloudflare@v0.2.4 \
	--with github.com/caddy-dns/route53@v1.6.3 \
	--with github.com/caddy-dns/digitalocean@v0.0.0-20250606074528-04bde2867106 \
	--with github.com/caddy-dns/duckdns@v0.5.0 \
	--with github.com/caddy-dns/namecheap@v1.0.0 \
	--with github.com/caddy-dns/gandi@v1.2.1 \
	--with golang.org/x/net/http2@v0.65.0 \
	--with github.com/klauspost/compress@v1.20.2

# Runtime image rebuilt upstream 2026-11-05 (Alpine 3.24, Caddy v2.11.9). It still ships
# libcrypto3/libssl3 3.5.9-r0 (CVE-2026-124709, CVE-2026-107494) and busybox/ssl_client 1.37.0-r31
# (CVE-2026-140044, CVE-2026-124747, CVE-2026-38754), so floor them at the first patched apks on
# v3.24/main. `>=` floors, not exact pins: Alpine's repo carries only the newest revision. Drop a
# floor once the base ships the fix. CI rebuilds this stage without the layer cache (no-cache-filters
# in ci.yml), because a cached layer would keep serving the apks it was first built with.
FROM caddy:2.11-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0 AS runtime
RUN apk add --no-cache --upgrade 'libcrypto3>=3.5.10-r0' 'libssl3>=3.5.10-r0' \
      'busybox>=1.37.0-r35' 'busybox-binsh>=1.37.0-r35' 'ssl_client>=1.37.0-r35'
COPY --from=build /usr/bin/caddy /usr/bin/caddy
