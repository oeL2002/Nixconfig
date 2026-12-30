#!/usr/bin/env bash
# Install a server from this flake onto a machine over SSH. ERASES ITS DISK.
#
#   scripts/install-server.sh <Host> <ssh-target>
#   scripts/install-server.sh EliteDesk2 leo@192.168.1.240
#
# <ssh-target> is whatever Linux the machine runs now (root, or a user with
# passwordless sudo), or a nixos-anywhere installer it is already sitting in.
#
# The same steps docs/servers.md describes, as a script rather than a block to
# paste: a pasted block that half-runs is how a disk gets formatted with a
# missing key. What this adds over the block:
#
#   * every secret is checked by content before anything touches the disk
#   * you type the host name to confirm the wipe
#   * the address change after kexec is handled: the installer sends a
#     different DHCP client-id, may get a different lease, and plain
#     nixos-anywhere waits on the old address forever. So kexec runs as its own
#     phase and the script asks whether the address is fixed (static IP or DHCP
#     reservation). If yes it waits there; if no you type the new address. No
#     login on the router is needed or used.
set -euo pipefail
# set -e otherwise exits without a word, which mid-install reads as "done".
trap 'echo "ABORT: line $LINENO: \"$BASH_COMMAND\" failed" >&2' ERR

# -n everywhere: an ssh that reads stdin swallows what is typed at the
# confirmation prompt below.
ssh_opts=(-n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)

die() {
  echo "ABORT: $*" >&2
  exit 1
}

[ $# -eq 2 ] || die "usage: $0 <Host> <ssh-target>, e.g. $0 EliteDesk2 leo@192.168.1.240"
host=$1
target=$2
h=$(printf '%s' "$host" | tr A-Z a-z)

cd "$(git rev-parse --show-toplevel)"
[ -f "hosts/$host/disko.nix" ] || die "no hosts/$host/disko.nix"
# Both properties are read off the host's disko.nix, the file disko formats
# from, so the script cannot disagree with it:
#   encrypted   a passwordFile (profiles/luks.nix). Without it there is no
#               passphrase to format with and no initrd key to unlock with.
#   impermanent a /persist subvolume (profiles/impermanence.nix). Decides where
#               the agenix identity goes, the same path age.identityPaths reads.
if grep -q 'passwordFile' "hosts/$host/disko.nix"; then
  encrypted=1
  # Must match --disk-encryption-keys below character for character, or the
  # install dies at luksFormat after the old system is already gone.
  grep -q 'passwordFile = "/tmp/luks-passphrase";' "hosts/$host/disko.nix" ||
    die "hosts/$host/disko.nix: passwordFile is not /tmp/luks-passphrase"
else
  encrypted=0
fi
if grep -q '"/persist"' "hosts/$host/disko.nix"; then
  idpath=persist/etc/agenix/identity
else
  idpath=etc/agenix/identity
fi

ssh "${ssh_opts[@]}" "$target" true || die "cannot ssh to $target"

d=$(mktemp -d)
kexec_pid=
# Kill the background kexec phase too. A non-interactive bash starts
# background jobs with SIGINT ignored, so Ctrl-C alone leaves it running,
# polling the old address forever. The INT/TERM traps make sure EXIT runs.
trap 'rm -rf "$d"; [ -z "$kexec_pid" ] || kill "$kexec_pid" 2>/dev/null' EXIT
trap 'exit 130' INT TERM

# --- secrets -----------------------------------------------------------------
mkdir -p "$d/files/$(dirname "$idpath")"
# Assignments, not printf "$(bw ...)": under set -e a failing `bw get` in an
# assignment stops the script, inside printf's arguments it does not.
BW_SESSION=$(bw unlock --raw)
export BW_SESSION
bw sync >/dev/null

identity=$(bw get notes nixconfig-agenix-identity) ||
  die "Bitwarden item nixconfig-agenix-identity not found"
if [ "$encrypted" = 1 ]; then
  hostkey=$(bw get item "$h-initrd-hostkey" | jq -r '.sshKey.privateKey // empty') ||
    die "Bitwarden item $h-initrd-hostkey not found"
  luks=$(bw get password "$h-luks") ||
    die "Bitwarden item $h-luks not found"
fi

# printf: an OpenSSH private key must end in exactly one newline, and $( )
# strips them all. --disk-encryption-keys sends the file byte for byte, so the
# passphrase file gets no newline.
umask 077
printf '%s\n' "$identity" >"$d/files/$idpath"
grep -q '^AGE-SECRET-KEY-' "$d/files/$idpath" ||
  die "nixconfig-agenix-identity is not an age secret key"
na_secrets=(--extra-files "$d/files")

if [ "$encrypted" = 1 ]; then
  mkdir -p "$d/files/persist/initrd"
  printf '%s\n' "$hostkey" >"$d/files/persist/initrd/ssh_host_ed25519_key"
  printf '%s' "$luks" >"$d/luks"

  ssh-keygen -y -f "$d/files/persist/initrd/ssh_host_ed25519_key" >/dev/null ||
    die "$h-initrd-hostkey is not a valid SSH private key"
  [ -s "$d/luks" ] || die "$h-luks is empty"

  na_secrets+=(--disk-encryption-keys /tmp/luks-passphrase "$d/luks")
fi

# --- confirm -------------------------------------------------------------------
# Every disk the host declares; Ryzen1600X has two.
echo
echo "About to ERASE:"
grep -o '/dev/disk/by-id/[^"]*' "hosts/$host/disko.nix" | sed 's/^/  /'
if [ "$encrypted" = 1 ]; then
  echo "Encryption: LUKS (passwordFile in hosts/$host/disko.nix)"
else
  echo "Encryption: none (no passwordFile in hosts/$host/disko.nix)"
fi
echo "on $target and install $host."
read -rp "Type the host name ($host) to continue: " answer || die "not confirmed"
[ "$answer" = "$host" ] || die "not confirmed"

na=$(nix build --no-link --print-out-paths github:nix-community/nixos-anywhere)/bin/nixos-anywhere

# Never try root on the old system. It refuses root, and OpenSSH's
# PerSourcePenalties answers repeated failed logins by dropping every new
# connection from this machine for a while -- nixos-anywhere's included. A
# refused connection is not a failed login, so root is only tried where the old
# system can no longer answer.
#
# Not by host key: the kexec image copies the old system's /etc/ssh host keys
# into the installer, so both present the same key.
is_installer() {
  [ "$(ssh "${ssh_opts[@]}" "root@$1" hostname 2>/dev/null)" = nixos-installer ]
}

port22_open() {
  timeout 3 bash -c "exec 3<>/dev/tcp/$1/22" 2>/dev/null
}

# A clean exit is fine (the address did not move). Only a failure before kexec
# stops here.
kexec_check() {
  if [ -n "$kexec_pid" ] && ! kill -0 "$kexec_pid" 2>/dev/null; then
    rc=0
    wait "$kexec_pid" || rc=$?
    kexec_pid=
    [ "$rc" -eq 0 ] || die "kexec phase failed (exit $rc), disk untouched"
  fi
}

# --- phase 1: kexec ------------------------------------------------------------
addr=${target#*@}
# Through the login that is known to work, so this costs no failed attempt.
if [ "$(ssh "${ssh_opts[@]}" "$target" hostname)" = nixos-installer ]; then
  echo "== $addr is already the installer, skipping kexec"
else
  # The NIC carrying the default route is the one the installer will DHCP on.
  mac=$(ssh "${ssh_opts[@]}" "$target" \
    'cat /sys/class/net/$(ip route show default | awk "{print \$5; exit}")/address')
  # Asked before kexec, while nothing has changed yet.
  read -rp "Does $addr keep its address after kexec (static IP or DHCP reservation for $mac)? [y/N] " static ||
    static=

  echo "== kexec into the installer (MAC $mac)"
  "$na" --phases kexec --flake ".#$host" --target-host "$target" &
  kexec_pid=$!

  if [ "$static" = y ] || [ "$static" = Y ]; then
    # Down first, then up as the installer: until port 22 has closed once,
    # whatever answers there is still the old system.
    down=0
    found=0
    for _ in $(seq 120); do
      sleep 5
      kexec_check
      if [ "$down" = 0 ]; then
        if ! port22_open "$addr"; then
          down=1
          echo "== old system is gone, waiting for the installer at $addr"
        fi
      elif is_installer "$addr"; then
        found=1
        break
      fi
    done
    [ "$found" = 1 ] || die "installer did not appear at $addr within 10 min, disk untouched"
  else
    echo "== find the installer's new address by MAC $mac (router web UI, ip neigh, ...)"
    while :; do
      read -rp "Installer IP: " addr || die "no address given, disk untouched"
      kexec_check
      is_installer "$addr" && break
      echo "$addr does not answer as nixos-installer (yet); try again."
    done
  fi

  # Still running means still waiting on the old address, which is all it
  # would ever do now.
  if [ -n "$kexec_pid" ]; then
    kill "$kexec_pid" 2>/dev/null || true
    wait "$kexec_pid" 2>/dev/null || true
    kexec_pid=
  fi
  echo "== installer is up at $addr"
fi

# --- phase 2: format, install, reboot ------------------------------------------
# disko clears the partition table but not the filesystem signatures inside the
# old partitions. A new partition starting where an old one did then still
# shows the old filesystem, disko skips its mkfs, and the install fails or
# builds on stale data (Ryzen1600X: an old ext4 signature in the new ESP). The
# disks are confirmed for erasure above, so clear every partition on them.
echo "== clearing old filesystem signatures"
for disk in $(grep -o '/dev/disk/by-id/[^"]*' "hosts/$host/disko.nix"); do
  ssh "${ssh_opts[@]}" "root@$addr" \
    "lsblk -lnpo NAME,TYPE '$disk' | awk '\$2==\"part\" {print \$1}' | xargs -r wipefs -a"
done

"$na" --phases disko,install,reboot --flake ".#$host" --target-host "root@$addr" \
  "${na_secrets[@]}"

echo
if [ "$encrypted" = 1 ]; then
  echo "Done. Unlock:  ssh -p 2222 root@$host.lan"
  echo "Then approve the device in the Tailscale admin console, and: deploy .#$host"
else
  echo "Done. Once it has booted:  ssh leo@$host.lan"
fi
