# Ryzen1600X. Self-built tower: AMD Ryzen 5 1600X, 16 GB, UEFI. Kingston 894 GiB
# SSD (system) plus a WD 240 GiB SSD at /data. Wired on enp5s0 (Realtek,
# r8169).
#
# A desktop (mkDesktop): base + desktop profiles, so no LUKS and no tmpfs root.
# Two jobs: a KDE Plasma gaming desktop at the keyboard, and a remote that runs
# a snakemake pipeline over SSH. What is left here is hardware and those roles.
{
  config,
  modulesPath,
  pkgs,
  ...
}: {
  imports = [
    # Read off the machine with `nixos-generate-config --show-hardware-config`.
    (modulesPath + "/installer/scan/not-detected.nix")
    ./disko.nix
  ];

  nixpkgs.hostPlatform = "x86_64-linux";
  system.stateVersion = "26.11";
  networking.hostName = "Ryzen1600X";

  console.keyMap = "sg";

  boot = {
    initrd.availableKernelModules = ["xhci_pci" "ahci" "usbhid" "usb_storage" "sd_mod"];
    kernelModules = ["kvm-amd"];
    loader = {
      systemd-boot = {
        enable = true;
        # /boot is 1 GiB and holds a kernel and initrd per generation.
        # Older generations stay bootable from the Nix store via rebuild.
        configurationLimit = 15;
      };
      efi.canTouchEfiVariables = true;
    };
  };

  hardware = {
    graphics.enable = true;
    # Realtek NIC firmware, among others.
    enableRedistributableFirmware = true;
    cpu.amd.updateMicrocode = true;

    # The Intel 7265 card's Bluetooth half (USB 8087:0a2a). The kernel driver
    # loads on its own; this adds BlueZ, which Plasma's applet talks to.
    bluetooth = {
      enable = true;
      powerOnBoot = true;
    };
  };

  # Same as T430: joins the tailnet unattended on first boot, after which
  # /var/lib/tailscale holds the real node key.
  age.secrets.tailscale-authkey.file = ../../secrets/tailscale-authkey.age;

  services = {
    tailscale = {
      authKeyFile = config.age.secrets.tailscale-authkey.path;
      # leo runs `tailscale up/down/set` and KTailctl without sudo.
      extraSetFlags = ["--operator=leo"];
    };

    # SSD, and btrfs is not mounted with discard.
    fstrim.enable = true;
  };

  # Steam is unfree, and Home Manager shares this pkgs (useGlobalPkgs), so
  # claude-code needs it too. Same setting the flake gives the HM hosts.
  nixpkgs.config.allowUnfree = true;

  # Login shell. The system zsh, /run/current-system/sw/bin/zsh, not a
  # home-manager one: dropping zsh-home.nix must not delete the shell
  # /etc/passwd names. zsh-home.nix supplies the dotfiles.
  programs.zsh.enable = true;

  # The repo lives on this box too (~/Repos/Nixconfig), and a flake rebuild
  # from a git checkout needs git on PATH.
  programs.git.enable = true;
  users.users.leo.shell = pkgs.zsh;

  # It is also a server: a pipeline run over SSH must not die because nobody
  # touched the keyboard and Plasma suspended the box.
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # Often powered off, and it is the pipeline's remote: let a magic packet
  # on the LAN start it (`etherwake` from the Turris). Also needs Wake on
  # LAN / "Power On By PCI-E" enabled in the BIOS.
  #
  # Set in NetworkManager, which owns the NIC, rather than with
  # networking.interfaces.enp5s0.wakeOnLan: that writes a .link file
  # matching OriginalName=enp5s0, but the kernel name is eth0, so it never
  # matches. 64 is NM's bit for "magic".
  networking.networkmanager.settings.connection."ethernet.wake-on-lan" = 64;

  # leo fills /data without sudo. tmpfiles only sets owner and mode.
  systemd.tmpfiles.rules = ["d /data 0755 leo users -"];
}
