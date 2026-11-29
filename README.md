# Heliograph

[![CI](https://github.com/seitzbg/heliograph/actions/workflows/ci.yml/badge.svg)](https://github.com/seitzbg/heliograph/actions/workflows/ci.yml)
&nbsp;[![Release](https://img.shields.io/github/v/release/seitzbg/heliograph?label=release)](https://github.com/seitzbg/heliograph/releases)
&nbsp;[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Heliograph watches the latency and packet loss of the hosts and services you care about, and
draws the results as smoke graphs. It is a modern take on
[SmokePing](https://oss.oetiker.ch/smokeping/): one small Go binary and a database, with a live
dashboard you can also configure from.

![Heliograph graphs: one panel per target](docs/img/dashboard-graphs-dark.png)

## What you get

- **Smoke graphs.** Every round sends several pings. The line is the median, its color shows
  packet loss, and the shaded "smoke" around it shows how much the pings varied, so jitter and
  brief stalls are visible instead of being averaged away.
- **An overview of what is unhealthy.** The worst targets by loss, latency and jitter, plus
  availability for each target.
- **More than ping.** Checks for ICMP, TCP ports, DNS, HTTP, SSH and NTP are built in. See
  [Probes](#probes).
- **Alerts.** Get a message in Slack, Discord, email or any webhook when a target starts dropping
  packets or slows down, and again when it recovers. See the [alerting guide](docs/alerting.md).
- **Measure from more than one place.** Run a small agent on other networks and compare them on
  the same graph, to tell a problem with the target from a problem with one ISP. See the
  [federation guide](docs/federation.md).
- **Configure it in the browser or in files.** Add and reorder targets on the Config tab, keep
  them in YAML, or mix both.
- **Bring your SmokePing setup.** Import an existing SmokePing config and its RRD history. See
  [Migrating from SmokePing](docs/smokeping-migration.md).
- **A JSON API and an MCP server.** Everything the dashboard shows is available as JSON, and
  `smoked mcp` lets an AI assistant check on your network. See [MCP server](docs/mcp.md).

## Quick start

Try it with a built-in set of demo targets. Nothing is saved when the container stops:

```sh
docker run --rm -p 127.0.0.1:8087:8087 ghcr.io/seitzbg/heliograph:latest
```

Open <http://localhost:8087/>. Graphs fill in over the first few minutes.

To keep history, run it with a database. This starts Heliograph and TimescaleDB:

```sh
mkdir heliograph && cd heliograph
curl -fsSLO https://raw.githubusercontent.com/seitzbg/heliograph/main/examples/standalone/docker-compose.yml
docker compose up -d
```

The dashboard has no login of its own, so both commands publish it on `127.0.0.1` only. To reach
it from other machines, put it behind a reverse proxy with TLS and a password. See
[Reverse proxy and TLS](docs/reverse-proxy.md).

Not using Docker? Heliograph also runs as a native binary. See
[FreeBSD and other Unix hosts](docs/freebsd.md).

## Add your own targets

Targets live in a YAML file. Groups can be nested, and settings such as the probe are inherited
by everything below them:

```yaml
targets:
  probe: Ping
  children:
    Home:
      children:
        router:
          host: 192.168.1.1
    Internet:
      children:
        Cloudflare DNS:
          host: 1.1.1.1
        example.com:
          probe: HTTP
          host: example.com
```

Save it as `config.yaml` next to `docker-compose.yml`, then uncomment the `volumes:` and
`SMOKED_CONFIG` lines in the compose file and run `docker compose up -d` again.
[`config.example.yaml`](config.example.yaml) shows every option, including alerts, and
[`examples/`](examples/) has complete setups to copy.

To add and edit targets from the dashboard as well, also set `SMOKED_ADMIN_PASSWORD`, for
example in a `.env` file next to `docker-compose.yml`, and use the **Config** tab. The tab needs
the database and the config file mounted above. Targets you add there are stored in the database
and shown alongside the ones in the file.

## Screenshots

**Overview**: the worst targets right now, and availability for each one.

![Overview tab](docs/img/dashboard-overview-dark.png)

**One target from several networks**: here `github.com` measured from the hub and two other
internet connections.

![One target measured from three vantages](docs/img/federation-overlay-dark.png)

**Config**: drag targets to reorder or regroup them. A target keeps its history when you move or
rename it.

![Config tab](docs/img/config-tree-dark.png)

**Vantages**: add a measuring location and download a ready-to-run bundle for it.

![Vantages tab](docs/img/vantages-dark.png)

**Reading a smoke graph**: four links, from steady to lossy.

![Smoke graphs for congested, steady, jittery and flaky links](docs/img/smoke-graph-dark.png)

## Probes

Set `probe:` on a target or on a group. Settings for one kind of probe go under `probes:` in the
config, and a target can override them in its own `params:`.

| Probe | Measures | Good to know |
|-------|----------|--------------|
| `Ping` | ICMP ping round trip | Built in. No extra packages or root needed on Linux. |
| `FPing` | ICMP ping round trip | Uses the `fping` program, like SmokePing does. Prefer `Ping` unless you need it. |
| `TCPConnect` | Time to open a TCP connection | Set `port`. Works against anything that listens on a port. |
| `DNS` | Time for a DNS server to answer a query | Set the name to `lookup` and optionally the `recordtype`. |
| `HTTP` | Time until a web server starts responding | Stops at the first byte, so page size doesn't matter. |
| `SSH` | Time until an SSH server sends its banner | Never logs in. |
| `IRTT` | UDP round trip and jitter | Needs the `irtt` program and an `irtt` server on the far end. |
| `NTP` | Time for an NTP server to answer, or how far its clock is off | Set `measure: offset` to graph the clock offset. |

## Documentation

| | |
|---|---|
| [Alerting](docs/alerting.md) | Define alerts and set up Slack, Discord, email and webhook delivery |
| [Federation](docs/federation.md) | Measure the same targets from other networks |
| [Reverse proxy and TLS](docs/reverse-proxy.md) | Expose the dashboard safely beyond localhost |
| [Migrating from SmokePing](docs/smokeping-migration.md) | Import a SmokePing config and its history |
| [FreeBSD and other Unix hosts](docs/freebsd.md) | Run the native binaries without Docker |
| [MCP server](docs/mcp.md) | Let an AI assistant read status and propose config changes |
| [Examples](examples/) | Complete Docker Compose setups to copy |
| [Development](docs/development.md) | Code layout, design decisions, building and testing |

Release notes are in the [changelog](CHANGELOG.md), and planned work is in the
[roadmap](ROADMAP.md).

## Acknowledgements

Heliograph is inspired by [SmokePing](https://oss.oetiker.ch/smokeping/) by Tobi Oetiker, which
introduced the smoke graph and the inherited target tree. It is a new implementation and not a
fork. Credit for the original idea and its visualization is his.

Heliograph was built with [Claude Code](https://www.anthropic.com/claude-code) and reviewed with
[OpenAI Codex](https://openai.com/codex/) and [CodeRabbit](https://www.coderabbit.ai/).

The name: a heliograph signals over long distances with flashes of sunlight. The daemon is
called `smoked`.

## License

[MIT](LICENSE) © 2026 Bryan Seitz
