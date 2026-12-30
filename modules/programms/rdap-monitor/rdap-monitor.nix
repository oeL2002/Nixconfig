# Daily RDAP watch on joehr.ch, alerting by email.
#
# Why RDAP status and not expiry: .ch RDAP has no expiry date. A domain that is
# not renewed leaves "active" and spends 40 days in SWITCH's quarantine before
# release, so a status change is the earliest warning there is.
#
# Once a day, because SWITCH's RDAP AUP forbids high-frequency polling. The
# logic and the mocked-response tests are in rdap_monitor.py; `--test` also
# runs as the `rdap-monitor-test` flake check.
#
# Mail goes out through the assistant's PurelyMail login (from assistant@johr.ch,
# a separate domain, so alerts survive a lapse of the watched one). The
# recipient is its own secret, also outside the watched domain, and out of
# this public repo.
{
  config,
  pkgs,
  ...
}: let
  domain = "joehr.ch";
  stateDir = "/var/lib/rdap-monitor";

  # Observed 2026-12-21. Used only when there is no state file yet, so a change
  # between that day and the first run on a host still alerts.
  baseline = {
    status = ["active"];
    registrar = "Infomaniak Network SA";
    nameservers = ["ns25.kreativmedia.ch" "ns26.kreativmedia.ch"];
  };

  package = pkgs.callPackage ./package.nix {};
in {
  age.secrets = {
    # Same file assistant.nix declares; identical definitions merge.
    migadu-smtp.file = ../../../secrets/migadu-smtp.env.age;
    rdap-monitor-mail-to.file = ../../../secrets/rdap-monitor-mail-to.age;
  };

  users.users.rdap-monitor = {
    isSystemUser = true;
    group = "rdap-monitor";
  };
  users.groups.rdap-monitor = {};

  # The dedup state: without it every reboot would re-alert a standing change.
  environment.persistence."/persist".directories = [
    {
      directory = stateDir;
      user = "rdap-monitor";
      group = "rdap-monitor";
      mode = "0700";
    }
  ];

  systemd.services.rdap-monitor = {
    description = "RDAP check of ${domain}";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    environment = {
      SMTP_HOST = "smtp.purelymail.com";
      SMTP_PORT = "465"; # implicit TLS
    };
    serviceConfig = {
      Type = "oneshot";
      User = "rdap-monitor";
      Group = "rdap-monitor";
      LoadCredential = [
        "smtp.env:${config.age.secrets.migadu-smtp.path}"
        "mail-to:${config.age.secrets.rdap-monitor-mail-to.path}"
      ];
      ExecStart = "${package}/bin/rdap-monitor --domain ${domain} --state ${stateDir}/state.json --baseline ${pkgs.lib.escapeShellArg (builtins.toJSON baseline)}";

      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      ReadWritePaths = [stateDir];
    };
  };

  systemd.timers.rdap-monitor = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "1h";
      # A locked box after a power cut misses its window; run once on return.
      Persistent = true;
    };
  };
}
