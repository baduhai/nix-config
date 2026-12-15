{ inputs, pkgs, ... }:

let
  mkNginxVHosts = inputs.self.lib.mkNginxVHosts;
  mkContainer = inputs.self.lib.mkContainer;
  # Kept out of the container's own `pkgs` (stable) for the same reason as
  # jellyfin.nix/nextcloud.nix: reading it to set the platform would cycle.
  hostPkgs = pkgs;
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
          # The Android app's instant delivery uses the /<topic>/ws WebSocket;
          # recommendedProxySettings does not forward the upgrade headers, so
          # without these the handshake reaches ntfy as plain HTTP (40016) and
          # the app falls back to a keep-alive HTTP stream.
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection $connection_upgrade;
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
              # No accounts or ACLs on purpose: the only route in is the
              # tailnet (DNS points at alexandria's tailscale IP), same trust
              # boundary as the rest of baduhai.dev's private services.
              auth-default-access = "read-write";
            };
          };
        };
    });
}
