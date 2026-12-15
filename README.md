# agentc

Lightweight macOS native manager and CLI for running coding agents and dev sessions inside isolated Linux VMs, with persistent profiles, per-project settings, and local observability.

Supports [Claude Code](https://docs.anthropic.com/en/docs/claude-code), [OpenAI Codex CLI](https://learn.chatgpt.com/docs/codex/cli), [GitHub Copilot CLI](https://docs.github.com/en/copilot/github-copilot-in-the-cli), Antigravity CLI, and other tools via [pluggable configurations](https://github.com/laosb/agent-isolation-configurations).

## Quick start

**Requirements:** macOS 15+ on Apple Silicon (recommended, uses Apple Containerization) or a Docker Engine API v1.44+ compatible runtime on macOS/Linux.

### macOS App + CLI (recommended)

Install the latest signed macOS `.app` and link the `agentc` CLI in one command:

```sh
curl -fsSL https://raw.githubusercontent.com/jimmyrogue/agentc/main/install-app.sh | bash
```

Or download the `.dmg` from [Releases](https://github.com/jimmyrogue/agentc/releases) and drag `agentc.app` into `/Applications`.

### CLI usage

Open the native macOS UI:

```sh
agentc ui
```

Or launch directly from any project directory:

```sh
agentc run
agentc run -c codex
agentc run -p work
agentc sh
```

Use `agentc --help` or `agentc <subcommand> --help` for all options. See the [usage guide](docs/usage.md) for more examples.

## Features

- **Native macOS workspace manager & menu bar monitor** — manage project workspaces, Linux VM sessions, profiles, images, and project settings from a lightweight SwiftUI app, with a menu bar popover showing live running VMs, 24h token/cost stats, network proxy status, quick workspace launch, and one-click app restart.
- **Isolated Linux VMs** — run each workspace inside an isolated Apple Containerization Linux VM on macOS (or Docker-compatible runtime on macOS/Linux) with controlled directory mounts and exclusions.
- **Persistent profiles** — maintain separate `/home/agent` environments, credentials, and session history across work and personal projects.
- **VM-scoped network routing** — optionally route guest TCP, UDP, and DNS traffic through a dedicated proxy profile without altering host macOS network rules.
- **Allowlisted & on-demand host tool bridges** — opt in to macOS developer toolchains (Xcode, HarmonyOS DevEco, Android ADB, Flutter) or local HTTP/stdio MCP servers, or let agents request host commands on demand via `host-exec <cmd>` with macOS notification alerts, interactive approval (Once / Session / Always / Don't ask again), automatic non-conflicting `PATH` shims without container restarts, and an audit history in Settings.
- **Local session & OpenTelemetry monitor** — inspect active VMs, token usage estimates, outbound connections, errors, and local OTLP JSON telemetry logs (`~/.agentc/telemetry/`) directly in the app.
- **Per-project defaults** — store workspace-specific environment variables, mounts, compute limits, host tool policies, and launch arguments in [`.agentc/settings.json`](docs/project-settings.md).

## Building from source (macOS)

```sh
./build-app.sh --dmg --install
```

This builds the release binary, bundles the Linux bootstrap and optional proxy sidecar into `dist/agentc.app` and `dist/agentc.dmg`, and installs to `/Applications/agentc.app`.
