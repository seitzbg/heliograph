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
# The builder digest below (refreshed 2026-11) carries Go 1.27.4 and Caddy v2.11.9, clearing the
# stdlib net/http and crypto/x509 advisories (GO-2026-6859, GO-2026-6809) that the prior pin's
# Go 1.27.2 toolchain had. Caddy 2.11.9's go.mod requires golang.org/x/net v0.60.0, so the last
# `--with` line forces Go's minimal-version-selection to v0.63.0 (CVE-2026-78661, fixed in v0.62.0).
# Drop that line once Caddy requires x/net v0.62.0 or later itself.
FROM caddy:2.11-builder@sha256:cda07fe9d82728c7ac44d844306d435e98131423dc7b114f05a8a8ecfff94707 AS build
RUN xcaddy build \
	--with github.com/caddy-dns/cloudflare@v0.2.4 \
	--with github.com/caddy-dns/route53@v1.6.3 \
	--with github.com/caddy-dns/digitalocean@v0.0.0-20250606074528-04bde2867106 \
	--with github.com/caddy-dns/duckdns@v0.5.0 \
	--with github.com/caddy-dns/namecheap@v1.0.0 \
	--with github.com/caddy-dns/gandi@v1.1.0 \
	--with golang.org/x/net/http2@v0.63.0

# Runtime image rebuilt upstream 2026-11-05 (Alpine 3.24, Caddy v2.11.9). It already ships the
# c-ares, curl and openssl versions that earlier builds had to upgrade with an `apk add` step.
FROM caddy:2.11-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0
COPY --from=build /usr/bin/caddy /usr/bin/caddy
