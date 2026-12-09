{ pkgs, lib, ... }:

let
  # The ChromeOS EC owns the fan, but on this board (Dragonair, dratini EC) its
  # fan curve is driven by the charger and 5 V regulator thermistors. The EC's
  # "CPU" sensor is a board thermistor whose fan_off/fan_max thresholds are
  # zero, so the actual CPU never influences the fan.
  #
  # Two quirks make the stock behaviour unpleasant:
  #
  #  * With the charger plugged in the charger thermistor sits around 55 C, so
  #    the EC holds the fan near 4300 rpm even when idle. On battery those
  #    thermistors stay cold and the fan is completely off.
  #  * The EC cannot restart a stopped fan. When the tach reads zero it latches
  #    "Fan 0 stalled!", keeps reporting a target speed but leaves the PWM at
  #    zero, and never recovers on its own. Only a manual `fanduty` spins it up
  #    again.
  #
  # So this service drives the fan itself from the coretemp package sensor and
  # keeps it under manual control while it runs. Duty follows a smooth curve of
  # the package temperature, floored by the EC's own charger/5 V curve (so we
  # never cool less than the firmware would) and slew limited per poll. A short
  # load spike now ramps up a little and fades out again instead of stepping
  # 0 -> 100 -> 0. If the fan ever stalls it gets kicked back to life.
  #
  # The EC curve below is also pushed to the EC itself, so its own fallback
  # (before this service starts, or after it stops) is the same quieter shape.
  # It lives in EC RAM and is re-applied here after an EC reset.
  ecFanOff = 323; # Kelvin, 50 C: stock is 40 C, start less aggressively
  ecFanMax = 343; # Kelvin, 70 C: stock fan_max, unchanged

  fanControl = pkgs.writeShellApplication {
    name = "chromebook-fan-control";
    runtimeInputs = [
      pkgs.fw-ectool
      pkgs.gawk
    ];
    text = ''
      # The EC talks in Kelvin, hwmon reports millidegrees Celsius.
      ec_fan_off=${toString ecFanOff}
      ec_fan_max=${toString ecFanMax}

      # A duty between 0 and this cannot overcome the fan's stiction: the EC
      # declares "Fan 0 stalled!" and cuts power. Never ask for one.
      min_spin=20

      # Package temperature (mC) -> duty (%). Below 65 C the fan is off.
      curve_temps=(65000 75000 80000 85000 90000 93000)
      curve_duties=(20 30 45 60 80 100)

      # Maximum duty change per poll: quick spin-up, gentle fade-out.
      step_up=25
      step_down=12
      poll=2

      # The EC maps a sensor ratio r to roughly 2450 + 4050*r rpm, and duty d
      # to roughly 600 + 68.5*d rpm, so ratio r is worth 27 + 59*r/100 percent
      # of duty. Holding at least that much never cools less than the EC would.
      ec_floor() {
        local ratio
        ratio=$(ectool temps all 2>/dev/null | grep -o '[0-9]\+%' | tr -d '%' | sort -n | tail -n 1 || true)
        [ -n "$ratio" ] || return 1
        # A zero ratio means the EC would keep the fan off; the min-spin duty
        # below only applies once it actually decides to spin.
        if [ "$ratio" -le 0 ]; then
          echo 0
          return 0
        fi
        local duty
        duty=$(( 27 + 59 * ratio / 100 ))
        if [ "$duty" -gt 100 ]; then
          duty=100
        fi
        echo "$duty"
      }

      curve_duty() {
        local t=$1 i n prev_t prev_d
        n=''${#curve_temps[@]}
        prev_t=0
        prev_d=0
        if [ "$t" -le "''${curve_temps[0]}" ]; then
          echo 0
          return 0
        fi
        for ((i = 0; i < n; i++)); do
          if [ "$t" -le "''${curve_temps[i]}" ]; then
            echo $(( prev_d + (t - prev_t) * (curve_duties[i] - prev_d) / (curve_temps[i] - prev_t) ))
            return 0
          fi
          prev_t=''${curve_temps[i]}
          prev_d=''${curve_duties[i]}
        done
        echo 100
      }

      pkg_temp() {
        local i
        for i in 1 2 3 4 5; do
          if [ "$(cat "$coretemp/temp''${i}_label" 2>/dev/null)" = "Package id 0" ]; then
            cat "$coretemp/temp''${i}_input" 2>/dev/null
            return 0
          fi
        done
        return 1
      }

      apply_ec_tune() {
        local row warn high halt fan_off fan_max
        row=$(ectool thermalget 0 2>/dev/null | awk '$1 == 0 { print $2, $3, $4, $5, $6 }' || true)
        [ -n "$row" ] || return 1
        read -r warn high halt fan_off fan_max <<< "$row" || return 1
        if [ "$fan_off" = "$ec_fan_off" ] && [ "$fan_max" = "$ec_fan_max" ]; then
          return 0
        fi
        ectool thermalset 0 "$warn" "$high" "$halt" "$ec_fan_off" "$ec_fan_max" >/dev/null 2>&1
      }

      coretemp=
      ec_hwmon=
      for h in /sys/class/hwmon/hwmon*; do
        name=$(cat "$h/name" 2>/dev/null || true)
        case "$name" in
          coretemp) coretemp=$h ;;
          cros_ec) ec_hwmon=$h ;;
        esac
      done

      if [ -z "$coretemp" ]; then
        echo "coretemp hwmon not found; leaving the fan to the EC" >&2
        exit 1
      fi

      if apply_ec_tune; then
        echo "EC charger fan curve set to $ec_fan_off K .. $ec_fan_max K"
      else
        echo "warning: could not tune the EC charger fan curve" >&2
      fi

      pkg=
      target=0
      applied=0
      sent=0
      since_sent=0
      floor=0
      stalls=0
      logged=0
      errored=0
      tune_counter=0

      echo "chromebook fan control: starting"

      while :; do
        pkg=$(pkg_temp || true)
        if new_floor=$(ec_floor); then
          floor=$new_floor
        fi

        if [ -n "$pkg" ]; then
          target=$(curve_duty "$pkg")
          if [ "$floor" -gt "$target" ]; then
            target=$floor
          fi

          if [ "$target" -gt "$applied" ]; then
            applied=$(( applied + step_up ))
            if [ "$applied" -gt "$target" ]; then
              applied=$target
            fi
          elif [ "$target" -lt "$applied" ]; then
            applied=$(( applied - step_down ))
            if [ "$applied" -lt "$target" ]; then
              applied=$target
            fi
          fi

          if [ "$applied" -gt 0 ] && [ "$applied" -lt "$min_spin" ]; then
            applied=$min_spin
          fi
        fi

        # Only re-send when the value changes, plus a periodic refresh so an EC
        # reset cannot silently hand the fan back to the (stalling) autofan.
        if [ "$applied" -ne "$sent" ] || [ "$since_sent" -ge 15 ]; then
          if ectool fanduty "$applied" >/dev/null 2>&1; then
            sent=$applied
            since_sent=0
            errored=0
          elif [ "$errored" -eq 0 ]; then
            echo "failed to set fan duty to $applied%" >&2
            errored=1
          fi
        fi
        since_sent=$(( since_sent + 1 ))

        # A stalled tach while we are asking for spin means the EC cut the
        # fan. Kick it with a manual full duty, then resume the normal slew.
        if [ "$applied" -ge "$min_spin" ] && [ -n "$ec_hwmon" ] \
          && [ "$(cat "$ec_hwmon/fan1_fault" 2>/dev/null || true)" = 1 ]; then
          stalls=$(( stalls + 1 ))
        else
          stalls=0
        fi

        if [ "$stalls" -ge 3 ]; then
          echo "fan stalled at $applied%, kicking it to 100%"
          ectool fanduty 100 >/dev/null 2>&1 || true
          sleep 2
          applied=$target
          sent=100
          since_sent=0
          stalls=0
          logged=-100
          sleep "$poll"
          continue
        fi

        if [ $(( applied - logged )) -ge 10 ] || [ $(( logged - applied )) -ge 10 ]; then
          echo "fan $applied% (package $(( pkg / 1000 ))C, EC floor $floor%, target $target%)"
          logged=$applied
        fi

        # The EC curve lives in RAM and is lost on an EC reset; cheap to check.
        tune_counter=$(( tune_counter + 1 ))
        if [ "$tune_counter" -ge 30 ]; then
          apply_ec_tune || true
          tune_counter=0
        fi

        sleep "$poll"
      done
    '';
  };
in
{
  # Throttle proactively instead of letting the firmware hit its critical trip
  # and cut power.
  services.thermald.enable = true;

  systemd.services.chromebook-fan-control = {
    description = "Smooth CPU-driven Chromebook EC fan control with stall recovery";
    wantedBy = [ "multi-user.target" ];
    after = [ "dev-cros_ec.device" ];
    # This loop should run for the life of the system; never give up on it.
    startLimitIntervalSec = 0;
    serviceConfig = {
      ExecStart = lib.getExe fanControl;
      # Whatever happens, leave the fan under EC control rather than stuck in
      # manual mode at the last duty.
      ExecStopPost = "-${pkgs.fw-ectool}/bin/ectool autofanctrl";
      Restart = "always";
      RestartSec = 2;
    };
  };
}
