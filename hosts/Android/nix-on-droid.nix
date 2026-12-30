{
  config,
  pkgs,
  ...
}: {
  # Read the Nix-on-Droid changelog before changing this.
  system.stateVersion = "24.05";

  time.timeZone = "Europe/Zurich";

  # Written to the app's /etc/passwd. If this path ever stops being executable,
  # the app's login script falls back to Bash by itself.
  user.shell = "${pkgs.zsh}/bin/zsh";

  nix.extraOptions = ''
    experimental-features = nix-command flakes
  '';

  environment = {
    motd = null;

    # Move a clashing /etc file aside instead of failing the switch.
    etcBackupExtension = ".bak";

    # The app ships coreutils, bash and less, and nothing else. These are the
    # tools a distro would have provided; tmux.nix, for one, calls ps and grep.
    packages = with pkgs; [
      diffutils
      findutils
      gawk
      gnugrep
      gnused
      gnutar
      gzip
      hostname
      ncurses # clear, tput
      procps
      which
      xz
    ];

    # Codex reads managed settings from /etc only. The standalone Home Manager
    # hosts need a one-time sudo symlink for this; here /etc is ours.
    etc."codex/managed_config.toml".source =
      config.home-manager.config.xdg.configFile."codex/managed_config.toml".source;
  };
}
