# Disk layout for Ryzen1600X. The 894 GiB Kingston SATA SSD, UEFI.
#
# by-id, never /dev/sdb: two SSDs and any USB stick shift the letters.
# The WD 240 GiB SSD is the second disk below, mounted at /data.
#
# No LUKS and no tmpfs root, unlike the servers: this is a desktop
# (mkDesktop), and a desktop's state lives everywhere. See flake.nix.
_: {
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/disk/by-id/ata-KINGSTON_SA400S37960G_50026B7785A44DE5";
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
        # cleartext. See hosts/T430/disko.nix.
        swap = {
          size = "16G";
          content = {
            type = "swap";
            randomEncryption = true;
            discardPolicy = "once";
          };
        };

        root = {
          size = "100%";
          content = {
            type = "btrfs";
            extraArgs = ["-f"];
            # Separate subvolumes so / can be snapshotted or reset without
            # touching /home, and /nix stays out of any snapshot.
            subvolumes = {
              "/root" = {
                mountpoint = "/";
                mountOptions = ["compress=zstd" "noatime"];
              };
              "/home" = {
                mountpoint = "/home";
                mountOptions = ["compress=zstd" "noatime"];
              };
              "/nix" = {
                mountpoint = "/nix";
                mountOptions = ["compress=zstd" "noatime"];
              };
            };
          };
        };
      };
    };
  };

  # The WD SSD: bulk space, e.g. the Steam library once this is a desktop.
  # nofail, so a dead second disk does not stop the box from booting.
  disko.devices.disk.data = {
    type = "disk";
    device = "/dev/disk/by-id/ata-WDC_WDS240G2G0B-00EPW0_191326806649";
    content = {
      type = "gpt";
      partitions.data = {
        size = "100%";
        content = {
          type = "btrfs";
          extraArgs = ["-f"];
          subvolumes."/data" = {
            mountpoint = "/data";
            mountOptions = ["compress=zstd" "noatime" "nofail"];
          };
        };
      };
    };
  };
}
