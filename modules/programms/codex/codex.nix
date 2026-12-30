{
  config,
  inputs,
  lib,
  pkgs,
  zoteroMcp,
  ...
}: let
  managedSettings = {
    model = "gpt-5.6-sol";
    model_reasoning_effort = "medium";

    approval_policy = "on-request";
    approvals_reviewer = "user";
    sandbox_mode = "workspace-write";
    sandbox_workspace_write.network_access = false;

    web_search = "indexed";
    forced_login_method = "chatgpt";
    cli_auth_credentials_store = "auto";
    check_for_update_on_startup = false;

    # Reuse existing project guidance during the side-by-side trial. AGENTS.md
    # still wins whenever a project supplies one.
    project_doc_fallback_filenames = ["CLAUDE.md"];

    features = {
      memories = false;
      plugins = true;
    };

    # Trust only Ponytail 4.9.0's current hook definitions. Codex blocks a hook
    # again if its definition no longer matches the declared hash.
    hooks.state = {
      "ponytail@home-manager:hooks/claude-codex-hooks.json:session_start:0:0".trusted_hash = "sha256:5f81d38f47448a1581c08ec877e044d9e04dd6f814dce3f2671f7a8edadd719b";
      "ponytail@home-manager:hooks/claude-codex-hooks.json:user_prompt_submit:0:0".trusted_hash = "sha256:6a6f42bc3b58d6262db38bfd74d7f340fcca2b09cdb134aad365063f0bfefca4";
      "ponytail@home-manager:hooks/claude-codex-hooks.json:subagent_start:0:0".trusted_hash = "sha256:1423b56c1322f96c8f74c51c1e7ae9a047b904c1fa43ee9165d462fd7a6e70ef";
    };

    mcp_servers = {
      playwright = {
        command = "${pkgs.playwright-mcp}/bin/playwright-mcp";
        args = [
          "--headless"
          "--isolated"
          "--output-dir"
          "${config.xdg.cacheHome}/playwright-mcp"
        ];
        default_tools_approval_mode = "auto";
      };

      zotero = {
        inherit (zoteroMcp) command;
        env.ZOTERO_MCP_TOOLSETS = "all,-feeds";

        # Prompt unless a pinned tool is explicitly known to be read-only or
        # additive. New server tools therefore start in the safe state.
        default_tools_approval_mode = "prompt";
        tools = lib.genAttrs zoteroMcp.autoApproveTools (_: {approval_mode = "approve";});
      };
    };
  };
in {
  programs.codex = {
    enable = true;
    context = ../assistant-preferences.md;
    plugins = [inputs.ponytail];
    skills.devenv-mcp = ../claude/skills/devenv-mcp;

    profiles = {
      deep = {
        model = "gpt-5.6-sol";
        model_reasoning_effort = "high";
      };
      fast = {
        model = "gpt-5.6-luna";
        model_reasoning_effort = "low";
      };
    };
  };

  home = {
    # Pinned Codex reads plugin enablement only from writable user config. Use
    # its own CLI to add the marker after Home Manager links the local plugin.
    # Scope the check to the local marketplace: a bare plugin list also refreshes
    # the remote catalog, which costs a network round trip and a ~400 MB parse.
    activation.enableCodexPonytail = lib.hm.dag.entryAfter ["linkGeneration"] ''
      if ! ${pkgs.codex}/bin/codex plugin list --json -m home-manager \
        | ${pkgs.jq}/bin/jq -e \
          'any(.installed[]?; .pluginId == "ponytail@home-manager" and .enabled == true)' \
          >/dev/null; then
        run ${pkgs.codex}/bin/codex plugin add --json ponytail@home-manager
      fi
    '';

    # Keep config.toml writable so Codex can save project trust. Durable
    # settings use the system managed-config layer instead.
    file.".codex/config.toml".enable = lib.mkForce false;

    # Ponytail's lifecycle hooks call node from the non-interactive PATH. Keep
    # this dependency with Codex so removing Claude later does not break them.
    packages = [pkgs.nodejs];
  };

  xdg.configFile."codex/managed_config.toml".source =
    (pkgs.formats.toml {}).generate "codex-managed-config.toml" managedSettings;
}
