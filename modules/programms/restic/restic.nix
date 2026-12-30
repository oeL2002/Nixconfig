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
{config, ...}: {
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

    # Setting checkOpts is what switches the check on at all (runCheck defaults
    # to "checkOpts is non-empty"), and it runs in the same service as the
    # backup.
    #
    # --read-data-subset actually re-downloads and verifies stored data, rather
    # than only checking that the index is self-consistent. 2% daily covers the
    # whole repository in roughly seven weeks at a bandwidth cost small enough
    # to ignore. A backup nobody ever reads back is not a backup.
    checkOpts = ["--read-data-subset=2%"];
  };

  # No persistence entry on purpose. The only local state is the cache at
  # /var/cache/restic-backups-gdrive, which systemd creates via CacheDirectory
  # and restic treats as disposable. Persisting it would be actively wrong:
  # /persist is what gets backed up, so the cache would end up inside its own
  # backup and grow every run. It survives across daily runs within one uptime,
  # which is where it matters, and is rebuilt after a reboot.
}
