{pkgs, ...}: let
  gruvboxDark = pkgs.fetchFromGitHub {
    owner = "bennyyip";
    repo = "gruvbox-dark.yazi";
    rev = "71b03f6a382188a37e76d9e0b94332ee7146ea9c";
    hash = "sha256-ctGclLIOVQIXSM+8RJL43hEx1C7ecxAgjPs7BzZHo4A=";
  };
in {
  programs.yazi = {
    enable = true;
    enableZshIntegration = true;
    shellWrapperName = "y";

    extraPackages = [
      pkgs.imagemagick
      pkgs.poppler-utils
    ];

    flavors.gruvbox-dark = gruvboxDark;

    theme = {
      flavor = {
        dark = "gruvbox-dark";
        light = "gruvbox-dark";
      };

      # Single-cell ASCII git signs avoid wide-glyph column drift on long names.
      git = {
        unknown_sign = " ";
        ignored_sign = " ";
        untracked_sign = "?";
        unstaged_sign = "M";
        staged_sign = "A";
        added_sign = "A";
        deleted_sign = "D";
        updated_sign = "U";
        clean_sign = " ";
      };
    };

    plugins = {
      inherit (pkgs.yaziPlugins) git;
    };

    initLua = ''
      require("git"):setup({ order = 1500 })
    '';

    settings = {
      mgr = {
        ratio = [1 3 4];
        scrolloff = 5;
        sort_by = "natural";
        sort_dir_first = true;
      };

      preview = {
        max_width = 1000;
        max_height = 1200;
        image_filter = "triangle";
        image_quality = 80;
      };

      plugin.prepend_fetchers = [
        {
          group = "git";
          url = "*";
          run = "git";
        }
        {
          group = "git";
          url = "*/";
          run = "git";
        }
      ];
    };
  };
}
