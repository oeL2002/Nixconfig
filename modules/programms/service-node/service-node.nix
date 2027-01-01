# One service = one NixOS container = one tailnet node.
#
# A service declared here gets, with nothing to click beyond the usual device
# approval:
#
#   * its own tailnet identity -- the node is named after the service, so
#     clients address `minecraft`, not `EliteDesk1`. Moving the service to
#     another host moves the node key with the state, and clients never notice.
#     Sharing the node with someone shares that service and nothing else.
#   * its own state, under /persist/services/<name>, and nowhere else.
#   * its own restic repository, gdrive:backups/apps/<name>.
#
# Isolation, from the outside in:
#
#   1. Network. The container has a private network namespace behind a veth
#      pair and NAT. A raw-table rule on the host drops everything it sends to
#      a private, tailnet, multicast or reserved address, and all of its IPv6,
#      so it reaches the internet (Tailscale's control plane, DERP, whatever
#      the service needs) but not the LAN, not the host, and not the host's
#      tailnet identity. Raw, not filter: tailscaled inserts its own ACCEPT for
#      `-o tailscale0` at the top of FORWARD whenever it starts, which would
#      otherwise let the container ride the host's node. The rules have no stop
#      hook, so stopping the host firewall leaves them in place: fail closed.
#
#      One exception, or every LAN client would reach the node only through a
#      DERP relay: UDP from the container's own address and its pinned
#      Tailscale port, to a private address, port >= 1024. That is WireGuard
#      and disco, which a peer accepts only when signed by a known key. Inside
#      the container, an OUTPUT rule drops anything from that port not owned by
#      root -- tailscaled -- so the service cannot use the exception even by
#      binding the port while tailscaled restarts. Its user has no
#      CAP_NET_ADMIN to remove the rule.
#   2. Users. privateUsers maps container uid 0 to an unprivileged host uid, so
#      root inside the container is nobody on the host.
#   3. Whatever the service's own systemd hardening adds inside.
#
# Secrets (the tailscale auth key, and whatever `credentials` adds) reach the
# container as nspawn credentials, so the host's agenix files are read by the
# host and never mounted in.
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkOption types;

  cfg = config.serviceNodes;
  hostStateVersion = config.system.stateVersion;

  # Container uid 0 maps to this host uid; each container owns the 65536 uids
  # above it. Starting at 0x80000 keeps clear of host users (< 65536).
  uidBase = slot: 524288 + slot * 65536;

  stateRoot = name: "/persist/services/${name}";
  # "/var/lib/minecraft" -> "var-lib-minecraft"
  hostDirFor = name: mountPoint: "${stateRoot name}/${lib.removePrefix "-" (lib.replaceStrings ["/"] ["-"] mountPoint)}";

  # Each container's tailscaled listens here: distinct per slot, and never the
  # host's own 41641, so the host's NAT can keep the port when it masquerades.
  tsPort = node: 41641 + node.slot;

  # A hash of the encrypted file behind a credential's host path. The hash, not
  # the path: in a flake the path lies inside the whole repo's store copy,
  # which changes on every commit and would restart every container on every
  # deploy. A credential that is not an agenix secret would have nothing to
  # restart the container on, so an edit would silently never arrive: refuse
  # it at evaluation instead.
  agenixHashFor = path: let
    hits = lib.filter (s: s.path == path) (lib.attrValues config.age.secrets);
  in
    if hits == []
    then throw "serviceNodes: credential ${path} is not an age.secrets path; edits to it would never reach the running container."
    else builtins.hashFile "sha256" (lib.head hits).file;

  # Never reachable, not even by tailscaled: 100.64.0.0/10 is the tailnet (and
  # CGNAT) -- tailscaled talks to peers' real endpoints, never their tailnet
  # IPs; the rest is link-local, multicast and reserved.
  neverNets = [
    "100.64.0.0/10"
    "169.254.0.0/16"
    "224.0.0.0/4"
    "240.0.0.0/4"
  ];
  # LANs, and the veths (10.233.0.0/16, inside 10/8): reachable only through
  # the Tailscale exception.
  privateNets = [
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
  ];

  nodeModule = {
    options = {
      slot = mkOption {
        type = types.ints.between 1 250;
        description = ''
          Unique small number per service. Picks the veth addresses
          (10.233.<slot>.1 host, .2 container) and the host uid range.
          Never reuse or change one: the uid range is baked into the ownership
          of the files under /persist/services/<name>.
        '';
      };

      state = mkOption {
        type = types.attrsOf types.ints.unsigned;
        default = {};
        example = {"/var/lib/minecraft" = 25565;};
        description = ''
          Directories inside the container that must survive, mapped to the
          container uid that owns them. Each is bind-mounted from
          /persist/services/<name>/<path-with-dashes>. The tailscale state is
          added automatically.
        '';
      };

      credentials = mkOption {
        type = types.attrsOf types.str;
        default = {};
        example = {minecraft-whitelist = "/run/agenix/minecraft-whitelist";};
        description = ''
          Host files handed to the container as nspawn credentials, by id.
          Inside, each is /run/credentials/@system/<id>, readable by root;
          a service gets it with LoadCredential = "<x>:<that path>". The
          host file is read at container start and never mounted in. Each
          must be an age.secrets path: the container restarts when that
          secret's encrypted file changes, so a deploy delivers the edit.
        '';
      };

      backup = {
        prepare = mkOption {
          type = types.lines;
          default = "";
          description = "Runs on the host before the restic backup, e.g. to quiesce writes.";
        };
        cleanup = mkOption {
          type = types.lines;
          default = "";
          description = "Runs on the host after the restic backup, whether it failed or not.";
        };
      };

      config = mkOption {
        type = types.deferredModule;
        description = "The container's NixOS configuration: the service itself.";
      };
    };

    config = {
      state."/var/lib/tailscale" = 0;
      credentials.tailscale-authkey = config.age.secrets.tailscale-authkey.path;
    };
  };

  # The host's resolver is 127.0.0.53, MagicDNS or the LAN router, all behind
  # the egress block, so containers resolve directly.
  nameservers = ["9.9.9.9" "1.1.1.1"];

  containerBase = node: {
    # Same release semantics as the host carrying it.
    system.stateVersion = hostStateVersion;

    networking = {
      useHostResolvConf = lib.mkForce false;
      inherit nameservers;
      # The host's container start script copies the host's resolv.conf in on
      # every start (nixos-containers.nix, `cp --remove-destination`), owned
      # by host root -- `nobody` in here. resolvconf writes the file in place,
      # so it cannot fix that, and the service is left with MagicDNS, which
      # it cannot reach. /etc activation replaces the file by rename instead,
      # which root in here may do: /etc is its directory.
      resolvconf.enable = false;

      # Only root -- tailscaled -- may send from the Tailscale port, which is
      # the one port the host lets through to the LAN. No stop hook: fail
      # closed.
      firewall.extraCommands = ''
        iptables -w -N svc-ts-port 2>/dev/null || iptables -w -F svc-ts-port
        iptables -w -A svc-ts-port -p udp --sport ${toString (tsPort node)} -m owner ! --uid-owner 0 -j DROP
        iptables -w -D OUTPUT -j svc-ts-port 2>/dev/null || true
        iptables -w -I OUTPUT -j svc-ts-port
      '';
    };

    environment.etc."resolv.conf".text =
      lib.concatMapStrings (ns: "nameserver ${ns}\n") nameservers;

    services.tailscale = {
      enable = true;
      port = tsPort node;
      openFirewall = true;
      # An OAuth client secret (scope Auth Keys, tag tag:service), not an auth
      # key: tailscaled trades it for a single-use key at first login, so
      # nothing expires. The parameters are appended to it; without them an
      # OAuth key defaults to ephemeral, and an ephemeral node is deleted while
      # its server sits locked in the initrd. Not preauthorized: the secret
      # alone admits nothing, `infra apply` approves the node (docs/infra.md).
      authKeyFile = "/run/credentials/@system/tailscale-authkey";
      authKeyParameters = {
        ephemeral = false;
        preauthorized = false;
      };
      extraUpFlags = [
        # MagicDNS would replace the resolvers above; the service has no need
        # to look up tailnet names.
        "--accept-dns=false"
        # Tagged, so the node is not one of Leo's devices: the tailnet policy
        # grants tag:service nothing as a source, so a compromised service
        # reaches no other device. Needs `tag:service` in the policy's
        # tagOwners. Applies at first login only; an existing node is tagged
        # in the admin console.
        "--advertise-tags=tag:service"
      ];
    };

    # Upstream makes this Type=notify, ready only once logged in. Inside a
    # container that holds back the container's own boot, and the host gives
    # container@ one minute: no internet at boot, or a node still waiting for
    # Approve, and the host kills and restarts the container in a loop. The
    # login loop keeps running either way; it just stops gating the boot.
    systemd.services.tailscaled-autoconnect.serviceConfig.Type = lib.mkForce "exec";
  };
in {
  options.serviceNodes = mkOption {
    type = types.attrsOf (types.submodule nodeModule);
    default = {};
    description = "Services that each run in their own container with their own tailnet node.";
  };

  config = lib.mkIf (cfg != {}) {
    assertions = [
      {
        assertion = let
          slots = lib.mapAttrsToList (_: n: n.slot) cfg;
        in
          lib.length slots == lib.length (lib.unique slots);
        message = "serviceNodes: every service needs its own slot.";
      }
      {
        assertion = config.services.restic.backups ? gdrive;
        message = "serviceNodes: the per-service backups reuse restic.nix's settings; add it to the host.";
      }
    ];

    containers =
      lib.mapAttrs (name: node: {
        autoStart = true;
        privateNetwork = true;
        hostAddress = "10.233.${toString node.slot}.1";
        localAddress = "10.233.${toString node.slot}.2";
        enableTun = true;
        privateUsers = uidBase node.slot;

        bindMounts = lib.mapAttrs' (mountPoint: _:
          lib.nameValuePair mountPoint {
            hostPath = hostDirFor name mountPoint;
            isReadOnly = false;
          })
        node.state;

        extraFlags =
          [
            # nspawn chowns the container root into the uid range on its own only
            # for privateUsers = "pick"; with a fixed base the tree stays host
            # root's and activation cannot write /etc or /bin. Cheap: the root
            # is on the host's tmpfs and small.
            "--private-users-ownership=chown"
            # resolv.conf is the container's own; see containerBase.
            "--resolv-conf=off"
          ]
          ++ lib.mapAttrsToList (id: path: "--load-credential=${id}:${path}") node.credentials;

        config = {
          imports = [(containerBase node) node.config];
        };
      })
      cfg;

    # nspawn copies each credential once, at container start. An edited agenix
    # secret keeps its /run/agenix path, so the container unit does not change
    # and a deploy alone would leave the old copy running. Restart the
    # container when the encrypted file's contents change (agenix re-encrypts
    # on every edit). See agenixHashFor for why each must be an agenix secret.
    systemd.services = lib.mapAttrs' (name: node:
      lib.nameValuePair "container@${name}" {
        restartTriggers = map agenixHashFor (lib.attrValues node.credentials);
      })
    cfg;

    # Each state directory exists before the container starts, owned by the
    # host uid its container uid maps to.
    systemd.tmpfiles.rules = lib.concatLists (lib.mapAttrsToList (name: node: let
      base = uidBase node.slot;
    in
      ["d ${stateRoot name} 0755 ${toString base} ${toString base} -"]
      ++ lib.mapAttrsToList (mountPoint: uid: let
        owner = toString (base + uid);
      in "d ${hostDirFor name mountPoint} 0700 ${owner} ${owner} -")
      node.state)
    cfg);

    networking.nat = {
      enable = true;
      internalInterfaces = ["ve-+"];
    };

    # The owner match runs inside the containers, which cannot load modules.
    boot.kernelModules = ["xt_owner"];

    # No extraStopCommands on purpose: see the header, fail closed.
    networking.firewall.extraCommands = let
      drop = net: "iptables -w -t raw -A svc-egress -d ${net} -j DROP\n";
      tailscaleOnly = node: ''
        iptables -w -t raw -A svc-egress -s 10.233.${toString node.slot}.2 -p udp --sport ${toString (tsPort node)} --dport 1024:65535 -j RETURN
      '';
    in ''
      iptables -w -t raw -N svc-egress 2>/dev/null || iptables -w -t raw -F svc-egress
      ${lib.concatMapStrings drop neverNets}
      ${lib.concatMapStrings tailscaleOnly (lib.attrValues cfg)}
      ${lib.concatMapStrings drop privateNets}
      iptables -w -t raw -D PREROUTING -i ve-+ -j svc-egress 2>/dev/null || true
      iptables -w -t raw -I PREROUTING -i ve-+ -j svc-egress

      # The containers have no IPv6 to use, but the veths have link-local
      # addresses, and the host's sshd listens on ::.
      ip6tables -w -t raw -D PREROUTING -i ve-+ -j DROP 2>/dev/null || true
      ip6tables -w -t raw -I PREROUTING -i ve-+ -j DROP
    '';

    services.restic.backups =
      lib.mapAttrs' (name: node:
        lib.nameValuePair "svc-${name}" {
          inherit
            (config.services.restic.backups.gdrive)
            passwordFile
            rcloneConfigFile
            initialize
            timerConfig
            pruneOpts
            checkOpts
            ;
          repository = "rclone:gdrive:backups/apps/${name}";
          paths = [(stateRoot name)];
          backupPrepareCommand = lib.mkIf (node.backup.prepare != "") node.backup.prepare;
          backupCleanupCommand = lib.mkIf (node.backup.cleanup != "") node.backup.cleanup;
        })
      cfg
      # The host-wide backup leaves service state to the per-service repos.
      // {gdrive.exclude = ["/persist/services"];};
  };
}
