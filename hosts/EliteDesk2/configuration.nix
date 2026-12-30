# EliteDesk2. An HP EliteDesk 800 G2 SFF that used to run OPNsense: i7-6700,
# 8 GB, one 894 GiB SSD, UEFI. Wired on eno1; the Intel dual-port card (igb,
# ens6f0/ens6f1) left over from the OPNsense days is unused.
#
# Built like EliteDesk1: tmpfs root, LUKS, remote unlock, no console autologin.
# Everything shared is in modules/profiles/{base,luks,impermanence}.nix; what
# is left here is hardware.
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
  networking.hostName = "EliteDesk2";

  # In force at the LUKS passphrase prompt. See hosts/T430/configuration.nix.
  console.keyMap = "sg";

  boot = {
    initrd.availableKernelModules = [
      "xhci_pci"
      "ahci"
      "usb_storage"
      "sd_mod"
      "sr_mod"

      # The keyboard is USB, and without the driver it is dead at the
      # passphrase prompt. See hosts/EliteDesk1/configuration.nix.
      "usbhid"

      # Intel I219-LM on eno1. No network in the initrd without it, so no
      # remote unlock. igb is deliberately absent: the initrd network matches
      # en*, and only the one cabled port should be asking for a lease.
      "e1000e"
    ];

    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
  };

  hardware = {
    enableRedistributableFirmware = true;
    cpu.intel.updateMicrocode = true;
  };

  # Same as T430: joins the tailnet unattended on first boot, after which
  # /var/lib/tailscale holds the real node key.
  age.secrets.tailscale-authkey.file = ../../secrets/tailscale-authkey.age;

  services = {
    tailscale.authKeyFile = config.age.secrets.tailscale-authkey.path;

    # SSD, and btrfs is not mounted with discard. See hosts/T430/configuration.nix.
    fstrim.enable = true;
  };
}
