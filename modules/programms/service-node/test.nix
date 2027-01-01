# VM test for the service-node module itself, with a dummy service (`probe`)
# so it runs without any real service's start-up cost.
#
# Proves what the design claims and evaluation cannot:
#   * the container starts with privateUsers and a TUN device, and tailscaled
#     brings up tailscale0 inside it;
#   * `credentials` reach the container, and a non-root service inside can
#     load one;
#   * state lands in /persist/services/<name>, owned by the mapped uid;
#   * the egress block: LAN and the host are unreachable, a public address is
#     reachable through NAT; the Tailscale exception is exactly as narrow as
#     documented;
#   * backup.prepare and backup.cleanup run, the snapshot lands in the
#     service's own repo, and the host backup skips service state.
#
# No internet in the sandbox, so tailscale never logs in; 203.0.113.0/24
# (TEST-NET-3) stands in for "the internet".
{lib, ...}: let
  publicHost = "203.0.113.5";
  uid = 1000;
in {
  name = "service-node";

  nodes = {
    # Stands in for both a LAN machine (its 192.168.1.x test address) and an
    # internet one (its 203.0.113.5 address).
    other = {pkgs, ...}: {
      networking = {
        interfaces.eth1.ipv4.addresses = [
          {
            address = publicHost;
            prefixLength = 24;
          }
        ];
        firewall.allowedTCPPorts = [80];
        firewall.allowedUDPPorts = [53 5000];
      };
      services.nginx = {
        enable = true;
        virtualHosts.default.locations."/".return = "200 ok";
      };
      # Logs every UDP datagram that arrives, to check what the egress
      # exception lets through: 5000 stands for a peer's Tailscale port, 53 for
      # a router service below 1024.
      systemd.services = lib.genAttrs ["udp-sink-5000" "udp-sink-53"] (unit: {
        wantedBy = ["multi-user.target"];
        script = "exec ${pkgs.socat}/bin/socat -u UDP4-RECV:${lib.removePrefix "udp-sink-" unit} STDOUT >> /tmp/udp.log";
      });
    };

    server = {pkgs, ...}: {
      imports = [./service-node.nix];

      # Stands in for agenix, which the real host provides.
      options.age.secrets = lib.mkOption {type = lib.types.attrsOf lib.types.anything;};
      config = {
        # `file` stands for a real secret's encrypted file: the container
        # restarts when its contents change, so every credential needs one.
        # Any file will do; only its hash is read.
        age.secrets = {
          tailscale-authkey = {
            path = "/etc/fake-authkey";
            file = ./test.nix;
          };
          probe-secret = {
            path = "/etc/fake-probe-secret";
            file = ./test.nix;
          };
        };
        environment = {
          etc = {
            "fake-authkey".text = "tskey-client-not-a-real-secret";
            # Root-only, like agenix's output.
            "fake-probe-secret" = {
              text = "probe-secret-value";
              mode = "0400";
            };
            "restic-password".text = "test";
          };
          systemPackages = [pkgs.restic];
        };
        # Stands in for restic.nix.
        services.restic.backups = {
          gdrive = {
            paths = ["/persist"];
            repository = "/var/backup/host";
            passwordFile = "/etc/restic-password";
            initialize = true;
            timerConfig = null;
          };
          svc-probe.repository = lib.mkForce "/var/backup/probe";
        };

        networking.interfaces.eth1.ipv4.addresses = [
          {
            address = "203.0.113.1";
            prefixLength = 24;
          }
        ];

        serviceNodes.probe = {
          slot = 1;
          state."/var/lib/probe" = uid;
          credentials.probe-secret = "/etc/fake-probe-secret";
          backup.prepare = "echo probe-hook-prepare";
          backup.cleanup = "echo probe-hook-cleanup";

          config = {pkgs, ...}: {
            users.users.probe = {
              inherit uid;
              isSystemUser = true;
              group = "probe";
            };
            users.groups.probe.gid = uid;
            # The service: as a non-root user, load a credential and write it
            # into state.
            systemd.services.probe = {
              wantedBy = ["multi-user.target"];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = "probe";
                LoadCredential = ["secret:/run/credentials/@system/probe-secret"];
              };
              script = ''cp "$CREDENTIALS_DIRECTORY/secret" /var/lib/probe/secret-copy'';
            };
            environment.systemPackages = [pkgs.curl pkgs.socat];
          };
        };

        virtualisation = {
          # idmapped mounts (privateUsers) do not work on the default 9p store.
          useNixStoreImage = true;
          writableStore = false;
        };
        # A read-only store image has no Nix database, but nspawn binds it into
        # every container.
        systemd.tmpfiles.rules = ["d /nix/var/nix/db 0755 root root -"];
      };
    };
  };

  testScript = ''
    import shlex
    start_all()
    other.wait_for_unit("nginx.service")
    server.wait_for_unit("container@probe.service")

    def run(cmd, user="root"):
        # Not `nixos-container run`: its su breaks inside a user namespace.
        return (
            f"systemd-run -M probe --wait --pipe --quiet -p User={user}"
            f" -E PATH=/run/current-system/sw/bin /bin/sh -c {shlex.quote(cmd)}"
        )

    def inside(cmd):
        return server.succeed(run(cmd))

    with subtest("the container resolves with its own nameservers, not the host's"):
        inside("grep -q '^nameserver 9.9.9.9' /etc/resolv.conf")

    with subtest("credentials and tun"):
        inside("grep -q tskey-client /run/credentials/@system/tailscale-authkey")
        server.wait_until_succeeds(run("ip link show tailscale0"), timeout=60)

    with subtest("user namespace: container root is not host root"):
        leader = server.succeed("machinectl show probe -p Leader --value").strip()
        uid_map = server.succeed(f"cat /proc/{leader}/uid_map").split()
        assert uid_map[0] == "0" and uid_map[1] == "589824", uid_map

    with subtest("a non-root service loads a credential; state is on /persist"):
        copy = "/persist/services/probe/var-lib-probe/secret-copy"
        server.wait_until_succeeds(f"test -f {copy}", timeout=60)
        server.succeed(f"grep -q probe-secret-value {copy}")
        owner = server.succeed(f"stat -c %u {copy}").strip()
        assert owner == str(589824 + ${toString uid}), owner

    with subtest("egress: internet yes, LAN and host no"):
        inside("curl -sf --max-time 5 http://${publicHost}/")
        # Sanity: the host itself reaches `other`, so a failure below is the block.
        server.succeed("curl -sf --max-time 5 http://192.168.1.1/")
        server.fail(run("curl -sf --max-time 5 http://192.168.1.1/"))
        server.fail(run("curl -s --max-time 5 telnet://10.233.1.1:22 </dev/null"))
        # IPv6 link-local: the veth has it, and sshd listens on ::.
        ll = server.succeed(
            "ip -6 -o addr show dev ve-probe scope link | awk '{print $4}' | cut -d/ -f1"
        ).strip()
        assert ll.startswith("fe80"), ll
        server.fail(run(f"curl -s --max-time 5 'telnet://[{ll}%eth0]:22' </dev/null"))

    with subtest("tailscale exception: tailscaled's port only, high ports only, root only"):
        inside("ss -ulnp | grep -q ':41642 .*tailscaled'")
        # Free the port, as a tailscaled restart would, and try to use it.
        inside("systemctl stop tailscaled-autoconnect tailscaled")

        def send(token, sport, dport, user="root"):
            server.execute(run(
                f"echo {token} | socat -u - UDP4-SENDTO:192.168.1.1:{dport},sourceport={sport}",
                user,
            ))

        send("root-ts-port", 41642, 5000)
        other.wait_until_succeeds("grep -q root-ts-port /tmp/udp.log", timeout=30)
        send("root-other-port", 41700, 5000)
        send("root-low-port", 41642, 53)
        send("service-ts-port", 41642, 5000, user="probe")
        send("service-other-port", 41700, 5000, user="probe")
        server.sleep(5)
        received = other.succeed("cat /tmp/udp.log")
        for token in ["root-other-port", "root-low-port", "service-ts-port", "service-other-port"]:
            assert token not in received, f"{token} got through: {received}"

        inside("systemctl start tailscaled")
        server.wait_until_succeeds(run("ss -ulnp | grep -q ':41642 .*tailscaled'"), timeout=60)

    with subtest("service backup: hooks run, snapshot in its own repo"):
        server.succeed("systemctl start restic-backups-svc-probe.service")
        # The unit has its own /tmp, so the hooks leave their mark in the journal.
        journal = server.succeed("journalctl -u restic-backups-svc-probe.service")
        assert "probe-hook-prepare" in journal and "probe-hook-cleanup" in journal, journal
        # To a file first: `restic ls | grep -q` dies of SIGPIPE under pipefail.
        server.succeed(
            "RESTIC_PASSWORD_FILE=/etc/restic-password restic -r /var/backup/probe ls latest > /tmp/svc.ls"
        )
        server.succeed("grep -q var-lib-probe/secret-copy /tmp/svc.ls")

    with subtest("host backup skips service state"):
        server.succeed("systemctl start restic-backups-gdrive.service")
        server.succeed(
            "RESTIC_PASSWORD_FILE=/etc/restic-password restic -r /var/backup/host ls latest > /tmp/host.ls"
        )
        server.succeed("grep -q '^/persist' /tmp/host.ls")
        server.fail("grep -q '^/persist/services' /tmp/host.ls")
  '';
}
