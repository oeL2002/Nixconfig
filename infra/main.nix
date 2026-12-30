# Providers and state encryption. Credentials come from the environment, set by
# the `infra` app from secrets/infra.env.age, never from this config.
{
  terraform = {
    required_providers = {
      tailscale.source = "tailscale/tailscale";
      infomaniak.source = "infomaniak/infomaniak";
    };

    # State is committed to this public repo, so it is encrypted, and
    # `enforced` refuses to write it in plain text if the key goes missing.
    # pbkdf2 turns the passphrase into the AES key.
    encryption = {
      key_provider.pbkdf2.main.passphrase = "\${var.state_passphrase}";
      method.aes_gcm.main.keys = "\${key_provider.pbkdf2.main}";
      state = {
        method = "method.aes_gcm.main";
        enforced = true;
      };
      plan = {
        method = "method.aes_gcm.main";
        enforced = true;
      };
    };
  };

  variable.state_passphrase = {
    type = "string";
    sensitive = true;
  };

  # Reads TAILSCALE_OAUTH_CLIENT_ID and TAILSCALE_OAUTH_CLIENT_SECRET. "-" is
  # the tailnet the OAuth client belongs to.
  provider.tailscale.tailnet = "-";

  # Reads INFOMANIAK_TOKEN.
  provider.infomaniak = {};
}
