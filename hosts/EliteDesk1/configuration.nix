# EliteDesk1. An HP EliteDesk 800 G1 SFF: i7-4790, 23 GB, one 894 GiB SSD,
# UEFI, with an AMD Radeon R7 240 (Oland, 2 GB) for GPU compute. Wired on eno1.
#
# Built like T430: tmpfs root, LUKS, remote unlock, no console autologin.
# Everything shared is in modules/profiles/{base,luks,impermanence}.nix; what
# is left here is hardware.
#
# systemd-boot rather than T430's GRUB, because the bootloader follows the
# firmware: BIOS gets GRUB, UEFI gets systemd-boot. The firmware also offers
# legacy CSM boot, which is left on and unused. Remote unlock works the same
# either way; see the hostKeys comment in modules/profiles/luks.nix.
{
  config,
  lib,
  pkgs,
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
  networking.hostName = "EliteDesk1";

  # In force at the LUKS passphrase prompt. See hosts/T430/configuration.nix.
  console.keyMap = "sg";

  boot = {
    initrd.availableKernelModules = [
      "xhci_pci"
      "ehci_pci"
      "ahci"
      "sd_mod"
      "sr_mod"

      # The scan omits this because no disk needs it, but the passphrase prompt
      # does: T430's keyboard is built in, this one is USB, and without the
      # driver it is dead in the initrd.
      "usbhid"

      # Intel I217-LM. No network in the initrd without it, so no remote
      # unlock. Read off the machine with
      #   basename "$(readlink -f /sys/class/net/eno1/device/driver)"
      "e1000e"
    ];

    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
  };

  # GPU compute on the Radeon R7 240. It is GCN 1.0 ("Southern Islands"), which
  # decides everything here:
  #
  #   * ROCm has never supported it, so hardware.amdgpu.opencl (which is ROCm)
  #     is useless. The compute APIs this card can run come from Mesa: Vulkan
  #     through RADV, and OpenCL through Rusticl on top of radeonsi.
  #
  #   * The kernel binds SI cards to the old `radeon` driver by default, and
  #     RADV only runs on `amdgpu`. legacySupport flips the si_support and
  #     cik_support kernel parameters so amdgpu takes the card.
  hardware = {
    amdgpu.legacySupport.enable = true;

    graphics = {
      enable = true;
      # Rusticl lives in its own output, because it pulls in ~1 GB of LLVM.
      # graphics.nix links extraPackages into /run/opengl-driver, which is
      # where nixpkgs' ocl-icd looks for vendor .icd files.
      extraPackages = [pkgs.mesa.opencl];
    };

    enableRedistributableFirmware = true;
    cpu.intel.updateMicrocode = true;
  };

  environment = {
    # Rusticl ships every driver disabled. Without this the OpenCL platform
    # shows up in clinfo with no devices.
    variables.RUSTICL_ENABLE = "radeonsi";

    # To check the stack after a deploy: `clinfo -l` should list the card
    # under rusticl, `vulkaninfo --summary` under RADV.
    systemPackages = with pkgs; [clinfo vulkan-tools];
  };

  # /dev/dri/renderD* is group render. Compute needs nothing else.
  users.users.leo.extraGroups = ["render" "video"];

  # Same as T430: joins the tailnet unattended on first boot, after which
  # /var/lib/tailscale holds the real node key.
  age.secrets.tailscale-authkey.file = ../../secrets/tailscale-authkey.age;

  services = {
    assistant = {
      enable = true;
      claudePackage = pkgs.claude-code;
    };

    tailscale.authKeyFile = config.age.secrets.tailscale-authkey.path;

    # SSD, and btrfs is not mounted with discard. See hosts/T430/configuration.nix.
    fstrim.enable = true;
  };

  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";
}
