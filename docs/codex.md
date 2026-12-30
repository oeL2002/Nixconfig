# Codex under Nix

Configured by `modules/programms/codex/codex.nix` on all three Home Manager
hosts. Claude stays installed while Codex is tested. See
`docs/nix-on-droid.md` for phone installation and device-code login.

The pinned versions are:

- Codex 0.147.0 from nixpkgs
- Home Manager at `ec161155d76f7ec25404c0da2fa9f5f133f6ae4c`

## Chosen setup

The default is `gpt-5.6-sol` with medium reasoning. Two CLI profiles add useful
ends of the speed-depth range:

```sh
codex --profile deep  # gpt-5.6-sol, high reasoning
codex --profile fast  # gpt-5.6-luna, low reasoning
```

Codex is forced to use ChatGPT login. `codex login --with-api-key` is therefore
not an accidental path to separately billed API use. Credentials remain mutable
under `~/.codex` or the system keyring and never enter the Nix store or Git.

The security defaults are:

- `workspace-write` filesystem sandbox
- approvals on request, reviewed by the user
- network access off for sandboxed shell commands
- indexed web search on
- plugins on
- local memories off

Indexed search is a hosted Codex tool. It does not give `curl`, package
installers, or other shell commands network access. MCP servers are another
separate path and have their own approval rules.

See the official [configuration reference](https://learn.chatgpt.com/docs/config-file/config-reference),
[authentication guide](https://learn.chatgpt.com/docs/auth), and
[approval and sandbox guide](https://learn.chatgpt.com/docs/agent-approvals-security).

## Declarative config and project trust

Codex splits durable settings from mutable user state:

- Home Manager writes the durable settings to
  `~/.config/codex/managed_config.toml`.
- A one-time root-owned link exposes that file at
  `/etc/codex/managed_config.toml`, where Codex loads managed defaults on Linux.
- Codex owns the writable `~/.codex/config.toml` and saves project trust there.

This means a new repository shows the normal trust prompt once. Accepting the
prompt writes the exact project path to `~/.codex/config.toml`. Home Manager
switches do not erase it. The managed layer takes precedence at each Codex
start, so mutable user state cannot silently replace the declared defaults.

| Path | Owner |
|---|---|
| `/etc/codex/managed_config.toml` | one-time root-owned link |
| `~/.config/codex/managed_config.toml` | Home Manager |
| `~/.codex/config.toml`, including `[projects]` | Codex runtime state |
| `~/.codex/AGENTS.md` | `modules/programms/assistant-preferences.md` |
| `~/.codex/{deep,fast}.config.toml` | `programs.codex.profiles` |
| `~/.codex/skills/devenv-mcp/` | Home Manager |
| `~/.codex/plugins/cache/home-manager/ponytail/` | Home Manager, from the pinned flake input |
| `~/.agents/plugins/marketplace.json` | Home Manager |
| Ponytail enabled marker | Codex runtime state in `~/.codex/config.toml` |
| Ponytail hook trust | Nix, as exact hashes for the pinned hook definitions |
| Ponytail mode state | Ponytail runtime state |
| remote plugins such as Data Analytics | Codex account and runtime state |
| auth, sessions, history, logs | Codex runtime state |

Standalone Home Manager cannot create files under `/etc`. Bootstrap the link
once on each such host after the first activation. Android does not need this:
Nix-on-Droid writes the file itself, in `hosts/Android/nix-on-droid.nix`.

```sh
sudo install -d -m 0755 /etc/codex
sudo ln -sfn "$HOME/.config/codex/managed_config.toml" \
  /etc/codex/managed_config.toml
```

The link points to a stable Home Manager path, so later switches update its
target without another root command. If this repo later manages more host-wide
files on non-NixOS hosts, consider System Manager and move this link into that
system config. Adding it for one link would add more machinery than it removes.

Codex and Claude read the same global communication preferences from
`modules/programms/assistant-preferences.md`. During the side-by-side trial, a
project `CLAUDE.md` is used only when that project has no `AGENTS.md`.

## MCP servers

Playwright and Zotero are global on all three hosts. Provision the agenix
decryption key during host setup, including on Android; see
`docs/secrets.md`. The servers reuse the commands and runtime paths from
the working Claude setup. Zotero reads its API key from
the agenix-decrypted environment file through the shared shell wrapper; neither
the generated config nor the store contains the key.

Zotero 0.9.1 does not publish useful MCP safety annotations. Codex therefore
prompts for every Zotero tool by default. Nix explicitly auto-approves only the
named read-only tools and these additive tools:

- `zotero_add_item`
- `zotero_add_item_relation`
- `zotero_attach_file`
- `zotero_create_annotation`
- `zotero_create_collection`

Mixed tools such as `zotero_set_item_collections` still prompt because one call
can add or remove data. Tools added by a future server release also prompt until
they are reviewed and added to the allow list. The shell sandbox does not
protect Zotero. These MCP rules do.

Do not use `--dangerously-bypass-approvals-and-sandbox` or Full Access with
Zotero enabled. Pinned Codex deliberately skips MCP approval prompts in Full
Access mode.

Project-specific servers come from `modules/devenv/mcp-servers.nix`. It writes
both `.mcp.json` for Claude and `.codex/config.toml` for Codex. Codex loads that
project config only when its path is trusted in the global declarative config.
Pinned DBHub marks `search_objects` as read-only and `execute_sql` as destructive
unless DBHub itself is configured read-only, so Codex's automatic MCP policy
prompts before the latter.

## Plugins and memories

Ponytail 4.9.0 is pinned by `flake.lock`. Home Manager installs it in its local
Codex marketplace. Pinned Codex discovers installed plugins only from the
writable user config, not from `managed_config.toml`. After linking the plugin,
Home Manager checks whether it is enabled. If needed, activation runs
`codex plugin add ponytail@home-manager`. This writes the marker through Codex's
own CLI and uses only the pinned local marketplace. Later switches leave an
enabled install alone. Ponytail's default mode is `full`. Node is also in the
Home Manager profile because its lifecycle hooks need it on the non-interactive
`PATH`.

The plugin files and its three hook trust hashes are declarative. The hashes
match Ponytail 4.9.0's hook definitions. Codex blocks a hook if its definition
no longer matches. The hash covers the hook definition, not the JavaScript file
it runs, so review Ponytail source changes whenever its flake input is updated.
Use `/hooks` to inspect the result. Ponytail skills use `@`, for example
`@ponytail-review`. See the official
[plugin guide](https://learn.chatgpt.com/docs/plugins) and
[hook guide](https://learn.chatgpt.com/docs/hooks).

The Data Analytics plugin remains available as a Codex remote plugin. Nix keeps
the plugin feature on but does not pin remote plugin code or account state. A
Home Manager switch only adds the Ponytail cache path; it does not clear the
remote plugin cache.

Codex CLI and the Codex desktop app support plugins. The Codex VS Code extension
does not load them. It still reads global and project `AGENTS.md` files.

Codex memories remain off. They create mutable summaries under
`~/.codex/memories` and may retain useful but private context.

The Nix package installs the CLI. This change does not install a VS Code
extension. A separately installed Codex extension shares `~/.codex/config.toml`
and login state. On a headless host, use `codex login --device-auth` if the
normal browser login cannot be completed. See the official
[WSL guide](https://learn.chatgpt.com/docs/windows/wsl).

## Activation and validation

Before activation, note the concrete changes:

- `codex` enters the Home Manager profile.
- declared settings move to `~/.config/codex/managed_config.toml`.
- `~/.codex/config.toml` becomes writable Codex state for saved project trust.
- `/etc/codex/managed_config.toml` needs the one-time root link shown above.
- the shared global instructions, profiles, and `devenv-mcp` skill appear under
  `~/.codex`.
- Ponytail 4.9.0 enters Codex's Home Manager plugin cache and Node enters the
  Home Manager profile.
- Home Manager enables Ponytail through the Codex CLI if it is not yet enabled.
- Ponytail's three pinned hook definitions are trusted by exact declared hashes.
- existing remote plugins, including Data Analytics, stay in place.
- Claude files, login, plugins, and MCP configuration remain in place.

Activate one host first:

```sh
home-manager switch --flake .#leo@UbuntuWSL -b hm-bak
sudo install -d -m 0755 /etc/codex
sudo ln -sfn "$HOME/.config/codex/managed_config.toml" /etc/codex/managed_config.toml
codex login
codex
```

Open `/hooks` and confirm that all three Ponytail hooks show as trusted, then
start a new thread. Check `@ponytail-help` and a Data Analytics skill. Then check
`codex mcp list`, open a new repository, accept its trust prompt, restart Codex
there, and make a harmless Zotero read.
Confirm that one protected Zotero tool presents an approval prompt, but cancel
it rather than running the operation.

With pinned Codex 0.147.0, plugin refresh can cancel the first MCP startup pass
and print that Zotero was not initialized. A later pass starts it. Check `/mcp`
or `codex mcp list` rather than treating the first warning as the final state.

After that succeeds, activate and log in separately on the headless host:

```sh
home-manager switch --flake .#leo@solarthesisubuntu -b hm-bak
sudo install -d -m 0755 /etc/codex
sudo ln -sfn "$HOME/.config/codex/managed_config.toml" /etc/codex/managed_config.toml
codex login --device-auth
```

A successful `nix flake check` proves evaluation and builds. It does not prove
ChatGPT login, model access, MCP startup, browser behavior, database access, or
Zotero approval prompts; those require activation and runtime checks on each
host.
