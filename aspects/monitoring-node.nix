{
  flake.modules.nixos.monitoring-node =
    { pkgs, ... }:
    let
      # Prometheus textfile metrics describing the NixOS side of the host:
      # which generation is live, when it was activated, and whether a reboot
      # or a rollback left the running system out of step with the profile.
      # node_exporter's textfile collector re-reads the file on every scrape.
      textfileDir = "/var/lib/node-exporter-textfile";
      nixStateMetrics = pkgs.writeShellApplication {
        name = "nixos-state-metrics";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnugrep
        ];
        text = ''
          set -euo pipefail
          dir="${textfileDir}"
          mkdir -p "$dir"
          tmp="$dir/.nixos.prom.tmp"

          current=$(readlink -f /run/current-system)
          booted=$(readlink -f /run/booted-system)
          profile=$(readlink -f /nix/var/nix/profiles/system)
          # The profile symlink itself is system-<N>-link; -f already resolved it.
          gen=$(readlink /nix/var/nix/profiles/system | sed -n 's/^system-\([0-9][0-9]*\)-link$/\1/p')
          gen="''${gen:-0}"
          activated=$(stat -c %Y "/nix/var/nix/profiles/system-$gen-link" 2>/dev/null || echo 0)
          pending=0
          [ "$current" = "$booted" ] || pending=1
          drift=0
          [ "$current" = "$profile" ] || drift=1

          {
            echo "# HELP nixos_generation_current Active NixOS generation number"
            echo "# TYPE nixos_generation_current gauge"
            echo "nixos_generation_current $gen"
            echo "# HELP nixos_generation_activated_timestamp_seconds Unix time the active generation was activated"
            echo "# TYPE nixos_generation_activated_timestamp_seconds gauge"
            echo "nixos_generation_activated_timestamp_seconds $activated"
            echo "# HELP nixos_reboot_pending 1 when the running system differs from the booted one"
            echo "# TYPE nixos_reboot_pending gauge"
            echo "nixos_reboot_pending $pending"
            echo "# HELP nixos_activation_drift 1 when the running system differs from the system profile"
            echo "# TYPE nixos_activation_drift gauge"
            echo "nixos_activation_drift $drift"
          } > "$tmp"
          mv "$tmp" "$dir/nixos.prom"
        '';
      };
    in
    {
      services.prometheus.exporters.node = {
        enable = true;
        listenAddress = "0.0.0.0";
        port = 9100;
        enabledCollectors = [
          "systemd"
          "textfile"
        ];
        extraFlags = [ "--collector.textfile.directory=${textfileDir}" ];
      };

      # Scraped from alexandria over the tailnet only.
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 9100 ];

      systemd.tmpfiles.rules = [ "d ${textfileDir} 0755 root root -" ];

      systemd.services.nixos-state-metrics = {
        description = "Write NixOS generation metrics for node_exporter";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${nixStateMetrics}/bin/nixos-state-metrics";
        };
      };

      systemd.timers.nixos-state-metrics = {
        description = "Refresh NixOS generation metrics";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          Unit = "nixos-state-metrics.service";
          OnBootSec = "30s";
          OnUnitActiveSec = "5min";
          AccuracySec = "30s";
        };
      };
    };
}
