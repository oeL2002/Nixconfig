# Encrypted root with remote unlock. Part of every server (mkServer in
# flake.nix), not of a desktop.
#
# A server that is encrypted does not come back on its own after a power cut:
# it waits in the initrd for a passphrase. The remote unlock below is how it
# gets one without a walk to the machine. No server has console autologin
# either; see docs/servers.md for why a login prompt nobody can answer is part
# of the encryption, not separate from it.
#
# No NIC driver here: the initrd network below needs one, and each host names
# its own in boot.initrd.availableKernelModules. The initrd host key lives in
# /persist, so this profile assumes impermanence.nix.
{
  config,
  pkgs,
  ...
}: let
  # What an initrd SSH login runs instead of dropping straight to a shell.
  # Unlocking is the only reason this sshd exists, so asking first saves
  # remembering the incantation at 3am after a power cut.
  #
  # It falls through to bash rather than replacing it. --query handles the
  # requests pending right now and exits, so if you connect before
  # systemd-cryptsetup has posted one, or you fluff the passphrase, you still
  # land in a shell instead of being thrown out. Keeping a way to poke around
  # in the initrd matters more than the saved keystrokes.
  initrdUnlock = pkgs.writeShellScript "initrd-unlock" ''
    ${config.boot.initrd.systemd.package}/bin/systemd-tty-ask-password-agent --query || true
    exec /bin/bash
  '';
in {
  # The standard enforced rather than described. The LUKS container itself is
  # in each host's disko.nix, because a disk layout is hardware; this is what
  # stops a host from leaving it out. "cryptroot" is the name every disko.nix
  # gives it.
  assertions = [
    {
      assertion = config.boot.initrd.luks.devices ? cryptroot;
      message = "Every server has an encrypted root: give the LUKS container in disko.nix the name \"cryptroot\". See docs/servers.md.";
    }
  ];

  boot.initrd = {
    # systemd stage 1 is the only initrd nixpkgs still builds, so there is no
    # `enable = true;` to set here any more.
    systemd = {
      # Greet an ssh login with the passphrase prompt. storePaths is not
      # optional: naming a script as the shell does not pull it, or its bash
      # closure, into the initrd.
      users.root.shell = "${initrdUnlock}";
      storePaths = [initrdUnlock];

      # systemd stage 1 does not use udhcpc, so the interface has to be
      # declared rather than inherited from networking.useDHCP. Getting it
      # wrong costs a box sitting at a passphrase prompt with no network.
      #
      # en*, not one host's interface name, so the profile fits every server:
      # it is enp0s25 on T430 and eno1 on EliteDesk1. Every server here has
      # exactly one wired NIC, so matching all of them is matching that one.
      network.networks."10-lan" = {
        matchConfig.Name = "en*";
        networkConfig.DHCP = "yes";
      };
    };

    # Remote unlock. Without this, an encrypted root is a machine that only
    # reboots when somebody is standing next to it.
    network = {
      # This is what turns systemd-networkd on inside the initrd
      # (nixos/modules/system/boot/networkd.nix:4297).
      enable = true;

      ssh = {
        enable = true;

        # 2222, not 22. The initrd presents a different host key from the
        # booted system, and two keys for one host:port is a known_hosts
        # conflict and a frightening warning on every single boot.
        port = 2222;

        authorizedKeys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDGBh9+ipLdVBINt5gxZz4rCTXvXG6drD8XScrKPU58G"
        ];

        # This looks circular -- a key on the encrypted volume, used to unlock
        # that volume -- and it is not. initrd-ssh.nix feeds hostKeys into
        # boot.initrd.secrets, and the bootloader installer writes those into
        # an initrd on the plaintext /boot: GRUB appends them
        # (install-grub.pl:470), systemd-boot writes them as an extra initrd
        # (systemd-boot-builder.py:106). At boot the key comes out of the
        # initrd, from /boot.
        #
        # The path is read on the running machine at switch time, when
        # /persist is mounted, purely so each rebuild can re-write it. It is
        # never read at boot.
        #
        # Consequence worth stating: this private key sits unencrypted on
        # /boot. It is a throwaway whose only job is the unlock session, it is
        # never the system's real host key, and it is worthless to someone who
        # steals the machine and leaves.
        hostKeys = ["/persist/initrd/ssh_host_ed25519_key"];
      };
    };
  };
}
