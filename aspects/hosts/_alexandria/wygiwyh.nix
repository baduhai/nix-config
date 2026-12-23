{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  inherit (inputs.self.lib) mkNginxVHosts;
  service = lib.findFirst (entry: entry.name == "wygiwyh") null inputs.self.services;
  appPort = 3001;

  # The upstream container runs as uid/gid 100/101. The image has no
  # attachments directory, so the bind mount's host directory must be writable
  # by that uid before the first upload.
  appUid = 100;
  appGid = 101;
in
{
  age.secrets.wygiwyh-env = {
    file = "${inputs.self}/secrets/wygiwyh-env.age";
    mode = "0400";
  };

  # A deliberately small, dedicated PostgreSQL cluster: this is finance data
  # and must not share backups, major-version upgrades or restore operations
  # with Nextcloud's database inside its container.
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_18;
    enableTCPIP = true;
    # NixOS's PostgreSQL module binds all interfaces when TCP is enabled.
    # Only the application on this host uses the database, so keep it on
    # loopback rather than exposing port 5432 to the LAN/tailnet.
    settings.listen_addresses = lib.mkForce "127.0.0.1";
    ensureDatabases = [ "wygiwyh" ];
    ensureUsers = [
      {
        name = "wygiwyh";
        ensureDBOwnership = true;
      }
    ];
  };

  services.nginx.virtualHosts = mkNginxVHosts {
    domains.${service.domain} = {
      http2 = true;
      extraConfig = ''
        client_max_body_size 50M;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString appPort}";
        proxyWebsockets = true;
      };
    };
  };

  # Nightly local copies of the database and receipts pasted into the app.
  # They keep one previous copy each; they are not off-host backups.
  services.postgresqlBackup = {
    enable = true;
    databases = [ "wygiwyh" ];
    location = "/var/backup/wygiwyh";
    startAt = "*-*-* 03:30:00";
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/wygiwyh 0750 root root - -"
    "d /var/lib/wygiwyh/media 0700 ${toString appUid} ${toString appGid} - -"
  ];

  systemd.services.wygiwyh-media-backup = {
    description = "Back up WYGIWYH attachments";
    path = [
      pkgs.gnutar
      pkgs.gzip
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      umask 077
      dst=/var/backup/wygiwyh
      rm -f "$dst/media.prev.tar.gz"
      if [ -f "$dst/media.tar.gz" ]; then
        mv "$dst/media.tar.gz" "$dst/media.prev.tar.gz"
      fi
      tar -C /var/lib/wygiwyh -czf "$dst/media.in-progress.tar.gz" media
      mv "$dst/media.in-progress.tar.gz" "$dst/media.tar.gz"
    '';
  };

  systemd.timers.wygiwyh-media-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 03:35:00";
      Persistent = true;
    };
  };

  # Host networking lets Django reach PostgreSQL on the host's loopback; the
  # service is only reachable through nginx on the tailnet, and the firewall
  # does not open its app port.
  virtualisation.oci-containers = {
    backend = "podman";
    containers.wygiwyh = {
      image = "docker.io/eitchtee/wygiwyh@sha256:43ee784b6d0d1d322f24b48e8dd3a437e4fe6839e3da76ca78f0bcda9b5d1975";
      environmentFiles = [ config.age.secrets.wygiwyh-env.path ];
      volumes = [ "/var/lib/wygiwyh/media:/usr/src/app/attachments" ];
      extraOptions = [ "--network=host" ];
    };
  };

  # The container's /start runs migrations on launch, so it must not race the
  # database coming up.
  systemd.services.podman-wygiwyh = {
    after = [ "postgresql.service" ];
    wants = [ "postgresql.service" ];
  };
}
