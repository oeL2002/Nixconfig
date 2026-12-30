# Who may use the personal services API, and for what. Read by the backend, which
# enforces it, and by the gateway, which turns away everyone not listed.
#
# token_sha256: the SHA-256 of the token, not the token. A token is 256 random
# bits, so the hash gives nothing away and may sit in this repo and in the Nix
# store. Two entries while a token is being replaced. See docs/personal-api.md.
#
# scopes: `personal-api openapi` lists them all under x-scopes.
{
  chatgpt = {
    token_sha256 = ["b77b077d120ce10d13f0bccb96bed928a1010f7084d20d003d4bb442e95ffce8"];
    # Everything the API has. What passes through here passes through OpenAI,
    # and work_calendar holds third-party data: review before widening.
    scopes = [
      "calendar:read"
      "calendar:write"
      "work_calendar:read"
      "invites:write" # emails, to Leo's work address only
      "mail:read" # anyone can write to that mailbox
      "tasks:read"
      "tasks:write"
      "memories:read"
      "memories:write"
      "activity:read"
      "activity:write"
      "reminders:read"
      "reminders:write"
      "gym:read"
      "gym:write"
      "files:read"
    ];
  };
}
