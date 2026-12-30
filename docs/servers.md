# Servers

Three NixOS servers, all built by `mkServer` in `flake.nix`, and built the same
way: tmpfs root, LUKS, remote unlock, no console autologin, restic, tailscale,
a deploy-rs node. **A new server copies this; anything different is a decision
to make, not a default.**

| Host | Hardware | Firmware | Bootloader | Initrd NIC |
|---|---|---|---|---|
| `T430` | ThinkPad, i7-3520M, 7.5 GB, 180 GB SSD | legacy BIOS only | GRUB | `enp0s25`, e1000e |
| `EliteDesk1` | HP EliteDesk 800 G1 SFF, i7-4790, 23 GB, 894 GB SSD, Radeon R7 240 | UEFI (CSM on, unused) | systemd-boot | `eno1`, e1000e |
| `EliteDesk2` | HP EliteDesk 800 G2 SFF, i7-6700, 8 GB, 894 GB SSD, unused igb dual-port card | UEFI | systemd-boot | `eno1`, e1000e |

What is shared, and where it lives:

| Layer | Where | Why there |
|---|---|---|
| sshd, users, sudo, nix settings, firewall | `modules/profiles/base.nix` | applied by `mkServer` and `mkDesktop`, so it cannot be left out |
| **remote unlock**, the LUKS assertion | `modules/profiles/luks.nix` | applied by `mkServer` |
| tmpfs root: `/persist` paths, base persistence, immutable users, `/cache` | `modules/profiles/impermanence.nix` | applied by `mkServer` |
| restic, tailscale | the module list in `flake.nix` | per-host list, identical today |
| disk layout (LUKS named `cryptroot`) | `hosts/<name>/disko.nix` | a disk is hardware |
| bootloader, keymap, NIC driver, GPU | `hosts/<name>/configuration.nix` | hardware |

The bootloader follows the firmware: **BIOS gets GRUB, UEFI gets
systemd-boot.** Both write the initrd SSH key onto `/boot` (see "Disk layout"
below), so the remote unlock is the same on both.

## The threat model

The threat every server defends against is **a burglar who steals the hardware
and does not bring it back**. They have the machine powered off, offline, and
permanently.

Naming the threat matters more than the encryption itself, because it decides
what *not* to build:

| Concern | In scope? | Consequence |
|---|---|---|
| Data read off the stolen disk | **yes, the whole point** | LUKS on root |
| Swap holding paged-out RAM in cleartext | **yes** | swap is encrypted too, random key per boot |
| A stolen tailscale node key reaching the rest of the tailnet | **yes, and underrated** | `/persist` encryption protects the *network*, not just the box |
| Kernel or initrd tampered with, machine returned ("evil maid") | **no** — a thief leaves | `/boot` is plaintext |
| The initrd's SSH host key being readable on `/boot` | **no** | worthless without a live session to intercept |
| Someone using the login prompt | **no** | a thief reads the disk directly |

Two things fall out of that. `/boot` stays unencrypted, which avoids GRUB's
`enableCryptodisk`, a second passphrase prompt on every boot, and a LUKS header
downgraded to PBKDF2. And a console password buys nothing, because a thief does
not log in.

### What encryption costs

**An encrypted server does not come back on its own.** After a power cut it
sits in the initrd waiting for a passphrase. Neither machine has a TPM2 (the
EliteDesk1 has TPM 1.2, which systemd-cryptenroll cannot use), and any key
stored on the machine defeats the encryption.

On `T430` the battery softens this considerably — short outages do not reboot
the box at all. `EliteDesk1` has no battery, so **every power blip means an
unlock**.

## Why no server has console autologin

The baseline gives `wheel` passwordless sudo, so autologin on the console would
be a root shell for anyone at the keyboard.

On a laptop that is a real hole. **The battery means a thief can carry the
machine off while it is still running, with the disk already unlocked.** What
stops them reading it is landing on a login prompt nobody can answer.

On a desktop the same argument is weaker: unplugging `EliteDesk1` cuts its
power, so it arrives at the thief locked. It has no autologin anyway, because
the servers are one standard and this is not a difference worth having.

The accepted cost: **no password and no autologin**, so a failure that breaks
networking means booting the installer ISO from USB. Recoverable, because you
hold the passphrase — just not quick.

## Why `console.keyMap` is per-host

It looks cosmetic. It is not.

`nixos/modules/config/console.nix:187-195` puts `/etc/vconsole.conf` and
`/etc/kbd/keymaps` into the **systemd initrd** and ships
`systemd-vconsole-setup`. So `console.keyMap` is in force **at the LUKS
passphrase prompt**.

Get it wrong and a passphrase containing `y`, `z` or punctuation cannot be
typed at the console keyboard — Swiss German swaps y/z and moves most symbols.
That is a brick, not an annoyance.

> **Keep the passphrase to lowercase letters and digits.** A diceware-style
> phrase types identically on every layout, which makes the whole class of
> problem disappear.

It is also per-host by the layering rule: a keymap describes the keyboard
physically attached to one machine, which is hardware, and hardware belongs to
the host and never to the baseline.

## Disk layout

`hosts/T430/disko.nix`:

```
GPT
├─ EF02   1 M    GRUB's embed area for core.img. Never mounted
├─ ext4   1 G    /boot, PLAINTEXT
├─ swap   8 G    randomEncryption, fresh key every boot
└─ LUKS   rest   → btrfs: /nix, /persist, /tmp
nodev "/"        tmpfs, size=2G, mode=755
```

`hosts/EliteDesk1/disko.nix` is the same apart from the firmware's part: one
1 G vfat ESP mounted at `/boot` replaces the EF02 + ext4 pair, so the LUKS
partition is `sda3` there rather than `sda4`.

No `priority` fields are needed — disko defaults `EF02` to 100 and a `100%`
partition to 9001 (`lib/types/gpt.nix:103`), which produces exactly this order.

Two points that read as bugs and are not:

**disko does not `mkswap` the encrypted swap at install time.** Its `_create`
and `_mount` are skipped when `randomEncryption` is set, and its own `TODO`
comment makes that sound unimplemented. It is correct: `_config` emits
`swapDevices = [{ randomEncryption.enable = true; }]`, and the NixOS swap module
builds the dm-crypt device and runs `mkswap` on **every boot**, which is the
only thing that makes sense for a key that changes each time. The installer just
runs without swap.

**The initrd SSH host key lives on the encrypted volume.** `hostKeys` points at
`/persist/initrd/ssh_host_ed25519_key`, which looks circular. `initrd-ssh.nix`
feeds `hostKeys` into `boot.initrd.secrets`, and the bootloader installer puts
those into an initrd on `/boot`: GRUB appends them (`install-grub.pl:470`),
systemd-boot writes them as an extra initrd (`systemd-boot-builder.py:106`).
At boot the key comes out of the initrd, from the **plaintext** `/boot`. The `/persist` path is read
only at switch time, so each rebuild can re-append it.

## What has to be placed before first boot

Two files, and only two. Both are fetched from Bitwarden at install time and
handed over with `nixos-anywhere --extra-files`.

| File | Why it cannot come from agenix |
|---|---|
| `/persist/etc/agenix/identity` | it **is** the key agenix decrypts with |
| `/persist/initrd/ssh_host_ed25519_key` | read at bootloader-install time, before any activation; `initrd-ssh.nix:220` asserts it exists |

**The system's own SSH host key does not need pre-placing.** Because every
committed secret is encrypted to the shared fleet identity (see
`docs/secrets.md`), decryption does not depend on the host key, so sshd can
simply generate it into `/persist` on first boot.

That is the entire reason for the shared identity. With per-host keys the order
is: generate key, add pubkey to `secrets.nix`, `agenix --rekey`, commit — and
only then install. Get that order wrong and the box boots unable to decrypt
anything.

## Installing a server

Each server has two Bitwarden items of its own, created **before** the
install: `<host>-luks` (a password item; lowercase diceware) and
`<host>-initrd-hostkey` (an SSH key item, ed25519). The host name in them is
lowercase: `t430-luks`, `elitedesk1-initrd-hostkey`.

From the repo root, with the machine running any Linux you can SSH into
(root, or a user with passwordless sudo):

```sh
scripts/install-server.sh EliteDesk2 leo@192.168.1.240
```

It asks for the Bitwarden master password, then for the host name typed back
as confirmation, and nothing else. What it does, in order:

1. fetches the agenix identity, `<host>-initrd-hostkey` and `<host>-luks`
2. checks each by **content** -- an age key, a private key `ssh-keygen` can
   read, a non-empty passphrase -- and stops on the first that fails. A missing
   item would otherwise leave an empty file or jq's `null`: an empty passphrase
   only fails at `luksFormat`, after the old system is gone, and a bad initrd
   key installs fine and then has no remote unlock
3. names the disk it will erase and waits for you to type the host name
4. runs nixos-anywhere's `kexec` phase alone, finds the installer's new address
   on the router by MAC (see below), and runs `disko,install,reboot` against it

It used to be a block to paste. A pasted block that half-runs is how a disk
gets formatted with a missing key, so it is a script now.

Two things the script gets right that a hand-run nixos-anywhere gets wrong,
both learned the hard way.

`--disk-encryption-keys <remote> <local>` takes the **remote** path first, and it
must equal `passwordFile` in `hosts/<host>/disko.nix` **character for character**.
Get it wrong and the install runs happily through partitioning, formats `/boot`,
and only then dies with `cat: /tmp/...: No such file or directory` at
`luksFormat` -- after the old system is already gone.

And `root@`, not `leo@`, once the machine is in the kexec installer: that image
copies your authorised key to root and has no `leo` user.

### When kexec does not work: `--via-reboot`

nixos-anywhere gets into its installer by **kexec**: the old kernel loads the
installer kernel and jumps straight into it, skipping the firmware. That skip
is the point (no USB stick, no console) and also the weakness: whatever the
firmware would reset on a real reboot is still running.

**EliteDesk2 cannot kexec.** On BIOS N01 02.58 it failed 8 of 9 tries, into
the installer and into its own NixOS alike. EFI pstore caught the new kernel's
last words: random memory corruption 0.3-1.5 s in (a general protection fault
in the allocator, NULL dereferences elsewhere), at a different place every
time. Detaching every driver that can write to memory before the jump --
igb, e1000e, xhci, i915, mei_me, audio, even ahci -- did not help, so the
writer is below Linux: the BIOS or the ME. The same failure on another
800 G2 with BIOS 02.63, while one on 02.47 works
([dyegoe/homelab#90](https://github.com/dyegoe/homelab/issues/90)), points at
an HP firmware change after 02.47.

For such a box:

```sh
scripts/install-server.sh EliteDesk2 leo@192.168.1.103 --via-reboot
```

It puts the image nixos-anywhere would kexec into on the ESP as a one-time
systemd-boot entry and reboots through the firmware. The installer then asks
DHCP like any boot, the script finds it by MAC as usual, and the rest of the
install is unchanged. If the installer does not come up, a power-cycle boots
the old system: the entry is one-shot. It needs systemd-boot on the old system
and ~450 MB free on its ESP.

What kexec's `run` adds to the initrd has to be redone by hand, and not
half: the installer's initrd runs `install ssh/ssh_host_* …` and
`cp *.json …` and stops booting, silently and with no network, if either
matches nothing. The first `--via-reboot` try packed only `authorized_keys`
and hung exactly so. The script now packs a fresh host key and a placeholder
`.json`, and adds `panic=30 oops=panic softlockup_panic=1 hardlockup_panic=1`
so a crash reboots into the old system instead of waiting for a power-cycle.

To see what a kexec'd kernel died of, without a screen: kernel Oopses are
written to EFI variables (`efi_pstore`, built into the NixOS kernel), and
`systemd-pstore` moves them to `/var/lib/systemd/pstore` at the next boot.
That is on the tmpfs root, so copy it to `/persist` before rebooting again.

### The target's IP changes mid-install

The kexec image runs systemd-networkd, which sends an RFC 4361 DUID as its DHCP
client identifier instead of the plain MAC-based one the installed system uses.
dnsmasq sees a different client, so it hands out a **different lease** -- same
machine, same NIC, new address. nixos-anywhere keeps polling the old one and
hangs on `Connection timed out` forever.

The script handles this: it reads the NIC's MAC before kexec, then polls the
router's leases for that MAC until one answers as `nixos-installer`. By hand,
find the new address with:

```sh
ssh root@192.168.1.1 'grep -i nixos-installer /tmp/dhcp.leases'
```

and re-run against it, as `root@`. nixos-anywhere detects it is already inside
an installer and skips the kexec phase; so does the script.

Nothing is destroyed before this point -- the disk is untouched until the
"Formatting hard drive with disko" banner, so a hang here is safe to interrupt.

This is not confined to the install. **Every boot stage sends a different
client-id**, so the address moves each time: the initrd uses a networkd DUID,
the booted system uses dhcpcd's MAC-based one. The first install produced four
leases for one machine. Once tailscale is up MagicDNS papers over it -- `T430`
resolves, which is what `deploy.nodes.T430.hostname` relies on -- but that is no
help for the unlock, which happens before tailscale exists. Pin a static lease
on the router keyed on the **MAC**, not the client-id, and the unlock address
stops moving.

Every server has one, on the Turris (`uci show dhcp | grep @host`):

| Host | MAC | Address |
|---|---|---|
| `T430` | `28:D2:44:07:C3:40` | `192.168.1.101` |
| `EliteDesk1` | `EC:B1:D7:39:D2:B7` | `192.168.1.102` |
| `EliteDesk2` | `C8:D3:FF:B5:A8:63` | `192.168.1.103` |

For the unlock, use the **`.lan` name** (or the address), never the bare
name. Two resolvers answer for these hosts, and only one works before unlock:

| Name | Answered by | Gives | At the passphrase prompt |
|---|---|---|---|
| `T430` | Tailscale MagicDNS | the tailnet address | **dead**: tailscaled starts only after unlock |
| `T430.lan` | the Turris, from the reservation (`dns=1`) | `192.168.1.101` | works |

So `ssh -p 2222 root@EliteDesk1.lan`. Note the Turris knows only the `.lan`
form: asking it for a bare `T430` returns NXDOMAIN, which is easy to misread
as "the router has no names".

`nixos-anywhere` kexecs out of whatever Linux is already running on the target,
so a machine that already boots NixOS needs **no USB stick**. A bare machine
needs one trip: build `.#Iso`, write it to a stick, plug in **ethernet** (wired
means zero typing at the console), boot it, and find the address from the
router's DHCP leases.

`--disk-encryption-keys <remote> <local>` puts the passphrase on the installer's
tmpfs at the path `disko.nix` names in `passwordFile`. It never reaches the
installed system.

> Put the LUKS passphrase in Bitwarden **before** installing. There is no
> recovery path without it.

## Unlocking after a power cut

```sh
ssh -p 2222 root@T430.lan            # or EliteDesk1.lan, EliteDesk2.lan; the login asks for the passphrase
```

The `.lan` name, not the bare tailnet name: tailscale does not exist yet in
the initrd (see the table above). If you connect too early and land in a shell, run
`systemd-tty-ask-password-agent` by hand.

Port 2222 rather than 22 on purpose: the initrd presents a different host key
from the booted system, and two keys for one `host:port` is a `known_hosts`
conflict and a frightening warning on every boot.

If that connection fails, the network in the initrd is broken, not the
encryption — type the passphrase at the console keyboard instead, which still
works. `boot.initrd.systemd.network.networks."10-lan"` (in the profile) and the
NIC driver in the host's `boot.initrd.availableKernelModules` are the two things
that have to be right for the remote path to exist at all.

## Deploying

```sh
deploy .#T430
deploy .#EliteDesk1
deploy .#EliteDesk2
```

`magicRollback` is why this is deploy-rs and not `nixos-rebuild --target-host`.
The new generation activates, then the target waits to be confirmed over the
network; if the confirmation cannot arrive — because the change just broke
networking — it reactivates the previous generation unprompted. With no console
autologin on any server, that is the only automatic way back.

It covers **activation**, never **boot**. A kernel or initrd that fails to come
up is still a USB stick.

Until the tailnet is up, override the address: `deploy --hostname <ip> .#<host>`.

## The GPU on EliteDesk1

A Radeon R7 240: Oland, GCN 1.0 ("Southern Islands"), 2 GB DDR3. Its age
decides which compute APIs exist:

| API | Works? | Why |
|---|---|---|
| ROCm / HIP | **no** | ROCm never supported GCN 1.0 |
| OpenCL | yes, Mesa **Rusticl** on radeonsi | `RUSTICL_ENABLE=radeonsi`, set by the host |
| Vulkan compute | yes, Mesa **RADV** | needs `amdgpu`, not `radeon` |

The kernel binds SI cards to the old `radeon` driver by default. RADV does not
run on it, so `hardware.amdgpu.legacySupport.enable` hands the card to
`amdgpu`.

Check after a deploy:

```sh
ssh EliteDesk1 'clinfo -l; vulkaninfo --summary | grep -i devicename'
```

Know its size: 2 GB of slow memory and a modest FP32 rate. For a workload that
fits in 23 GB of RAM, measure it against the i7-4790's eight threads before
assuming the GPU wins.

## Where data goes

Four places on every server, and the folder alone says whether it is backed
up:

| Location | Survives reboot? | Backed up? | For |
|---|---|---|---|
| `/` (tmpfs) | no | no | nothing you care about |
| `/nix` | yes | no — rebuilt from this flake | software |
| `/persist` | yes | **yes, all of it** | real state |
| `/cache` | yes | **no** | anything that can be downloaded again, e.g. the swisstopo DSM |

`/nix`, `/persist`, `/tmp` and `/cache` are btrfs subvolumes on the one LUKS
volume. None has a size: they share the free space and grow and shrink with
their contents. The only limit is the disk, and it is shared — a full `/cache`
also stops `/nix` and `/persist` from growing.

`/cache` is owned by `leo` (a tmpfiles rule in `server.nix`), so jobs write
there without sudo.

**A server installed before `/cache` existed** has no such subvolume, and disko
creates subvolumes only at install time. Create it once, **before** deploying
a config that mounts it — a mount of a missing subvolume fails the boot:

```sh
m=$(mktemp -d); sudo mount -o subvolid=5 /dev/mapper/cryptroot "$m"
sudo btrfs subvolume create "$m/cache"; sudo umount "$m"; rmdir "$m"
# after the deploy, once: the deploy sets the owner before the mount appears
sudo systemd-tmpfiles --create --prefix=/cache
```

T430 and EliteDesk1 both had this done on 2026-11-09.

## Backups

`modules/programms/restic/restic.nix`, pushed to Google Drive through rclone.

**`/persist` is the entire backup set**, and that is the payoff of the tmpfs
root: every piece of state had to be named in order to survive a reboot, so the
backup scope is already written down. Everything else is in `/nix` and
rebuildable from this flake, or deliberately disposable.

Two layers of encryption doing unrelated jobs. LUKS protects the disk if the
machine is stolen. restic encrypts client-side before upload, so Google stores
opaque blobs. Neither substitutes for the other.

One-time setup this cannot do for you:

1. Create your **own** Google OAuth client ID. rclone's built-in one is shared
   by every rclone user and is rate-limited into uselessness.
2. `rclone config`, authorising a remote named `gdrive`.
3. `cd secrets && agenix -e rclone-gdrive.age < ~/.config/rclone/rclone.conf`

### The restore drill

Do this once, now, not after a disaster:

```sh
ssh T430
sudo systemctl start restic-backups-gdrive      # first run initialises the repo
sudo restic-gdrive snapshots                    # wrapper from the module
sudo restic-gdrive restore latest --target /tmp/restore-test --include /persist/var/log
ls /tmp/restore-test/persist/var/log
```

After each backup, `restic check --read-data-subset=n/64` re-downloads and
verifies one sixty-fourth of the stored data. `n` moves on by one each day, so
every pack is read once every 64 days. Verifying the index alone would prove
nothing about the bytes. A random `x%` subset would not do this: it draws a new
sample on every run, so at 2% a day about a third of the packs are still unread
after 50 days. The reasoning is in `restic.nix`.

## When a reboot does not come back

In order of likelihood:

| Symptom | Cause | Fix |
|---|---|---|
| No answer on 2222, no answer on 22 | initrd has no network | passphrase at the console keyboard |
| 2222 answers, 22 never does | unlocked but stage 2 failed | console, or ISO |
| Answers on 22 but services are down | activation problem | `systemctl --failed`, `deploy` the previous generation |
| Nothing at all, no video | bootloader or disk | ISO + `cryptsetup open` |

The ISO path in full: build `.#Iso`, boot it, `cryptsetup open /dev/sda4
cryptroot` (`sda3` on EliteDesk1 and EliteDesk2), `mount -o subvol=/persist /dev/mapper/cryptroot /mnt`, fix, reboot.
The ISO already authorises your SSH key, so you can do the work from the desk
once it has an address.
