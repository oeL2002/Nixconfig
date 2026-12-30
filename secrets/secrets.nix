# Recipient rules for agenix. Not imported by the flake -- the agenix CLI reads
# it, which is why it must be run from this directory. See docs/secrets.md.
#
# Two kinds of recipient here.
#
# The *user* keys belong to the standalone home-manager hosts, which decrypt
# with ~/.ssh/id_ed25519 because that is what age.identityPaths defaults to on
# the home-manager module.
#
# `fleet` is a native age identity shared by every NixOS server, generated with
# `age-keygen` and kept in Bitwarden. Servers used to be expected to contribute
# their own host key, which meant every new host forced a `secrets.nix` edit, an
# `agenix --rekey` and a commit *before* its first boot -- miss that order and
# the box comes up unable to decrypt anything. One shared identity removes the
# ordering problem: a new server needs no change in this file at all.
#
# The cost is blast radius: this one key opens every secret below on every
# host. modules/profiles/base.nix also lists each host's own SSH host key
# in age.identityPaths, and agenix tries every readable identity, so a secret
# that should reach exactly one machine can be encrypted to that machine's host
# key instead. Shared by default, scoped when it matters.
#
# ubuntuwsl is a recipient on the server secrets too. Without it you cannot
# `agenix -e` them from the WSL box, because editing means decrypting first.
#
# Every binding below has to be referenced: deadnix runs in pre-commit and
# fails the commit on an unused one. Add a name in the commit that first uses
# it, not before.
let
  ubuntuwsl = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDGBh9+ipLdVBINt5gxZz4rCTXvXG6drD8XScrKPU58G";
  solarthesisubuntu = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKUIRK2cH7s+jsBtx2gZiv0+Ws3NOEt9daO4Nsggdf3r";
  androidterminal = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOEYW98Gmz0oinsdClQsjysdX3uBkPXBxLKUxwMzwKsT";
  # leo's ~/.ssh/id_ed25519 on Ryzen1600X, for its home-manager secrets. The
  # host itself decrypts system secrets with `fleet`, like the servers.
  ryzen1600x = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB8t2mWTFD0LnAhJcR3qBBgiq8hxoGCYlY9UuwaDgpqV";

  # Generated with `age-keygen`, private half in Bitwarden, placed on each
  # server at /persist/etc/agenix/identity by nixos-anywhere --extra-files.
  fleet = "age1uwrthhj9aaetz734p949dlxa0vt297495g9jjuvsfkafz5kgndgs2zpv6g";
in {
  "zotero-mcp.env.age".publicKeys = [ubuntuwsl solarthesisubuntu androidterminal ryzen1600x];
  # `CLAUDE_CODE_OAUTH_TOKEN=<claude setup-token output>`, exported by claude.nix
  # on the home-manager hosts and read by the T430 assistant service -- hence
  # `fleet`, so a server can decrypt it. Run `agenix --rekey` after adding it.
  "claude-oauth-token.age".publicKeys = [ubuntuwsl solarthesisubuntu androidterminal ryzen1600x fleet];

  # Telegram bot token (@BotFather) for the T430 assistant service. Create with
  # `agenix -e secrets/telegram-bot-token.age`. ubuntuwsl so it can be edited
  # from the WSL box; fleet so the server can read it.
  "telegram-bot-token.age".publicKeys = [ubuntuwsl fleet];

  # The single Telegram chat id the assistant answers. Encrypted only to keep it
  # out of this public repo; not a credential (chat ids can't be forged).
  "telegram-allowed-chat-id.age".publicKeys = [ubuntuwsl fleet];

  # Published-ICS URL for the work calendar (carries a token). Encrypted to keep
  # it out of this public repo.
  "calendar-work-ics-url.age".publicKeys = [ubuntuwsl fleet];

  # Migadu SMTP details for sending work-calendar invites (iMIP). Three lines:
  #   SMTP_PASSWORD=...        (the real secret)
  #   SMTP_FROM=<sender address>
  #   INVITE_TO=<Leo's work address>
  # Bundled so Leo's work address stays out of this public repo too. fleet so
  # the T430 reads it; ubuntuwsl so it can be edited from WSL.
  "migadu-smtp.env.age".publicKeys = [ubuntuwsl fleet];

  # Where rdap-monitor sends its alerts: one bare address, outside the watched
  # domain. Encrypted only to keep it out of this public repo.
  "rdap-monitor-mail-to.age".publicKeys = [ubuntuwsl fleet];

  # The Minecraft whitelist, [{"name", "uuid"}]. Encrypted only to keep the
  # friends' account names out of this public repo; not a credential.
  "minecraft-whitelist.age".publicKeys = [ubuntuwsl fleet];

  # ChatGPT's bearer token for the personal services API; the other copy is a
  # secret in the ChatGPT Site. No `fleet`: the servers only know its hash, in
  # modules/programms/personal-api/clients.nix. See docs/personal-api.md.
  "personal-gateway-token.age".publicKeys = [ubuntuwsl];

  # A Tailscale OAuth client secret (tskey-client-...), scope Auth Keys, tag
  # tag:service. Read once per install, while BackendState is NeedsLogin;
  # after that /var/lib/tailscale holds the real node key. tailscaled trades it
  # for a single-use auth key, so unlike an auth key it never expires.
  #
  # service-node.nix appends ephemeral=false, because an ephemeral node is
  # deleted while a server sits locked in its initrd after a power cut, and
  # preauthorized=false, so this secret alone admits nothing: `infra apply`
  # approves the nodes the hosts declare (docs/infra.md).
  #
  # Type the key into `read -rs K`, then `printf '%s' "$K" | agenix -e ...`.
  # Never paste it into a command line, where shell history keeps it.
  "tailscale-authkey.age".publicKeys = [ubuntuwsl fleet];

  # Credentials for `nix run .#infra`, one VAR=value per line. See docs/infra.md.
  #   TAILSCALE_OAUTH_CLIENT_ID=...
  #   TAILSCALE_OAUTH_CLIENT_SECRET=tskey-client-...
  #   INFOMANIAK_TOKEN=...
  #   TF_STATE_PASSPHRASE=...   (also in Bitwarden: it decrypts infra/terraform.tfstate)
  # ubuntuwsl only: tofu runs from the WSL box, and no host needs these.
  "infra.env.age".publicKeys = [ubuntuwsl];

  # Terms that must never appear in this public repo, one per line, matched
  # case-insensitively; lines starting with # are comments. Read by the
  # privacy-terms pre-commit hook. Every machine you commit from.
  "privacy-terms.age".publicKeys = [ubuntuwsl solarthesisubuntu androidterminal ryzen1600x];

  # restic repository password. Lose this and the backups are unreadable --
  # there is no recovery path, which is exactly why it also lives in Bitwarden.
  "restic-password.age".publicKeys = [ubuntuwsl fleet];

  # A whole rclone.conf, holding the Google Drive OAuth token. Make your own
  # OAuth client ID first; rclone's built-in one is shared by every rclone user
  # and is rate-limited into uselessness.
  "rclone-gdrive.age".publicKeys = [ubuntuwsl fleet];

  # leo's login password on the desktops, one `mkpasswd -m yescrypt` line,
  # read by profiles/desktop.nix. A hash, but a crackable one, so encrypted.
  "leo-password.age".publicKeys = [ubuntuwsl fleet];
}
