{
  inputs,
  pkgs,
  ...
}:

let
  mkNginxVHosts = inputs.self.lib.mkNginxVHosts;
  mkContainer = inputs.self.lib.mkContainer;
  # The container evaluates its own nixpkgs instance, which does not carry the
  # host's overlays. packages/silverbullet.nix (3.0.1, needed for MCP) is such
  # an overlay, so hand the host's package over explicitly.
  hostPkgs = pkgs;
in

{
  services.nginx.virtualHosts = mkNginxVHosts {
    domains."notes.baduhai.dev" = {
      # The sync engine opens enough parallel requests that HTTP/1.1's
      # six-connection-per-host limit stalls it, and attachments are notes.
      http2 = true;
      extraConfig = ''
        client_max_body_size 100M;
      '';
      locations."/" = {
        proxyPass = "http://10.233.7.2:3000";
      };
      # An event stream has to reach the browser unbuffered: if a proxy buffers
      # or compresses it, the 30s keep-alive pings never arrive and live
      # updating silently degrades to polling.
      locations."/.events" = {
        proxyPass = "http://10.233.7.2:3000";
        extraConfig = ''
          proxy_http_version 1.1;
          proxy_set_header Connection "";
          proxy_set_header Host $host;
          proxy_buffering off;
          proxy_cache off;
          gzip off;
          proxy_read_timeout 1h;
        '';
      };
    };
  };

  # The initial local administrator is created once, out of band, with
  # `silverbullet setup` (see the commit that introduced this module). Its
  # password lives in agenix so it is recoverable: the local admin is the only
  # way into the dashboard until an SSO account exists, and the way back in if
  # Pocket ID is ever unreachable.
  age.secrets.silverbullet-adminpass = {
    file = "${inputs.self}/secrets/silverbullet-adminpass.age";
  };

  containers.silverbullet = mkContainer {
    index = 7;
    config = { pkgs, ... }: {
      # SilverBullet keeps page history in a git repository inside the space.
      # The service runs with a minimal PATH, so git has to be added to it
      # explicitly; without it the server logs "Managed revisions configured
      # but git is not installed" and drops page history.
      systemd.services.silverbullet.path = [ pkgs.git ];
      environment.systemPackages = [ pkgs.git ];

      # SilverBullet keeps its whole server state (accounts, spaces,
      # OIDC provider including the client secret) in this data folder, so it
      # is the one thing that must survive: it lives in the container root,
      # which nixos-container keeps at /var/lib/nixos-containers/silverbullet.
      services.silverbullet = {
        enable = true;
        package = hostPkgs.silverbullet;
        listenAddress = "0.0.0.0";
        listenPort = 3000;
        spaceDir = "/var/lib/silverbullet";
      };
    };
  };
}
