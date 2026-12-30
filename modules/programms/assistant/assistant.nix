# Leo's personal assistant: a Telegram bot backed by the Claude Agent SDK, run
# as a system service. The application lives in its own repo and arrives as the
# `assistant` flake input; this module is only the wiring -- a system user, the
# secrets, the one persisted directory, the daemon, and a morning-briefing timer.
#
# The Agent SDK does not call an HTTP API directly: it shells out to the `claude`
# CLI (claudePackage, on the unit's PATH) and authenticates with
# CLAUDE_CODE_OAUTH_TOKEN (secrets/claude-oauth-token.age, rekeyed to `fleet` so a
# server can read it). The other secrets -- the bot token, the allowed chat id,
# and the work-calendar ICS URL -- are bare values delivered as credential files.
# The chat id and the calendar URL are encrypted only to keep them out of this
# public repo; the URL carries a token, the chat id is not a credential at all.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  cfg = config.services.assistant;

  # Shared by the daemon and the briefing one-shot: same user, state, auth, and
  # the preamble that turns credential files into the env vars the app reads.
  commonEnv = {
    ASSISTANT_DB = "${cfg.stateDir}/assistant.db";
    ASSISTANT_FILES = cfg.filesDir; # where Telegram-received files are saved
    HOME = cfg.stateDir; # the claude CLI keeps its own state under HOME
    ANTHROPIC_MODEL = cfg.model; # read by the claude CLI the Agent SDK execs

    # Mail provider (PurelyMail). Not secret -- public hostnames; the mailbox
    # address, recipient, and password live in the migadu-smtp.env secret. Port
    # 465 = implicit TLS, which is what the app's smtplib.SMTP_SSL expects.
    SMTP_HOST = "smtp.purelymail.com";
    SMTP_PORT = "465";
    IMAP_HOST = "imap.purelymail.com";
  };

  commonServiceConfig = {
    User = "assistant";
    Group = "assistant";
    WorkingDirectory = cfg.stateDir;

    # The CLI needs CLAUDE_CODE_OAUTH_TOKEN in the environment; the secret is
    # already `KEY=value`, so EnvironmentFile sets it directly (read by root at
    # unit setup, so the root-only agenix file is fine even as the service drops
    # to the `assistant` user).
    # claude-oauth-token is already `CLAUDE_CODE_OAUTH_TOKEN=...`; the migadu
    # bundle is `SMTP_PASSWORD=/SMTP_FROM=/INVITE_TO=` lines. systemd reads both
    # as literal KEY=value (no shell/variable expansion), so the SMTP password
    # survives whatever characters it contains.
    EnvironmentFile = [
      config.age.secrets.claude-oauth-token.path
      config.age.secrets.migadu-smtp.path
    ];

    # The remaining secrets stay credential files, out of the process env; the
    # preamble below points the app at them. All decrypt to bare values.
    LoadCredential = [
      "telegram-bot-token:${config.age.secrets.telegram-bot-token.path}"
      "telegram-allowed-chat-id:${config.age.secrets.telegram-allowed-chat-id.path}"
      "calendar-work-ics-url:${config.age.secrets.calendar-work-ics-url.path}"
    ];
  };

  # $CREDENTIALS_DIRECTORY is only known at runtime, so the files are wired to
  # env vars here rather than in `environment`.
  # The CLI renders PDF page ranges with pdftoppm (Read with `pages`); small
  # PDFs go to Claude whole and need nothing.
  servicePath = [cfg.claudePackage pkgs.poppler-utils];

  # Prompts fired into the brain on a schedule: `assistant <name>` is a one-shot
  # (assistant/__main__.py JOBS), each with its own timer. Zone explicit: the
  # server runs UTC, the times are Leo's. Persistent, so a window missed while
  # the box was down still fires once on return.
  jobs = {
    briefing = {
      description = "morning briefing";
      onCalendar = "*-*-* 07:30:00 Europe/Zurich";
    };
    weekly = {
      description = "weekly check of next week's work calendar and plan";
      onCalendar = "Sun *-*-* 18:00:00 Europe/Zurich";
    };
  };

  exportsPreamble = ''
    export TELEGRAM_BOT_TOKEN_FILE="$CREDENTIALS_DIRECTORY/telegram-bot-token"
    export TELEGRAM_ALLOWED_CHAT_ID="$(cat "$CREDENTIALS_DIRECTORY/telegram-allowed-chat-id")"
    export CALENDAR_WORK_ICS_URL="$(cat "$CREDENTIALS_DIRECTORY/calendar-work-ics-url")"
  '';
in {
  options.services.assistant = {
    enable = lib.mkEnableOption "Leo's personal assistant (Telegram + Claude Agent SDK)";

    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.assistant.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "inputs.assistant.packages.\${system}.default";
      description = "The assistant application, built by the `assistant` flake input.";
    };

    claudePackage = lib.mkOption {
      type = lib.types.package;
      description = ''
        The Claude Code CLI; the Agent SDK execs its `claude` binary. Unfree, so
        it has no default here -- the host sets it, which keeps the unfree
        decision visible where allowUnfree is granted.
      '';
    };

    model = lib.mkOption {
      type = lib.types.str;
      default = "opus";
      description = ''
        Model for every turn: chat, reminders and the timer jobs. Without it the
        CLI falls back to the account default, which turned out to be Sonnet. An
        alias ("opus", "sonnet") follows the newest model of that family; a full
        id (e.g. "claude-opus-5-5") pins one.
      '';
    };

    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/persist/assistant";
      description = "Persisted state: the SQLite database and the CLI's HOME.";
    };

    filesDir = lib.mkOption {
      type = lib.types.str;
      default = "/persist/files";
      description = ''
        The shared files drive: where files sent over Telegram are saved. The
        syncthing module replicates this folder to Leo's other devices.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # The assistant publishes its plan calendar as an ICS feed on this port. The
    # app binds 0.0.0.0, so the only thing keeping it off the LAN is this line:
    # the port is opened on tailscale0 alone, and the default-deny firewall
    # (profiles/base.nix) blocks it everywhere else. Port must match
    # publish.PLAN_ICS_PORT in the assistant repo.
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [8737];

    age.secrets = {
      claude-oauth-token.file = ../../../secrets/claude-oauth-token.age;
      telegram-bot-token.file = ../../../secrets/telegram-bot-token.age;
      telegram-allowed-chat-id.file = ../../../secrets/telegram-allowed-chat-id.age;
      # Published-ICS URL for the work calendar; carries a token, so it's a secret.
      calendar-work-ics-url.file = ../../../secrets/calendar-work-ics-url.age;
      # Migadu SMTP bundle (password + from/to addresses) for sending work-calendar
      # invites; delivered whole via EnvironmentFile below.
      migadu-smtp.file = ../../../secrets/migadu-smtp.env.age;
    };

    users.users.assistant = {
      isSystemUser = true;
      group = "assistant";
      home = cfg.stateDir;
    };
    users.groups.assistant = {};

    # The only state. Everything else is in /nix (rebuildable) or disposable.
    environment.persistence."/persist".directories = [
      {
        directory = cfg.stateDir;
        user = "assistant";
        group = "assistant";
        mode = "0700";
      }
    ];

    systemd = {
      # The files drive lives on /persist (root-owned), so the assistant user
      # can't create it itself; make it first, owned by the service user.
      tmpfiles.rules = ["d ${cfg.filesDir} 0750 assistant assistant - -"];

      services =
        {
          assistant = {
            description = "Leo's personal assistant";
            wantedBy = ["multi-user.target"];
            # The poll loop retries on connection errors, so ordering after plain
            # network.target is enough -- no wait-online service to provision.
            after = ["network.target"];
            path = servicePath; # `claude` must be on PATH: the SDK execs it
            environment = commonEnv;
            serviceConfig =
              commonServiceConfig
              // {
                Restart = "on-failure";
                RestartSec = "10s";
              };
            script = exportsPreamble + "exec ${cfg.package}/bin/assistant";
          };
        }
        // lib.mapAttrs' (name: job:
          lib.nameValuePair "assistant-${name}" {
            description = "Leo's assistant: ${job.description}";
            after = ["network.target"];
            path = servicePath;
            environment = commonEnv;
            serviceConfig = commonServiceConfig // {Type = "oneshot";};
            script = exportsPreamble + "exec ${cfg.package}/bin/assistant ${name}";
          })
        jobs;

      timers = lib.mapAttrs' (name: job:
        lib.nameValuePair "assistant-${name}" {
          description = "Leo's assistant: ${job.description}";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnCalendar = job.onCalendar;
            Persistent = true;
          };
        })
      jobs;
    };
  };
}
