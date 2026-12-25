{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  inherit (inputs.self.lib) mkNginxVHosts;
  services = inputs.self.services;
  hosts = inputs.self.hosts;

  service = lib.findFirst (s: s.name == "grafana") (
    throw "monitoring: no `grafana` entry in data/services.nix"
  ) services;
  pocketId = lib.findFirst (s: s.name == "pocket-id") (
    throw "monitoring: no `pocket-id` entry in data/services.nix"
  ) services;
  oidcBase = "https://${pocketId.domain}";

  # Hosted by terry's tailscale serve (not a data/services.nix entry: it is not
  # a service the tailnet is meant to discover), probed so the dashboard shows
  # whether the phone's Hermes Webapp is answering.
  extraProbes = [
    {
      name = "hermes";
      host = "terry";
      domain = "terry.penguin-chicken.ts.net";
      path = "/";
    }
  ];

  # Same probe paths the alert module uses, so the dashboard and the pages
  # agree on what "up" means for each app.
  probePaths = {
    forgejo = "/api/v1/version";
    vaultwarden = "/alive";
    "pocket-id" = "/healthz";
    fusion = "/";
    nextcloud = "/status.php";
    jellyfin = "/System/Info/Public";
    ntfy = "/v1/health";
    paperless = "/";
    silverbullet = "/";
    wygiwyh = "/";
    grafana = "/";
  };

  prometheusPort = 9090;
  blackboxPort = 9115;
  # 3000 is silverbullet's podman publish, 3001 is wygiwyh — keep Grafana clear.
  grafanaPort = 3030;
  nodePort = 9100;

  # Dashboards live next to this module; the store copy is the provisioning
  # directory Grafana watches.
  dashboardsDir = ./grafana-dashboards;

  blackboxConfig = (pkgs.formats.yaml { }).generate "homelab-blackbox.yml" {
    modules.http = {
      prober = "http";
      timeout = "5s";
      http = {
        valid_http_versions = [
          "HTTP/1.1"
          "HTTP/2.0"
        ];
        # 2xx/3xx only: the exact per-service status codes stay in
        # aspects/alerts.nix, this exporter answers "is it answering".
        valid_status_codes = [
          200
          201
          204
          301
          302
          303
          307
          308
        ];
        method = "GET";
        follow_redirects = false;
        preferred_ip_protocol = "ip4";
        ip_protocol_fallback = false;
        tls_config.insecure_skip_verify = false;
      };
    };
  };
in
{
  age.secrets = {
    grafana-oidc-secret = {
      file = "${inputs.self}/secrets/grafana-oidc-secret.age";
      owner = "grafana";
      group = "grafana";
      mode = "0400";
    };
    grafana-secret-key = {
      file = "${inputs.self}/secrets/grafana-secret-key.age";
      owner = "grafana";
      group = "grafana";
      mode = "0400";
    };
    grafana-admin-password = {
      file = "${inputs.self}/secrets/grafana-admin-password.age";
      owner = "grafana";
      group = "grafana";
      mode = "0400";
    };
  };

  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = prometheusPort;
    retentionTime = "90d";
    globalConfig = {
      scrape_interval = "15s";
      evaluation_interval = "15s";
      external_labels.homelab = "baduhai";
    };
    scrapeConfigs = [
      {
        job_name = "prometheus";
        static_configs = [ { targets = [ "127.0.0.1:${toString prometheusPort}" ]; } ];
      }
      {
        job_name = "node";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString nodePort}" ];
            labels = {
              host = "alexandria";
              role = "server";
            };
          }
          {
            targets = [ "${hosts.trantor.tailscaleIP}:${toString nodePort}" ];
            labels = {
              host = "trantor";
              role = "server";
            };
          }
          {
            targets = [ "${hosts.terry.tailscaleIP}:${toString nodePort}" ];
            labels = {
              host = "terry";
              role = "phone";
            };
          }
        ];
      }
      {
        job_name = "blackbox";
        metrics_path = "/probe";
        params.module = [ "http" ];
        static_configs = map (s: {
          targets = [ "https://${s.domain}${probePaths.${s.name} or "/"}" ];
          labels = {
            service = s.name;
            host = s.host;
            domain = s.domain;
          };
        }) services ++ map (e: {
          targets = [ "https://${e.domain}${e.path}" ];
          labels = {
            service = e.name;
            host = e.host;
            domain = e.domain;
          };
        }) extraProbes;
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "service" ];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:${toString blackboxPort}";
          }
        ];
      }
    ];
  };

  services.prometheus.exporters.blackbox = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = blackboxPort;
    configFile = blackboxConfig;
  };

  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "127.0.0.1";
        http_port = grafanaPort;
        domain = service.domain;
        root_url = "https://${service.domain}/";
        serve_from_sub_path = false;
        enforce_domain = false;
      };
      security = {
        admin_user = "admin";
        # $__file{} is Grafana's file provider: the value is read from the
        # agenix-decrypted file at start-up, so no secret enters the Nix store.
        admin_password = "$__file{${config.age.secrets.grafana-admin-password.path}}";
        secret_key = "$__file{${config.age.secrets.grafana-secret-key.path}}";
        disable_gravatar = true;
        cookie_secure = true;
        cookie_samesite = "lax";
        strict_transport_security = true;
      };
      users = {
        default_theme = "dark";
        allow_sign_up = false;
        auto_assign_org = true;
        auto_assign_org_role = "Viewer";
      };
      "auth.anonymous".enabled = false;
      analytics = {
        reporting_enabled = false;
        check_for_updates = false;
        check_for_plugin_updates = false;
        feedback_links_enabled = false;
      };
      "auth.generic_oauth" = {
        enabled = true;
        name = "Pocket ID";
        allow_sign_up = true;
        auto_login = false;
        client_id = "fe3d129c-acd2-4ab3-b585-8492fc6ff154";
        client_secret = "$__file{${config.age.secrets.grafana-oidc-secret.path}}";
        scopes = "openid profile email groups";
        auth_url = "${oidcBase}/authorize";
        token_url = "${oidcBase}/api/oidc/token";
        api_url = "${oidcBase}/api/oidc/userinfo";
        login_attribute_path = "preferred_username";
        email_attribute_path = "email";
        name_attribute_path = "name";
        groups_attribute_path = "groups";
        role_attribute_path = "contains(groups[*], 'admin') && 'Admin' || 'Viewer'";
        use_pkce = true;
      };
      dashboards.default_home_dashboard_path = "${dashboardsDir}/homelab-overview.json";
    };
    provision = {
      enable = true;
      datasources.settings = {
        apiVersion = 1;
        datasources = [
          {
            name = "Prometheus";
            type = "prometheus";
            access = "proxy";
            uid = "prometheus";
            url = "http://127.0.0.1:${toString prometheusPort}";
            isDefault = true;
            editable = false;
            jsonData = {
              timeInterval = "15s";
              httpMethod = "POST";
              manageAlerts = false;
            };
          }
        ];
      };
      dashboards.settings = {
        apiVersion = 1;
        providers = [
          {
            name = "homelab";
            orgId = 1;
            folder = "Homelab";
            type = "file";
            disableDeletion = true;
            updateIntervalSeconds = 30;
            allowUiUpdates = false;
            options.path = dashboardsDir;
          }
        ];
      };
    };
  };

  services.nginx.virtualHosts = mkNginxVHosts {
    domains.${service.domain} = {
      http2 = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString grafanaPort}";
        proxyWebsockets = true;
        extraConfig = ''
          proxy_read_timeout 300s;
          proxy_send_timeout 300s;
        '';
      };
    };
  };
}
