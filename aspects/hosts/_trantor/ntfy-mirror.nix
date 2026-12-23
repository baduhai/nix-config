{ inputs, ... }:

let
  mkContainer = inputs.self.lib.mkContainer;
  # Port the mirror answers on, on the host's tailnet address. 2587 = the
  # primary's 2586 + 1, so the pair reads as one service.
  port = 2587;
  hostIP = inputs.self.hosts.trantor.tailscaleIP;
in
{
  # A second, internal ntfy used only as the cross-monitoring alert bus.
  #
  # The primary ntfy lives on alexandria behind its nginx; if alexandria (or
  # that nginx) is down, the primary cannot carry the alert about it. Every
  # alert from both servers' watchers is therefore published to BOTH buses
  # (see aspects/alerts.nix): when one server dies, the surviving host's
  # message still lands on the bus that survived, with no terry or Hermes in
  # the path.
  #
  # Deliberately hidden: no public DNS record, no nginx vhost, no ACME cert.
  # It shares the host's network namespace and listens on a port the firewall
  # opens ONLY on tailscale0, so the tailnet is the whole reachable surface.
  containers.ntfy-mirror = mkContainer {
    index = 9;
    privateNetwork = false;
    config = { ... }: {
      services.ntfy-sh = {
        enable = true;
        settings = {
          base-url = "http://${hostIP}:${toString port}";
          listen-http = ":${toString port}";
          cache-duration = "12h";
          # Same trust boundary as the rest of the tailnet: no accounts/ACLs.
          auth-default-access = "read-write";
        };
      };
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
}
