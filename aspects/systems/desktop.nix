{
  inputs,
  ...
}:

let
  # One set of engines for both fcitx5 packages (system and home-manager) so
  # they resolve to the same store path.
  fcitx5Addons =
    pkgs: with pkgs; [
      qt6Packages.fcitx5-chinese-addons # Pinyin and other Chinese tables
      fcitx5-chewing # Zhuyin (Traditional Chinese)
      fcitx5-rime # Rime (Pinyin, Bopomofo, Cangjie, ... schemas)
      fcitx5-mozc # Japanese
      fcitx5-hangul # Korean
    ];
in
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
          loader.efi.efiSysMountPoint = "/boot/efi";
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

        i18n = {
          # Keep the whole CJK family available for programs and sessions that
          # switch language (browsers, editors, `LANG=...`), without changing
          # the system's English/Portuguese locale defaults.
          extraLocales = [
            "ja_JP.UTF-8/UTF-8"
            "ko_KR.UTF-8/UTF-8"
            "zh_CN.UTF-8/UTF-8"
            "zh_HK.UTF-8/UTF-8"
            "zh_TW.UTF-8/UTF-8"
          ];

          # The desktops are Wayland-only, so let fcitx5 use the compositor's
          # text-input protocol instead of forcing the GTK/Qt IM modules.
          inputMethod = {
            enable = true;
            type = "fcitx5";
            fcitx5 = {
              waylandFrontend = true;
              addons = fcitx5Addons pkgs;

              # Without a profile fcitx5 starts with only the US keyboard,
              # even though the engines are installed. Start on US and make
              # Chinese, Japanese and Korean selectable from the tray.
              # Kept system-wide (not via home-manager) so the user's own
              # ~/.config/fcitx5/profile stays writable from fcitx5-configtool.
              settings.inputMethod = {
                GroupOrder."0" = "Default";
                "Groups/0" = {
                  Name = "Default";
                  "Default Layout" = "us";
                  DefaultIM = "keyboard-us";
                };
                "Groups/0/Items/0".Name = "keyboard-us";
                "Groups/0/Items/1".Name = "pinyin";
                "Groups/0/Items/2".Name = "rime";
                "Groups/0/Items/3".Name = "chewing";
                "Groups/0/Items/4".Name = "mozc";
                "Groups/0/Items/5".Name = "hangul";
              };
            };
          };
        };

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

        i18n.inputMethod = {
          enable = true;
          type = "fcitx5";
          fcitx5 = {
            waylandFrontend = true;
            addons = fcitx5Addons pkgs;
          };
        };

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
