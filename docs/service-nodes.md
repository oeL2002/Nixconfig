# Service nodes

A service node is one service in one NixOS container that is its own tailnet
node. Module: `modules/programms/service-node/service-node.nix`. First user:
`modules/programms/minecraft/minecraft.nix`.

## Why

| Want | How a service node gives it |
|---|---|
| Move a service without clients noticing | Clients use the node name (`minecraft`), not the host. The node key lives in the service's state, so it moves with it. |
| Share one service and nothing else | Sharing the node in Tailscale exposes that container only. No ACL edit needed. |
| Back up and restore one service | Its own restic repo, `gdrive:backups/apps/<name>`. |
| Contain a compromised service | No LAN, no host, no host tailnet identity; root inside is an unprivileged uid outside. Tagged `tag:service`, which the tailnet policy grants nothing as a source, so it reaches no other tailnet device. |

## What the module builds, per service

| Layer | Setting |
|---|---|
| Container | `containers.<name>`, `privateNetwork`, veth `10.233.<slot>.1` (host) / `.2` (container), NAT out |
| Users | `privateUsers = 524288 + slot * 65536`: container uid `u` is host uid `base + u` |
| Tailnet | tailscaled inside, on UDP port `41641 + slot`, TUN allowed, OAuth join secret passed as an nspawn credential (`/run/credentials/@system/tailscale-authkey`) |
| Egress | host `raw` table drops anything from `ve-+` to 10/8, 172.16/12, 192.168/16, 100.64/10, 169.254/16, 224/4, 240/4, and all IPv6. Internet only, plus the Tailscale exception below. |
| DNS | Quad9 and Cloudflare directly; the host's resolvers sit behind the egress block |
| Secrets | `credentials.<id> = <host path>`, passed with `--load-credential`; inside at `/run/credentials/@system/<id>`, root-only. A service takes it with `LoadCredential`. The Tailscale key is one. |
| State | `/persist/services/<name>/<path-with-dashes>`, bind-mounted, owned by the mapped uid |
| Backup | `restic-backups-svc-<name>`, same password, rclone, schedule and retention as the host backup. The host backup excludes `/persist/services`. |

Why `raw` and not the filter table: tailscaled on the host inserts an ACCEPT for
`-o tailscale0` at the top of `FORWARD` every time it starts. A filter rule
would end up behind it and the container could reach the tailnet as the host.

The rules have no stop hook. Stopping the host firewall leaves them in place:
the boundary fails closed.

### The Tailscale exception

Without it, every client on the LAN reaches a service node only through a DERP
relay: tailscaled could not reach LAN peers directly, and the router does not
hairpin to the public address.

| Layer | Rule | Stops |
|---|---|---|
| host, `raw` | from `10.233.<slot>.2`, UDP, source port `41641 + slot`, destination port >= 1024, to a private address: allowed | everything else to the LAN, and the router's DNS/DHCP/NTP |
| container, `OUTPUT` | UDP from the Tailscale port not owned by uid 0: dropped | the service using the exception, even by binding the port while tailscaled restarts |

What gets through is WireGuard and disco, which a peer only accepts when signed
by a known key. The service's user has no `CAP_NET_ADMIN`, so it cannot remove
the container rule. Accepted residual: root inside the container can send UDP
from that port to high ports on the LAN.

### Why tailscaled is not on the host

A host-side tailscaled per service, in userspace mode, would reach the LAN with
no exception. It is rejected: in userspace mode tailscaled hands any inbound TCP
connection on a port it does not serve to `127.0.0.1:<port>`
(`wgengine/netstack/netstack.go`, `case isTailscaleIP: dialIP = ipv4Loopback`),
so sharing the node would share every local service of the host: SSH, the
assistant, Syncthing's GUI.

## A secret the upstream module takes only as a value

agenix decrypts at boot, so it works only with options read at run time, the
`…File` ones. When a module has no such option, add it locally under the name
upstream would use, as `modules/programms/minecraft/whitelist-file.nix` does
for `services.minecraft-server.whitelistFile`: `LoadCredential` plus one line
in `preStart`. If upstream later declares the same option, evaluation fails
with "declared twice", and the local file goes.

## Slots

Never change or reuse a slot: the host-side ownership of the state is derived
from it.

| Slot | Service | Host |
|---|---|---|
| 1 | minecraft | EliteDesk1 |
| 2 | gateway | EliteDesk1 |

## Adding a service

1. `modules/programms/<name>/<name>.nix`: import `../service-node/service-node.nix`,
   set `serviceNodes.<name> = { slot; state; config; }`. Pin the uid of any
   user that owns state.
2. Add it to the host's list in `flake.nix`. The host needs `restic.nix` and
   `age.secrets.tailscale-authkey`.
3. Deploy. The node joins with the shared OAuth secret, tagged `tag:service`,
   and waits for approval.
4. `nix run .#infra -- apply`. It approves every node the hosts declare
   (`infra/service-nodes.nix`), so the new one is approved by name. The node
   itself is covered by `modules/programms/service-node/test.nix`.

Rebuilding a service from scratch (state lost): delete its old node in the
admin console before deploying. Otherwise the old node keeps the name, the new
one becomes `<name>-1`, and infra does not approve it.

## Moving a service to another host

1. Stop it on the old host (remove it from that host's list, deploy).
2. Copy `/persist/services/<name>` with ownership (`rsync -aHAX --numeric-ids`),
   or restore it from its restic repo.
3. Add it to the new host's list, deploy. Same node key, same name, same
   address.

The uids match on any host, because they come from the slot, not the host.

## Restore

```sh
systemctl stop container@<name>
restic -r rclone:gdrive:backups/apps/<name> restore latest --target /
systemctl start container@<name>
```

restic keeps numeric owners, so the mapped uids come back as they were.

## Accepted costs

- **One `infra apply` per new node**, because the join secret is not
  preauthorized: the secret alone admits nothing, which matters since
  `tag:service` may publish a Funnel.
- **The container's Tailscale port is not forwarded on the router**, so a friend
  behind a hard NAT may go through a DERP relay. `tailscale status` on the node
  shows `direct` or `relay`.
