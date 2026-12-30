# Personal services gateway

The one door through which AI agents reach Leo's personal services. It checks the
token and passes the request on; the services are described in
`docs/personal-api.md`. Module: `modules/programms/personal-gateway/`. Runs as
the service node `gateway` (slot 2, EliteDesk1); see `docs/service-nodes.md` for
what a node is.

## Path of a request

```
ChatGPT Site (MCP adapter)
  -> https://gateway.tail961867.ts.net   Tailscale's Funnel relay, TLS passed through
  -> tailscaled in the container         TLS ends here
  -> 127.0.0.1:8080                      a socket systemd owns
  -> gateway.py                          checks the bearer token
  -> /run/personal-api/api.sock          the backend, on the host
```

| Layer | What it stops |
|---|---|
| Bearer token, 256 random bits | everyone who is not our adapter. Funnel is public: **reachable is not authorized** |
| `gateway.py` in an empty network namespace, no capabilities, throwaway user | a compromised gateway reaching the LAN, the tailnet or the internet. It can reach the backend, which checks every token itself |
| The service node (`service-node.nix`, unchanged) | a compromised container reaching the host, the LAN or other tailnet devices |

## Why Funnel

| Option | Verdict |
|---|---|
| OpenAI's private tunnel for Sites | Enterprise workspaces only |
| **Tailscale Funnel** | **chosen.** Outbound only, so no router rule, no DNS record, no isolation change. The relay cannot read the traffic |
| Direct HTTPS over IPv6 | needs a router rule, DNS, certificates, and lifting the node's IPv6 block. The prefix can change |
| Cloudflare Tunnel | needs a Cloudflare account and a domain moved there. Cloudflare sees the plaintext, token included |

Costs of Funnel: it is in beta, has bandwidth limits Tailscale does not state,
and the name `gateway.tail961867.ts.net` lands in public certificate logs, so
expect scanners. They get a 404 or a 401.

## What it answers

`POST /v1/probe` it answers itself: `{"nonce": "x"}` comes back as
`{"ok": true, "nonce": "x", "service": "personal-services-gateway"}`. Every other
`/v1/...` goes to the backend.

| Status | When, checked in this order |
|---|---|
| 404 | not a clean `/v1/...` path |
| 405 | `/v1/probe` with a method other than POST |
| 401 | token missing or unknown |
| 405 | HEAD, OPTIONS (501 for exotic methods such as TRACE) |
| 400 | malformed or duplicate `Content-Length`, any `Transfer-Encoding`, or a probe that lacks a length or isn't exactly one nonce of 1 to 128 characters |
| 413 | body over 64 KB, or 1 KB for the probe |
| 503 | the backend is not answering |

Errors are `{"error": {"code", "message"}}`, the same shape as the backend's.
Requests with neither framing header have an empty body; this includes
bodyless DELETE operations and the POST undo operation. The backend still
validates the operation's schema, scopes and idempotency key.
`test_gateway.py` checks this table and runs in `nix flake check` as
`personal-gateway-test`.

## Turning public ingress on

Two tailnet settings that Nix cannot declare, once per tailnet:

1. Admin console, **DNS**, *HTTPS Certificates*: Enable.
2. Admin console, **Access controls**, add to the policy file:

   ```json
   "nodeAttrs": [{"target": ["tag:service"], "attr": ["funnel"]}],
   ```

   This allows every node tagged `tag:service` to use Funnel; a node does so
   only if its own config starts it.

Then set `publicIngress = true` in `personal-gateway.nix` and deploy. The DNS
name can take ten minutes to appear.

## The token

Lives in `secrets/personal-gateway-token.age` and as a secret in the Site. The
server has only its hash. To copy it to the Windows clipboard without showing it:

```sh
cd secrets && agenix -d personal-gateway-token.age | tr -d '\n' | clip.exe
```

Paste it in the Site's **More actions > Settings** as an environment variable
marked secret, `GATEWAY_TOKEN`, then publish the Site. Clear the clipboard
history afterwards (Win+V). The Site must use it only in server code and never
return or log it.

Replacing and revoking it: `docs/personal-api.md`, "Tokens and scopes". Removing
the secret from the Site is not revocation; removing its hash is.

## Stopping it

| Goal | How |
|---|---|
| Close the public door now | `ssh EliteDesk1 sudo systemctl -M gateway stop personal-gateway-funnel` (until the next restart) |
| Close it for good | `publicIngress = false`, deploy |
| Stop the whole node now | `ssh EliteDesk1 sudo systemctl stop container@gateway` |
| Revoke Funnel tailnet-wide | delete the `nodeAttrs` line |
| Undo the deployment | `ssh EliteDesk1 sudo nixos-rebuild switch --rollback` |
| Remove the service | drop it from EliteDesk1's list in `flake.nix`, deploy, remove the node in the admin console, delete `/persist/services/gateway`. Slot 2 stays used |

## Watching it

```sh
ssh EliteDesk1 sudo journalctl -M gateway -u personal-gateway -f
```

One line per request: status, method, source address. Never the path, headers
or body.

