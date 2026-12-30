# Android with Nix-on-Droid

`nixOnDroidConfigurations.Android` configures the
[Nix-on-Droid](https://github.com/nix-community/nix-on-droid) app: a terminal
that runs Nix as an ordinary Android app, using proot instead of a VM or root.
It replaces the earlier `droid@AndroidTerminal` host, which was Home Manager
inside the Debian VM of Android's Terminal app.

| | Debian VM (before) | Nix-on-Droid (now) |
|---|---|---|
| Base system | Debian, managed by apt | none; Nix provides everything |
| `/etc`, login shell | by hand | `hosts/Android/nix-on-droid.nix` |
| Kernel | its own, with systemd | Android's, no systemd, no root |
| Home | `/home/droid` | `/data/data/com.termux.nix/files/home` |
| User | `droid` | `nix-on-droid` |

## First installation

Nothing carries over from the VM by itself. **Export what you need from it
first**, including `~/.ssh/id_ed25519` if you want to keep that key.

1. Install Nix-on-Droid from F-Droid and open it. Answer `y` when it asks to set
   up with flakes, and let the first generation finish.

2. Provide the agenix key, one of:

   - Put the VM's old private key at `~/.ssh/id_ed25519`, mode 0600. It is
     already the `androidterminal` recipient, so nothing needs re-encrypting.
   - Make a new one with `nix shell nixpkgs#openssh -c ssh-keygen -t ed25519`.
     Then replace the `androidterminal` value in `secrets/secrets.nix` and rekey
     from an authorized machine; see `docs/secrets.md`.

   Without a key the switch still succeeds, with a warning. Claude then falls
   back to `/login` and Zotero does not start.

3. Clone this private repo. Keep it in the app's home, not in shared storage,
   which does not support symlinks or permissions.

   ```sh
   export NIX_CONFIG='experimental-features = nix-command flakes'
   nix shell nixpkgs#git nixpkgs#gh
   gh auth login --web --git-protocol https
   gh auth setup-git
   mkdir -p ~/Repos && cd ~/Repos
   gh repo clone oeL2002/Nixconfig && cd Nixconfig
   ```

4. Switch, then close every session and reopen the app. A new proot or login
   script is only installed when no session is running.

   ```sh
   nix-on-droid switch --flake .#Android
   ```

## Applying changes

```sh
hms .#Android          # alias here for `nix-on-droid switch --flake`
nix-on-droid rollback  # previous generation
```

Clashing dotfiles are moved to `*.hm-bak`, clashing `/etc` files to `*.bak`. If
Zsh is missing the app falls back to Bash; if login itself breaks, use the app's
rescue shell.

`checks.aarch64-linux.Android` covers the packages, `/etc` and the Home Manager
generation. `nix flake check --no-build --all-systems` evaluates it from x86.
It leaves out the final activation package, which refers to a prebuilt proot
and so only evaluates with `--impure`; `nix-on-droid` passes that itself.

## Check on the phone

Evaluation says nothing about how programs behave under proot. Check:

```sh
printf '%s\n' "$ZSH_VERSION" "$SHELL"
ls -l ~/.local/state/agenix/
readlink -f /etc/codex/managed_config.toml
claude --version && codex --version && agy --version
```

Most likely to fail:

- **Codex's sandbox.** `workspace-write` needs kernel features that Android may
  deny to an app. If commands fail for that reason, do not switch to Full
  Access: it also skips the approval prompts for Zotero (`docs/codex.md`).
- **Playwright.** Headless Chromium under proot is untested here.
- **Background sessions.** Android may kill them. `termux-wake-lock` is
  available through `android-integration` if that becomes a problem.

Sign in per host as before: `claude`, `codex login --device-auth`, `agy`.
