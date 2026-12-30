# Secrets

agenix. Encrypted files live in `secrets/`, recipients in `secrets/secrets.nix`,
and each host decrypts with the SSH key it already has.

## Why agenix and not sops-nix

Every secret this repo has or wants is "one opaque file dropped at a path" — an
env file for the Zotero MCP, and later a wifi PSK file, a `hashedPasswordFile`,
the mailserver password that `modules/programms/mailserver/mailserver.nix:24`
still marks `# FILL IN`. That is agenix's whole model, and it costs no
`.sops.yaml`, no YAML, and no `ssh-to-age` conversion — the recipients are the
SSH public keys verbatim.

sops-nix would win if a secret ever has to be *rendered into* a config file
alongside plaintext (it has templates), or if one file should hold many secrets
with the keys readable in `git diff`. Neither applies yet.

The original WSL and thesis hosts already have a passphrase-less
`~/.ssh/id_ed25519`, which is exactly what `age.identityPaths` defaults to on
the home-manager module. Android provisions its decryption identity
during host setup; see `docs/nix-on-droid.md`. If it uses a new key,
follow the recipient and re-encryption steps below before using Zotero.

## Layout

| Path | What |
|---|---|
| `secrets/secrets.nix` | recipient rules — which keys can decrypt what |
| `secrets/*.age` | the encrypted files, committed |
| `$XDG_RUNTIME_DIR/agenix/<name>` | decrypted on a **home-manager** host, 0400, rewritten on every switch and at login |
| `~/.local/state/agenix/<name>` | decrypted on **Android**, 0400, on disk, rewritten on every switch |
| `/run/agenix/<name>` | decrypted on a **NixOS** host, 0400, rewritten on every switch |

The two halves work differently, and the NixOS one is simpler: there, agenix is
a system activation script, so secrets are in place before any service starts
and `config.age.secrets.<name>.path` is what a module points a `passwordFile`
at. No user session is involved.

On the standalone home-manager hosts, decryption runs in a **systemd user
service** (`agenix.service`), not in the
activation script, so it does not care that `XDG_RUNTIME_DIR` is unset for
`ssh host cmd` — systemd sets it for the unit. home-manager's `sd-switch`
starts that unit on every switch (a `Type=oneshot` with `RemainAfterExit=no` is
always inactive, so it counts as not running), so a new or re-encrypted secret
lands without a manual restart. The WSL and thesis hosts have running user
sessions.

Android has no systemd, so `hosts/Android/home.nix` runs the same script from
Home Manager's activation, and only then. It also has no tmpfs to decrypt into:
the plaintext stays in the app's private storage between switches.

## Editing

The CLI comes from the devShell, so `direnv` has it inside this repo and
nowhere else. It reads `./secrets.nix` from the working directory:

```sh
cd secrets
agenix -e zotero-mcp.env.age          # create or edit, in $EDITOR
agenix -d zotero-mcp.env.age          # print to stdout, changes nothing
agenix --rekey                        # after editing the recipient list
```

Then `git add secrets/*.age` **before** any `nix` command — flakes only see
tracked files.

**`$EDITOR` must be set for an interactive edit.** `bin/agenix` runs under
`set -Eeuo pipefail` and expands `$EDITOR` unquoted (`bin/agenix:169`), so with
a tty and no `EDITOR` it dies with `EDITOR: unbound variable` before it writes
anything. Either name one, `EDITOR=nvim agenix -e f.age`, or pipe — a pipe needs
no editor at all, because agenix supplies `cp -- /dev/stdin` itself when stdin
is not a tty:

```sh
read -rs "token?CLAUDE_CODE_OAUTH_TOKEN: "   # not a command line, so not in history
printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\n' "$token" | agenix -e claude-oauth-token.age
unset token
```

That also creates a file that does not exist yet: `decrypt` skips a missing
file (`bin/agenix:133`) instead of failing.

**`-d` is the way to look at a secret.** `EDITOR=cat agenix -e` does not work:
when stdin is not a tty agenix overrides `$EDITOR` to `cp -- /dev/stdin`
(`bin/agenix:167`), so that reads empty stdin and silently re-encrypts the file
as empty. Non-interactive writes are a pipe: `agenix -e f.age < plaintext`.

## Adding a host

Which steps you need depends on what kind of host it is, and the difference is
the point of the fleet identity below.

**A home-manager host** (WSL, thesis box, Android) contributes its
**user** key, `~/.ssh/id_ed25519.pub`:

1. Append it to the `let` block in `secrets/secrets.nix` and add it to the
   relevant `publicKeys` lists.
2. `cd secrets && agenix --rekey` from a machine that can already decrypt.
3. Commit both the rules file and the re-encrypted `.age` files.

Until step 2 lands, that host cannot decrypt: `agenix.service` fails (on Android,
the switch prints a warning) and the
Zotero MCP server exits at startup. That is deliberate — see the wrapper note in
`docs/claude-code.md`. Claude Code is the quiet one: with no token it simply
falls back to its `/login` state.

**A NixOS server needs none of that.** It decrypts with the shared `fleet`
identity, which is already a recipient on every server secret, so adding one
requires **no change to `secrets.nix` and no rekey**. Place the identity on the
box at install time and it works on first boot.

One decrypt failure stops the rest. The unit runs a single script under
`set -euo pipefail` over `builtins.attrValues config.age.secrets`, i.e. in
attribute-name order, so `claude-oauth-token.age` is attempted before
`zotero-mcp.env.age` and a failure on the first leaves the second undecrypted
and the generation symlink unchanged.

**Every `let` binding in `secrets.nix` must be used.** `deadnix` runs in
pre-commit and fails the commit on an unused one, so do not add a name or an
empty `systems = []` ahead of the secret that needs it.

## The fleet identity, and why servers do not use their host key

This section used to be called "Not covered yet: NixOS and impermanence" and
correctly predicted the trap:

> the decryption key lives in what gets wiped. agenix decrypts with
> `/etc/ssh/ssh_host_ed25519_key`; erase `/etc` and it is regenerated as a
> *different* key, and every secret encrypted to the old one is dead

That is real, and persisting `/etc/ssh/ssh_host_*` with `neededForBoot = true`
does fix it — `modules/profiles/impermanence.nix` puts sshd's host keys in
`/persist/etc/ssh`, and `hosts/T430/disko.nix` marks `/persist` as
`neededForBoot`.

But a second problem sits behind it: with per-host keys, **a new host cannot
decrypt until the repo has been rekeyed for it**, which forces this order on
every install — generate key, add pubkey here, `agenix --rekey`, commit, *then*
install. Get it wrong and the box's first boot fails to decrypt anything.

So servers decrypt with a **shared native age identity** instead:

```nix
# modules/profiles/impermanence.nix
age.identityPaths = [
  "/persist/etc/agenix/identity"            # shared, fleet-wide
  "/persist/etc/ssh/ssh_host_ed25519_key"   # per-host, for scoped secrets
];
```

| | Per-host keys | Shared `fleet` identity |
|---|---|---|
| Adding a server | edit `secrets.nix`, rekey, commit, *then* install | place the file, install |
| Repo change to add a server | **yes, every time** | **none** |
| First boot before the rekey lands | fails to decrypt | works |
| Regenerating sshd's host key | **silently loses every secret** | harmless, unrelated key |

Cost, stated plainly: one key opens every server secret on every server, so a
compromised host gives up all of them, and rotation means replacing it
everywhere. For two servers on one owner's tailnet that separation buys very
little.

**It is not a one-way door.** `agenix` loops over every readable identity rather
than taking the first (`modules/age.nix:106-110`), so a secret that should reach
exactly one machine can be encrypted to that machine's host key and nothing in
the baseline changes. Shared by default, scoped when it matters.

Where the identity lives: generated with `age-keygen`, private half in
Bitwarden, placed at `/persist/etc/agenix/identity` by
`nixos-anywhere --extra-files`. See `docs/servers.md`.

One leftover from the old section still applies: a wiped `/etc` means no
`/etc/shadow`, so `users.mutableUsers = false`. On these servers nobody has a
password at all, so `hashedPasswordFile` is unused — but agenix does order
secret installation before user creation (`users.deps = [ "agenixInstall" ]`),
so it would work if one were ever wanted.

## Bitwarden

**agenix does not change.** The ciphertext stays committed in `secrets/*.age`
and that is what each machine reads at activation. Bitwarden holds a second copy
of the *plaintext*, for a human — readable without a checkout, and the place to
look when rotating.

Three categories, and only the first is what agenix was ever for:

| Secret | In agenix? | Home |
|---|---|---|
| `tailscale-authkey`, `restic-password`, `rclone-gdrive` | **yes** | `secrets/*.age`; Bitwarden keeps a readable copy |
| the shared **age identity** | **no** — it is the key agenix decrypts *with*, so it would be circular | Bitwarden → placed on the box at install |
| the **LUKS passphrase** | **no** — a key stored on the box defeats the encryption | Bitwarden only; typed at unlock |

`bitwarden-cli` and `jq` are in `hosts/UbuntuWSL/home.nix`. The official client
rather than `rbw`: this sits in the path of every secret, so third-party risk is
not worth trading for convenience, and `rbw` lags Bitwarden's own releases —
SSH key items took until `rbw` 1.15.0, long after the feature shipped.

The cost is session handling. `bw` has no agent, so unlock once per shell and
export the token:

```sh
export BW_SESSION=$(bw unlock --raw)
bw sync                                            # refresh the local cache
```

Authoring a secret is then a pipe, the form this file already documents above:

```sh
bw generate --length 40                            # then store it as an item
cd secrets
bw get password t430-restic-repo | agenix -e restic-password.age
```

Which accessor depends on the item type: `bw get password <name>` for a login,
`bw get notes <name>` for a secure note, and `bw get item <name> | jq -r
'.sshKey.privateKey'` for an SSH key.

Rotation is the same three lines: change it in Bitwarden, re-pipe, deploy.

| Bitwarden entry | Item type | Used for |
|---|---|---|
| `nixconfig-agenix-identity` | secure note | the shared age identity, placed at install |
| `t430-luks` | login / note | LUKS passphrase, typed at unlock |
| `t430-initrd-hostkey` | **SSH key** | initrd SSH host key, placed at install |
| `t430-restic-repo` | login / note | restic repository password |
| `t430-tailscale-authkey` | login / note | Tailscale auth key, reusable and pre-approved |

Only the initrd key uses Bitwarden's **SSH key** item type, read back with
`bw get item <name> | jq -r '.sshKey.privateKey'`. The age identity stays a
secure note despite also being a private key: it is an `age` key, not an SSH
key, so the SSH item type cannot hold it.

Bitwarden cannot replace agenix: its vault key comes from your master password,
so it needs a human or a stored credential, and a stored credential on the box
is the same self-defeating move as a stored LUKS key.

## Privacy terms

`secrets/privacy-terms.age` lists words that must never be published in this
repo: one per line, case-insensitive, `#` for comments. The `privacy-terms`
pre-commit hook fails any commit whose files contain one. Add a term without
opening an editor (nvim's undofile would keep a plaintext copy):

```sh
cd secrets
read -rsp 'New term: ' T; echo
{ agenix -d privacy-terms.age; printf '%s\n' "$T"; } | agenix -e privacy-terms.age
unset T
```

The list catches known words only. AGENTS.md's "This repo is public" rules are
what keep new kinds of personal detail out.
