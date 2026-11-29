# MCP server

`smoked mcp` runs a stdio [Model Context Protocol](https://modelcontextprotocol.io/) server that
wraps Heliograph's own HTTP API, so an MCP-aware assistant (Claude Code, Claude Desktop, etc.) can
diagnose your network and — with an admin password — stage and apply config changes, without ever
touching the database or the raw API directly. It's a thin client: every tool call maps onto the
same `/api/*` endpoints the dashboard uses; there's no separate auth model or separate state.

## Env / flags

| Flag | Env var | Required | Meaning |
|------|---------|----------|---------|
| `-url` | `HELIOGRAPH_URL` | yes | Hub base URL, e.g. `https://heliograph.example` |
| `-basic-user` | `HELIOGRAPH_BASIC_USER` | no | Reverse-proxy Basic Auth username, if the hub sits behind one |
| `-basic-pass` | `HELIOGRAPH_BASIC_PASS` | no | Reverse-proxy Basic Auth password |
| `-admin-pass` | `HELIOGRAPH_ADMIN_PASS` | no | Admin password — required only for `config_apply` (the tool that actually writes to the hub) and for unredacted admin reads. `config_stage_*`, `config_review`, and `config_discard` work locally without it. Omit it to run read-only. |

Point `-url` at the hub's **root** (e.g. `https://heliograph.example`), not a sub-path mount — the
client's admin-route detection matches `/api/admin` at the start of the request path, and a base
URL with a sub-path prefix (`https://heliograph.example/some/path`) shifts every `/api/admin/...`
request past that prefix, breaking it.

Use an **`https://`** URL whenever Basic Auth or an admin password is configured: the client
refuses a plaintext `http://` base URL when credentials are set, so they are never transmitted in
cleartext (loopback hosts are exempt for local development). It also refuses to follow a redirect
that leaves the hub's origin (scheme, host and port), including an `https://` → `http://`
downgrade: the hub API never redirects, and following one would replay the Basic Auth header, the
admin session cookie or the admin password to the redirect target.

## Tools

13 tools, grouped by what they touch:

**Diagnosis (read-only)**

| Tool | What it does |
|------|--------------|
| `heliograph_status` | Current per-target snapshot: probe, median latency, loss %, recent loss %, NTP offset/stratum, and which vantages measure it. |
| `heliograph_sla` | Per-target availability over a window (worst-first): availability %, rounds up/measured, coverage, average loss. |
| `heliograph_series` | Per-round latency/loss history for one target; compact by default (`t`/median/loss/pings), `detail=true` adds per-ping `rtts_ms`. |
| `heliograph_triage` | Classifies every target healthy/degraded/down/no-data from each vantage that measures it (the hub's built-in `local` vantage and any remote ones, taken from each target's vantage set), splits GLOBAL problems (bad from every measuring vantage that returned a reading → a target issue) from VANTAGE-SPECIFIC ones (bad from some vantages but healthy or no-data from others → a path/ISP issue), and, when the hub has a vantage registry, flags stale collectors. Works on a single-host hub too. `vantage=local` (or a remote name) narrows it to one vantage. Start here for an open-ended "what's wrong?" question. |
| `heliograph_vantages` | Lists the hub's registered remote vantages: name, created, last-seen, target count, and whether the hub's federation agent listener is up. The built-in `local` vantage is not a registry entry. A hub without federation (no database or no admin password) has no registry; the tool says so and returns `registry_available: false`. |

**Config read**

| Tool | What it does |
|------|--------------|
| `heliograph_config_get` | Reads the monitoring config — `source=db` (the editable DB fragment, with a version for optimistic-concurrency writes) or `source=effective` (the read-only file+DB merged config the collector actually runs); `format` yaml (default) or json. |

**Config write (stage → review → apply)**

| Tool | What it does |
|------|--------------|
| `config_stage_add_target` | Stage adding a target (group path, host, probe, params, step, pings, NTP `measure`, vantages). Mints a stable id. |
| `config_stage_edit_target` | Stage an edit to an existing target, including moving/renaming it (identity-preserving). A move into the target's own subtree is rejected. |
| `config_stage_remove_target` | Stage removing a target by id or path; empty groups are pruned. |
| `config_stage_replace` | Stage a wholesale YAML/JSON replacement of the DB config fragment — the escape hatch for shapes the typed tools above don't cover (alert routing, probe defaults, …). |
| `config_review` | Show the currently staged diff, the full working config, and whether the live config has drifted since staging. The diff lists targets added/removed/changed (a target also counts as changed when a group above it changes a setting it inherits, such as `step`), groups added/removed or with changed settings, and any advisory validation warnings. The `config_stage_*` results carry the same summary. |
| `config_apply` | **Commit the staged changes to the live hub** (`PUT /api/admin/config`). |
| `config_discard` | Discard all staged changes and reset the staging buffer. |

`config_stage_replace` mints a fresh id for any host node without one, so a hand-authored replacement
doc that omits an existing target's `id` orphans that target's history on apply. To preserve
identity, base the replacement on `heliograph_config_get source=db format=json` — its output
includes each target's `id`.

## Safety model: staging is local, only `config_apply` writes

Every `config_stage_*` tool, `config_review`, and `config_discard` operates on an **in-process,
per-server-instance staging buffer** — nothing reaches the hub. `config_stage_*` validates the
staged document locally using the daemon's own config parser and validator (`internal/config`),
composed onto the hub's own file config the way the hub composes it, so most structural and
probe-param mistakes surface immediately, before anything is sent anywhere. The file config is
derived when staging starts from the hub's effective config (`GET /api/admin/config?source=effective`)
minus the DB fragment's branches, so a DB target that inherits its probe or other settings from the
file config validates the same way it does on the hub.

When that composition can't be reproduced locally (the effective config can't be read or parsed,
or the live config fails local validation, e.g. on a hub that knows probe kinds or config settings
this binary doesn't), validation becomes advisory. Structural errors in the fragment still block
the stage; other problems come back as `warnings` in the stage result and in `config_review`, and
the hub decides at apply time.

`config_apply` is the **only** tool that writes to the live hub: it `PUT`s the staged document to
`/api/admin/config` with the config version it was staged against (optimistic concurrency). The
hub's own validation is authoritative — the local pass can still disagree with it (for example
when the hub's file config changed after staging began), and the server's error is surfaced
verbatim if it rejects the apply. A version conflict (someone else changed the config since you
staged) comes back as an error; `config_review`'s `drifted: true` flags that before you even try.

`GET /api/admin/config[.yaml]` is an open, unauthenticated read (only the `PUT` is admin-gated), so
`config_stage_*`, `config_review`, and `config_discard` all work locally without `-admin-pass` /
`HELIOGRAPH_ADMIN_PASS` — you can build up and inspect a full staged change with no admin password
configured. `-admin-pass` / `HELIOGRAPH_ADMIN_PASS` is required for exactly one thing: `config_apply`,
which returns an error without it.

## `claude mcp add`

```sh
claude mcp add heliograph -- \
  smoked mcp -url https://heliograph.example \
  -basic-user "$HELIO_USER" -basic-pass "$HELIO_PASS" \
  -admin-pass "$HELIO_ADMIN"
```

Equivalent JSON client config (e.g. `.mcp.json`, or Claude Desktop's `claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "heliograph": {
      "command": "smoked",
      "args": ["mcp", "-url", "https://heliograph.example"],
      "env": {
        "HELIOGRAPH_BASIC_USER": "your-proxy-user",
        "HELIOGRAPH_BASIC_PASS": "your-proxy-pass",
        "HELIOGRAPH_ADMIN_PASS": "your-admin-password"
      }
    }
  }
}
```

Drop the Basic Auth / admin-pass entries for a hub with no reverse-proxy auth or no admin GUI
enabled. Omitting `-admin-pass`/`HELIOGRAPH_ADMIN_PASS` leaves diagnosis, config-read, and
`config_stage_*`/`config_review`/`config_discard` all working (they only ever read the open
`GET /api/admin/config` endpoint); only `config_apply` — the tool that writes to the live hub —
errors without it.

A minimal, copy-pasteable version of this config lives in [`examples/mcp/`](../examples/mcp/).

## Manual smoke

No automated test in this repo drives `smoked mcp` against a live network — `internal/mcp`'s test
suite runs against an in-process `httptest` server, not a real hub. To confirm the real thing works
end to end, run it against a real hub and call a couple of tools by hand — for example with the
[MCP Inspector](https://modelcontextprotocol.io/legacy/tools/inspector):

```sh
npx @modelcontextprotocol/inspector smoked mcp -url https://heliograph.example -admin-pass "$HELIO_ADMIN"
```

Call `heliograph_status` and `heliograph_triage` from the Inspector's tool panel and confirm the
response matches your hub's actual targets and their current health (cross-check against the
dashboard). If you've already `claude mcp add`'d it, the same check works by asking the assistant
to run those two tools.
