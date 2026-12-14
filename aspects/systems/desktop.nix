{
  inputs,
  ...
}:
{
  flake.modules = {
    nixos.desktop =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      {
        imports = [
          inputs.nix-flatpak.nixosModules.nix-flatpak
        ]
        ++ (with inputs.self.modules.nixos; [
          bootvine
          media
          productivity
          web
        ]);

        boot = {
          loader = {
            efi.efiSysMountPoint = "/boot/efi";
            # The ESP is only ~500 MiB and every generation adds a ~75 MiB
            # initrd. Keep a few fallback entries instead of filling it up.
            systemd-boot.configurationLimit = 4;
          };
          kernelPackages = pkgs.linuxPackages_xanmod_latest;
          extraModprobeConfig = ''
            options bluetooth disable_ertm=1
          '';
          kernel.sysctl = {
            "net.ipv4.tcp_mtu_probing" = 1;
          };
          kernelParams = [
            "quiet"
            "i2c-dev"
            "i2c-piix4"
            "udev.log_priority=3"
            "rd.udev.log_level=3"
            "rd.systemd.show_status=false"
          ];
        };

        nix = {
          registry.nixpkgs.flake = inputs.nixpkgs;
          nixPath = [
            "nixpkgs=${inputs.nixpkgs}"
            "/nix/var/nix/profiles/per-user/root/channels"
          ];
        };

        environment = {
          etc."channels/nixpkgs".source = inputs.nixpkgs.outPath;
          sessionVariables = {
            KDEHOME = "$XDG_CONFIG_HOME/kde4"; # Stops kde from placing a .kde4 folder in the home dir
            NIXOS_OZONE_WL = "1"; # Forces chromium and most electron apps to run in wayland
          };
          systemPackages = with pkgs; [
            libfido2
            mission-center
            papers
            toggleaudiosink
            unrar
          ];
        };

        services = {
          printing.enable = true;
          udev.packages = with pkgs; [ yubikey-personalization ];
          keyd = {
            enable = true;
            keyboards = {
              all = {
                ids = [ "*" ];
                settings.main.capslock = "overload(meta, esc)";
              };
              corne = {
                ids = [ "5653:0001" ];
                settings.main = {
                  esc = "overload(meta, esc)";
                };
              };
            };
          };
          pipewire = {
            enable = true;
            alsa.enable = true;
            alsa.support32Bit = true;
            pulse.enable = true;
            jack.enable = true;
            wireplumber.enable = true;
          };
          displayManager.autoLogin = {
            enable = true;
            user = "user";
          };
          flatpak = {
            enable = true;
            packages = [
              "com.rustdesk.RustDesk"
            ];
            uninstallUnmanaged = true;
            update.auto.enable = true;
            remotes = [
              {
                name = "flathub";
                location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
              }
              {
                name = "flatpark";
                location = "https://dl.flatpark.org/flatpark.flatpakrepo";
              }
            ];
          };
          gvfs.enable = true;
        };

        security.rtkit.enable = true; # Needed for pipewire to acquire realtime priority

        programs = {
          dconf.enable = true;
          appimage = {
            enable = true;
            binfmt = true;
          };
        };

        fonts = {
          fontDir.enable = true;
          packages = with pkgs; [
            corefonts
            inter
            nerd-fonts.fira-code
            # Noto CJK has regional faces for Simplified/Traditional Chinese,
            # Japanese and Korean. The Sans package also ships the monospaced
            # variant terminals need for column-aligned CJK text.
            noto-fonts-cjk-sans
            noto-fonts-cjk-serif
            noto-fonts-color-emoji
            roboto
          ];
        };
      };

    homeManager.desktop =
      {
        lib,
        pkgs,
        ...
      }:
      {
        imports = with inputs.self.modules.homeManager; [ media ];

        fonts.fontconfig.enable = true;

        # Flatpak keeps a separate fontconfig cache per app. Fonts in
        # /nix/store have fixed mtimes, so adding a family (e.g. Noto CJK)
        # does not invalidate an already-created cache; apps keep showing
        # tofu even though Flatpak mounts the new fonts. Refresh only the
        # apps that have been launched before (a fresh app scans on startup).
        home.activation.refreshFlatpakFontCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          for cache in "$HOME"/.var/app/*/cache/fontconfig; do
            [ -d "$cache" ] || continue
            app=''${cache#"$HOME"/.var/app/}
            app=''${app%%/*}
            ${pkgs.flatpak}/bin/flatpak run --command=fc-cache "$app" \
              -f /run/host/fonts /run/host/user-fonts >/dev/null 2>&1 || true
          done
        '';

        nix.package = pkgs.nix;

        xdg = {
          enable = true;
          userDirs.enable = true;
        };
      };
  };
}
