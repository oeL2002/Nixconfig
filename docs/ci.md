# CI

GitHub Actions, free on this public repo. Two workflows in `.github/workflows`.

## check.yml: every PR and every push to master

| Job | Runner | What | Time |
|---|---|---|---|
| `eval` | x86_64 | `nix flake check --no-build --all-systems`: both architectures evaluate | ~1 min |
| `build` | x86_64 | every `checks.x86_64-linux` except VM tests: all NixOS hosts, both home configs, packages, pre-commit, `infra-validate` | longest |
| `android` | ARM (`ubuntu-24.04-arm`) | the Nix-on-Droid configuration, built natively | |
| `vm-tests` | x86_64 with KVM | `service-node-test`, only if `modules/programms/service-node/` or `flake.lock` changed; always on manual runs and flake updates | |

What it cannot check: anything live. No deploy, no Tailscale, no DNS. CI holds
no secrets, so the `privacy-terms` hook skips there (it runs locally) and
`infra plan` stays a local command.

## flake-update.yml: Mondays 04:00 UTC

1. `nix flake update`, committed to the branch `flake-update` (force-pushed).
2. `check.yml` runs on that branch.
3. Only if every job passes, a PR is opened. A green PR means: every host
   still builds on the new inputs. Merge, then deploy as usual (see
   `docs/servers.md`, and check the deployed generation first).

A failed run opens no PR; GitHub mails the failure. Run it by hand from the
Actions tab ("Run workflow") at any time.

Why the checks run before the PR exists: a PR opened with `GITHUB_TOKEN`
triggers no workflows, so `check.yml` is called directly instead.

## Repo settings it relies on

Set once with `gh api` (Settings → Actions → General):

- Workflow permissions: read-only by default; each job asks for more.
- "Allow GitHub Actions to create and approve pull requests": on, for the
  flake-update PR.

## Pinning

Actions are pinned to a commit, with the tag in a comment. A tag can be moved;
a commit cannot. Bump both together.
