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
      # Topic URL comes from data/services.nix like every other service
      # reference. ntfy has no auth: it is reachable only over the tailnet.
      ntfyService = lib.findFirst (s: s.name == "ntfy") (
        throw "alerts module: no `ntfy` entry in data/services.nix"
      ) inputs.self.services;
      ntfyTopicUrl = "https://${ntfyService.domain}/alerts";

      # The internal mirror ntfy on trantor (aspects/hosts/_trantor/ntfy-mirror.nix):
      # every alert is published to both buses, so an alert about one server
      # still arrives when the other server (or the primary's nginx) is down.
      ntfyMirrorBase = "http://${inputs.self.hosts.trantor.tailscaleIP}:2587";
      ntfyMirrorUrl = "${ntfyMirrorBase}/alerts";

      # Posts one message to the ntfy `alerts` topic on every bus. Success is
      # "at least one bus took it": the primary alone when trantor is down, the
      # mirror alone when alexandria is down, both normally. Only when neither
      # accepts it does the caller retry on its next tick.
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
          sent=0
          for url in "${ntfyTopicUrl}" "${ntfyMirrorUrl}"; do
            if curl -fsS --max-time 15 \
              -H "Title: $title" \
              -H "Priority: $priority" \
              -H "Tags: $tags" \
              --data-binary "$message" \
              "$url" >/dev/null; then
              sent=1
            fi
          done
          [ "$sent" -eq 1 ]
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
                "$host: $unit is in failed state (Result=$result)."; then
              failed=1
            fi
          done < <(comm -13 <(printf '%s\n' "$previous") <(printf '%s\n' "$current"))

          while IFS= read -r unit; do
            [ -n "$unit" ] || continue
            if ! ntfy-alert -t "$host: $unit recovered" -g white_check_mark \
                "$host: $unit is no longer failed."; then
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

      # How to recognise each service as healthy through this host's own nginx.
      # Probes go to 127.0.0.1 with the service's Host header, i.e. the exact
      # path a browser takes (nginx -> upstream), so a 502 from a dead upstream
      # or an unpublished container port is caught, not just a failed unit.
      # `unit` is only for the alert text: knowing whether systemd thinks the
      # unit is active is what makes a silent 502 diagnosable from the phone.
      # Probe lines are tab-separated: `ok` is a regex and the 2xx-or-3xx
      # default contains `|`, which would split into the unit column.
      probes = {
        forgejo = {
          path = "/api/v1/version";
          ok = "200";
          unit = "container@forgejo";
        };
        vaultwarden = {
          path = "/alive";
          ok = "200";
          unit = "container@vaultwarden";
        };
        "pocket-id" = {
          path = "/healthz";
          ok = "204";
          unit = "container@pocket-id";
        };
        fusion = {
          path = "/";
          ok = "200";
          unit = "container@fusion";
        };
        nextcloud = {
          path = "/status.php";
          ok = "200";
          unit = "container@nextcloud";
        };
        jellyfin = {
          path = "/System/Info/Public";
          ok = "200";
          unit = "container@jellyfin";
        };
        ntfy = {
          path = "/v1/health";
          ok = "200";
          unit = "container@ntfy";
        };
        paperless = {
          path = "/";
          ok = "30[0-9]";
          unit = "container@paperless";
        };
        silverbullet = {
          path = "/";
          ok = "200";
          unit = "podman-silverbullet";
        };
      };
      probeFor = s: probes.${s.name} or {
        path = "/";
        ok = "2[0-9][0-9]|3[0-9][0-9]";
        unit = "";
      };
      localServices = lib.filter (s: s.host == config.networking.hostName) inputs.self.services;
      # Every service the *other* server hosts, probed over the tailnet: if a
      # whole host (or its nginx) dies, the surviving host is the one that can
      # still say so on the alerts topic.
      remoteServices = lib.filter (s: s.host != config.networking.hostName) inputs.self.services;
      hostIP = h: inputs.self.hosts.${h}.tailscaleIP or (throw "alerts module: ${h} has no tailscaleIP");
      probeLine =
        {
          key,
          label,
          s,
          base,
          unit,
        }:
        let
          p = probeFor s;
          unitPart = if unit == "" then p.unit else unit;
        in
        "${key}\t${label}\t${s.domain}\t${base}\t${p.path}\t${p.ok}\t${unitPart}";
      probeLines = lib.concatStringsSep "\n" (
        map
          (s: probeLine {
            key = s.name;
            label = s.name;
            inherit s;
            base = "https://127.0.0.1";
            unit = "";
          })
          localServices
        ++ map
          (s: probeLine {
            key = "${s.host}-${s.name}";
            label = "${s.host} ${s.name}";
            inherit s;
            base = "https://${hostIP s.host}";
            unit = "-"; # remote unit state is not knowable from here
          })
          remoteServices
        ++ lib.optionals (config.networking.hostName == "trantor") [
          # The mirror lives outside data/services.nix (it is not a service the
          # tailnet is meant to discover), but losing it blinds the alert path
          # when alexandria is down, so trantor watches it like its own.
          "ntfy-mirror\tntfy-mirror\tntfy-mirror\t${ntfyMirrorBase}\t/v1/health\t200\tcontainer@ntfy-mirror"
        ]
      );

      # Availability watcher: probes every service this host serves through its
      # own nginx and reports down/recovered transitions, so a service that is
      # up by systemd's reckoning but unreachable to clients (the case a failed
      # unit check cannot see) still reaches the alerts topic. Three bad checks
      # in a row before alerting keeps a restart from paging; recovery is
      # announced as soon as a probe passes again.
      healthWatcher = pkgs.writeShellApplication {
        name = "service-health-alert";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.gnugrep
          pkgs.systemd
          ntfyAlert
        ];
        text = ''
          host=$(uname -n)
          state_dir=/var/lib/service-health-alert
          mkdir -p "$state_dir"
          threshold=3
          failed=0

          while IFS=$'\t' read -r key label domain base path ok unit; do
            [ -n "$key" ] || continue
            url="$base$path"
            code=$(curl -sk -o /dev/null -m 10 -w '%{http_code}' \
              -H "Host: $domain" "$url" 2>/dev/null || true)
            [ -n "$code" ] || code=000

            state_file="$state_dir/$key"
            reported=ok
            count=0
            if [ -f "$state_file" ]; then
              read -r reported count < "$state_file" || true
            fi
            case "$reported" in ok|down) ;; *) reported=ok ;; esac
            case "$count" in ""|*[!0-9]*) count=0 ;; esac

            if printf '%s\n' "$code" | grep -Eq "^($ok)$"; then
              if [ "$reported" = down ]; then
                if ntfy-alert -t "$host: $label recovered" -g white_check_mark \
                    "$host: $label answers again ($code on $url)."; then
                  printf 'ok 0\n' > "$state_file"
                else
                  failed=1
                fi
              else
                printf 'ok 0\n' > "$state_file"
              fi
            else
              count=$((count + 1))
              if [ "$reported" != down ] && [ "$count" -ge "$threshold" ]; then
                detail="last check got $code on $url, $count bad checks in a row"
                if [ -n "$unit" ] && [ "$unit" != "-" ]; then
                  state=$(systemctl is-active "$unit" 2>/dev/null || true)
                  detail="$detail; $unit is ''${state:-unknown}"
                fi
                if ntfy-alert -t "$host: $label down" -p high -g rotating_light \
                    "$host: $label is not answering: $detail."; then
                  printf 'down %s\n' "$count" > "$state_file"
                else
                  failed=1
                fi
              else
                printf '%s %s\n' "$reported" "$count" > "$state_file"
              fi
            fi
          done <<'PROBES'
          ${probeLines}
          PROBES

          [ "$failed" -eq 0 ]
        '';
      };
    in
    lib.mkMerge [
      {
        environment.systemPackages = [ ntfyAlert ];

        systemd.services.systemd-failure-alert = {
          description = "Report failed systemd units to ntfy";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "systemd-failure-alert";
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

        systemd.services.service-health-alert = {
          description = "Probe local service endpoints and report down/recovered to ntfy";
          wantedBy = [ "multi-user.target" ];
          after = [
            "network-online.target"
            "nginx.service"
          ];
          wants = [
            "network-online.target"
            "nginx.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "service-health-alert";
            ExecStart = "${healthWatcher}/bin/service-health-alert";
            ProtectHome = true;
            PrivateTmp = true;
            NoNewPrivileges = true;
          };
        };

        systemd.timers.service-health-alert = {
          description = "Watch local service availability";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            Unit = "service-health-alert.service";
            # First check waits for containers to come up after a boot; three
            # failed checks are needed before an alert, so this leaves ~5 min.
            OnBootSec = "3min";
            OnUnitActiveSec = "1min";
            AccuracySec = "10s";
          };
        };
      }
      # trantor's root is ephemeral: keep the "already alerted" state across
      # reboots so a persistent failure does not re-notify every boot.
      (lib.optionalAttrs (options ? environment.persistence) {
        environment.persistence.main.directories = [
          "/var/lib/systemd-failure-alert"
          "/var/lib/service-health-alert"
        ];
      })
    ];
}
