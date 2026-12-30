_: {
  home = {
    username = "leo";
    homeDirectory = "/home/leo";
    stateVersion = "24.05";
  };
  # No backupFileExtension here: that option only exists in the NixOS/darwin
  # home-manager module. Standalone configs take it as `switch -b hm-bak`.

  # Ubuntu 24.04, not NixOS.
  targets.genericLinux.enable = true;
  programs.home-manager.enable = true;

  # Login shell is zsh via `chsh -s /bin/zsh`, same as UbuntuWSL. /etc/passwd
  # is root-owned, so standalone home-manager cannot set it.
}
