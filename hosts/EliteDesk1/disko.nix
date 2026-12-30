# Disk layout for EliteDesk1. One 894 GiB Kingston SATA SSD, UEFI.
#
# by-id, never /dev/sda: sdb is whatever USB stick is plugged in, and
# enumeration order is not promised. A wrong device here reformats the wrong
# disk with no prompt.
#
# Same shape as hosts/T430/disko.nix, which explains every choice below at
# length. The one difference is firmware: an EF00 ESP instead of T430's EF02
# BIOS partition plus a separate ext4 /boot. The ESP is /boot, and it is
# plaintext for the same reason T430's /boot is -- the firmware has to read a
# kernel and an initrd before anything is unlocked.
_: {
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/disk/by-id/ata-KINGSTON_SA400S37960G_50026B7785A44E79";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = ["umask=0077"];
            };
          };

          # Fresh key every boot, so swap never holds paged-out memory in
          # cleartext. See hosts/T430/disko.nix for why disko does not mkswap it.
          swap = {
            size = "8G";
            content = {
              type = "swap";
              randomEncryption = true;
              discardPolicy = "once";
            };
          };

          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "cryptroot";
              settings.allowDiscards = true;

              # Only read while formatting. nixos-anywhere puts it here with
              # --disk-encryption-keys; it never lands on the installed system.
              passwordFile = "/tmp/luks-passphrase";

              content = {
                type = "btrfs";
                extraArgs = ["-f"];
                subvolumes = {
                  "/nix" = {
                    mountpoint = "/nix";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  "/persist" = {
                    mountpoint = "/persist";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  "/tmp" = {
                    mountpoint = "/tmp";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  # Survives reboots, not backed up. See hosts/T430/disko.nix.
                  "/cache" = {
                    mountpoint = "/cache";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                };
              };
            };
          };
        };
      };
    };

    # 2G like the other servers. There is 23 GB of RAM here, but the root
    # tmpfs only ever holds what was not persisted; a computation that wants
    # RAM should get it, not a root filesystem nobody writes to.
    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = ["size=2G" "mode=755"];
    };
  };

  fileSystems."/persist".neededForBoot = true;
}
