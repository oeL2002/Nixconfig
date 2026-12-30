# What every installed NixOS host gets: servers (mkServer) and desktops
# (mkDesktop) alike. Applied by the constructor in flake.nix rather than listed
# per host, so a new machine cannot be built without it -- baseline drift is
# what makes the second machine diverge from the first.
#
# Deliberately free of hardware opinions. No bootloader: EliteDesk1 is UEFI
# systemd-boot and T430 is BIOS GRUB, so a shared setting would brick one of
# them. No console.keyMap either -- that describes the keyboard physically
# attached to one machine, and it is load-bearing for disk unlock. See
# docs/servers.md.
#
# Encryption and a tmpfs root are separate profiles (luks.nix,
# impermanence.nix), so a desktop can have neither.
{lib, ...}: {
  # UTC, not Europe/Zurich. Journal timestamps line up across hosts with no
  # mental arithmetic, and no DST transition silently moves a timer or a backup
  # window by an hour twice a year.
  # mkDefault: a desktop shows local time (profiles/desktop.nix).
  time.timeZone = lib.mkDefault "UTC";

  # Port 22 ends up open on every interface, which for these boxes means the
  # LAN and the tailnet -- the router forwards nothing to either of them.
  # Tighten to
  #   services.openssh.openFirewall = false;
  #   networking.firewall.interfaces."tailscale0".allowedTCPPorts = [22];
  # only once that host has actually joined the tailnet, or you lock yourself
  # out of the machine you need in order to join it.
  networking.firewall.enable = true;

  services.openssh = {
    enable = true;

    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  # Quoted strings, never Nix path literals: a path literal would be copied
  # into the world-readable Nix store, which for an age identity is the whole
  # secret.
  #
  # The shared identity is first and is what every committed secret is
  # encrypted to. It is why a new host decrypts on first boot without the repo
  # being rekeyed, and why adding a host needs no change in secrets/.
  #
  # The host key stays listed because agenix loops over every readable identity
  # rather than taking the first (agenix modules/age.nix:106-110). So a secret
  # that should reach exactly one machine can be encrypted to that machine's
  # host key and nothing here changes. Shared by default, scoped when it
  # matters.
  #
  # Plain /etc paths; impermanence.nix moves both into /persist.
  age.identityPaths = lib.mkDefault [
    "/etc/agenix/identity"
    "/etc/ssh/ssh_host_ed25519_key"
  ];

  users.users.leo = {
    isNormalUser = true;
    extraGroups = ["wheel"];
    # The same keys as the user recipients in secrets/secrets.nix, which are
    # ~/.ssh/id_ed25519 on each machine.
    openssh.authorizedKeys.keys = [
      # ubuntuwsl. Also the key the ISO and the initrd unlock authorize.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDGBh9+ipLdVBINt5gxZz4rCTXvXG6drD8XScrKPU58G"
      # solarthesisubuntu, the headless thesis box: runs jobs on the
      # servers. Login only -- it does not get the initrd unlock.
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKUIRK2cH7s+jsBtx2gZiv0+Ws3NOEt9daO4Nsggdf3r"
    ];
  };

  # Nobody has a password, so sudo cannot ask for one. Also required rather
  # than merely convenient: deploy-rs connects as leo and escalates
  # non-interactively to activate the system profile.
  security.sudo.wheelNeedsPassword = false;

  nix.settings = {
    # So a box can rebuild itself from this flake.
    experimental-features = ["nix-command" "flakes"];

    # deploy-rs and `nixos-rebuild --target-host` connect as leo and push the
    # closure unsigned. Only a trusted user may receive unsigned paths; anyone
    # else gets them rejected on arrival. Default is root alone.
    trusted-users = ["root" "leo"];
  };

  # /tmp is a disk subvolume on both servers, so this clears a directory rather
  # than freeing RAM. Still wanted: nothing in /tmp is state.
  boot.tmp.cleanOnBoot = true;
}
