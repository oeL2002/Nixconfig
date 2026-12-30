# Shared MCP server definitions for devenv projects.
#
# Import from a project's devenv.nix by absolute path:
#
#   imports = [ /home/leo/Repos/Nixconfig/modules/devenv/mcp-servers.nix ];
#
# The absolute-path form is deliberate: it bypasses devenv.lock, so editing
# this file does not require `devenv update` in every project that uses it.
# It assumes Nixconfig is checked out at ~/Repos/Nixconfig, which holds on
# both UbuntuWSL and solarthesisubuntu.
#
# Writes Claude's .mcp.json, Codex's .codex/config.toml, and Antigravity's
# .agents/mcp_config.json at the project root. The files are store symlinks
# and contain the same pinned server commands.
{
  pkgs,
  lib,
  config,
  ...
}: let
  cfg = config.claude;
  dbhub = pkgs.callPackage ./dbhub/package.nix {};
  codexMcpServers = lib.mapAttrs (_: server:
    removeAttrs server [
      "headers"
      "type"
    ]
    // lib.optionalAttrs (server ? headers) {
      http_headers = server.headers;
    })
  cfg.mcpServers;
  antigravityMcpServers = lib.mapAttrs (_: server:
    removeAttrs server [
      "type"
      "url"
      "httpUrl"
    ]
    // lib.optionalAttrs (server ? url) {
      serverUrl = server.url;
    }
    // lib.optionalAttrs (server ? httpUrl) {
      serverUrl = server.httpUrl;
    })
  cfg.mcpServers;
in {
  options.claude = {
    mcpServers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      default = {};
      description = ''
        MCP servers to write into Claude, Codex, and Antigravity project
        configuration. Set entries directly for one-off servers, or use the
        shorthands below.
      '';
      example = lib.literalExpression ''
        {
          myserver = {
            type = "stdio";
            command = "''${pkgs.some-mcp}/bin/some-mcp";
            args = ["--flag"];
          };
        }
      '';
    };

    postgres = {
      enable = lib.mkEnableOption "the dbhub Postgres MCP server";

      name = lib.mkOption {
        type = lib.types.str;
        default = "postgres";
        description = "Server name; becomes the mcp__<name>__* tool prefix.";
      };

      dsn = lib.mkOption {
        type = lib.types.str;
        example = "postgresql://leo@localhost:5432/dbname";
        description = ''
          Connection string. Keep credentials out of this: it lands in a
          world-readable Nix store path. Prefer a local trust/peer connection,
          or a DSN that reads the password from the environment.
        '';
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.postgres.enable {
      claude.mcpServers.${cfg.postgres.name} = {
        type = "stdio";
        # Store path, not `npx -y`: pinned by this repo, and no npm fetch at
        # launch. This is the whole point of the exercise.
        command = lib.getExe dbhub;
        args = ["--transport" "stdio" "--dsn" cfg.postgres.dsn];
      };
    })

    (lib.mkIf (cfg.mcpServers != {}) {
      files = {
        # devenv symlinks this from the store, so it is read-only. Fine: Claude
        # only ever reads .mcp.json. Add it to the project's .gitignore.
        ".mcp.json".json.mcpServers = cfg.mcpServers;

        # Codex does not read .mcp.json as project configuration. It loads this
        # TOML layer after the user accepts the project's normal trust prompt.
        ".codex/config.toml".toml.mcp_servers = codexMcpServers;

        # Antigravity CLI, App, and IDE read workspace MCP servers from
        # .agents/mcp_config.json.
        ".agents/mcp_config.json".json.mcpServers = antigravityMcpServers;
      };
    })
  ];
}
