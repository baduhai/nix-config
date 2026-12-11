{
  inputs,
  ...
}:

let
  mkNginxVHosts = inputs.self.lib.mkNginxVHosts;

  # The upstream image, pinned by digest: `latest` and `3.0.1` resolve to the
  # same image today and a tag would move underneath us. It carries the static
  # /silverbullet binary plus Chromium, which is what enables the Runtime API
  # (and with it the `lua` and `screenshot` MCP tools).
  image = "ghcr.io/silverbulletmd/silverbullet@sha256:c6604f0daef79a842bbee366abb843f88723c4b0504549078da56778a9d854b4";

  # Numeric owner of the data folder; docker-entrypoint.sh drops to PUID/PGID.
  dataUid = 998;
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
        proxyPass = "http://127.0.0.1:3000";
      };
      # An event stream has to reach the browser unbuffered: if a proxy buffers
      # or compresses it, the 30s keep-alive pings never arrive and live
      # updating silently degrades to polling.
      locations."/.events" = {
        proxyPass = "http://127.0.0.1:3000";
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
  # `silverbullet setup`. Its password lives in agenix so it is recoverable:
  # the local admin is the only way into the dashboard if Pocket ID is ever
  # unreachable.
  age.secrets.silverbullet-adminpass = {
    file = "${inputs.self}/secrets/silverbullet-adminpass.age";
  };

  # Accounts, spaces, the OIDC provider (with its client secret) and the MCP
  # grants all live in the data folder, so it is the one thing that has to
  # survive. Only the app port is published, and only on loopback: the host's
  # nginx terminates TLS in front of it.
  systemd.tmpfiles.rules = [
    "d /var/lib/silverbullet 0700 ${toString dataUid} ${toString dataUid} - -"
  ];

  virtualisation.oci-containers = {
    backend = "podman";
    containers.silverbullet = {
      inherit image;
      environment = {
        PUID = toString dataUid;
        PGID = toString dataUid;
      };
      volumes = [ "/var/lib/silverbullet:/data" ];
      ports = [ "127.0.0.1:3000:3000" ];
    };
  };
}
