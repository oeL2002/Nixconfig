---
name: devenv-mcp
description: Add an MCP server to a devenv project through the shared Nixconfig module, pinning it to a Nix store path instead of npx. Use when a project needs a Postgres or other MCP server, when asked to pin an npx-based MCP server, or when the same project server should work in Claude, Codex, and Antigravity CLI.
---

# Adding an MCP server to a devenv project

The shared module lives at `~/Repos/Nixconfig/modules/devenv/mcp-servers.nix`.
It writes three project files that point at the same store paths:

- `.mcp.json` for Claude
- `.codex/config.toml` for Codex
- `.agents/mcp_config.json` for Antigravity CLI

## Why project files and not Home Manager

Use project configuration for a server that belongs to **one project**. This
includes a server carrying a project DSN, path, or credential reference.

For a server needed in every project, use the assistant's Home Manager module.
Global examples are in `modules/programms/claude/claude.nix`,
`modules/programms/codex/codex.nix`, and
`modules/programms/antigravity-cli/antigravity-cli.nix`.

## Steps

1. Import the module in **`devenv.nix`**, not `devenv.yaml`:

   ```nix
   imports = [ /home/leo/Repos/Nixconfig/modules/devenv/mcp-servers.nix ];
   ```

   **Gotcha:** `devenv.yaml`'s `imports:` resolves even absolute paths
   relative to the project root in devenv 2.1.2, producing a nonsense path
   like `/home/leo/Proj/home/leo/Repos/...`. Only `devenv.nix` handles
   absolute paths correctly.

2. Enable a server. Postgres has a shorthand:

   ```nix
   claude.postgres = {
     enable = true;
     dsn = "postgresql://user@localhost:5432/dbname";
   };
   ```

   Anything else goes in freeform:

   ```nix
   claude.mcpServers.myserver = {
     type = "stdio";
     command = "${pkgs.some-mcp}/bin/some-mcp";
     args = [ "--flag" ];
   };
   ```

3. Gitignore all three generated files. They are store symlinks, so committing
   them is meaningless:

   ```
   .mcp.json
   .codex/config.toml
   .agents/mcp_config.json
   ```

4. Re-enter the shell (`direnv reload`, or `devenv shell -- true`) to
   generate it.

5. Run each assistant once in the project. Claude asks you to approve its MCP
   server. Codex and Antigravity CLI first ask whether to trust the project.
   These are separate trust decisions.

## Verify

```sh
claude mcp list          # expect: <name>: /nix/store/... - ✔ Connected
codex mcp list           # expect the same store-backed server
agy mcp list             # expect the same store-backed server
readlink .mcp.json       # expect: a /nix/store path
readlink .codex/config.toml
readlink .agents/mcp_config.json
```

## Adding a new server type to the shared module

Package it under `modules/devenv/<name>/package.nix` and add a shorthand
option. Two things learned packaging dbhub:

- Prefer the **npm tarball** over the git tag when the tarball ships a
  prebuilt `dist/` — it skips the upstream build entirely.
- npm tarballs carry no lockfile. Generate one with
  `npm install --package-lock-only` against the tarball's `package.json`,
  vendor it next to `package.nix`, and `cp` it in via `postPatch`.
- Trim `package.json` first (in `postPatch`, and the same way before
  generating the lock): drop `devDependencies` when `dist/` is prebuilt, and
  optional drivers the module does not use. Otherwise the lock carries
  packages that never ship, and Dependabot flags every one of them.

## Never

Put credentials in a `dsn`. It lands in a world-readable Nix store path.
Use local trust/peer auth, or read the password from the environment.
