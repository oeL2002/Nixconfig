# What a desktop gets on top of base.nix: no LUKS, no tmpfs root (see
# mkDesktop in flake.nix), and a password, because a login screen and a
# screen lock need one. Servers have none: SSH keys only.
{
  config,
  lib,
  pkgs,
  ...
}: {
  # Service modules name what must survive a wiped root next to the service
  # (tailscale.nix, assistant.nix). A desktop's root is a disk, so everything
  # survives already: accept those entries and do nothing with them, rather
  # than make every service module ask whether impermanence is loaded.
  options.environment.persistence = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    default = {};
    description = "Ignored on a desktop: the root filesystem persists. See profiles/impermanence.nix.";
  };

  config = {
    # A desktop shows local time; servers stay on UTC (base.nix).
    time.timeZone = "Europe/Zurich";

    # One line, a `mkpasswd -m yescrypt` hash. agenix decrypts it before the
    # users activation step runs (agenix modules/age.nix), so it is there in
    # time. sudo stays passwordless (base.nix); this is for SDDM and the lock.
    age.secrets.leo-password.file = ../../secrets/leo-password.age;

    users = {
      users.leo = {
        hashedPasswordFile = config.age.secrets.leo-password.path;
        extraGroups = ["networkmanager"];
      };

      # With mutable users, hashedPasswordFile applies only when the user is
      # first created, and leo already exists. Immutable, the file wins on
      # every activation, so the password is the secret and nothing else --
      # same setting the servers get from impermanence.nix. If the secret
      # fails to decrypt, leo has no password and SSH keys still work.
      mutableUsers = false;
    };

    # Wi-Fi and the Plasma network applet both need NetworkManager; the
    # servers' dhcpcd drives neither. Wired ports still get DHCP, and
    # NetworkManager turns networking.useDHCP (dhcpcd) off on its own.
    networking.networkmanager.enable = true;

    # English UI, Swiss paper and units: without LC_PAPER every print job
    # defaults to US Letter. Number and time formats stay en_US so scripts
    # and the pipeline parse the same output as on the other hosts; Plasma
    # has its own per-user format settings for the GUI.
    i18n.extraLocaleSettings = {
      LC_PAPER = "de_CH.UTF-8";
      LC_MEASUREMENT = "de_CH.UTF-8";
    };

    services = {
      # Printing, and mDNS so network printers (and other .local hosts) are
      # found without typing an address. Plasma adds its printer settings
      # page when CUPS is on.
      printing.enable = true;
      avahi = {
        enable = true;
        nssmdns4 = true;
      };

      # Disk health. A desktop's disks hold state with no restic backup yet,
      # so a dying SSD should show up in the journal before it is dead.
      smartd.enable = true;
    };

    # The default set has no CJK, so Asian text in games, Steam and the web
    # renders as boxes.
    fonts.packages = with pkgs; [
      noto-fonts
      noto-fonts-cjk-sans
    ];

    # Prebuilt Linux binaries that expect /lib64/ld-linux: VS Code's remote
    # server over SSH, pip wheels, tools fetched by a pipeline. Without this
    # they fail with "No such file or directory".
    programs.nix-ld.enable = true;

    # A desktop's closures are large (Plasma, Steam, LaTeX) and every
    # rebuild leaves the old one behind. Keep a month of generations to
    # roll back to; hard-link identical files.
    nix = {
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 30d";
      };
      optimise.automatic = true;
    };
  };
}
