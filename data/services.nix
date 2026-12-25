# Shared service and host definitions
# This file can be imported directly (unlike aspects which use flake-parts)
{
  hosts = {
    alexandria = {
      lanIP = "192.168.0.2";
      tailscaleIP = "100.76.19.50";
    };
    trantor = {
      tailscaleIP = "100.108.5.90";
    };
    # Phone running Hermes; not a service host, but Prometheus scrapes its
    # node_exporter over the tailnet.
    terry = {
      tailscaleIP = "100.77.86.15";
    };
  };

  services = [
    {
      name = "vaultwarden";
      domain = "pass.baduhai.dev";
      host = "trantor";
      public = false;
    }
    {
      name = "forgejo";
      domain = "git.baduhai.dev";
      host = "trantor";
      public = false;
    }
    {
      name = "nextcloud";
      domain = "cloud.baduhai.dev";
      host = "alexandria";
      public = false;
    }
    {
      name = "jellyfin";
      domain = "jellyfin.baduhai.dev";
      host = "alexandria";
    }
    {
      name = "fusion";
      domain = "rss.baduhai.dev";
      host = "trantor";
    }
    {
      name = "pocket-id";
      domain = "auth.baduhai.dev";
      host = "trantor";
      public = false;
    }
    # Appended, never inserted: terranix names DNS records by list position
    # (service_<index>), so an entry added mid-list renumbers everything after
    # it and terraform would recreate those records.
    {
      name = "silverbullet";
      domain = "notes.baduhai.dev";
      host = "alexandria";
      public = false;
    }
    {
      name = "ntfy";
      domain = "ntfy.baduhai.dev";
      host = "alexandria";
      public = false;
    }
    {
      name = "paperless";
      domain = "paperless.baduhai.dev";
      host = "alexandria";
      public = false;
    }
    {
      name = "wygiwyh";
      domain = "budget.baduhai.dev";
      host = "alexandria";
      public = false;
    }
    {
      name = "grafana";
      domain = "grafana.baduhai.dev";
      host = "alexandria";
      public = false;
    }
  ];
}
