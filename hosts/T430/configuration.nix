# T430. A 2012 ThinkPad turned server: i7-3520M, 7.5 GB, one Intel 180 GB SSD,
# legacy BIOS. Wired on enp0s25.
#
# The root filesystem is a tmpfs and is discarded on every reboot. Anything
# that has to outlive a reboot is named in environment.persistence -- in
# modules/profiles/impermanence.nix for the universal three, here, or in the module
# that owns it. Rebooting is the test.
#
# The disk is encrypted and no key is stored on the machine, so this box does
# not come back on its own after a power cut: it waits in the initrd for a
# passphrase. The battery makes that rare. See docs/servers.md for the unlock;
# the unlock itself is shared by every server and lives in
# modules/profiles/luks.nix.
#
# BIOS GRUB rather than systemd-boot. Not a preference -- this machine has no
# UEFI at all, and systemd-boot here produces an unbootable install.
{
  config,
  modulesPath,
  ...
}: {
  imports = [
    # Read off the machine itself with
    # `nixos-generate-config --no-filesystems --show-hardware-config`.
    (modulesPath + "/installer/scan/not-detected.nix")
    ./disko.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = "26.11";
  networking.hostName = "T430";

  # NOT in modules/profiles/luks.nix, and not cosmetic. config/console.nix
  # puts /etc/vconsole.conf and /etc/kbd/keymaps into the systemd initrd, so
  # this layout is in force at the LUKS passphrase prompt. Get it wrong and a
  # passphrase containing y, z or punctuation cannot be typed at the laptop
  # keyboard -- Swiss German swaps y/z and moves most symbols.
  #
  # Belt and braces: keep the passphrase to lowercase letters and digits, so it
  # types identically on any layout.
  console.keyMap = "sg";

  boot = {
    initrd = {
      # What is needed to find and mount the root disk. The NIC driver below is
      # deliberately not one of these: nixos-generate-config never includes it,
      # because the network is not required to reach a disk.
      availableKernelModules = [
        "xhci_pci"
        "ehci_pci"
        "ahci"
        "usb_storage"
        "sd_mod"
        "sr_mod"
        "sdhci_pci"

        # Intel 82579LM. Without this there is no network in the initrd, which
        # means no remote unlock and a walk to the laptop. Read off the machine
        # with
        #   basename "$(readlink -f /sys/class/net/enp0s25/device/driver)"
        "e1000e"
      ];

      # The unlock prompt, the initrd network and the initrd sshd on 2222 are
      # in modules/profiles/luks.nix, shared with every server. Only the
      # driver above is this machine's.
    };

    # No `device` here on purpose. disko sets boot.loader.grub.devices itself
    # whenever the layout contains an EF02 partition (disko
    # lib/types/gpt.nix:378), and setting it here as well trips GRUB's
    # "You cannot have duplicated devices in mirroredBoots" assertion.
    #
    # Leaving it to disko is better anyway: the device is then stated once, in
    # disko.nix, and cannot drift from the disk that actually gets partitioned.
    loader.grub.enable = true;
  };

  # Joins the tailnet unattended, so a reinstall does not need a hand-run
  # `tailscale up` at a console that has no login. The key is consumed once:
  # tailscaled-autoconnect only reads it while BackendState is NeedsLogin and
  # exits as soon as that reports Running, after which /var/lib/tailscale (kept
  # by the tailscale module) is the real credential.
  age.secrets.tailscale-authkey.file = ../../secrets/tailscale-authkey.age;

  services = {
    tailscale.authKeyFile = config.age.secrets.tailscale-authkey.path;

    # Why this host went missing from the LAN the night before it was set up:
    # nothing stopped the lid from suspending it. Note that
    # services.logind.extraConfig is removed in this nixpkgs and the old
    # lidSwitch names are renamed into settings.Login (logind.nix:104).
    logind.settings.Login = {
      HandleLidSwitch = "ignore";
      HandleLidSwitchExternalPower = "ignore";
      HandleLidSwitchDocked = "ignore";
    };

    # The disk is an SSD and btrfs here is not mounted with discard=async, so
    # something has to reclaim blocks. Per-host rather than baseline: this is a
    # statement about the hardware attached, and it is wasted on a spinning
    # disk.
    fstrim.enable = true;
  };

  hardware = {
    enableRedistributableFirmware = true;
    cpu.intel.updateMicrocode = true;
  };
}
