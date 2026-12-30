{
  lib,
  pkgs,
  ...
}: {
  programs.nvf = {
    enable = true;
    defaultEditor = true;
    settings.vim = {
      viAlias = true;
      vimAlias = true;

      globals.mapleader = " ";
      lineNumberMode = "relNumber";
      undoFile.enable = true;

      options = {
        autoread = true;
        cursorline = true;
        scrolloff = 6;
        shiftwidth = 2;
        signcolumn = "yes";
        splitbelow = true;
        splitright = true;
        tabstop = 2;
        updatetime = 250;
      };

      clipboard = {
        enable = true;
        registers = "unnamedplus";
      };

      theme = {
        enable = true;
        name = "gruvbox";
        style = "dark";
      };

      statusline.lualine.enable = true;

      binds.whichKey = {
        enable = true;
        register = {
          "<leader>a" = "+AI";
          "<leader>f" = "+Find";
          "<leader>g" = "+Git";
          "<leader>l" = "+LSP";
          "<leader>x" = "+Diagnostics";
        };
      };

      autocomplete.blink-cmp.enable = true;
      autopairs.nvim-autopairs.enable = true;
      comments.comment-nvim.enable = true;
      telescope.enable = true;

      git = {
        enable = true;
        gitsigns.enable = true;
      };

      utility = {
        diffview-nvim.enable = true;
        direnv.enable = true;
        smart-splits.enable = true;
        surround.enable = true;
        yazi-nvim = {
          enable = true;
          mappings = {
            openYazi = "-";
            openYaziDir = "<leader>e";
          };
          setupOpts.open_for_directories = true;
        };
      };

      lsp = {
        enable = true;
        formatOnSave = true;
        inlayHints.enable = true;
        trouble.enable = true;
      };

      languages = {
        enableTreesitter = true;
        enableFormat = true;
        enableExtraDiagnostics = true;

        bash.enable = true;
        json.enable = true;
        markdown.enable = true;
        nix = {
          enable = true;
          lsp.servers = ["nixd"];
        };
        python.enable = true;
        sql.enable = true;
        toml.enable = true;
        yaml.enable = true;
      };

      # Native Neovim ACP chat across all three agents alongside sidekick's
      # tmux-backed native TUIs in ai.lua.
      assistant.codecompanion-nvim = {
        enable = true;
        setupOpts = {
          display.action_palette.provider = "telescope";
          interactions.chat.adapter = "claude_code";
          adapters = lib.generators.mkLuaInline ''
            {
              acp = {
                codex = function()
                  return require("codecompanion.adapters").extend("codex", {
                    defaults = {
                      auth_method = "chat-gpt",
                    },
                  })
                end,
                antigravity = function()
                  return require("codecompanion.adapters").extend("gemini_cli", {
                    name = "antigravity",
                    formatted_name = "Antigravity CLI",
                    commands = {
                      default = { "agy", "acp" },
                    },
                    defaults = {
                      auth_method = "oauth-personal",
                    },
                  })
                end,
              },
            }
          '';
        };
      };

      extraPackages = [
        pkgs.claude-agent-acp
        pkgs.codex-acp
        pkgs.imagemagick
        pkgs.lean4
        pkgs.poppler-utils
        pkgs.yazi
      ];

      startPlugins = [
        pkgs.vimPlugins.claudecode-nvim
        pkgs.vimPlugins.lean-nvim
        pkgs.vimPlugins.sidekick-nvim
      ];

      # luaConfigPost runs after nvf's globalsScript sets vim.g.mapleader = " ",
      # so <leader> mappings in ai.lua bind to <Space> instead of default "\".
      luaConfigPost = builtins.readFile ./ai.lua;
    };
  };
}
