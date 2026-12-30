# Approves the service nodes the hosts declare, in place of a click on
# Approve. A node joins with the OAuth secret, tagged tag:service and not
# preauthorized, and waits; the next `infra apply` approves it. So for a new
# service: deploy first, then apply.
#
# Matched on the first label of the MagicDNS name, which Tailscale keeps
# unique: a second node claiming "minecraft" becomes "minecraft-1" and is not
# approved. The flip side: after rebuilding a service, delete its old node in
# the admin console first, or the new one is that "-1" and waits.
#
# Removing a node from the hosts never un-approves it; the provider's destroy
# only drops it from state.
names: {
  data.tailscale_devices.all = {};

  locals.service_nodes = names;

  resource.tailscale_device_authorization.service = {
    for_each = ''      ''${{
            for d in data.tailscale_devices.all.devices :
            split(".", d.name)[0] => d.node_id
            if contains(local.service_nodes, split(".", d.name)[0]) && contains(d.tags, "tag:service")
          }}'';
    device_id = "\${each.value}";
    authorized = true;
  };
}
