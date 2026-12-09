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

      # kmscon takes the first DRM card it finds. In the initrd that is
      # simpledrm, the firmware's framebuffer, which the UEFI leaves at
      # 1600x1200 on this 3440x1440 panel (GOP does not offer the native
      # mode), so everything bootvine draws is stretched. amdgpu only
      # registers ~7s in, when its module probe finishes in
      # systemd-modules-load, and by then kmscon is already bound to
      # simpledrm (whose card then disappears, leaving kmscon broken).
      # Waiting for the module load makes kmscon bind to amdgpu instead,
      # which sets the panel's native mode.
      boot.initrd.systemd.services.bootvine.after = [ "systemd-modules-load.service" ];
    };
}
