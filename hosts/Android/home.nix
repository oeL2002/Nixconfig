{
  config,
  lib,
  pkgs,
  ...
}: {
  # Nix-on-Droid sets home.username and home.homeDirectory itself.
  home = {
    stateVersion = "26.05";

    # The app's login script does not export SHELL.
    sessionVariables.SHELL = "${pkgs.zsh}/bin/zsh";

    packages = with pkgs; [
      git
      gh
      curl
      openssh
      rsync
      ripgrep
      fd
      bat
      jq
      zip
      unzip
    ];

    # agenix's Home Manager module only decrypts from a systemd user service,
    # and there is no systemd here. Run that service's own script on every
    # switch instead. A failure warns rather than aborting, so that the first
    # switch works before the phone has a key that can decrypt.
    activation.agenix = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${toString config.systemd.user.services.agenix.Service.ExecStart} \
        || warnEcho "agenix could not decrypt; see docs/nix-on-droid.md"
    '';
  };

  systemd.user.enable = false;

  # The defaults live under $XDG_RUNTIME_DIR, a tmpfs that does not exist here.
  # So on this host the decrypted files stay on disk, 0400, in the app's
  # private storage.
  age = {
    secretsDir = "${config.xdg.stateHome}/agenix";
    secretsMountPoint = "${config.xdg.stateHome}/agenix.d";
  };

  programs.zsh.shellAliases = {
    # The shared module's versions are for standalone Home Manager in /home/leo.
    hms = lib.mkForce "nix-on-droid switch --flake";
    nixconfig = lib.mkForce "cd ~/Repos/Nixconfig";
  };
}
