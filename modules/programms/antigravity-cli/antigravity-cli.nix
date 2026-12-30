{
  config,
  inputs,
  pkgs,
  zoteroMcp,
  ...
}: let
  # Package pinned Ponytail as a native Antigravity plugin. Placing AGENTS.md
  # under rules/ loads the always-on ruleset globally instead of leaving it
  # unloaded at the plugin root. Antigravity does not use Ponytail's Node
  # lifecycle hooks, so nodejs is not required here.
  ponytailMeta = builtins.fromJSON (builtins.readFile "${inputs.ponytail}/gemini-extension.json");
  ponytailManifest = (pkgs.formats.json {}).generate "ponytail-plugin.json" {
    name = "ponytail";
    inherit (ponytailMeta) version description;
  };
  ponytailPlugin = pkgs.runCommandLocal "antigravity-ponytail-${ponytailMeta.version}" {} ''
    mkdir -p "$out/rules"
    ln -s ${ponytailManifest} "$out/plugin.json"
    ln -s ${inputs.ponytail}/skills "$out/skills"
    ln -s ${inputs.ponytail}/AGENTS.md "$out/rules/AGENTS.md"
  '';
in {
  programs.antigravity-cli = {
    enable = true;

    # Keep ~/.gemini/antigravity-cli/settings.json and
    # ~/.gemini/config/mcp_config.json as read-only Nix store symlinks (matching
    # claude.nix). Changes to settings, trustedWorkspaces, model, or global MCP
    # servers belong here rather than /config or /mcp.
    mutableSettings = false;

    context.AGENTS = ../assistant-preferences.md;
    skills.devenv-mcp = ../claude/skills/devenv-mcp;

    settings = {
      agentMode = "auto";
      toolPermission = "proceed-in-sandbox";
      enableTerminalSandbox = true;
      allowNonWorkspaceAccess = false;
      colorScheme = "dark";
      # Omit model (display labels shift across releases; /model changes do not
      # persist unless declared here) and modelProvider (default personal Google
      # OAuth instead of separately billed GEMINI_API_KEY).
    };

    # Precedence is Deny > Ask > Allow; unconfigured MCP tools default to Ask.
    # Leave deny at its empty default so nothing is added unless declared here.
    permissions = {
      allow =
        [
          "read_file(/run/current-system/sw/bin)"
          "read_file(/etc/nix)"
          "mcp(playwright/*)"
        ]
        ++ map (t: "mcp(zotero/${t})") zoteroMcp.autoApproveTools;
      ask = map (t: "mcp(zotero/${t})") zoteroMcp.riskyTools;
    };

    # Reuse the shared playwright-mcp and agenix-wrapped Zotero MCP server from
    # claude.nix and codex.nix.
    mcpServers = {
      playwright = {
        command = "${pkgs.playwright-mcp}/bin/playwright-mcp";
        args = [
          "--headless"
          "--isolated"
          "--output-dir"
          "${config.xdg.cacheHome}/playwright-mcp"
        ];
      };

      zotero = {
        inherit (zoteroMcp) command;
        env.ZOTERO_MCP_TOOLSETS = "all,-feeds";
      };
    };
  };

  home = {
    file = {
      ".gemini/config/plugins/ponytail".source = ponytailPlugin;

      # agy atomically replaces settings.json on in-app edits (like model picks),
      # turning the symlink into a regular file; restore the Nix symlink cleanly.
      ".gemini/antigravity-cli/settings.json".force = true;
    };

    # agy lives in the read-only Nix store; disable its background self-updater
    # so it does not leave stale update.lock warnings.
    sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
  };
}
