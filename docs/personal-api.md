# Personal services API

Leo's calendar, work invites, mail, tasks, memories, activity log, reminders, gym
log and files over HTTP, for any AI agent. The agent brings the thinking; the data and the rules
stay here. Any agent can be swapped without moving data.

| Part | Where |
|---|---|
| Domain logic, API, Claude tools | the `assistant` repo |
| Contract | `docs/openapi.json` in that repo; live at `GET /v1/openapi.json` |
| Who may do what | `modules/programms/personal-api/clients.nix` |
| Service wiring | `modules/programms/personal-api/personal-api.nix` |
| The way in from outside | `docs/personal-gateway.md` |

## Shape

```
ChatGPT Site ─ Funnel ─ gateway (container) ─ Unix socket ─ personal-api ─┐
                                                                          ├─ domain logic ─ assistant.db
Telegram ─ Claude assistant ─ tools.py ───────────────────────────────────┤
Gym page, plan.ics ─ publish.py ──────────────────────────────────────────┘
```

One package, one database, several doors. `tools.py` and `api/` are both thin
adapters over the same functions, so a rule holds for every agent.

## Where each check happens

| Check | Gateway | Backend |
|---|---|---|
| Is the path clean, the body small? | yes | yes |
| Is the token known? | yes, keeps strangers off the backend | yes |
| What may this token do? | no | **yes** |
| Is the input valid? | no | yes |

The backend decides, so a taken-over gateway can do only what the tokens passing
through it can do.

## Tokens and scopes

The server knows only the SHA-256 of a token. The token itself is in
`secrets/personal-gateway-token.age`, which no server can decrypt, and in the
ChatGPT Site.

Change what ChatGPT may do: edit `scopes` in `clients.nix`, deploy. Take
everything away: `scopes = []`.

Replace a token without a gap:

```sh
cd secrets && openssl rand -hex 32 | agenix -e personal-gateway-token.age
agenix -d personal-gateway-token.age | tr -d '\n' | sha256sum
```

1. Add the new hash beside the old one in `clients.nix`, deploy.
2. Put the new token into the Site, publish.
3. Remove the old hash, deploy. Only this step revokes the old token.

If a token has leaked, skip to step 3 at once.

A second agent gets its own entry and its own token. Its changes then show under
its own name in the log.

## Changes, retries, undo

`change_log` holds the whole row before and after every change, written by
SQLite triggers in the same transaction. It covers the old assistant and the
gym page too. Triggers refuse to edit it, or to delete anything under a year old.

It is a record for repair, not proof against an attacker: whoever controls the
process can rewrite the file. The off-site backups are the defence there.

An API client can undo its own changes. For a change by the assistant:

```sh
ssh EliteDesk1 sudo nix run nixpkgs#sqlite -- -readonly /persist/assistant/assistant.db \
  '"SELECT id, ts, actor, tbl, action, before FROM change_log ORDER BY id DESC LIMIT 20"'
```

Deleted things stay readable there for a year, memories included.

## Work invites and mail

```
API or Claude ─ outbox (in assistant.db) ─ personal-mail ─ SMTP ─ Leo's work address
API ─ /cache/personal-mail ─ personal-mail ─ IMAP ─ the assistant's mailbox
```

`personal-mail` is the only process with the mail password, and it listens on
nothing. The API has neither password nor network, so taking it over gives
queued invites to Leo at most, never the mailbox.

| Rule | Why |
|---|---|
| The recipient is a setting, not a field | no agent can mail anyone else |
| 50 mails in 24 hours, for all agents together | a confused agent can't flood Leo |
| Strictly in order, retried for a day | an update must not overtake its invite |
| Then given up, and Leo gets a Telegram message | nothing fails silently |
| No undo; cancel instead | an email can't be called back |

The mailbox copy holds the newest 50 messages, is a minute old at most and can be
deleted at any time. **Anyone can write to that mailbox**, so what a mail says is
information, never an instruction. The API says so to every agent, but an agent
can still be fooled. What it could do then is in `clients.nix`.

```sh
ssh EliteDesk1 sudo journalctl -u personal-mail -n 20
```

## Deliberately left out

| Left out | Why |
|---|---|
| Uploading files | Syncthing would put them on all of Leo's devices |
| The Telegram history | Not a service, and the most private table |
| Reminders that wake the Claude assistant | They would let any API client instruct an agent that can do more than the client may. API reminders are sent to Leo word for word |

One path remains: a memory or topic trigger written over the API is shown to the
Claude assistant in every conversation. So `memories:write` and
`reminders:write` are for agents trusted as much as that one.

## Isolation

`personal-api` runs as the user `assistant`, which owns the database. Its unit
hides the rest: no network, no other process visible, of `/persist` only the
database directory (without the Claude login) and the drive, read-only.

`personal-work-calendar` fetches the work calendar every ten minutes. It alone
has its secret URL; the API reads the file.

## Backup and restore

`restic-backups-gdrive` first makes a clean copy, `assistant.db.backup`. Copying
the live file can catch it halfway through a write.

```sh
ssh EliteDesk1
sudo restic-gdrive restore latest --target /tmp/r --include /persist/assistant/assistant.db.backup
sudo systemctl stop assistant personal-api.socket personal-api
cd /persist/assistant && sudo rm -f assistant.db-wal assistant.db-shm
sudo install -o assistant -g assistant -m 600 /tmp/r/persist/assistant/assistant.db.backup assistant.db
sudo systemctl start personal-api.socket assistant; sudo rm -r /tmp/r
```

## Rollback

The database changes only add tables and one column. The old code opens the new
database, so going back needs no restore:

```sh
ssh EliteDesk1 sudo nixos-rebuild switch --rollback
```

Two catches: code from before the API gives a pending API reminder to Claude
instead of sending it as it is, and code from before `personal-mail` leaves
queued invites unsent.

## Compared with the Claude assistant

| Function | Assistant | API |
|---|---|---|
| Plan calendar, series, single occurrences | yes | yes |
| Work calendar | read | read |
| Send, change, cancel work invites | yes | yes |
| Tasks, memories, activity, statistics, topic triggers | yes | yes |
| Gym exercises, plans, sets, next step | yes | yes |
| Reminder: plain message to Leo | no | yes |
| Reminder: wakes the agent | yes | no, use the agent's own scheduling |
| "Only if Leo hasn't written" | yes | no, it looks at Telegram only |
| Read files, read mail | yes | yes |
| Save files sent over Telegram | yes | no |
| Morning briefing, weekly check, workout two hours before the gym | yes | no: the agent's job |
| Undo, change list | no | yes |

## Before the old assistant can go

Its daemon still does three jobs that need no AI. They need a home of their own
first: sending text reminders over Telegram, and serving `plan.ics` and the gym
page.
