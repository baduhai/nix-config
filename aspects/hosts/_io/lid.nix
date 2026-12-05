{ ... }:

{
  # This machine lives on a desk with the lid shut, so closing the lid must
  # not suspend it. All three keys are set because HandleLidSwitchExternalPower
  # otherwise inherits HandleLidSwitch, and the docked case has its own key.
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };
}
