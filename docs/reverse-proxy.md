# Reverse proxy and TLS

The dashboard and read API have no login of their own, and `smoked` never terminates TLS itself.
To reach the dashboard from anywhere but the host it runs on, put a reverse proxy in front of it
that adds TLS and a password. A hub with remote vantages exposes two separate listeners, which
share no auth mechanism:

- The **dashboard + read API + admin panel** (`:8087`) — `smoked` never terminates TLS itself, so
  a reverse proxy sits in front, gating it with **HTTP Basic Auth** over TLS.
- The **agent API** — `smoked`'s own dedicated mutual-TLS listener, enabled with
  `-agent-addr :8443 -agent-hostname <domain>` (requires `-dsn`; smoked fatals at startup if
  `-agent-addr` is set without it). smoked self-bootstraps a CA, issues its own server certificate
  (SAN from `-agent-hostname`), and requires every connecting agent to present a CA-signed
  **client certificate** — that certificate is the vantage's identity, so there is no API key to
  mint, store, or leak. This listener is published directly to the internet; it is **not** proxied
  by Caddy or any other reverse proxy.

> For the end-to-end walkthrough — declaring `vantages:`, onboarding a vantage, running an agent,
> and reading the overlay — see the **[federation operator guide](federation.md)**.

**Bundled Caddy** (automatic Let's Encrypt, dashboard only) — opt-in via the `federation` compose
profile:

```sh
cp .env.example .env            # set DOMAIN + ACME_EMAIL (DNS for DOMAIN must point here)
# dashboard Basic Auth password (bcrypt); see .env.example for the $-escaping note:
export DASH_PASSWORD_HASH="$(docker run --rm caddy:2.11-alpine caddy hash-password --plaintext 'choose-a-password')"
docker compose --profile federation up --build
```

The default `docker compose up` starts no proxy and no agent listener (federation stays dark).
With the profile, Caddy obtains and auto-renews the cert and reverse-proxies `https://$DOMAIN/` to
smoked's dashboard, behind Basic Auth (`DASH_USER` / `DASH_PASSWORD_HASH`); smoked separately
publishes its own mTLS agent listener on `:8443`, untouched by Caddy. Set `SMOKED_ADMIN_PASSWORD`
in `.env` to enable the Config/Vantages admin GUI, and generate an independent persistent
cookie-signing secret with `openssl rand -hex 32` as `SMOKED_ADMIN_SESSION_KEY`. If that key is
omitted, login remains secure but sessions end whenever the collector restarts. A login stays
valid for 12 hours by default; set `SMOKED_ADMIN_SESSION_TTL` to any Go duration (e.g. `24h`,
`168h`, `30m`, minimum `1m`) to lengthen or shorten it. Over the proxy's TLS, the admin session
cookie works remotely. smoked's own `127.0.0.1:8087` stays available **on the hub itself only** —
it binds loopback, so it is not reachable from other LAN hosts; reach it remotely through the
proxy or an SSH tunnel, never by rebinding it to `0.0.0.0` (the read API is unauthenticated).

**Certificate challenge.** By default Caddy uses **HTTP-01** (needs inbound port 80 during
issuance/renewal). To use **DNS-01** instead — no inbound port needed, works behind NAT, supports
wildcards — set `CADDY_ACME_DNS` to your provider's line. The bundled image (`Caddy.Dockerfile`,
built via `xcaddy`) includes the **cloudflare, route53, digitalocean, duckdns, namecheap, gandi**
plugins. E.g. Cloudflare (a token with Zone:DNS:Edit):

```sh
# in .env
CADDY_ACME_DNS=acme_dns cloudflare {env.CF_API_TOKEN}
CF_API_TOKEN=your-cloudflare-token
```

See `.env.example` for every provider's exact line and credentials (route53/namecheap use a
multi-field block). To add a provider not listed, add a `--with github.com/caddy-dns/<name>` line
to `Caddy.Dockerfile` and rebuild. (This only affects the dashboard's certificate — the agent
listener's certificate is self-issued by smoked's own CA and never touches Let's Encrypt.)

**External proxy** — to front the dashboard with your own proxy instead of the bundled Caddy,
gate `:8087` with Basic Auth **and forward `X-Forwarded-Proto`**; there's nothing agent-related to
add, since agents bypass the dashboard proxy entirely and connect straight to smoked's `:8443`
listener. The `X-Forwarded-Proto` header is how smoked — which never terminates TLS itself — learns
the request reached you over HTTPS: the vantage-onboarding bundle embeds a vantage's private key, so
**minting one is refused over plaintext** (`403`). Caddy's `reverse_proxy` sets the header
automatically; nginx needs an explicit `proxy_set_header`. (Loopback on the hub is exempt — it never
crosses the wire — and the `smoked vantage add` CLI is the local/headless escape hatch.) Caddy:

```
smoke.example.com {
    basic_auth {
        admin <bcrypt-hash-from-caddy-hash-password>
    }
    reverse_proxy 127.0.0.1:8087   # sets X-Forwarded-Proto automatically
}
```

nginx:

```nginx
server {
    listen 443 ssl;
    server_name smoke.example.com;
    # ssl_certificate / ssl_certificate_key ...
    location / {                               # dashboard + read API: Basic Auth
        auth_basic "heliograph";
        auth_basic_user_file /etc/nginx/.htpasswd;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;   # required: vantage-bundle mint refuses plaintext
        proxy_pass http://127.0.0.1:8087;
    }
}
```

Publish `-agent-addr`'s port (`:8443` by default) straight through your firewall/load balancer to
smoked — do not route it through the proxy above.
