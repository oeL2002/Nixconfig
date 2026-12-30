# Disk layout for T430. One 168 GB SATA disk, legacy BIOS, no UEFI.
#
# by-id, never /dev/sda: sdb is whatever USB stick is plugged in, and
# enumeration order is not promised. A wrong device here reformats the wrong
# disk with no prompt.
#
# Read off the machine. An Intel 330-series 180 GB SSD --
# /sys/block/sda/queue/rotational is 0, which is what justifies the discard
# settings below.
#
# Partition order is left to disko: it gives EF02 priority 100 and a 100%
# partition 9001 (disko lib/types/gpt.nix:103), so this comes out as
# bios, boot, swap, luks regardless of attribute order here.
_: {
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/disk/by-id/ata-INTEL_SSDSC2BW180A3L_CVCV32750024180EGN";
      content = {
        type = "gpt";
        partitions = {
          # GRUB's embed area. BIOS boot needs somewhere to put core.img, and
          # on GPT there is no post-MBR gap to use, so it gets its own
          # partition. Never mounted.
          bios = {
            size = "1M";
            type = "EF02";
          };

          # PLAINTEXT, on purpose. GRUB has to read a kernel and an initrd
          # before anything is unlocked, and the alternative -- GRUB's own
          # cryptodisk support -- costs a second passphrase prompt and needs
          # the LUKS header downgraded to PBKDF2.
          #
          # What this exposes is the kernel, the initrd, and the initrd's
          # throwaway SSH host key. All of it is useless to someone who steals
          # the machine and leaves; it only matters against an attacker who
          # tampers and returns it, which is not the threat here. See
          # docs/servers.md.
          boot = {
            size = "1G";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/boot";
            };
          };

          # Outside the LUKS container, so it carries its own encryption with a
          # key generated fresh at every boot. Not optional: swap holds process
          # memory *and* paged-out tmpfs root, so a plaintext swap partition
          # would hand a stolen disk exactly what the encryption is there to
          # protect.
          #
          # The cost is that hibernation becomes impossible, since nothing can
          # resume from a volume whose key is gone. A server never hibernates.
          #
          # disko does not mkswap this at install time -- its _create and
          # _mount are skipped when randomEncryption is set, which its own TODO
          # comment makes sound broken. It is not: the NixOS swap module builds
          # the dm-crypt device and runs mkswap on every boot, which is the
          # only thing that makes sense for a key that changes each time. The
          # installer simply runs without swap.
          swap = {
            size = "8G";
            content = {
              type = "swap";
              randomEncryption = true;
              # SSD. disko turns this into allowDiscards on the dm-crypt device,
              # and "once" discards the whole area at swapon rather than per page.
              # No confidentiality cost here: the key is discarded at every boot,
              # so there is nothing to be learned from which blocks are in use.
              discardPolicy = "once";
            };
          };

          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "cryptroot";

              # SSD longevity and sustained write speed. The trade is that discard
              # lets someone holding the disk see which blocks are in use, so they
              # learn roughly how full it is. It reveals nothing about content, and
              # the threat here is a burglar reading data, not measuring it.
              settings.allowDiscards = true;

              # passwordFile, not settings.keyFile. passwordFile sets an
              # interactive passphrase, which is what lets a human type it at
              # the initrd prompt or over initrd SSH. settings.keyFile would
              # instead demand that exact file at every boot, which on this box
              # means a key stored next to the thing it unlocks.
              #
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
                  # On disk rather than in the root tmpfs, so a build wanting
                  # several GB of scratch does not spend RAM on it.
                  "/tmp" = {
                    mountpoint = "/tmp";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  # Survives reboots, is NOT backed up: data that can be
                  # downloaded again, like the swisstopo DSM. Outside /persist
                  # on purpose, so /persist stays the whole backup set. No size:
                  # like every subvolume it draws on the shared free space.
                  # See docs/servers.md.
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

    # The point of the exercise: / is RAM and is gone on reboot. 2G rather than
    # the default half of RAM, because there is only 7.5 GB and the services
    # want the rest. mode=755 or sshd and sudo refuse to run on a
    # world-writable /.
    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = ["size=2G" "mode=755"];
    };
  };

  # impermanence bind-mounts out of /persist, and the shared age identity that
  # agenix decrypts with lives there, so it has to be mounted in the initrd
  # rather than in the normal mount ordering.
  fileSystems."/persist".neededForBoot = true;
}
