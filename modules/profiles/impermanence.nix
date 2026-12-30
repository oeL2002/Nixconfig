# tmpfs root: everything not named here, or by the service modules next to
# their service, is gone after a reboot. Part of every server (mkServer in
# flake.nix), not of a desktop, whose state lives everywhere.
#
# The disk side -- /persist, /cache and the tmpfs "/" -- is in each host's
# disko.nix. See "Where data goes" in docs/servers.md.
_: {
  services.openssh = {
    # In /persist directly rather than bind-mounted back into /etc: sshd
    # generates them there on first boot, so there is no empty-file race.
    hostKeys = [
      {
        path = "/persist/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
      {
        path = "/persist/etc/ssh/ssh_host_rsa_key";
        type = "rsa";
        bits = 4096;
      }
    ];
  };

  # The shared identity and the host key, in /persist. See base.nix.
  age.identityPaths = [
    "/persist/etc/agenix/identity"
    "/persist/etc/ssh/ssh_host_ed25519_key"
  ];

  # No /etc/shadow survives a wiped root, so passwords cannot be mutable.
  users.mutableUsers = false;

  # /cache is a subvolume in each disko.nix: kept across reboots, never backed
  # up. leo owns it so jobs fill it without sudo. tmpfiles only sets the owner
  # and mode on the mounted directory; it never empties it.
  systemd.tmpfiles.rules = ["d /cache 0755 leo users -"];

  # The floor of what has to outlive a wiped root on any server. Every service
  # module adds its own entries next to the service that needs them -- there is
  # deliberately no central list beyond these three.
  environment.persistence."/persist" = {
    hideMounts = true;
    directories = [
      "/var/lib/nixos" # uid/gid allocations; must be stable when mutableUsers = false
      "/var/log" # so a boot that failed is still readable after the next one
    ];
    files = [
      "/etc/machine-id" # journald continuity. systemd reads an empty one as "first boot"
    ];
  };
}
