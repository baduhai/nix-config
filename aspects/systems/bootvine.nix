{ inputs, ... }:
{
  flake.modules.nixos.bootvine =
    { ... }:
    {
      imports = [ inputs.bootvine.nixosModules.default ];

      services.bootvine = {
        enable = true;
        # Draw inside kmscon instead of on the kernel console: anti-aliased
        # font, truecolor and Nerd Font icons. The text logins stay on the
        # kernel's terminals, so `services.kmscon.enable` stays off.
        kmscon.enable = true;
      };

      services.kmscon = {
        # The "Mono" variant, so icons stay one cell wide. It comes from
        # nerd-fonts.fira-code, already in fonts.packages in desktop.nix.
        config.font-name = "FiraCode Nerd Font Mono";
        # Use the xkb layout from services.xserver.xkb, which is what a LUKS
        # passphrase gets typed with; kmscon ignores the kernel keymap.
        useXkbConfig = true;
      };

      # bootvine replaces Plymouth and needs kernel noise down to errors so
      # the tree isn't buried. This option wins over the kernel params.
      boot.consoleLogLevel = 3;
    };
}
