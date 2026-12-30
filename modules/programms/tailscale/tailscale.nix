# Tailscale, and everything that belongs to it: the daemon plus the state that
# has to survive a wiped root.
#
# Authenticate once by hand -- `sudo tailscale up` -- and the node key lands in
# the persisted state below. That is why no auth key has to be provisioned as a
# secret, and why first boot needs no secrets at all.
_: {
  services.tailscale = {
    enable = true;
    # The module leaves the tunnel port closed inbound by default. Traversal
    # still works outbound-first via conntrack, but an unreachable port is one
    # more reason for a peer to give up and fall back to a DERP relay.
    openFirewall = true;
  };

  # Set services.tailscale.useRoutingFeatures = "client" before using an exit
  # node or accepting subnet routes: that is what relaxes the firewall's
  # reverse-path check, and without it the routed traffic is dropped.

  environment.persistence."/persist".directories = [
    "/var/lib/tailscale"
  ];
}
