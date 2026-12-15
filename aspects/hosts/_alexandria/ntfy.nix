{ inputs, pkgs, ... }:

let
  mkNginxVHosts = inputs.self.lib.mkNginxVHosts;
  mkContainer = inputs.self.lib.mkContainer;
  # Kept out of the container's own `pkgs` (stable) for the same reason as
  # jellyfin.nix/nextcloud.nix: reading it to set the platform would cycle.
  hostPkgs = pkgs;

  # Passwords are 48 random hex characters generated out-of-band; only their
  # bcrypt hashes belong in the store. The plaintexts live in the agenix
  # secret `ntfy-alerts-env` (host alert scripts) and in terry's Hermes env
  # file, never in this repo.
  authUsers = [
    "alerts:$2a$10$pDoD1yh8laaMth2f54tJJuMBLCtxvc8RELxz7Yjh9e1ecG5ZRCQUq:user"
    "hermes:$2a$10$ZyLqkI8Lru.7VBTDEGawtuuIa5UtVpErxk6HpGXCkg7hW3n.Jt3Mm:user"
    "phone:$2a$10$u0FrAHXvC1vNS5C5jE.zMOCcktTdCws2W6gKKOk98gVUG4wuHymhC:user"
  ];
in
{
  services.nginx.virtualHosts = mkNginxVHosts {
    domains."ntfy.baduhai.dev" = {
      # The Android app holds a single never-ending HTTP stream open (SSE on
      # /<topic>/json); a buffering proxy would swallow notifications until
      # the buffer flushes.
      http2 = true;
      locations."/" = {
        proxyPass = "http://10.233.7.2:2586";
        extraConfig = ''
          proxy_http_version 1.1;
          proxy_buffering off;
          proxy_request_buffering off;
          # Host/X-Forwarded-* come from recommendedProxySettings; adding a
          # second Host header makes ntfy's Go server answer 400.
          proxy_read_timeout 3m;
          proxy_send_timeout 3m;
          proxy_connect_timeout 3m;
          client_max_body_size 0;
          proxy_redirect http://$host/ https://$host/;
        '';
      };
    };
  };

  containers.ntfy =
    (mkContainer {
      index = 7;
      config =
        { lib, ... }:
        {
          nixpkgs.hostPlatform = lib.mkForce hostPkgs.stdenv.hostPlatform.system;

          services.ntfy-sh = {
            enable = true;
            settings = {
              base-url = "https://ntfy.baduhai.dev";
              # The module defaults to [::1]:2586, which the host's nginx
              # cannot reach across the container veth.
              listen-http = ":2586";
              behind-proxy = true;
              cache-duration = "12h";
              auth-default-access = "deny-all";
              auth-users = authUsers;
              # access is <user>:<topic>:<permission>.
              auth-access = [
                "alerts:alerts:wo" # host alert scripts: publish only
                "hermes:hermes:rw" # Hermes agent: subscribe + publish
                "phone:alerts:ro" # phone: read system alerts
                "phone:hermes:rw" # phone: chat back to Hermes
              ];
            };
          };
        };
    });
}
