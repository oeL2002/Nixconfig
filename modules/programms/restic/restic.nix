# Off-site backups: restic, pushed to Google Drive through rclone.
#
# Host-agnostic on purpose -- the repository path is keyed off the hostname, so
# every server can take this module as-is and land in its own directory.
#
# Why restic and not borg: borg needs a borg server on the far end or an rclone
# *mount*, and a FUSE mount in the backup path is a failure mode nobody wants
# at 3am. restic speaks rclone natively, so Drive is a first-class target.
#
# Two layers of encryption doing different jobs. LUKS protects the disk if the
# machine is stolen. restic encrypts client-side before upload, so Google
# stores opaque blobs. Neither substitutes for the other.
#
# Setup this module cannot do for you, once, by hand:
#   1. Create your OWN Google OAuth client ID. rclone's built-in one is shared
#      by every rclone user on earth and is rate-limited into uselessness.
#   2. `rclone config` to authorise a remote named `gdrive`.
#   3. Put the resulting rclone.conf into secrets/rclone-gdrive.age.
# See docs/servers.md.
{
  config,
  lib,
  pkgs,
  ...
}: {
  age.secrets = {
    restic-password.file = ../../../secrets/restic-password.age;
    rclone-gdrive.file = ../../../secrets/rclone-gdrive.age;
  };

  services.restic.backups.gdrive = {
    # /persist is the whole backup set, and that is the payoff of the tmpfs
    # root: every piece of state on this machine had to be named to survive a
    # reboot, so the backup scope is already written down. Everything outside
    # it is either in /nix and rebuildable from this flake, or deliberately
    # disposable.
    paths = ["/persist"];

    repository = "rclone:gdrive:backups/${config.networking.hostName}";

    passwordFile = config.age.secrets.restic-password.path;
    rcloneConfigFile = config.age.secrets.rclone-gdrive.path;

    # Creates the repository on the first run instead of failing on a missing
    # one.
    initialize = true;

    timerConfig = {
      OnCalendar = "daily";
      # Spread the start so a fleet does not hit the API at the same second.
      RandomizedDelaySec = "1h";
      # Keep this. An encrypted box sits locked after a power cut, so a missed
      # window is normal here -- Persistent runs it once the machine is back
      # rather than skipping a day silently.
      Persistent = true;
    };

    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];

    # No checkOpts: the module's check is a fixed command line, and the check
    # below needs an argument that changes every day. An empty list also turns
    # the module's own check off (runCheck defaults to "checkOpts is
    # non-empty"), so the repository is not checked twice. The per-service
    # backups inherit this empty list, so the same holds for them.
  };

  # Read every stored byte back, one fixed slice a day.
  #
  # A plain `restic check` reads only the index and metadata. It proves the
  # repository is consistent, not that the stored data still decrypts: a pack
  # the provider lost or corrupted passes it. --read-data-subset downloads
  # data packs and verifies their hashes. A backup nobody reads back is not a
  # backup.
  #
  # Why n/t and not x%: x% draws a fresh random sample on every run, seeded
  # from the clock. At 2% a day, a given pack is still unread after 50 days
  # with probability 0.98^50, about 36%. n/t is deterministic: restic splits
  # the packs into t groups by the first byte of their ID and reads group n.
  # n advances by one per day (days since the epoch, so no jump at New Year),
  # so every pack is read once every t days. t = 64 divides 256, so the groups
  # are equal: 1/64 of the repository a day, all of it every 64 days. A day the
  # machine is off skips that day's group until the next cycle.
  #
  # ExecStartPost runs in the backup's own unit, so it has the same repository,
  # password, rclone config and cache, and runs only after backup and prune
  # succeeded. It is added to every restic backup on the host, so the
  # per-service repositories from service-node.nix are covered too.
  systemd.services = lib.mapAttrs' (name: backup:
    lib.nameValuePair "restic-backups-${name}" {
      serviceConfig.ExecStartPost = [
        (pkgs.writeShellScript "restic-check-${name}" ''
          set -eu
          groups=64
          group=$(( $(${pkgs.coreutils}/bin/date +%s) / 86400 % groups + 1 ))
          exec ${lib.getExe backup.package} check --read-data-subset="$group/$groups"
        '')
      ];
    })
  config.services.restic.backups;

  # No persistence entry on purpose. The only local state is the cache at
  # /var/cache/restic-backups-gdrive, which systemd creates via CacheDirectory
  # and restic treats as disposable. Persisting it would be actively wrong:
  # /persist is what gets backed up, so the cache would end up inside its own
  # backup and grow every run. It survives across daily runs within one uptime,
  # which is where it matters, and is rebuilt after a reboot.
}
