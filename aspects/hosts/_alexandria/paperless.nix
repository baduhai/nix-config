{ config, inputs, lib, ... }:

let
  inherit (inputs.self.lib) mkContainer mkNginxVHosts;
  service = lib.findFirst (entry: entry.name == "paperless") null inputs.self.services;
  index = 8;
  address = "10.233.${toString index}.2";
  port = 28981;
  oidcEnv = "/run/agenix/paperless-oidc";
  aiEnv = "/run/agenix/paperless-ai";
in
{
  age.secrets.paperless-oidc = {
    file = "${inputs.self}/secrets/paperless-oidc.env.age";
    group = toString config.ids.gids.paperless;
    mode = "0440";
  };

  age.secrets.paperless-ai = {
    file = "${inputs.self}/secrets/paperless-ai.env.age";
    mode = "0400";
  };

  services.nginx.virtualHosts = mkNginxVHosts {
    domains.${service.domain} = {
      http2 = true;
      extraConfig = "client_max_body_size 100M;";
      locations."/" = {
        proxyPass = "http://${address}:${toString port}";
        proxyWebsockets = true;
      };
    };
  };

  containers.paperless = mkContainer {
    inherit index;
    config = {
      services.paperless = {
        enable = true;
        inherit address port;
        environmentFile = oidcEnv;
        # Use the cached Tesseract build with all language data.
        tesseractLanguages = null;
        settings = {
          PAPERLESS_URL = "https://${service.domain}";
          PAPERLESS_OCR_LANGUAGE = "por+deu+eng";
          PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";
          PAPERLESS_ACCOUNT_ALLOW_SIGNUPS = false;
          PAPERLESS_SOCIALACCOUNT_ALLOW_SIGNUPS = false;
          PAPERLESS_DISABLE_REGULAR_LOGIN = true;
          PAPERLESS_AI_ENABLED = true;
          PAPERLESS_AI_LLM_BACKEND = "openai-like";
          PAPERLESS_AI_LLM_ENDPOINT = "https://opencode.ai/inference/go/openai/v1";
          PAPERLESS_AI_LLM_MODEL = "mimo-v2.6-flash";
          PAPERLESS_AI_LLM_ALLOW_INTERNAL_ENDPOINTS = false;
          # OpenCode Go requires a session header on chat requests.
          PAPERLESS_AI_LLM_EXTRA_PARAMS = builtins.toJSON {
            extra_headers.x-opencode-session = "paperless-alexandria";
          };
        };
      };
      systemd.services = lib.genAttrs [ "paperless-web" "paperless-task-queue" ] (_: {
        serviceConfig.EnvironmentFile = [ aiEnv ];
      });
    };
  };
}
