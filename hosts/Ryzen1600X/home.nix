# leo's home on Ryzen1600X. Home Manager runs as a NixOS module here (see
# flake.nix), so there is no targets.genericLinux and no `-b hm-bak`: the
# NixOS module has backupFileExtension, and a deploy switches home too.
{pkgs, ...}: {
  home = {
    username = "leo";
    homeDirectory = "/home/leo";
    stateVersion = "26.11";

    # Same small tools as UbuntuWSL, minus the WSL-only ones.
    packages = with pkgs; [
      zip
      unzip
      ripgrep
      fd
      bat
      jq
      # GitHub CLI. On WSL it is Ubuntu's apt package, so the shared modules
      # never carried it. After `gh auth login`, `gh auth setup-git` lets
      # plain git push to the https origin.
      gh

      # wezterm.nix only writes wezterm.lua: on WSL the binary is the Windows
      # one. Here it has to come from Nix.
      wezterm

      # Minecraft Java client. The official launcher left nixpkgs; Prism logs
      # in with the same Microsoft account and fetches its own Java. Steam is
      # system-level (modules/programms/Steam), not here.
      prismlauncher
    ];
  };
}
