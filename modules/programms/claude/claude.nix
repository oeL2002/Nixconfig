{
  config,
  pkgs,
  inputs,
  zoteroMcp,
  ...
}: let
  assistantPreferences = builtins.readFile ../assistant-preferences.md;
in {
  # ponytail's SessionStart/SubagentStart/UserPromptSubmit hooks run
  # `node "$CLAUDE_PLUGIN_ROOT/hooks/*.js"` with no fallback if node is absent
  # (only the commandWindows variant guards with Get-Command). UbuntuWSL has no
  # node of its own, so without this SessionStart fails and ponytail never
  # loads at all.
  #
  # This is ambient rather than a --prefix PATH on the wrapper because the
  # VS Code extension runs its own bundled claude, which no wrapper can reach.
  # ~/.nix-profile/bin is on that process's PATH, so the profile is the one
  # place a package reaches both binaries.
  home.packages = [pkgs.nodejs];

  programs.claude-code = {
    enable = true;

    # Written to ~/.claude/settings.json as a read-only store symlink.
    #
    # This deliberately replaced an earlier `--settings <store>.json` wrapper
    # flag. The flag kept settings.json writable, but only the terminal binary
    # ever saw it: the VS Code extension ships its own bundled claude
    # (resources/native-binary/claude) and has no setting to point elsewhere,
    # so it never got the flag. settings.json is the one surface both read.
    #
    # Making it read-only is safe, not merely tolerable. Claude writes this
    # file atomically, as `<realpath>.tmp.<pid>` next to the resolved target,
    # so a write lands in the Nix store and fails with EACCES. Verified: the
    # symlink survives intact, nothing is corrupted, and home-manager
    # activation is unaffected. The cost is that in-app writes to *user*
    # settings fail loudly: /config theme changes and ad-hoc
    # `claude plugin install`. Both are declared here instead.
    #
    # Per-project "don't ask again" permission grants are unaffected: those
    # go to <project>/.claude/settings.local.json, which stays mutable.
    settings = {
      model = "opus";
      effortLevel = "xhigh";
      theme = "dark";

      permissions = {
        # User scope is the only source the CLI accepts "auto" from -- a
        # project-scope defaultMode is ignored as repo-controllable. This
        # file generates ~/.claude/settings.json, which is user scope.
        defaultMode = "auto";

        allow = [
          "Read(//run/current-system/sw/bin/**)"
          "Read(//etc/nix/**)"
        ];

        # Auto mode would otherwise approve the shared risky Zotero tool list.
        # The `plugin_hm_` prefix is not optional: home-manager delivers
        # mcpServers as a synthetic plugin named `hm`, so a plain
        # `mcp__zotero__*` rule silently matches nothing. The plugin was once
        # named `claude-code-home-manager`; if home-manager renames it again,
        # these rules go dead without warning. Check the tool names that
        # Claude Code shows after an upgrade.
        ask = map (t: "mcp__plugin_hm_zotero__${t}") zoteroMcp.riskyTools;
      };

      # Store path rather than ~/.claude/plugins/cache/ponytail/<version>/...,
      # so this does not break every time ponytail is updated.
      statusLine = {
        type = "command";
        command = "bash ${inputs.ponytail}/hooks/ponytail-statusline.sh";
      };
    };

    # Unwrapped on purpose. A symlinkJoin here would also have to keep the
    # upstream version in its name -- home-manager reads it with lib.getVersion
    # to pick between personal plugins (>= 2.1.157) and the deprecated
    # --plugin-dir wrapper, and a name like "claude-code-wrapped" parses to an
    # empty version and silently selects the legacy path.

    # Pinned by flake.lock and loaded from the store, replacing the runtime
    # marketplace clone into ~/.claude/plugins.
    plugins.ponytail = inputs.ponytail;

    # WebFetch never executes JavaScript, so an SPA comes back as an empty
    # shell. This drives a real headless Chromium and returns an accessibility
    # snapshot instead of raw DOM. Claude Code's own Chrome integration would
    # cover it but is unsupported under WSL: it needs Chrome native messaging
    # to launch a local binary, and a Windows Chrome cannot launch a Linux one.
    #
    # Both hosts, deliberately, despite ~2.4 GiB unpacked. solarthesisubuntu is
    # Ubuntu 24.04 with kernel.apparmor_restrict_unprivileged_userns = 1, which
    # blocks the user namespaces Chromium's sandbox needs -- but Playwright
    # launches Chromium unsandboxed by default (hence its opt-in `--sandbox`),
    # so it is unaffected. Verified end to end there: navigate + title read
    # back, same store hash as UbuntuWSL. Use `--no-sandbox` only if that
    # default ever changes; it drops the renderer's isolation boundary.
    #
    # Store paths are safe here, unlike ones hand-written into ~/.claude.json:
    # home-manager compiles this into a plugin-delivered .mcp.json that is
    # regenerated on every switch, so it cannot go stale.
    #
    # --output-dir is not optional: the default is the working directory, so
    # every repo Claude runs in would collect a stray .playwright-mcp/.
    mcpServers.playwright = {
      type = "stdio";
      command = "${pkgs.playwright-mcp}/bin/playwright-mcp";
      args = [
        "--headless"
        "--isolated"
        "--output-dir"
        "${config.xdg.cacheHome}/playwright-mcp"
      ];
    };

    # Zotero's web API, not its local one. The local API needs no key at all,
    # but it is unreachable from either host: Zotero runs on Windows and binds
    # 127.0.0.1, which WSL2's NAT cannot route to (only `networkingMode =
    # mirrored` in a Windows-side .wslconfig would), and solarthesisubuntu is
    # headless with no Zotero at all. The web API also works while Zotero is
    # closed, which it usually is.
    #
    # The key therefore has to come from outside the store -- the generated
    # .mcp.json is world-readable -- hence a sourcing wrapper rather than an
    # `env` block. agenix supplies the file; see docs/secrets.md.
    #
    # No fallback and no `[ -r ]` guard, deliberately: one path. `set -e` is
    # what makes that honest -- without it a failed `.` only warns and the
    # server would start keyless, reporting the same "missing env" error as a
    # wrong key. A host that is not yet a recipient in secrets/secrets.nix now
    # dies at startup instead, which names the real cause.
    #
    # XDG_RUNTIME_DIR is defaulted rather than assumed. age.secretsDir is a
    # string carrying the *literal* ''${XDG_RUNTIME_DIR}, expanded by this
    # shell and not by Nix, and Claude's MCP child process is not guaranteed to
    # have it -- VS Code's extension host on WSL in particular.
    mcpServers.zotero = {
      type = "stdio";

      # Upstream gates ~13 tools behind toolsets because the full surface costs
      # roughly 23k context tokens a session. `feeds` is the one group that is
      # dead weight here -- this library has no RSS feeds and no groups -- so it
      # is the only negation. `chatgpt-connector` needs no negation: it is
      # transport-scoped and never registers over stdio.
      env.ZOTERO_MCP_TOOLSETS = "all,-feeds";
      inherit (zoteroMcp) command;
    };

    context = ''
      - Claude Code itself is managed declaratively through Nix and Home
        Manager. The model, effort level, theme, statusline and plugins are
        declared there, and ~/.claude/settings.json is a read-only symlink into
        the Nix store. /config will fail with EACCES by design: change the Nix
        source configuration and rebuild instead.
      - Per-project permission grants still work normally; they are written to
        <project>/.claude/settings.local.json, which is not Nix-managed.
      - Never judge whether a command succeeded from a pipeline's exit code.
        `cmd | tail` reports tail's status, so a failing build reads as
        success. Use `set -o pipefail`, check `''${PIPESTATUS[0]}`, or redirect
        to a file and inspect that separately.

      ${assistantPreferences}
    '';

    agentsDir = ./agents;
    commandsDir = ./commands;
    skills = ./skills;
  };

  # Subscription auth without /login: a one-year `claude setup-token` token.
  # Static, unlike the /login credential in ~/.claude/.credentials.json, which
  # Claude Code refreshes and expires on its own -- so this one can be
  # encrypted once and shared by every host. The file is one line,
  # `CLAUDE_CODE_OAUTH_TOKEN=...`, so it also works unchanged as a systemd
  # EnvironmentFile. See docs/claude-code.md.
  age.secrets."claude-oauth-token".file = ../../../secrets/claude-oauth-token.age;

  # .zshenv runs for every zsh, interactive or not (ssh host cmd included), so
  # every terminal claude gets the token. XDG_RUNTIME_DIR is unset for
  # `ssh host cmd`, and the agenix path is written in terms of it. If the file
  # is missing, nothing is exported and claude falls back to /login.
  programs.zsh.envExtra = ''
    : "''${XDG_RUNTIME_DIR:=/run/user/$(id -u)}"
    if [ -r "${config.age.secrets."claude-oauth-token".path}" ]; then
      set -a
      . "${config.age.secrets."claude-oauth-token".path}"
      set +a
    fi
  '';

  # envExtra above lives inside the zsh module's own `mkIf cfg.enable`, so a
  # host that takes this module without zsh/zsh-home.nix gets no token, no
  # eval error and no warning -- it just runs on /login forever.
  assertions = [
    {
      assertion = config.programs.zsh.enable;
      message = "claude.nix exports CLAUDE_CODE_OAUTH_TOKEN from ~/.zshenv, so the host needs modules/programms/zsh/zsh-home.nix too.";
    }
  ];
}
