# services.minecraft-server.whitelistFile: the whitelist as a file read at
# service start, so it can come from agenix instead of the world-readable
# /nix/store. nixpkgs has only `whitelist`, a value it writes to the store.
#
# Local stand-in for the same option upstream. If nixpkgs ever declares it,
# evaluation fails with "option declared twice": delete this file then.
{
  config,
  lib,
  ...
}: let
  cfg = config.services.minecraft-server;
in {
  options.services.minecraft-server.whitelistFile = lib.mkOption {
    type = lib.types.nullOr lib.types.path;
    default = null;
    example = "/run/agenix/minecraft-whitelist";
    description = ''
      A whitelist.json, `[{"name": ..., "uuid": ...}]`, read by systemd at
      service start (so it may be readable by root only). Replaces
      `whitelist` when set. Needs `declarative`.
    '';
  };

  config = lib.mkIf (cfg.enable && cfg.whitelistFile != null) {
    assertions = [
      {
        assertion = cfg.declarative && cfg.whitelist == {};
        message = "minecraft-server.whitelistFile needs declarative = true and replaces whitelist.";
      }
    ];
    systemd.services.minecraft-server = {
      serviceConfig.LoadCredential = ["whitelist:${cfg.whitelistFile}"];
      # Runs after upstream's own link to its generated file, and replaces it.
      preStart = lib.mkAfter ''
        ln -sf "$CREDENTIALS_DIRECTORY/whitelist" whitelist.json
      '';
    };
  };
}
