# Working in this repo

The NixOS hosts list only what they use (servers: `docs/servers.md`), so the
NixOS-form modules under `modules/programms` (steam, vscode, r-studio, ollama,
mailserver, erpnext, `zsh/zsh.nix`) are kept for a future host but reached by no
output — nothing evaluates them, and they will rot silently. Check one against
the current option set before wiring it up.

## This repo is public

Everything committed here is published. Write code and comments for a stranger
to read. Never put in a file, comment, doc or commit message:

- anything about Leo's health, habits, schedule, location or personal life;
- his employer, school, colleagues, clients or thesis, or any detail that
  names them indirectly;
- names, handles or addresses of other people (friends, family);
- why a decision suits Leo personally. Explain the technical reason instead.

A value that must exist but must not be public goes into an agenix secret
(`docs/secrets.md`). Pre-commit enforces part of this: gitleaks and ripsecrets
for credentials, and `privacy-terms`, which fails a commit containing any term
from the encrypted list `secrets/privacy-terms.age`. Add a term there whenever
something new must stay out. The list catches known words only; the rules above
are what keeps new ones out.

## Apply changes

```sh
home-manager switch --flake .#leo@UbuntuWSL          -b hm-bak
home-manager switch --flake .#leo@solarthesisubuntu  -b hm-bak   # on the remote
nix-on-droid switch --flake .#Android                 # on the phone
nix flake check --no-build --all-systems  # evaluate both architectures
nix flake check     # build checks for the current architecture
```

`-b hm-bak` is required, not optional: standalone home-manager has no
`home.backupFileExtension` option, so the flag is the only way to survive a
collision with an existing file.

## Conventions

- One directory per program: `modules/programms/<name>/<name>.nix`, added to the
  `modules` list of each host that wants it, in `flake.nix`. No auto-import, and
  no aggregator module — a host's contents are one list, so the desktop/headless
  difference reads as a diff rather than a subtraction hidden behind an import.
  `hosts/<name>/home.nix` carries only what is genuinely host-specific.
- Secrets are agenix: encrypted files in `secrets/`, recipients in
  `secrets/secrets.nix`, CLI from the devShell. See `docs/secrets.md` — in
  particular, use `agenix -d` to read one; `EDITOR=cat agenix -e` silently
  empties the file.
- `hosts/solarthesisubuntu` is deliberately short: wezterm and latex are
  absent because the box is headless, not because they were forgotten.
- The login shell is `/bin/zsh` on the WSL and thesis hosts — the distro
  package, not the nix profile — set once per machine with `chsh -s /bin/zsh`.
  `/etc/passwd` is root-owned, so standalone home-manager cannot declare it;
  `programs.zsh.enable` only installs zsh and its dotfiles. Point a login shell
  at `~/.nix-profile/bin/zsh` and dropping zsh from the config deletes the
  binary `/etc/passwd` names, locking you out of an SSH-only box.

## Gotchas that have already cost time

- **Flakes only see git-tracked files.** `git add` new files before `nix eval` /
  `nix build`, or they simply do not exist to the evaluator.
- **`${` inside a Nix `''` string is interpolation, not literal text.** Escape
  it as `''${`. An unescaped `${PIPESTATUS[0]}` tries to evaluate `PIPESTATUS`
  as a Nix variable and breaks the build.
- **alejandra rewrites files during pre-commit**, so the first `git commit`
  after adding an unformatted file fails and modifies it. Re-stage and commit
  again.
- Unfree packages need `config.allowUnfree`, set where `pkgs` is built in
  `flake.nix`. `nixpkgs.legacyPackages` cannot carry config, and home-manager's
  `nixpkgs.config` is ignored when `pkgs` is passed in.

## CI

GitHub Actions builds every host, home config and check on each PR and push,
and opens a weekly flake-update PR only when everything passes. See
`docs/ci.md`.

## Service nodes

A service that should move between servers, or be shared on its own, runs in
its own container as its own tailnet node, with its own backup. See
`docs/service-nodes.md` before adding one; slots must never be reused.

## Infra (tailnet and DNS)

The tailnet (policy, DNS, settings) and the Infomaniak DNS zone are OpenTofu, written in Nix
with terranix under `infra/` and run with `nix run .#infra -- plan|apply`. The
encrypted state, `infra/terraform.tfstate`, is committed: commit it after every
apply. See `docs/infra.md`.

## Claude Code

Managed by `modules/programms/claude/claude.nix` on the hosts that list it in
`flake.nix`. See `docs/claude-code.md` for how the layers fit together — in
particular, why `~/.claude/settings.json` is a read-only symlink and `/config`
fails on purpose.

## Codex

Managed by `modules/programms/codex/codex.nix` on the hosts that list it in
`flake.nix`, beside Claude. See `docs/codex.md` for the writable-config sync,
model profiles, approval policy, MCP safeguards, activation steps, and runtime
checks.

## Antigravity CLI

Managed by `modules/programms/antigravity-cli/antigravity-cli.nix` on the hosts
that list it in `flake.nix`. See `docs/antigravity-cli.md` for the read-only settings and
MCP symlinks, MCP safeguards, Ponytail plugin layout, auth behavior, and runtime
checks.

## Android

`Android` is the phone: a Nix-on-Droid configuration, not a standalone Home
Manager one. `hosts/Android/nix-on-droid.nix` is the system half (`/etc`, login
shell, base tools), `hosts/Android/home.nix` the Home Manager half. It reuses
Claude Code, Codex, and Antigravity CLI with Ponytail, Playwright and Zotero.

There is no systemd and no root. A shared module that relies on a systemd user
service does nothing there; `home.nix` runs agenix from activation for that
reason. See `docs/nix-on-droid.md` for bootstrap, keys and what is untested.
