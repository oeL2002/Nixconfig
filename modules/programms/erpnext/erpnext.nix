# ERPNext, for trying it out. Not a production setup: the stack ships with
# admin/admin, no TLS and no backups.
#
# Nothing in nixpkgs packages Frappe or ERPNext, so this runs upstream's own
# containers. compose.yml is frappe_docker's pwd.yml, vendored verbatim so the
# image tags are pinned by this repo rather than by whatever main says today --
# refresh it from
#   https://raw.githubusercontent.com/frappe/frappe_docker/main/pwd.yml
#
# Ten containers on 8 GB: MariaDB, two Redis, gunicorn, two workers, the
# scheduler, node/socket.io and nginx. It fits, with the swap partition doing
# some of the work. Drop queue-short and scheduler from compose.yml if it
# thrashes.
{pkgs, ...}: {
  virtualisation.docker.enable = true;

  # First start pulls ~2 GB of images and then runs create-site, which builds
  # the database from scratch. Minutes, not seconds; the unit stays "activating"
  # meanwhile. `docker compose -p erpnext logs -f create-site` is the progress
  # bar.
  systemd.services.erpnext = let
    compose = "${pkgs.docker-compose}/bin/docker-compose -p erpnext -f ${./compose.yml}";
  in {
    description = "ERPNext (upstream frappe_docker stack)";
    wantedBy = ["multi-user.target"];
    requires = ["docker.service"];
    after = ["docker.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "30min";
      ExecStart = "${compose} up -d --wait";
      ExecStop = "${compose} down";
    };
  };

  # Images and, more to the point, the MariaDB and sites volumes. Without this
  # the tmpfs root takes the whole install with it on reboot and create-site
  # runs again from nothing.
  environment.persistence."/persist".directories = [
    "/var/lib/docker"
  ];

  # http://nixosserver1:8080, admin/admin. Open on every interface, which here
  # is the LAN and the tailnet; the router forwards nothing to this box. If the
  # trial outlives the afternoon, delete this and put it behind
  # networking.firewall.interfaces."tailscale0".allowedTCPPorts instead.
  networking.firewall.allowedTCPPorts = [8080];
}
