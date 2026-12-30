{pkgs, ...}: {
  home = {
    # Belongs here rather than in a host's package list: the ls aliases below
    # are dead without it, and both hosts take this module. The same goes for
    # every program below — each module carries what its own config needs.
    packages = [pkgs.eza];

    # Puts `nix` itself on PATH, which nothing else does once zsh is the login
    # shell. The installer patched /etc/zshrc, which only the nixpkgs zsh reads
    # (it is built with sysconfdir=/etc); Debian's /bin/zsh reads
    # /etc/zsh/zshrc, and /etc/zsh/zprofile does not source /etc/profile. So
    # nix-daemon.sh — the sole thing that adds this directory — never runs.
    # home-manager's own session vars only add ~/.nix-profile/bin, which is why
    # `home-manager` resolves and the `nix` it shells out to does not.
    sessionPath = ["/nix/var/nix/profiles/default/bin"];
  };

  # One `programs` block rather than one attribute per program: statix fails
  # the commit on a repeated top-level key.
  programs = {
    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    # Replaces the hand-written PROMPT that used to open initContent.
    #
    # The default git_branch symbol is a Nerd Font glyph, so it renders as a
    # tofu box anywhere that font is missing. The prompt is drawn by whatever
    # terminal is in front of you -- Windows Terminal here, an unknown client
    # over ssh to solarthesisubuntu -- so it may not depend on a font being
    # installed. Everything else starship prints by default is plain Unicode.
    starship = {
      enable = true;
      settings.git_branch.symbol = "git:";
    };

    # Ctrl-R fuzzy history, Ctrl-T file picker, Alt-C cd. The package used to
    # sit in a plain home.packages list with no shell integration, so none of
    # those keys were bound.
    fzf = {
      enable = true;
      enableZshIntegration = true;
    };

    # Sets LS_COLORS, without which the completion list-colors zstyle below
    # is a no-op. eza carries its own colours and does not read it.
    dircolors.enable = true;

    zsh = {
      enable = true;
      enableCompletion = true;
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;

      history = {
        size = 100000;
        save = 100000;
        extended = true; # timestamp each entry
      };

      initContent = ''
        zstyle ':completion:*' menu select
        zstyle ':completion:*' list-colors "''${(s.:.)LS_COLORS}"
        zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'

        # Bind a widget to every escape sequence a terminal might send for
        # one key, skipping the ones this terminal has no entry for. There is
        # no single correct sequence to hardcode: the same key arrives as
        # ^[[A in normal mode and ^[OA in application mode, and Home is ^[[H
        # on some terminals and ^[[1~ on others. Asking terminfo covers
        # whatever is running now, the literals cover the rest.
        zmodload zsh/terminfo
        bindkey-any() {
          local widget=$1 seq
          shift
          for seq in "$@"; do
            [[ -n $seq ]] && bindkey -- "$seq" "$widget"
          done
        }

        # Up/down search history for what is already typed instead of walking
        # it blindly.
        autoload -U up-line-or-beginning-search down-line-or-beginning-search
        zle -N up-line-or-beginning-search
        zle -N down-line-or-beginning-search

        bindkey-any up-line-or-beginning-search   "$terminfo[kcuu1]" '^[[A' '^[OA'
        bindkey-any down-line-or-beginning-search "$terminfo[kcud1]" '^[[B' '^[OB'

        # Home/End/Delete are bound to nothing by default, so they silently do
        # nothing in Windows Terminal today.
        bindkey-any beginning-of-line "$terminfo[khome]" '^[[H' '^[[1~' '^[OH'
        bindkey-any end-of-line       "$terminfo[kend]"  '^[[F' '^[[4~' '^[OF'
        bindkey-any delete-char       "$terminfo[kdch1]" '^[[3~'

        unfunction bindkey-any
      '';

      shellAliases = {
        # Run from the repo: `hms .#leo@UbuntuWSL`. --flake comes last because
        # an alias appends what you type, so the ref lands as its argument --
        # which is why this needs no function.
        #
        # -b hm-bak is required rather than optional. Standalone home-manager
        # has no home.backupFileExtension option, so the flag is the only way
        # to survive a collision with an existing file.
        hms = "home-manager switch -b hm-bak --flake";

        ls = "eza --git";
        la = "eza -lh --git";
        ll = "eza -lah --git";
        lt = "eza --tree -L 2";
        # The Windows profile, asked from Windows rather than spelled out.
        win = "cd \"$(wslpath \"$(/mnt/c/Windows/System32/cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\\r')\")\"";
        nixconfig = "cd /home/leo/Repos/Nixconfig";
      };
    };
  };
}
