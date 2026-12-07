{
  inputs,
  pkgs,
  ...
}:

let
  mkNginxVHosts = inputs.self.lib.mkNginxVHosts;
  mkContainer = inputs.self.lib.mkContainer;
  # Kept out of the container's own `pkgs` (which comes from nixpkgs-stable):
  # reading the container's pkgs to set its platform would be a cycle.
  hostPkgs = pkgs;
in

{
  services.nginx.virtualHosts = mkNginxVHosts {
    domains."cloud.baduhai.dev".locations."/".proxyPass = "http://10.233.5.2/";
  };

  age.secrets = {
    "nextcloud-secrets.json" = {
      file = "${inputs.self}/secrets/nextcloud-secrets.json.age";
      owner = "nextcloud";
      group = "nextcloud";
    };
    nextcloud-adminpass = {
      file = "${inputs.self}/secrets/nextcloud-adminpass.age";
      owner = "nextcloud";
      group = "nextcloud";
    };
  };

  # The host still owns the decrypted secrets, so the service user must exist
  # here too (pinned to the container's uid/gid).
  users = {
    users.nextcloud = {
      isSystemUser = true;
      group = "nextcloud";
      uid = 985;
    };
    groups.nextcloud.gid = 985;
  };

  containers.nextcloud =
    (mkContainer {
      index = 5;
      config =
        {
          lib,
          config,
          pkgs,
          ...
        }:
        {
          # Same reasoning as jellyfin.nix: this container runs a different
          # nixpkgs than the host, so pin the platform by system name instead of
          # letting nixos-containers hand over the host's stdenv platform
          # (which the container's lib treats as a cross build).
          nixpkgs.hostPlatform = lib.mkForce hostPkgs.stdenv.hostPlatform.system;

          # uid/gid pinned to the host's existing on-disk ownership so the moved
          # data keeps its owner without a recursive chown.
          users = {
            users.nextcloud.uid = 985;
            groups.nextcloud.gid = 985;
          };

          # 26.11 dropped postgresql_14, and the default still follows
          # stateVersion (22.11), so pin the current major explicitly. The
          # data dir is upgraded with pg_upgrade before this config is applied.
          services.postgresql.package = pkgs.postgresql_18;

          services.nextcloud = {
            enable = true;
            package = pkgs.nextcloud35;
            datadir = "/data/nextcloud";
            hostName = "cloud.baduhai.dev";
            configureRedis = true;
            https = false; # TLS is terminated by the host nginx
            secretFile = "/run/agenix/nextcloud-secrets.json";
            database.createLocally = true;
            maxUploadSize = "16G";
            extraApps = {
              inherit (config.services.nextcloud.package.packages.apps)
                calendar
                contacts
                tasks
                user_oidc
                ;
            };
            extraAppsEnable = true;
            caching = {
              apcu = true;
              redis = true;
            };
            settings = {
              trusted_proxies = [
                "10.233.5.1"
                "127.0.0.1"
              ];
              default_phone_region = "BR";
              maintenance_window_start = "4";
              allow_local_remote_servers = true;
              enabledPreviewProviders = [
                "OC\\Preview\\BMP"
                "OC\\Preview\\EMF"
                "OC\\Preview\\Font"
                "OC\\Preview\\GIF"
                "OC\\Preview\\HEIC"
                "OC\\Preview\\Illustrator"
                "OC\\Preview\\JPEG"
                "OC\\Preview\\Krita"
                "OC\\Preview\\MarkDown"
                "OC\\Preview\\Movie"
                "OC\\Preview\\MP3"
                "OC\\Preview\\MSOffice2003"
                "OC\\Preview\\MSOffice2007"
                "OC\\Preview\\MSOfficeDoc"
                "OC\\Preview\\OpenDocument"
                "OC\\Preview\\PDF"
                "OC\\Preview\\Photoshop"
                "OC\\Preview\\PNG"
                "OC\\Preview\\Postscript"
                "OC\\Preview\\SVG"
                "OC\\Preview\\TIFF"
                "OC\\Preview\\TXT"
                "OC\\Preview\\XBitmap"
              ];
            };
            config = {
              dbtype = "pgsql";
              # The admin user is created once with `nextcloud-occ user:add`;
              # 26.11 removed adminpassFile.
            };
            phpOptions = {
              "opcache.interned_strings_buffer" = "16";
            };
          };
        };
    })
    // {
      # alexandria runs stable, and the container follows the same channel.
      nixpkgs = inputs.nixpkgs-stable.outPath;
    };
}
