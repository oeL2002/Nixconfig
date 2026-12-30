# OpenTofu for what lives outside the hosts: the tailnet's policy and DNS, and
# the Infomaniak DNS zones. Written in Nix and turned into config.tf.json by
# terranix. See docs/infra.md.
{
  pkgs,
  terranix,
  agenix,
  serviceNodes,
}: let
  inherit (pkgs.stdenv.hostPlatform) system;

  # Infomaniak's own provider, not in nixpkgs. Lowercase homepage, because the
  # path withPlugins derives from it must match `source` in main.nix.
  infomaniak = pkgs.terraform-providers.mkProvider {
    owner = "Infomaniak";
    repo = "terraform-provider-infomaniak";
    rev = "v1.4.1";
    spdx = "MPL-2.0";
    hash = "sha256-i9bAEgesSfnsx6sbQQouyEKPUk98C6pk8chF8peMP18=";
    vendorHash = "sha256-UCGfwd//g+B9+co338YYADNGfxYtW1TWJ+/FDLvfPXs=";
    homepage = "https://registry.terraform.io/providers/infomaniak/infomaniak";
  };

  # Every provider pinned here, so `tofu init` never downloads one.
  tofu = pkgs.opentofu.withPlugins (p: [p.tailscale_tailscale infomaniak]);

  config = terranix.lib.terranixConfiguration {
    inherit system;
    modules = [./main.nix ./tailscale.nix ./dns.nix (import ./service-nodes.nix serviceNodes)];
  };

  app = pkgs.writeShellApplication {
    name = "infra";
    runtimeInputs = [tofu agenix pkgs.git pkgs.curl pkgs.jq];
    text = ''
      root=$(git rev-parse --show-toplevel)

      # TAILSCALE_OAUTH_CLIENT_ID, TAILSCALE_OAUTH_CLIENT_SECRET,
      # INFOMANIAK_TOKEN, TF_STATE_PASSPHRASE. agenix resolves recipients
      # from secrets.nix in the current directory, hence the cd.
      secrets=$(cd "$root/secrets" && agenix -d infra.env.age)
      set -a
      # shellcheck disable=SC1091
      source /dev/stdin <<<"$secrets"
      set +a
      unset secrets
      : "''${TAILSCALE_OAUTH_CLIENT_ID:?missing in infra.env.age}"
      : "''${TAILSCALE_OAUTH_CLIENT_SECRET:?missing in infra.env.age}"
      : "''${INFOMANIAK_TOKEN:?missing in infra.env.age}"
      : "''${TF_STATE_PASSPHRASE:?missing in infra.env.age}"
      export TF_VAR_state_passphrase=$TF_STATE_PASSPHRASE

      cd "$root/infra"

      # `infra dump <zone>...`: the live tailnet policy, DNS settings and zone
      # records as JSON, to copy into the Nix files before the first import.
      if [ "''${1:-}" = dump ]; then
        shift
        ts=$(curl -fsS https://api.tailscale.com/api/v2/oauth/token \
          --data-urlencode "client_id=$TAILSCALE_OAUTH_CLIENT_ID" \
          --data-urlencode "client_secret=$TAILSCALE_OAUTH_CLIENT_SECRET" | jq -r .access_token)
        tsget() { curl -fsS -H "Authorization: Bearer $ts" "https://api.tailscale.com/api/v2/tailnet/-/$1"; }
        echo "== tailscale policy (HuJSON)"
        curl -fsS -H "Authorization: Bearer $ts" -H "Accept: application/hujson" \
          https://api.tailscale.com/api/v2/tailnet/-/acl
        echo
        for p in dns/nameservers dns/preferences dns/searchpaths dns/split-dns settings; do
          echo "== tailscale $p"
          tsget "$p" | jq .
        done
        echo "== tailscale devices"
        tsget "devices?fields=all" | jq '[.devices[] | {name, hostname, user, tags,
          authorized, keyExpiryDisabled, advertisedRoutes, enabledRoutes}]'
        for zone in "$@"; do
          echo "== infomaniak $zone"
          curl -fsS -H "Authorization: Bearer $INFOMANIAK_TOKEN" \
            "https://api.infomaniak.com/2/zones/$zone/records" | jq .
        done
        exit
      fi

      ln -sfn ${config} config.tf.json
      tofu init -input=false >/dev/null
      tofu "$@"
    '';
  };
in {
  inherit tofu config app;

  # Catches a provider bump that breaks the build, or a config the providers'
  # schemas reject. Offline: validate reads no state and calls no API.
  check = pkgs.runCommand "infra-validate" {nativeBuildInputs = [tofu];} ''
    cp ${config} config.tf.json
    tofu init -backend=false -input=false >/dev/null
    tofu validate
    touch $out
  '';
}
