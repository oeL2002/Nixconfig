# Antigravity CLI under Nix

Configured by `modules/programms/antigravity-cli/antigravity-cli.nix` on all
three Home Manager hosts (`UbuntuWSL`, `solarthesisubuntu`, and `Android`). Claude Code and Codex stay installed alongside it.

## Package version

`programs.antigravity-cli` uses `pkgs.antigravity-cli` directly from the
flake's `nixpkgs` input with no local version override. Updating `flake.lock`
brings in newer releases (in particular, `1.4.3+` adds automatic fallback on
Linux hosts that block unprivileged user namespaces, such as `solarthesisubuntu`
with `kernel.apparmor_restrict_unprivileged_userns = 1`, `1.4.4+` fixes
`AGENTS.md` rule precedence, and `1.5.19+` improves the fallback warning).

`AGY_CLI_DISABLE_AUTO_UPDATE=true` is exported in session variables so the
Nix-managed binary in the read-only store does not spawn its background
self-updater or leave stale `update.lock` warnings.

If you previously installed `agy` outside Nix with the upstream installer
(`~/.local/bin/agy`), remove that binary so `~/.nix-profile/bin/agy` wins on
`PATH`.

## Execution mode and permissions

The module sets these baseline options in `programs.antigravity-cli`:

- `agentMode = "auto"` (auto-approves workspace edits, runs commands in the OS
  sandbox by default, and evaluates commands that leave the sandbox)
- `toolPermission = "proceed-in-sandbox"`
- `enableTerminalSandbox = true`
- `allowNonWorkspaceAccess = false`
- `colorScheme = "dark"`

`model` is intentionally left unset because Antigravity CLI stores display
labels that change across releases; `/model` changes will not persist across
restarts unless declared in `antigravity-cli.nix`.

Fine-grained `permissions` follow Antigravity's `Deny > Ask > Allow` precedence,
with unconfigured MCP tools defaulting to **Ask**:

- `allow`: `read_file(/run/current-system/sw/bin)`, `read_file(/etc/nix)`,
  `mcp(playwright/*)`, and every tool in `zoteroMcp.autoApproveTools` as
  `mcp(zotero/<tool>)`.
- `ask`: every tool in `zoteroMcp.riskyTools` as `mcp(zotero/<tool>)`.
- `deny`: empty (`[]`) by default.

On hosts without unprivileged user namespaces (`solarthesisubuntu`),
Antigravity CLI disables the sandbox automatically and falls back from `auto`
to `default` (`request-review`).

## Strictly declarative config and ownership

`programs.antigravity-cli.mutableSettings = false` (matching `claude.nix`) makes
`~/.gemini/antigravity-cli/settings.json` and `~/.gemini/config/mcp_config.json`
read-only Nix store symlinks:

- Removing a key or MCP server from `antigravity-cli.nix` removes it on the next
  `home-manager switch`.
- In-app writes (`/config`, `/model`, `trustedWorkspaces`, `agy mcp
  add/remove/enable/disable`) will either fail or replace the symlink with a
  regular file and collide on the next `home-manager switch` (`-b hm-bak`).
- To pin a model or pre-trust workspaces, declare `model` or
  `trustedWorkspaces` in `antigravity-cli.nix` and rebuild.

| Path | Owner |
|---|---|
| `~/.gemini/antigravity-cli/settings.json` | Home Manager (`programs.antigravity-cli.settings`, symlink) |
| `~/.gemini/config/mcp_config.json` | Home Manager (`programs.antigravity-cli.mcpServers`, symlink) |
| `~/.gemini/AGENTS.md` | Home Manager (`modules/programms/assistant-preferences.md`) |
| `~/.gemini/antigravity-cli/skills/devenv-mcp/` | Home Manager (`modules/programms/claude/skills/devenv-mcp`) |
| `~/.gemini/config/plugins/ponytail/` | Home Manager (from pinned `inputs.ponytail`) |
| `~/.gemini/config/config.json` | Antigravity runtime state (plugin enable/disable) |
| Keyring / session state | Per-host mutable auth (never in Nix store or Git) |

## Authentication

Like Codex (ChatGPT OAuth), Antigravity CLI has **no static subscription token**
comparable to Claude Code's `claude setup-token` (`CLAUDE_CODE_OAUTH_TOKEN`).
Personal Google Account OAuth tokens rotate in the OS keyring and stay per-host
mutable state outside Git and the Nix store.

`modelProvider` is intentionally omitted (default Google Account OAuth). Do not
set `modelProvider = "gemini"` unless you want separately billed Google AI Studio
API usage via `GEMINI_API_KEY`.

Sign in **once per host**. OAuth tokens persist and refresh across restarts in
per-host mutable state outside Git and the Nix store:

- **WSL (`UbuntuWSL`)**: run `agy` and complete the browser OAuth flow on
  Windows (or reuse the unified Antigravity App/IDE sign-in when shared).
- **Headless / SSH (`solarthesisubuntu`, `Android`)**: `agy` detects
  remote sessions and prints an authorization URL; sign in on a browser and
  paste the code back into the terminal.
- **Linux keyring caveat**: official docs note `agy` uses the Linux Secret
  Service keyring over D-Bus (`org.freedesktop.secrets`, e.g. `gnome-keyring`).
  Only if a headless or WSL host without `org.freedesktop.secrets` on its user
  D-Bus fails to remember your login across restarts (or throws a keyring
  error) do you need to run a Secret Service daemon such as `gnome-keyring`.
- **Optional headless alternatives**: `AGY_ADC_AUTH=true` with `gcloud auth
  application-default login` (Google Cloud / Vertex AI), or `"modelProvider":
  "gemini"` with `GEMINI_API_KEY` (Google AI Studio API billing).

## MCP servers and Ponytail

Global MCP servers reuse the exact definitions from `claude.nix` and `codex.nix`:

- `playwright`: `${pkgs.playwright-mcp}/bin/playwright-mcp --headless --isolated --output-dir ${config.xdg.cacheHome}/playwright-mcp`
- `zotero`: `${zoteroMcp.command}` (agenix-wrapped `zotero-mcp serve`, using `secrets/zotero-mcp.env.age`) with `ZOTERO_MCP_TOOLSETS="all,-feeds"`.

Project-specific servers come from `modules/devenv/mcp-servers.nix`, which writes
`.agents/mcp_config.json` alongside `.mcp.json` and `.codex/config.toml`.

`inputs.ponytail` is packaged as a native Antigravity plugin at
`~/.gemini/config/plugins/ponytail` with:

- `plugin.json` generated from Ponytail's `gemini-extension.json` metadata
- `skills/` linked directly from `inputs.ponytail` (all 6 skills, usable via
  `/ponytail`, `/ponytail-review`, etc.)
- `rules/AGENTS.md` linked from `inputs.ponytail/AGENTS.md` (required under
  `rules/` so Antigravity loads the always-on ruleset globally)

Antigravity does not use Ponytail's Node lifecycle hooks, so Node.js is not added
for `agy`, and Ponytail mode levels (`/ponytail lite|full|ultra|off`) do not
persist across sessions here. Toggle the plugin with `agy plugin disable
ponytail` or `agy plugin enable ponytail`.

## Activation and validation

If you tested the upstream script earlier, remove its standalone binary first:

```sh
rm -f ~/.local/bin/agy
```

Activate and check the CLI:

```sh
home-manager switch --flake .#leo@UbuntuWSL -b hm-bak
command -v agy
agy --version
agy plugin list --json
agy plugin validate ~/.gemini/config/plugins/ponytail
agy mcp list
```

Then start `agy`, sign in, and confirm after startup that `agy` leaves the Nix
store symlinks intact:

```sh
readlink ~/.gemini/antigravity-cli/settings.json ~/.gemini/config/mcp_config.json
```

Run a harmless Zotero read, and verify that a risky Zotero tool (such as
`zotero_delete_item` or `zotero_update_item`) asks for confirmation before
executing (cancel the prompt rather than running it).

Repeat activation and sign-in on `solarthesisubuntu` and `Android` as
needed. Remember that `nix flake check` proves evaluation, packaging, and
`versionCheckHook`; OAuth sign-in, keyring persistence, and live MCP startup are
verified on each host after activation.
