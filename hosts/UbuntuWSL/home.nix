{pkgs, ...}: {
  home = {
    username = "leo";
    homeDirectory = "/home/leo";
    stateVersion = "24.05";

    # Small CLI tools that carry no configuration, so they get no module of
    # their own. Anything needing settings becomes a modules/programms entry
    # and gets listed per host in flake.nix.
    packages = with pkgs; [
      zip
      unzip
      ripgrep
      fd
      bat
      samba # smbclient et al; the daemons are unused, no service here
      smbclient-ng
      gobuster
      # Secrets in this repo are authored by piping plaintext out of Bitwarden
      # into agenix, and the server install pulls its bootstrap files the same
      # way -- see docs/secrets.md. The official client rather than rbw: this
      # sits in the path of every secret, and rbw lags Bitwarden's own feature
      # releases (SSH key items took until rbw 1.15.0). It needs no Nix-side
      # configuration, so it belongs here rather than in modules/programms.
      bitwarden-cli
      jq # `bw get item` returns JSON; this is how a field comes back out

      # A NixOS tool on a machine that is not NixOS: it is the deploy client
      # for `--target-host leo@<server>`, which builds here and pushes only
      # the closure. Local `switch` is not a thing here and will fail.
      nixos-rebuild
    ];

    sessionVariables = {
      LD_LIBRARY_PATH = "${pkgs.stdenv.cc.cc.lib}/lib:${pkgs.zlib}/lib:$LD_LIBRARY_PATH";
    };
  };

  targets.genericLinux.enable = true;

  programs.home-manager.enable = true;

  # `psh 'Get-Process'`. WSL-only: powershell.exe comes from Windows interop
  # on PATH. Merges with the shared aliases in zsh-home.nix.
  programs.zsh.shellAliases.psh = "powershell.exe -Command";

  # Login shell is zsh via `chsh -s /bin/zsh`. /etc/passwd is root-owned, so
  # standalone home-manager cannot set it — that step stays manual per machine.
}
