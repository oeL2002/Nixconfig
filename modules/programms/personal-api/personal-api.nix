# The personal services API: Leo's calendar, tasks, memories, activity, reminders,
# gym log and files over HTTP, for any AI agent. The application is the assistant
# repo's `personal-api`; this is the wiring. Contract, tokens, rollback:
# docs/personal-api.md.
#
# It runs on the host beside the assistant because both write one SQLite file. It
# listens on a Unix socket only; the way in from outside is the `gateway` service
# node (../personal-gateway), which gets that socket and nothing else. What needs
# a network or a password runs apart from it: personal-work-calendar and
# personal-mail.
#
# Same user as the assistant and Syncthing, since they share the files. The unit's
# own view keeps them apart: it sees the database directory without the Claude
# login in it, the drive read-only, no other process, and no network.
{
  config,
  lib,
  pkgs,
  ...
}: let
  assistant = config.services.assistant;
  clients = pkgs.writeText "personal-api-clients.json" (builtins.toJSON (import ./clients.nix));

  socketDir = "/run/personal-api";
  icsDir = "/run/personal-work-calendar";
  mailDir = "/cache/personal-mail"; # a copy of the mailbox, so no backup

  # Of /persist, a unit sees only what it binds; this hides the Claude login that
  # sits beside the database.
  databaseOnly = {
    TemporaryFileSystem = "/persist:ro";
    BindPaths = [assistant.stateDir];
    InaccessiblePaths =
      map (p: "-${assistant.stateDir}/${p}") [".claude" ".claude.json" ".cache"];
  };

  hardening = {
    User = "assistant";
    Group = "assistant";
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateDevices = true;
    PrivateTmp = true;
    # Same uid as the assistant, whose environment holds the Claude and mail
    # credentials: without this, /proc/<pid>/environ would show them.
    PrivatePIDs = true;
    ProtectKernelTunables = true;
    ProtectControlGroups = true;
    CapabilityBoundingSet = "";
    NoNewPrivileges = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = ["@system-service" "~@privileged @resources"];
    MemoryDenyWriteExecute = true;
    LockPersonality = true;
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    UMask = "0077";
  };
in {
  age.secrets.calendar-work-ics-url.file = ../../../secrets/calendar-work-ics-url.age;

  systemd = {
    tmpfiles.rules = [
      # Made at boot, before the gateway's container binds it.
      "d ${socketDir} 0711 root root -"
      "d ${mailDir} 0700 assistant assistant -"
    ];

    sockets.personal-api = {
      wantedBy = ["sockets.target"];
      listenStreams = ["${socketDir}/api.sock"];
      # Any local user may connect, because the container's users are unnamed
      # numbers out here. The token decides, not the socket.
      socketConfig.SocketMode = "0666";
    };

    services = {
      personal-api = {
        description = "Personal services API";
        requires = ["personal-api.socket"];
        # Both migrate the database when they start; one after the other.
        after = ["assistant.service"];
        environment = {
          ASSISTANT_DB = "${assistant.stateDir}/assistant.db";
          ASSISTANT_FILES = assistant.filesDir;
          PERSONAL_API_CLIENTS = clients;
          PERSONAL_API_WORK_ICS = "${icsDir}/work.ics";
          PERSONAL_MAIL_DIR = mailDir;
        };
        serviceConfig =
          hardening
          // databaseOnly
          // {
            ExecStart = "${assistant.package}/bin/personal-api";
            Restart = "on-failure";
            RestartSec = 5;

            PrivateNetwork = true;
            RestrictAddressFamilies = ["AF_UNIX"];

            BindReadOnlyPaths = [assistant.filesDir];

            MemoryMax = "512M";
            TasksMax = 128;
          };
      };

      # The only process with the mail password: sends the invites queued in the
      # database, to the one address in its settings, and copies the mailbox to
      # where the API reads it. It listens on nothing.
      personal-mail = {
        description = "Work invites out, mailbox in, for the personal services";
        wantedBy = ["multi-user.target"];
        after = ["assistant.service" "network.target"];
        environment = {
          inherit (config.systemd.services.assistant.environment) ASSISTANT_DB SMTP_HOST SMTP_PORT IMAP_HOST;
          PERSONAL_MAIL_DIR = mailDir;
        };
        serviceConfig =
          hardening
          // databaseOnly
          // {
            ExecStart = "${assistant.package}/bin/personal-mail";
            EnvironmentFile = config.age.secrets.migadu-smtp.path;
            Restart = "always";
            RestartSec = 30;
            ReadWritePaths = [mailDir];
            RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
            MemoryMax = "512M";
            TasksMax = 32;
          };
      };

      # The work calendar, fetched apart so the API needs neither its secret URL
      # nor a network.
      personal-work-calendar = {
        description = "Fetch the work calendar for the personal services API";
        path = [pkgs.curl];
        serviceConfig =
          hardening
          // {
            Type = "oneshot";
            LoadCredential = ["url:${config.age.secrets.calendar-work-ics-url.path}"];
            RuntimeDirectory = baseNameOf icsDir;
            RuntimeDirectoryMode = "0700";
            RuntimeDirectoryPreserve = true;
            TemporaryFileSystem = "/persist:ro";
            RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          };
        # The URL carries a token, so it goes in on stdin, not on the command
        # line. A failed fetch keeps the last good file; the API says how old it is.
        script = ''
          set -euo pipefail
          new=${icsDir}/new
          printf 'url = "%s"\n' "$(cat "$CREDENTIALS_DIRECTORY/url")" \
            | curl --config - --silent --show-error --fail --location --proto '=https' \
                --max-time 60 --max-filesize 20M --output "$new"
          [ "$(head -c 15 "$new")" = "BEGIN:VCALENDAR" ]
          mv "$new" ${icsDir}/work.ics
        '';
      };
    };

    timers.personal-work-calendar = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnActiveSec = "10s";
        OnUnitInactiveSec = "10min";
      };
    };
  };

  # restic copies the live database and its write-ahead log one after the other;
  # a write in between leaves a pair that doesn't match. This copy always does.
  # As the assistant: root would leave root-owned -wal files behind.
  services.restic.backups.gdrive.backupPrepareCommand = let
    db = "${assistant.stateDir}/assistant.db";
  in ''
    ${pkgs.util-linux}/bin/runuser -u assistant -- ${lib.getExe pkgs.sqlite} \
      ${db} ".timeout 30000" ".backup '${db}.backup'" \
      || echo "<3>assistant.db: no clean copy made, backing up the live file only"
  '';
}
