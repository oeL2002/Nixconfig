# The door through which AI agents reach Leo's personal services: its own service
# node, `gateway`. It checks the token and passes the request on; what the
# services are is the backend's business, ../personal-api. Operation, rollback:
# docs/personal-gateway.md.
#
# Two processes in the container, and only tailscaled touches the network:
#
#   internet -> Tailscale Funnel -> tailscaled (TLS ends here)
#            -> 127.0.0.1:8080, a socket systemd owns
#            -> gateway.py, handed that socket, in an empty network namespace
#            -> the backend's Unix socket, the one thing of the host in here
#
# So the service can open a connection to that socket and nothing else, not even
# to the internet, which the service node itself may reach.
{
  lib,
  pkgs,
  ...
}: let
  # Publishes the node on the internet through Tailscale Funnel. While off, the
  # gateway answers only inside its own container. Funnel also needs HTTPS
  # certificates and the `funnel` node attribute in the tailnet; see the doc.
  publicIngress = true;
  address = "127.0.0.1:8080";
  socketDir = "/run/personal-api";
  # Token hashes, no tokens; see the file.
  clients = pkgs.writeText "personal-gateway-clients.json" (
    builtins.toJSON (lib.mapAttrs (_: c: {inherit (c) token_sha256;}) (import ../personal-api/clients.nix))
  );
in {
  imports = [../service-node/service-node.nix];

  # The directory, not the socket: the socket is replaced when its unit restarts.
  containers.gateway.bindMounts.${socketDir} = {
    hostPath = socketDir;
    isReadOnly = true;
  };

  serviceNodes.gateway = {
    slot = 2;

    config = {pkgs, ...}: {
      systemd = {
        # Loopback, not a firewall rule: tailscaled accepts whatever arrives on
        # tailscale0 ahead of the NixOS firewall.
        sockets.personal-gateway = {
          wantedBy = ["sockets.target"];
          listenStreams = [address];
        };

        services = {
          personal-gateway = {
            description = "Personal services gateway";
            requires = ["personal-gateway.socket"];
            environment = {
              CLIENTS = clients;
              BACKEND_SOCKET = "${socketDir}/api.sock";
            };
            serviceConfig = {
              ExecStart = "${pkgs.python3}/bin/python3 -I ${./gateway.py}";
              Restart = "on-failure";
              RestartSec = 5;

              DynamicUser = true;
              PrivateNetwork = true;
              RestrictAddressFamilies = ["AF_INET" "AF_UNIX"];
              ProtectSystem = "strict";
              ProtectHome = true;
              PrivateDevices = true;
              CapabilityBoundingSet = "";
              SystemCallArchitectures = "native";
              SystemCallFilter = ["@system-service" "~@privileged @resources"];
              MemoryDenyWriteExecute = true;
              LockPersonality = true;
              RestrictNamespaces = true;
              MemoryMax = "128M";
              TasksMax = 64;
            };
          };

          # In the foreground on purpose: Funnel lasts exactly as long as this
          # unit, so stopping it shuts the door and leaves no setting behind.
          personal-gateway-funnel = lib.mkIf publicIngress {
            description = "Tailscale Funnel to the personal services gateway";
            wantedBy = ["multi-user.target"];
            requires = ["tailscaled.service"];
            after = ["tailscaled.service"];
            serviceConfig = {
              ExecStart = "${pkgs.tailscale}/bin/tailscale funnel --https=443 http://${address}";
              Restart = "always";
              RestartSec = 30;
            };
          };
        };
      };
    };
  };
}
