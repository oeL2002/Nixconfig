# Claude Code under Nix

Configured by `modules/programms/claude/claude.nix`, applied to all three Home
Manager hosts. See `docs/nix-on-droid.md` for phone installation and login.
Layering is Claude's own: it merges user-level `~/.claude/` with project-level
`<project>/.claude/` by itself. Nix only writes files into those two places —
there is no layering mechanism here to maintain.

## There are two claude binaries

This is the fact that drives every decision below.

|  | terminal `claude` | VS Code extension |
|---|---|---|
| binary | `pkgs.claude-code`, unwrapped | its **own** bundled copy at `resources/native-binary/claude` |
| gets wrapper flags / PATH | yes | **no** — see `claudeProcessWrapper` below |
| reads `~/.claude/settings.json` | yes | yes |
| reads `~/.claude/CLAUDE.md`, `skills/` | yes | yes |
| reads `~/.claude.json` | yes | yes |
| reads project `.mcp.json` | yes | yes |

The extension does expose one escape hatch, `claudeProcessWrapper` — an
executable to launch instead of the bundled binary. It is not a drop-in
replacement: the bundled binary's path is passed as the first argument, so
pointing it at the Nix `claude` needs a shim that discards `$1`. Undocumented
contract, not used here.

So in practice anything delivered by *wrapping the binary* reaches the terminal
only. Config must go in a **file** both binaries read.

That is why settings live in `settings.json` rather than behind a
`--settings` flag.

**MCP servers are no longer part of this problem.** Since claude-code
2.1.157, `programs.claude-code.mcpServers` does not wrap the binary: it
compiles into a synthetic plugin holding a `.mcp.json` and symlinks it to
`~/.claude/skills/claude-code-home-manager`, which both binaries read. Older
notes here claimed it worked by wrapping with `--mcp-config`; that was true
of an earlier home-manager. The gate is `useLegacyPluginWrapper` in
`modules/programs/claude-code/default.nix` — check it before believing
either claim. Choose by scope now, not mechanism: global servers in
`claude.nix`, per-project ones in `.mcp.json`.

**The split is avoidable.** Running `claude` in VS Code's integrated terminal
uses the Nix binary and still gets IDE integration — native diffs, Problems-panel
diagnostics, selection context — via the local MCP server the extension runs at
`~/.claude/ide/<port>.lock`. Per Anthropic's own comparison the CLI is the
superset: the panel offers a *subset* of commands and skills, no `!` shortcut,
no tab completion. The panel's edge is GUI affordances (annotatable plan
documents, session browser, rewind buttons, `@browser`).

## What Nix owns

| Path | Source |
|---|---|
| `~/.claude/settings.json` | `programs.claude-code.settings` |
| `~/.claude/CLAUDE.md` | `programs.claude-code.context` |
| `~/.claude/skills/`, `agents/`, `commands/` | dirs in `modules/programms/claude/` |
| `~/.claude/skills/ponytail` | `plugins.ponytail`, pinned by `flake.lock` |
| `~/.claude/skills/claude-code-home-manager/.mcp.json` | `programs.claude-code.mcpServers` |
| the `claude` binary | `pkgs.claude-code`, auto-updater off |

The global Claude context includes the shared communication preferences from
`modules/programms/assistant-preferences.md`. Codex uses the same source.

The generated plugin carries `playwright` and `zotero` on all three hosts,
with the same tool-permission rules. Provision the agenix decryption key
during host setup; see `docs/secrets.md` and `docs/nix-on-droid.md`.

`playwright`: `WebFetch` never executes JavaScript, so a JS-heavy page arrives
as an empty shell; this drives a headless Chromium and returns an
accessibility snapshot instead. Claude Code's own Chrome integration would
cover it but is unsupported under WSL — it needs Chrome native messaging to
launch a local binary, and a Windows Chrome cannot launch a Linux one.

Two things about it are load-bearing. `--output-dir` must stay set: the
default is the working directory, so every repo would collect a stray
`.playwright-mcp/`. And `--headless` is safe on solarthesisubuntu despite
`kernel.apparmor_restrict_unprivileged_userns = 1` blocking the user
namespaces Chromium's sandbox needs, because Playwright launches Chromium
unsandboxed by default — hence its opt-in `--sandbox` flag. Verified there
end to end.

`zotero`: **54yyyu/zotero-mcp**, on PyPI as `zotero-mcp-server`, 37 tools —
read *and* write, so a source found while researching can be added with
`zotero_add_item` (DOI, URL, ISBN, BibTeX, CSL JSON or a local file).

It is chosen over the smaller `kujenga/zotero-mcp` this replaced, which was
read-only and could never add anything. On adoption it is not close either:
4.6k stars against 160, 70 contributors, six releases in the month to 0.9.1.

Not in nixpkgs, so `modules/programms/zotero-mcp/package.nix` carries three
derivations shared by Claude and Codex:

| | why |
|---|---|
| `zotero-mcp-server` | the app itself |
| `pdf-inspector` | not in nixpkgs; pinned 0.2.6 abi3 wheels for x86_64-linux and aarch64-linux avoid a Rust build |
| `pyzotero` | nixpkgs has 1.13.0, upstream needs ≥1.13.3 for the stored-file upload fix (urschrei/pyzotero#341) |

The `pyzotero` override carries a `postPatch` of its own. Upstream builds with
uv-build and caps it, so nixpkgs relaxes the cap; but each release caps a
different version, and `--replace-fail` matches one string. 1.13.0 caps
`<0.9.0`, 1.13.6 caps `<0.12.0`, and nixpkgs' uv-build has since reached
0.12.5 — so the override can neither reuse the nixpkgs patch nor, as it did
while uv-build was below 0.12, drop it. It relaxes 1.13.6's own pin instead.
Unpatched, the wheel build stops at `ERROR Unmet dependencies`.

### The mcp 1 → 2 gap

nixpkgs merged half of a migration. `python3Packages.mcp` went 1.29 → 2.2 on
2026-10-19, while its companion bump of `fastmcp` 3.4.7 → 4.0.10
([nixpkgs#563493](https://github.com/NixOS/nixpkgs/pull/563493)) is still an
open draft. Everything left pinned below mcp 2 was flagged in the gap, by the
literal predicate `meta.broken = lib.versionAtLeast mcp.version "2"` — here
`fastmcp-slim`, reached through `fastmcp`, and `posthog`, reached through
`chromadb`. Both therefore take `python3Packages.mcp_1`, the 1.29 release
nixpkgs kept for exactly this case. Overriding the *argument* recomputes the
flag rather than overriding `meta`, so each package keeps its own test suite as
the signal.

The override is applied **only while the flag is set**, which matters more than
it looks: fastmcp 4 speaks mcp 2, so the day nixpkgs ships it the flag clears,
and an unconditional pin would then quietly hand mcp 1 to a package that needs
2. Reading the flag makes the pin lift itself. `mcp_1` is forced only inside
that branch, so its eventual retirement from nixpkgs is a loud eval error here
exactly while it is still needed, and nothing at all afterwards.

A different MCP server is not the exit. Nearly every Python one is built on
fastmcp, so they all sit in this same gap; the server here is the healthy part,
already declaring `fastmcp>=2.14,<5` upstream. The exit is
[nixpkgs#563759](https://github.com/NixOS/nixpkgs/pull/563759),
`zotero-mcp: init at 0.15.1` — open, mergeable, built on x86_64-linux. When it
lands, this file collapses to `pkgs.zotero-mcp` and all three derivations above
go away, which is the only change that removes this maintenance rather than
moving it. Until then, do not bump the server locally: 0.15.1 wants pyzotero
≥1.14.0, and pyzotero has since moved to `httpx2` and `mcp[cli]>=2.0.0`,
neither of which nixpkgs carries.

Upstream's extras are **taken apart rather than taken whole**. Tool
registration does not consult them, so a missing extra is not a hidden tool —
it is a tool that appears in the list and then fails on every call.

- **`pdf` in full** (pymupdf, ebooklib). Without it `zotero_get_page_layout`
  and `zotero_get_pdf_outline` are dead, area annotations have no coordinate
  space, and EPUBs cannot be read.
- **`semantic` only as far as chromadb + tiktoken.** That is enough for
  `zotero_semantic_search` and the two search-database tools, using ChromaDB's
  built-in all-MiniLM-L6-v2 (`chroma_client.py:684`) — onnxruntime and
  tokenizers already ride along inside chromadb.
- **Omitted: sentence-transformers, openai, google-genai.** They are reached
  only for HuggingFace model names and the CrossEncoder reranker, which is off
  by default (`RerankerConfig.enabled = false`) and whose warmup thread
  swallows the ImportError regardless.

Closure went 0.36 GB → **2.46 GB**, and the split is not where you would guess:
**pymupdf costs more than chromadb.** mupdf links tesseract, which drags in
~1 GB of OCR language data that nothing here uses; chromadb's 1.15 GB is mostly
onnxruntime. `mupdf.override { enableOcr = false; }` would reclaim most of the
tesseract bulk, but it forces a from-source mupdf build on both hosts that
never hits the binary cache — a worse trade than the disk.

Two runtime costs Nix does not manage: chromadb's default embedder downloads
~80 MB of ONNX model into `~/.cache/chroma` on first use, and the index is
per-host mutable state under `~/.config/zotero-mcp/`, needing its own
`update-db` runs as the library grows.

`ZOTERO_MCP_TOOLSETS` gates ~13 tools behind opt-in groups, because the full
surface costs roughly 23k context tokens a session. It is set here to
**`all,-feeds`**, which yields 47 tools. `feeds` is the only negation: this
library has no RSS feeds and no group libraries, so those tools are pure
context cost. `chatgpt-connector` needs no negation — it is transport-scoped
and never registers over stdio.

Unset, the default would be core plus `libraries`, `search-admin` and
`pdf-geometry` — 37 tools, missing `scite` (citation counts and retraction
flags, and its extra is just `requests`), `relations`, `duplicates`, and
`discovery` (`zotero_find_related_papers`, `zotero_library_coverage`, both of
which need the semantic index to exist).

[nixpkgs#501295](https://github.com/NixOS/nixpkgs/pull/501295) would supply all
this, but has sat unreviewed since 2026-03 at 0.6.2. Delete the `let` block if
it lands.

It talks to the **web** API, not Zotero's local one, on all three hosts. The local
API needs no key, but Zotero runs on Windows and binds `127.0.0.1`, which
WSL2's NAT cannot route to — only `networkingMode = mirrored` in a
Windows-side `.wslconfig` would — and solarthesisubuntu is headless with no
Zotero at all. The web API also answers while Zotero is closed.

`zotero_get_attachment_path` is the only tool that refuses in web mode — it
hands back a filesystem path, and there is none. `zotero_read_pdf_pages` and
`zotero_get_item_fulltext` are fine: they download the attachment to a temp
file first.

That means a key, and a key cannot go in `mcpServers.zotero.env`: the
generated `.mcp.json` is world-readable in the store. So the `command` is a
wrapper that sources an agenix secret — `secrets/zotero-mcp.env.age`, holding
both `ZOTERO_LIBRARY_ID` and `ZOTERO_API_KEY`. See **`docs/secrets.md`** for
the editing loop and how to add a host.

The wrapper has no fallback and `set -e`, on purpose. A host that is not yet a
recipient gets a server that exits at startup naming the missing path, rather
than one that starts keyless and reports the same "missing env" error a wrong
key would.

Because this server can destroy data and `defaultMode` is `auto`, ten tools
are listed in `permissions.ask`. The split is **additive vs not**, not
read vs write: `zotero_add_item` and `zotero_attach_file` only ever add, so
they stay unprompted. The listed ones overwrite or trash something that
already exists — including `zotero_manage_note`, which trashes notes despite
the mild name, `zotero_batch_update`, which edits many items per call, and the
relation, collection-membership, and duplicate-merge tools.

Those rules must carry the `mcp__plugin_claude-code-home-manager_zotero__`
prefix. home-manager delivers `mcpServers` as a synthetic plugin, so a plain
`mcp__zotero__*` rule silently matches nothing and you get no prompt at all.

## What stays mutable, and must

- `~/.claude.json` — auth, project trust, MCP local scope. Rewritten constantly.
- `~/.claude/.credentials.json` — 0600, rewritten on token refresh. **Never**
  put this in the store; it is world-readable. See below.
- `$XDG_RUNTIME_DIR/agenix/` (`~/.local/state/agenix/` on Android) — decrypted
  secrets, 0400, rebuilt every activation. Not hand-edited; see `docs/secrets.md`.
- `<project>/.claude/settings.local.json` — per-project permission grants.
  This is where "don't ask again" writes, so that flow is unaffected by any
  of the above.
- `projects/`, `history.jsonl`, `sessions/`, `plugins/` — runtime state.

## settings.json is read-only, on purpose

`/config` and ad-hoc `claude plugin install` will fail with `EACCES`. That is
the accepted trade for the VS Code extension seeing the config at all.

It fails **safely**, which was verified rather than assumed: Claude writes
this file atomically as `<realpath>.tmp.<pid>` beside the resolved target, so
the write lands in the Nix store and is refused. The symlink survives intact,
nothing is corrupted, and home-manager activation is unaffected.

To change the model, effort, theme, statusline, plugins, MCP servers or the
default permission mode: edit `claude.nix` and rebuild.

`permissions.defaultMode = "auto"` has to live in *this* file specifically.
Claude accepts `"auto"` only from policy, user scope or a CLI flag — the same
value in a project or local `settings.json` is ignored as repo-controllable.
This file generates the user-scope one.

## Two non-obvious details

- **Do not re-add a package wrapper without the version in its name.** There
  is no wrapper today. If you add one, home-manager calls `lib.getVersion` on
  `programs.claude-code.package` to choose between personal plugins
  (>= 2.1.157) and the deprecated `--plugin-dir` path — and a name like
  `claude-code-wrapped` parses to an empty version, silently selecting the
  legacy one. Use `claude-code-${pkgs.claude-code.version}`.

- **nodejs is in `home.packages` for plugin hooks, not for Claude itself.**
  ponytail's `SessionStart`/`SubagentStart`/`UserPromptSubmit` hooks run
  `node "$CLAUDE_PLUGIN_ROOT/hooks/*.js"` with no fallback when node is
  missing (only the Windows variant guards). UbuntuWSL has no system node, so
  `SessionStart` failed and ponytail did not load **at all** — not merely lose
  its mode tracking. It lives in the profile rather than on a wrapper's PATH
  because `~/.nix-profile/bin` is what the extension's process can also see.

## Auth: setup token from agenix, /login as fallback

There are two kinds of subscription credential, and only one of them can be
declared.

- **`/login` state (`~/.claude/.credentials.json`, mode 0600)** cannot. Claude
  Code refreshes that login on its own and it eventually expires, so a copy
  encrypted on one machine goes stale behind whichever machine refreshed it
  last.
- **`claude setup-token`** prints a one-year OAuth token, which Claude Code
  reads from `CLAUDE_CODE_OAUTH_TOKEN`. It bills the subscription and needs a
  Pro, Max, Team or Enterprise plan. A static secret is exactly agenix's model,
  so this one is declared.

`claude.nix` decrypts `secrets/claude-oauth-token.age` and exports it from
`~/.zshenv`, so every claude started from zsh uses it, interactive or `-p`,
including `ssh host cmd`. If the secret is missing on a host, nothing is
exported and claude falls back to its `/login` state.

**Keep that `/login` state anyway.** The token can only make model requests: no
Remote Control sessions, and no claude.ai connectors — the MCP servers
configured on claude.ai, as opposed to the local ones in `claude.nix`, which
are unaffected. Those features read the `/login` credential, which the token
outranks but does not replace. Running `/login` while the variable is set
switches the current session only; `~/.zshenv` exports the token again for the
next one.

Claude Code picks one credential, highest first: cloud provider
(`CLAUDE_CODE_USE_BEDROCK` and friends), `ANTHROPIC_AUTH_TOKEN`,
`ANTHROPIC_API_KEY`, `apiKeyHelper`, **`CLAUDE_CODE_OAUTH_TOKEN`**, Anthropic
profiles, `/login`. Everything above the token takes runs off the subscription.
`ANTHROPIC_API_KEY` does that silently under `-p`; interactively it asks once
and remembers the answer. `apiKeyHelper` (e.g.
`cat /run/secrets/anthropic-api-key`) is declarative too and would also work,
but it sits above the token and bills a Console API key rather than the
subscription. `/status` names the credential actually in use.

Not covered: processes that do not start from zsh. The VS Code extension
(unused at the moment) may or may not inherit the variable; check with
`/status`. `claude --bare` ignores the variable by design. A systemd unit
should name the file directly, which is why it is in `KEY=value` form:
`EnvironmentFile=%t/agenix/claude-oauth-token` — `%t` is `$XDG_RUNTIME_DIR` for
a user unit.

Creating or renewing the token (it lasts one year; when every run fails with
401, repeat this):

```sh
claude setup-token                                # any machine with a browser
cd secrets
agenix -e claude-oauth-token.age                  # one line: CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...
cd .. && git add secrets/claude-oauth-token.age   # flakes only see tracked files
home-manager switch --flake .#leo@<host> -b hm-bak
exec zsh                                          # ~/.zshenv is read at shell start
```

`agenix -e` needs `$EDITOR` set, or a pipe; see `docs/secrets.md`. The switch
re-runs the decryption by itself — home-manager's `sd-switch` starts every unit
the new generation wants that is not currently running, and `agenix.service` is
a `Type=oneshot` with `RemainAfterExit=no`, so it is always inactive. Only the
shell needs a manual step. Confirm with `echo ${CLAUDE_CODE_OAUTH_TOKEN:+set}`,
then `/status`.

Revoking means revoking the token on claude.ai and encrypting a new one. The
token is shared by every recipient in `secrets.nix`; if one host should be
revocable on its own, give it its own `.age` file.

## Setting up a new machine

Everything below is one-time per host.

```sh
# 1. Nix (skip on NixOS)
curl -L https://nixos.org/nix/install | sh -s -- --daemon

# 2. get this repo (private, so auth first)
gh auth login && git clone git@github.com:oeL2002/Nixconfig ~/Repos/Nixconfig

# 3. add hosts/<name>/home.nix and a homeConfigurations entry in flake.nix

# 4. first activation, before home-manager exists on PATH
nix run home-manager -- switch --flake ~/Repos/Nixconfig#leo@<name> -b hm-bak
#    thereafter just: home-manager switch --flake ...#leo@<name> -b hm-bak

# 5. login shell, so ~/.nix-profile/bin is on PATH for NON-interactive ssh
#    (Ubuntu's .bashrc returns early when non-interactive, so bash cannot
#    cover this; zsh's .zshenv is read unconditionally, whichever zsh runs)
#    MUST come after step 4, not before -- see below.
sudo apt install zsh               # distro zsh, already in /etc/shells
chsh -s /bin/zsh

# 6. make this host a secrets recipient -- see docs/secrets.md.
#    Its ~/.ssh/id_ed25519.pub goes in secrets/secrets.nix, then `agenix
#    --rekey` from a host that can already decrypt. Until then the Zotero
#    MCP server will not start here, and claude has no token.

# 7. claude   -> /login, for what the token cannot do: Remote Control and
#    claude.ai connectors. Model requests work on the token alone.
```

Step 5 needs root and is the only part that cannot be declarative on a
non-NixOS host. On NixOS it collapses to `users.users.leo.shell = pkgs.zsh;`.

**Do not run step 5 before step 4.** Nothing Ubuntu ships puts `nix` on a
zsh's PATH: the installer's snippet goes to `/etc/profile.d/nix.sh`, which
only bash logins read, and to `/etc/zshrc`, which only the nixpkgs zsh reads
(it is built with `sysconfdir=/etc`). Debian's `/bin/zsh` reads
`/etc/zsh/zshrc`, and `/etc/zsh/zprofile` does not source `/etc/profile`. The
replacement is `home.sessionPath` in `zsh-home.nix`, so it only exists once
home-manager has been activated — chsh first and you have no `nix` to
activate it with. Recover with
`export PATH=/nix/var/nix/profiles/default/bin:$PATH`.

Use the **distro** zsh, not `~/.nix-profile/bin/zsh`. The profile path works —
append it to `/etc/shells` first, since `chsh` refuses anything unlisted — but
it makes `programs.zsh.enable` load-bearing for login: remove zsh from the
config and the next switch deletes the binary `/etc/passwd` names. On a box
you only reach by SSH that costs you console access to fix. solarthesisubuntu
was set up this way and has since been moved to `/bin/zsh`.

## Per-project config

Most of it needs no Nix — git already syncs text across machines:

| File | Managed by | Committed |
|---|---|---|
| `<project>/CLAUDE.md` | hand-written | yes |
| `<project>/.claude/settings.json` | hand-written | yes |
| `<project>/.claude/settings.local.json` | Claude | no |
| `<project>/.mcp.json` | devenv, see the `devenv-mcp` skill | no |

Only `.mcp.json` earns Nix, because a server command must resolve to a store
path. See `modules/devenv/mcp-servers.nix`.

Reach for it only when the server is genuinely project-scoped — one carrying a
project DSN, path or credential. A server you want everywhere belongs in
`claude.nix` instead, which now reaches both binaries; see the MCP note above.
