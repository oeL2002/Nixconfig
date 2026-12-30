{
  pkgs,
  modulesPath,
  ...
}: let
  t430Rescue = pkgs.writeShellApplication {
    name = "t430-rescue";
    runtimeInputs = with pkgs; [
      coreutils
      ddrescue
      gnugrep
      openssh
      sshfs
      util-linux
    ];
    text = ''
      source_disk=/dev/disk/by-id/ata-INTEL_SSDSC2BW180A3L_CVCV32750024180EGN
      target_mount=/mnt/recovery
      target_image="$target_mount/t430-intel-ssd.img"
      mapfile="$target_mount/t430-intel-ssd.map"

      if [[ ! -b "$source_disk" ]]; then
        printf 'Source disk not found: %s\n' "$source_disk" >&2
        exit 1
      fi

      if lsblk -nrpo MOUNTPOINTS "$source_disk" | grep -q '[^[:space:]]'; then
        printf 'Refusing to rescue a mounted source disk.\n' >&2
        exit 1
      fi

      if [[ -z "''${SSH_AUTH_SOCK:-}" ]] || ! ssh-add -l >/dev/null 2>&1; then
        printf 'Connect to this ISO with ssh -A after loading your key with ssh-add.\n' >&2
        exit 1
      fi

      mkdir -p "$target_mount"
      if ! mountpoint -q "$target_mount"; then
        sshfs \
          -o reconnect,ServerAliveInterval=15,ServerAliveCountMax=3,IdentityAgent="$SSH_AUTH_SOCK" \
          leo@192.168.1.102:/cache "$target_mount"
      fi

      source_size=$(blockdev --getsize64 "$source_disk")
      target_free=$(df --output=avail -B1 "$target_mount" | tail -n 1)
      if ((target_free < source_size)); then
        printf 'Not enough free space: need %s bytes, have %s.\n' "$source_size" "$target_free" >&2
        exit 1
      fi

      printf 'Source:      '
      lsblk -dno SIZE,MODEL,SERIAL "$source_disk"
      printf 'Destination: EliteDesk1:/cache/t430-intel-ssd.img\n'
      printf 'Mapfile:     EliteDesk1:/cache/t430-intel-ssd.map\n'
      read -r -p 'Start rescue? [y/N] ' answer
      [[ "$answer" == [yY] ]] || exit 1

      ddrescue -n "$source_disk" "$target_image" "$mapfile"
      ddrescue -d -r1 "$source_disk" "$target_image" "$mapfile"
      sync "$mapfile"
    '';
  };
in {
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  console.keyMap = "sg";

  # So the ISO is usable without a monitor: sshd is already on in
  # installation-cd-minimal, but root's password is empty and sshd refuses
  # empty-password logins, so a key is the only way in. Same key as the
  # ubuntuwsl recipient in secrets/secrets.nix -- ~/.ssh/id_ed25519 on the WSL
  # box. Public key, so it is fine in the clear; it grants nothing without the
  # private half.
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDGBh9+ipLdVBINt5gxZz4rCTXvXG6drD8XScrKPU58G"
  ];

  # Authenticate EliteDesk1 before sending the only rescue copy over SSHFS.
  programs.ssh.knownHosts.elitedesk1 = {
    hostNames = ["EliteDesk1" "192.168.1.102"];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPIPLiwsEg62zflSC9LwsJDD6DcaB9JgSsKjRo04PO4P";
  };

  environment.systemPackages = [
    pkgs.btrfs-progs
    pkgs.cryptsetup
    pkgs.ddrescue
    pkgs.gptfdisk
    pkgs.networkmanager
    pkgs.smartmontools
    pkgs.sshfs
    pkgs.util-linux
    t430Rescue
  ];
}
