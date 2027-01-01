# Minecraft (Java Edition, vanilla) for a few friends, as its own service node:
# its own container, its own tailnet node `minecraft`, its own backup. See
# ../service-node/service-node.nix for what that buys.
#
# Friends reach it by being shared the `minecraft` node in the Tailscale admin
# console and joining `minecraft:25565` (or its 100.x address). Sharing this
# node exposes this container only -- not the host, not the rest of the tailnet.
#
# Inside, two gates: online-mode (Mojang vouches for the account) and an
# enforced whitelist (the account must be one of ours). Ops are not
# declarative; grant one from the host with
#   echo 'op <name>' > /proc/$(machinectl show minecraft -p Leader --value)/root/run/minecraft-server.stdin
{
  config,
  lib,
  pkgs,
  ...
}: let
  uid = 25565;
  dataDir = "/var/lib/minecraft";
  hostDataDir = "/persist/services/minecraft/var-lib-minecraft";

  # The server takes console commands on a FIFO inside the container; the host
  # reaches it through the container leader's root.
  fifo = ''/proc/"$leader"/root/run/minecraft-server.stdin'';
  findFifo = ''
    leader=$(machinectl show minecraft -p Leader --value 2>/dev/null || true)
    if [ -z "$leader" ] || [ ! -p ${fifo} ]; then
      echo "minecraft not running; its files are already consistent"
      exit 0
    fi
  '';
in {
  imports = [../service-node/service-node.nix];

  # The friends' account names, kept out of this public repo. A JSON list:
  #   [{"name": "<account>", "uuid": "<uuid with dashes>"}]
  # uuid from https://api.mojang.com/users/profiles/minecraft/<account> (add
  # the dashes: 8-4-4-4-12). `[]` lets nobody in. Edit with
  #   cd secrets && agenix -e minecraft-whitelist.age
  # then deploy. The deploy restarts the container, which disconnects players;
  # see service-node.nix.
  age.secrets.minecraft-whitelist.file = ../../../secrets/minecraft-whitelist.age;

  # The server treats a whitelist it cannot parse as empty: one warning in its
  # log, everyone turned away, every unit healthy. Check the shape on the host,
  # where the secret is always decrypted, before the container starts. A bad
  # file then fails container@minecraft during the switch, so the deploy fails
  # and deploy-rs rolls back to the previous generation and its secret.
  systemd.services."container@minecraft".preStart = lib.mkBefore ''
    if ! ${pkgs.jq}/bin/jq -e '
      type == "array" and all(.[];
        type == "object"
        and (.name | type == "string" and length > 0)
        and (.uuid | type == "string"
             and test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")))
    ' ${config.age.secrets.minecraft-whitelist.path} > /dev/null; then
      echo 'minecraft-whitelist: not a JSON list of {"name", "uuid"} with dashed lowercase uuids' >&2
      exit 1
    fi
  '';

  serviceNodes.minecraft = {
    slot = 1;
    state.${dataDir} = uid;
    credentials.minecraft-whitelist = config.age.secrets.minecraft-whitelist.path;

    # Region files are rewritten in place while the game runs, so a copy taken
    # mid-write can hold a torn chunk. Stop autosaving, flush, wait for the
    # server to say it is done, and turn autosave back on afterwards.
    backup.prepare = ''
      ${findFifo}
      # Follow the log by name: its first line after midnight starts a new
      # latest.log, and at backup time that is often save-off's own.
      exec 3< <(timeout 120 tail -n 0 -F ${hostDataDir}/logs/latest.log 2>/dev/null)
      sleep 1 # let tail reach the end first
      echo save-off > ${fifo}
      echo 'save-all flush' > ${fifo}
      if ! grep -q -m 1 'Saved the game' <&3; then
        echo "minecraft: save-all flush did not finish in 120s" >&2
        exit 1
      fi
    '';
    backup.cleanup = ''
      ${findFifo}
      echo save-on > ${fifo}
    '';

    config = {
      lib,
      pkgs,
      ...
    }: {
      imports = [./whitelist-file.nix];

      # The container builds its own nixpkgs, so the host's unfree list does
      # not reach in here.
      nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "minecraft-server";

      # Pinned: the host-side ownership of the state directory is computed
      # from this number.
      users.users.minecraft.uid = uid;
      users.groups.minecraft.gid = uid;

      services.minecraft-server = {
        enable = true;
        # Mojang's EULA, https://aka.ms/MinecraftEULA -- accepted by Leo.
        eula = true;
        inherit dataDir;
        declarative = true;
        # Clients must run exactly the server's version, and the launcher moves
        # them to Mojang's latest release; nixpkgs lags behind it. Bump from
        # https://piston-meta.mojang.com/mc/game/version_manifest_v2.json ->
        # the version's json -> downloads.server. Check javaVersion there
        # still matches what nixpkgs' jar uses (25). A world opened by a newer
        # version cannot go back to an older one.
        package = pkgs.minecraft-server.overrideAttrs {
          version = "26.4.1";
          src = pkgs.fetchurl {
            url = "https://piston-data.mojang.com/v1/objects/20079a472e74225dc17f924ae69eb7710b372f58/server.jar";
            sha1 = "20079a472e74225dc17f924ae69eb7710b372f58";
          };
        };
        jvmOpts = "-Xms1G -Xmx4G";

        serverProperties = {
          motd = "Leo's server";
          online-mode = true;
          white-list = true;
          enforce-whitelist = true;
          max-players = 10;
          difficulty = "normal";
        };

        whitelistFile = "/run/credentials/@system/minecraft-whitelist";
      };

      # Tailnet only. The container has no other way in: nothing on the host
      # forwards to it.
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [25565];
    };
  };
}
