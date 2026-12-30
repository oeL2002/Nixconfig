# Infra: tailnet and DNS with OpenTofu

What lives outside the hosts, declared in `infra/` and applied with OpenTofu:

| Thing | Provider | File |
|---|---|---|
| Tailnet policy file (ACL, tags, SSH rules, Funnel) | `tailscale/tailscale` (nixpkgs) | `infra/policy.hujson` |
| Tailnet DNS (MagicDNS, nameservers) and settings (approval, key expiry, HTTPS) | `tailscale/tailscale` | `infra/tailscale.nix` |
| DNS zone `johr.ch` (Purelymail mail, GitHub Pages, redirects) | `infomaniak/infomaniak` (packaged in `infra/default.nix`) | `infra/dns.nix`, `infra/zones/johr.ch.nix` |

terranix turns the Nix files into `config.tf.json`. Both providers are built by
Nix and handed to tofu, so `tofu init` never downloads anything.

```sh
nix run .#infra -- plan
nix run .#infra -- apply
nix run .#infra -- dump johr.ch    # live policy, tailnet DNS, settings, devices, zone records
```

Everything after `--` goes to `tofu`, except `dump`. The app runs from any
directory in the repo and works in `infra/`.

## How a run works

1. `agenix -d secrets/infra.env.age` gives the two API credentials and the
   state passphrase, as environment variables. Nothing is written to disk.
2. `infra/config.tf.json` is symlinked to the terranix output.
3. `tofu init`, then `tofu <args>`.

## State

`infra/terraform.tfstate` maps each resource in the config to the real object's
id. It is **committed**, encrypted with OpenTofu's native state encryption
(pbkdf2 → AES-GCM, `enforced`, so tofu refuses to write plain text). It is
public ciphertext, like `secrets/*.age`.

- **Commit it after every `apply`.** An apply from a stale checkout sees
  objects it does not know and tries to create them again.
- **The passphrase is in Bitwarden.** Losing it loses the state, not the
  objects: re-import them with the `import` blocks (see below).
- The backup tofu writes, `terraform.tfstate.backup`, is git-ignored.

## Adopting what already exists

Nothing is created from scratch. The zone and the policy exist, so `import`
blocks adopt them, and the first `plan` should show imports and no changes.

- **Zone**: imported by name; `dns.nix` generates the block.
- **Records**: each record in a zone file carries `importId`, its id at
  Infomaniak from `infra dump`. Remove `importId` after the apply if you like;
  an import block for something already in state is a no-op.
- **Records that are not in a zone file** are left alone. tofu manages only
  what it knows, so a zone can be moved over one record at a time.
- **Policy, tailnet DNS, settings**: singletons, imported by fixed ids in
  `tailscale.nix`. `policy.hujson` is the live policy as `infra dump` printed
  it, comments included.
- **Record shape**: write values in `data` (ip, target, priority, value), not
  the raw `target`. That is the shape the provider reads back; with `target`
  every record shows a diff. Right after an import each record still shows
  `- target -> null`: the provider fills both fields on import, config may set
  only one. The update rewrites identical values.

## Guard rails

- `infomaniak_zone` has `prevent_destroy`. Deleting the zone deletes every
  record in it, mail included; tofu refuses to plan that.
- `tailscale_acl` owns the **whole** policy, and the admin console's policy
  editor is locked (`acls_externally_managed_on`), showing a link to
  `policy.hujson` instead. The API, and so tofu, can still write it. To edit
  in the console in an emergency, set it false and apply first.
- `checks.infra-validate` builds both providers and runs `tofu validate`, so a
  nixpkgs bump that breaks either shows up in `nix flake check`.

## Service node approval

Service nodes join with an OAuth client secret (`secrets/tailscale-authkey.age`:
scope Auth Keys, tag `tag:service`), not preauthorized. `infra/service-nodes.nix`
approves every node named in any host's `serviceNodes`, read from the flake, so
there is no list to keep. Deploy first, then apply.

- Matched by the first label of the MagicDNS name, which Tailscale keeps
  unique, and only if tagged `tag:service`.
- Destroying a `tailscale_device_authorization` only drops it from state; it
  never un-approves a node.
- The join secret does not expire. Revoke it in Trust credentials if it leaks:
  a leaked secret creates nodes that wait for an approval that never comes.

## Gotcha: references in the encryption block

In JSON, `"${x}"` is a template. `method` needs a bare reference,
`"method.aes_gcm.main"`; `keys` takes the template form. `tofu validate` does
not evaluate the encryption block, so the check cannot catch this; `plan` does.

## Bootstrap credentials

These are the one manual step: tofu needs a credential before it can manage
anything. Make them once and put them in `secrets/infra.env.age`.

| Variable | Where to get it | Rights |
|---|---|---|
| `TAILSCALE_OAUTH_CLIENT_ID`, `TAILSCALE_OAUTH_CLIENT_SECRET` | Admin console → Settings → Trust credentials → OAuth | read + write on DNS, Policy File, Devices Core, Feature Settings, Networking Settings. Not Auth Keys: this client does not join nodes |
| `INFOMANIAK_TOKEN` | Manager → profile → API tokens (`manager.infomaniak.com/v3/ng/profile/user/token/list`) | `dns:read`, `dns:write`. Not `domain:*`, which can transfer the domain. Unlimited validity; Infomaniak disables a token unused for a year |
| `TF_STATE_PASSPHRASE` | Bitwarden generator, 40 letters and digits | the file is read as shell `VAR=value`, so no `$ " ' \` or spaces |

An OAuth client secret does not expire; tofu trades it for a one-hour token on
each run.

Pipe the values in rather than using the editor: nvf enables nvim's
`undofile`, which keeps a plaintext copy of whatever agenix opens.

```bash
cd secrets   # inside `nix develop`
read -rsp 'Tailscale client ID: ' TSID; echo
read -rsp 'Tailscale client secret: ' TSSEC; echo
read -rsp 'Infomaniak token: ' IMTOK; echo
read -rsp 'State passphrase: ' PASS; echo
printf 'TAILSCALE_OAUTH_CLIENT_ID=%s\nTAILSCALE_OAUTH_CLIENT_SECRET=%s\nINFOMANIAK_TOKEN=%s\nTF_STATE_PASSPHRASE=%s\n' \
  "$TSID" "$TSSEC" "$IMTOK" "$PASS" | agenix -e infra.env.age
unset TSID TSSEC IMTOK PASS
agenix -d infra.env.age | cut -d= -f1   # the four names, no values
```

## Rebuild after losing the Tailscale account

What can be declared is, so a new tailnet is one `apply` away. The rest is
manual by nature:

| Category | Examples | After the loss |
|---|---|---|
| Tailnet config | policy, tailnet DNS, settings | `infra apply` |
| Bootstrap credential | the OAuth client above | by hand, once |
| Node identities | servers, service containers, laptop, phones, routers | every node rejoins; servers through the join secret, the rest by login |
| Tied to the tailnet's name | `100.x` addresses, `tail961867.ts.net`, the Funnel URL | they change; only `docs/personal-gateway.md` and ChatGPT's action use the name |
| Sharing with friends | Minecraft, the Turris exit node | invites re-sent; the provider cannot declare sharing |

Steps: new account → new OAuth client into `infra.env.age` →
`tofu state rm` the three `tailscale_*` resources (the import blocks then adopt
the new tailnet's singletons) → `infra apply` → new join secret, deploy servers with `/var/lib/tailscale` wiped
→ log in elsewhere → fix the ts.net references → re-share.

## Not covered

- `johr.ch` is delegated to Infomaniak since 2026-12-30, so this zone is live.
  The domain is still registered at GoDaddy, where its nameservers are set by
  hand.
- Routes are approved by hand (Turris and GL-MT3000 exit node, 192.168.8.0/24).
  `autoApprovers` in the policy would declare that; it needs the routers tagged.
