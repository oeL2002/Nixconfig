# Syncthing beside the assistant: one shared folder (the assistant's files drive) that
# the bot drops Telegram-received files into, replicated peer-to-peer to Leo's
# phone and laptop over the tailnet -- no cloud.
#
# Runs as the `assistant` user so it and the assistant service share ownership
# of the folder with no group dance. The folder path is the assistant module's
# own `filesDir`, so the two can't drift.
#
# Devices are paired in the web GUI, reachable over an SSH tunnel
# (`ssh -L 8384:localhost:8384 EliteDesk1`), not declared here: their IDs aren't known
# at build time, and overrideDevices/overrideFolders are off so a rebuild never
# wipes a GUI pairing.
{config, ...}: {
  services.syncthing = {
    enable = true;
    user = "assistant";
    group = "assistant";
    # Directly on the persistent btrfs subvolume, so keys and the index survive
    # a wiped tmpfs root with no impermanence redirect needed.
    configDir = "/persist/syncthing";
    overrideDevices = false;
    overrideFolders = false;
    # Localhost only. Pair devices through an SSH tunnel; the GUI has no auth by
    # default and must not be exposed, not even on the tailnet.
    guiAddress = "127.0.0.1:8384";
    settings.folders."assistant-files" = {
      path = config.services.assistant.filesDir;
      label = "Assistant files";
    };
  };

  # The configDir lives on /persist but /persist is root-owned, so the assistant
  # user can't create the subdir itself -- make it first.
  systemd.tmpfiles.rules = ["d /persist/syncthing 0700 assistant assistant - -"];

  # Direct sync over the tailnet only; the default-deny firewall blocks every
  # other interface. 22000: data (TCP + QUIC/UDP). 21027: UDP local discovery.
  # Merges with the assistant module's tailscale0 ports (8737, the ICS feed).
  networking.firewall.interfaces.tailscale0 = {
    allowedTCPPorts = [22000];
    allowedUDPPorts = [22000 21027];
  };
}
