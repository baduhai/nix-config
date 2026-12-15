{ inputs, ... }:

{
  flake.modules.nixos.alerts =
    {
      config,
      lib,
      pkgs,
      options,
      ...
    }:
    let
      # Posts one message to the ntfy `alerts` topic. Credentials and URL come
      # from the agenix env file so they never enter the Nix store; the unit
      # that calls it loads that file via EnvironmentFile.
      ntfyAlert = pkgs.writeShellApplication {
        name = "ntfy-alert";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
        ];
        text = ''
          title=$(uname -n)
          priority=default
          tags=warning
          while [ $# -gt 0 ]; do
            case "$1" in
              -t) title="$2"; shift 2 ;;
              -p) priority="$2"; shift 2 ;;
              -g) tags="$2"; shift 2 ;;
              --) shift; break ;;
              *) break ;;
            esac
          done
          if [ $# -eq 0 ]; then
            echo "usage: ntfy-alert [-t TITLE] [-p PRIORITY] [-g TAGS] MESSAGE" >&2
            exit 2
          fi
          message="$*"
          curl -fsS --max-time 15 \
            -u "$NTFY_AUTH" \
            -H "Title: $title" \
            -H "Priority: $priority" \
            -H "Tags: $tags" \
            --data-binary "$message" \
            "$NTFY_SERVER_URL/$NTFY_TOPIC" >/dev/null
        '';
      };

      # Publishes transitions in `systemctl --failed`: a unit that starts
      # failing is reported once, and its recovery once. The previous set
      # lives on disk so a persistent failure does not re-alert every minute
      # and the recovery can still be announced after the unit is reset.
      failureWatcher = pkgs.writeShellApplication {
        name = "systemd-failure-alert";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.gawk
          pkgs.systemd
          ntfyAlert
        ];
        text = ''
          host=$(uname -n)
          state_dir=/var/lib/systemd-failure-alert
          state_file=$state_dir/failed
          mkdir -p "$state_dir"
          touch "$state_file"

          current=$(systemctl list-units --state=failed --no-legend --plain | awk '{print $1}' | sort -u)
          previous=$(sort -u "$state_file")
          failed=0

          while IFS= read -r unit; do
            [ -n "$unit" ] || continue
            result=$(systemctl show "$unit" -p Result --value --no-pager 2>/dev/null || true)
            if ! ntfy-alert -t "$host: $unit failed" -p high -g rotating_light \
                "$unit is in failed state (Result=$result)."; then
              failed=1
            fi
          done < <(comm -13 <(printf '%s\n' "$previous") <(printf '%s\n' "$current"))

          while IFS= read -r unit; do
            [ -n "$unit" ] || continue
            if ! ntfy-alert -t "$host: $unit recovered" -g white_check_mark \
                "$unit is no longer failed."; then
              failed=1
            fi
          done < <(comm -23 <(printf '%s\n' "$previous") <(printf '%s\n' "$current"))

          # Only advance the state once every notice went out, so a failure
          # to reach ntfy is retried on the next tick instead of being lost.
          if [ "$failed" -eq 0 ]; then
            printf '%s\n' "$current" > "$state_file"
          else
            exit 1
          fi
        '';
      };
    in
    lib.mkMerge [
      {
      age.secrets.ntfy-alerts-env = {
        file = "${inputs.self}/secrets/ntfy-alerts-env.age";
        mode = "0400";
      };

      environment.systemPackages = [ ntfyAlert ];

      systemd.services.systemd-failure-alert = {
        description = "Report failed systemd units to ntfy";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          StateDirectory = "systemd-failure-alert";
          EnvironmentFile = config.age.secrets.ntfy-alerts-env.path;
          ExecStart = "${failureWatcher}/bin/systemd-failure-alert";
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
        };
      };

      systemd.timers.systemd-failure-alert = {
        description = "Watch for failed systemd units";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          Unit = "systemd-failure-alert.service";
          OnBootSec = "2min";
          OnUnitActiveSec = "1min";
          AccuracySec = "10s";
        };
      };

      }
      # trantor's root is ephemeral: keep the "already alerted" state across
      # reboots so a persistent failure does not re-notify every boot.
      (lib.optionalAttrs (options ? environment.persistence) {
        environment.persistence.main.directories = [ "/var/lib/systemd-failure-alert" ];
      })
    ];
}
