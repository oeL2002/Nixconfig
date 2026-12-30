# Infomaniak DNS zones, one file per zone in zones/. A zone file is an attrset
# of records, keyed by a name that becomes part of the resource address:
#
#   mx = { source = "."; type = "MX"; data = { priority = 10; target = "mx.example.com"; }; importId = 123; };
#
# `data` holds the value in parts (see zones/johr.ch.nix); ttl defaults to 3600.
# importId is the record's id at Infomaniak (`infra dump`). It adopts the live
# record instead of creating a duplicate, and can be dropped once applied.
{lib, ...}: let
  zones = {
    "johr.ch" = import ./zones/johr.ch.nix;
  };

  slug = lib.replaceStrings ["." "-"] ["_" "_"];

  records = lib.concatLists (lib.mapAttrsToList (zone: rs:
    lib.mapAttrsToList (name: r:
      r
      // {
        inherit zone;
        key = "${slug zone}_${name}";
      })
    rs)
  zones);
in {
  resource.infomaniak_zone = lib.mapAttrs' (zone: _:
    lib.nameValuePair (slug zone) {
      fqdn = zone;
      # Deleting the zone takes every record with it, mail included.
      lifecycle.prevent_destroy = true;
    })
  zones;

  resource.infomaniak_record = lib.listToAttrs (map (r:
    lib.nameValuePair r.key {
      zone_fqdn = r.zone;
      inherit (r) source type data;
      # Explicit, so a rebuilt zone gets the same TTLs and not a new default.
      ttl = r.ttl or 3600;
    })
  records);

  import =
    lib.mapAttrsToList (zone: _: {
      to = "infomaniak_zone.${slug zone}";
      id = zone;
    })
    zones
    ++ map (r: {
      to = "infomaniak_record.${r.key}";
      id = "${r.zone},${toString r.importId}";
    }) (lib.filter (r: r ? importId) records);
}
