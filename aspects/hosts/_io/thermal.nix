{ pkgs, lib, ... }:

let
  # The ChromeOS EC owns the fan, but on this board its fan curve is driven by
  # the charger and 5V regulator sensors. The EC's "CPU" sensor is a board
  # thermistor that barely moves under load, so the fan can stay slow while the
  # actual CPU package cooks -- worst on battery, when the charger sensor is
  # cold and the EC sees no reason to spin up.
  #
  # This service watches the coretemp package sensor and forces the fan to
  # 100% while the package is hot, then hands control back to the EC once it
  # cools. It only ever boosts to full speed, so it never asks for less cooling
  # than the EC's own controller does.
  fanBoost = pkgs.writeShellApplication {
    name = "chromebook-fan-boost";
    runtimeInputs = [ pkgs.fw-ectool ];
    text = ''
      # Millidegrees Celsius. 72 C catches sustained load well before the
      # 100 C package critical trip, while leaving short idle bursts alone.
      high=72000
      low=62000

      pkg_temp() {
        for hwmon in /sys/class/hwmon/hwmon*; do
          if [ "$(cat "$hwmon/name" 2>/dev/null)" = coretemp ]; then
            cat "$hwmon/temp1_input"
            return 0
          fi
        done
        return 1
      }

      boosted=0

      restore_ec_control() {
        if [ "$boosted" -eq 1 ]; then
          ectool autofanctrl >/dev/null 2>&1 || true
          boosted=0
        fi
      }

      trap restore_ec_control EXIT

      while :; do
        if temp=$(pkg_temp); then
          if [ "$boosted" -eq 0 ] && [ "$temp" -ge "$high" ]; then
            if ectool fanduty 100 >/dev/null 2>&1; then
              boosted=1
            fi
          elif [ "$boosted" -eq 1 ] && [ "$temp" -le "$low" ]; then
            restore_ec_control
          fi
        fi
        sleep 2
      done
    '';
  };
in
{
  # Throttle proactively instead of letting the firmware hit its critical trip
  # and cut power.
  services.thermald.enable = true;

  systemd.services.chromebook-fan-boost = {
    description = "Force Chromebook EC fan to full speed while the CPU package is hot";
    wantedBy = [ "multi-user.target" ];
    after = [ "dev-cros_ec.device" ];
    serviceConfig = {
      ExecStart = lib.getExe fanBoost;
      # Mirror the script's EXIT trap: whatever happens, leave the fan under
      # EC control rather than stuck in manual mode.
      ExecStopPost = "-${pkgs.fw-ectool}/bin/ectool autofanctrl";
      Restart = "always";
      RestartSec = 5;
    };
  };
}
