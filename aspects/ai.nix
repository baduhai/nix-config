{ ... }:
{
  flake.modules = {
    nixos.ai =
      { inputs, pkgs, ... }:
      let
        # Electron on Linux reveals the default application menu on Alt, which
        # clashes with Alt push-to-talk. Patch the desktop main bundle to remove
        # the menu once the app is ready.
        opencode2-desktop =
          inputs.nix-ai-tools.packages.${pkgs.stdenv.hostPlatform.system}.opencode2-desktop.overrideAttrs
            (old: {
              nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.nodejs ];
              postInstall = (old.postInstall or "") + ''
                asar="$out/libexec/opencode2-desktop/resources/app.asar"
                chmod u+w "$asar"
                ${pkgs.nodejs}/bin/node ${../packages/opencode2-desktop-patch-menu.js} "$asar"
              '';
            });
      in
      {
        environment.systemPackages =
          (with pkgs; [
            playwright
            hex
          ])
          ++ (with inputs.nix-ai-tools.packages.${pkgs.stdenv.hostPlatform.system}; [
            opencode2
            opencode2-desktop
          ]);

        nix.settings = {
          extra-substituters = [ "https://cache.numtide.com" ];
          extra-trusted-public-keys = [
            "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
          ];
        };
      };
    homeManager.ai =
      {
        config,
        inputs,
        pkgs,
        ...
      }:
      {
        home.packages = [ pkgs.gcli ];

        # OpenCode v2 ships as `opencode2`; keep the familiar command name.
        home.shellAliases.opencode = "opencode2";

        programs.opencode = {
          enable = true;
          package = inputs.nix-ai-tools.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
          context = ''
            # Global rules

            ## Git / VCS
            - NEVER run `git push` (incl. `-f`, `--force`, `--force-with-lease`, `--tags`)
              without explicit confirmation from the user in the current conversation.
            - For forge operations (GitHub/GitLab/Gitea/Forgejo) use `gcli`. Creating or
              merging PRs/MRs, creating/deleting repos, releases, or otherwise writing to a
              forge also requires explicit confirmation first.
            - Never pass `--yes`/`-y` to skip gcli's own confirmation.

            ## Browser automation
            - Use the headless server (`playwright-headless`) by default.
            - Use the visible server (`playwright`) only when the user asks to see the
              browser.
            - Both run isolated, ephemeral profiles: logins/cookies are discarded when
              the browser closes.
            - Both are pinned to the system Chromium (`ungoogled-chromium`); do not
              install another browser unless the user explicitly asks.
          '';
          settings = {
            # The v2 server reads the update policy from opencode.json
            # (the legacy tui.json `autoupdate` key is ignored by v2).
            update = "disable";

            # Prevent suspend/hibernation while agents are working.
            plugins = [
              {
                package = "opencode-sleep-inhibit";
                options = {
                  mode = "sleep";
                  cooldownMinutes = 0;
                };
              }
            ];
            mcp = {
              nixos = {
                type = "local";
                command = [ "${pkgs.mcp-nixos}/bin/mcp-nixos" ];
                enabled = true;
              };
              # Default browser for agent use: no window, works on display-less hosts.
              playwright-headless = {
                type = "local";
                command = [
                  "${pkgs.playwright-mcp}/bin/playwright-mcp"
                  "--headless"
                  "--isolated"
                  "--executable-path"
                  "${pkgs.ungoogled-chromium}/bin/chromium"
                ];
                enabled = true;
              };
              # Visible window, only when the user wants to watch the browser.
              playwright = {
                type = "local";
                command = [
                  "${pkgs.playwright-mcp}/bin/playwright-mcp"
                  "--isolated"
                  "--executable-path"
                  "${pkgs.ungoogled-chromium}/bin/chromium"
                ];
                enabled = true;
              };
            };
            permission.bash = {
              "git push*" = "ask";
              "git * push*" = "ask";

              # gcli forge mutations (last matching rule wins; unmatched commands stay allow)
              "gcli * create*" = "ask";
              "gcli * delete*" = "ask";
              "gcli * merge*" = "ask";
              "gcli * close*" = "ask";
              "gcli * reopen*" = "ask";
              "gcli * edit*" = "ask";
              "gcli * modify*" = "ask";
              "gcli * set-visibility*" = "ask";
              "gcli * approve*" = "ask";
              "gcli * unapprove*" = "ask";
              "gcli * review*" = "ask";
              "gcli * assign*" = "ask";
              "gcli * title *" = "ask";
              "gcli * labels *" = "ask";
              "gcli * milestone *" = "ask";
              "gcli * cancel*" = "ask";
              "gcli * retry*" = "ask";
              "gcli * upload*" = "ask";
              "gcli comment*" = "ask";
              "gcli config*" = "ask";
              "gcli api*" = "ask";
            };

            # Let OpenCode access the Nix store (sources, docs) and /tmp (scratch,
            # /tmp/opencode) without prompting for each path.
            permission.external_directory = {
              "/nix/store/*" = "allow";
              "/tmp/*" = "allow";
            };
          };
        };

        # OpenCode v2 reads terminal settings (theme, keybinds, ...) from
        # cli.json. The home-manager module only writes tui.json, which v2
        # migrates once and then ignores, so declare cli.json directly.
        xdg.configFile."opencode/cli.json".source = (pkgs.formats.json { }).generate "opencode-cli.json" {
          "$schema" = "https://opencode.ai/v2/cli.json";
          theme.name = "system";
          keybinds = {
            # Enter inserts a newline; Ctrl+Enter sends the prompt.
            "input.submit" = "ctrl+return";
            "input.newline" = "return,shift+return,alt+return,ctrl+j";
          };
          # Show pasted text in full instead of the compact "[Pasted ~N lines]" placeholder.
          prompt.paste = "full";
          # Keep reasoning blocks hidden by default.
          session.thinking = "hide";
          # Only copy when explicitly asked; selecting text to inspect it
          # otherwise overwrites the clipboard.
          terminal.copy = "manual";
        };
      };
  };
}
