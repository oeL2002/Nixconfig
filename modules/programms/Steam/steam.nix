{pkgs, ...}: {
  programs = {
    steam = {
      enable = true;
      remotePlay.openFirewall = true; # Open ports in the firewall for Steam Remote Play
      dedicatedServer.openFirewall = true; # Open ports in the firewall for Source Dedicated Server
      localNetworkGameTransfers.openFirewall = true; # Open ports in the firewall for Steam Local Network Game Transfers

      # GE-Proton: Valve's Proton plus codec and game fixes that Valve
      # cannot ship. Pick it per game under Properties -> Compatibility.
      extraCompatPackages = [pkgs.proton-ge-bin];
    };

    # Raises CPU governor and priority while a game runs. Per game, launch
    # option `gamemoderun %command%`.
    gamemode.enable = true;

    # Valve's micro-compositor: fixes games that mis-handle resolution or
    # fullscreen under Wayland. Launch option `gamescope -- %command%`.
    gamescope.enable = true;
  };

  # FPS and frame-time overlay: `mangohud %command%`.
  environment.systemPackages = [pkgs.mangohud];
}
