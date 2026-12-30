# The tailnet: its policy file, DNS and settings. Together with the node join
# secret, this is what a new tailnet needs to match the old one; see
# docs/infra.md, "Rebuild after losing the account".
#
# tailscale_acl replaces the whole policy on every apply, so an edit made in
# the admin console is undone by the next one. Edit policy.hujson instead: it
# is the policy exactly as the console shows it, comments included.
{
  resource = {
    tailscale_acl.policy.acl = builtins.readFile ./policy.hujson;

    tailscale_dns_configuration.tailnet = {
      magic_dns = true;
      # Listed, but devices keep their local resolvers: with override off,
      # 9.9.9.9 is used only where a device has no DNS of its own.
      override_local_dns = false;
      nameservers = [
        {
          address = "9.9.9.9";
          use_with_exit_node = false;
        }
      ];
    };

    # Every setting the provider knows, so a new tailnet gets all of them and
    # not only the ones that differ from Tailscale's defaults.
    tailscale_tailnet_settings.tailnet = {
      devices_approval_on = true;
      devices_auto_updates_on = true;
      devices_key_duration_days = 180;
      users_approval_on = true;
      users_role_allowed_to_join_external_tailnet = "admin";
      posture_identity_collection_on = false;
      https_enabled = true;
      route_selection = "active-passive-failover";
      # Locks the policy editor in the admin console: policy.hujson is the
      # only place to change it. The link is shown there instead.
      acls_externally_managed_on = true;
      acls_external_link = "https://github.com/oeL2002/Nixconfig/blob/master/infra/policy.hujson";
    };
  };

  # Adopt the live objects instead of creating new ones. Tailnet-wide
  # singletons, so the id is ignored. No-ops once they are in state.
  import = [
    {
      to = "tailscale_acl.policy";
      id = "acl";
    }
    {
      to = "tailscale_dns_configuration.tailnet";
      id = "dns_configuration";
    }
    {
      to = "tailscale_tailnet_settings.tailnet";
      id = "tailnet_settings";
    }
  ];
}
