{ ... }:

{
  perSystem =
    { pkgs, ... }:
    let
      version = "3.6.1";
      runtimeLibs = with pkgs; [
        vulkan-loader
        openblas
        alsa-lib
        wayland
        libxkbcommon
        fontconfig
        freetype
        libxcb
        libx11
        libxcursor
        libxi
        libxrandr
        pipewire
        libva
        openssl
        stdenv.cc.cc.lib
      ];
      alsaPlugins = pkgs.symlinkJoin {
        name = "hex-alsa-plugins";
        paths = [
          "${pkgs.pipewire}/lib/alsa-lib"
          "${pkgs.alsa-plugins}/lib/alsa-lib"
        ];
      };
      runtimePath = with pkgs; [
        curl
        wl-clipboard
        wtype
        ffmpeg-headless
      ];
    in
    {
      packages.hex = pkgs.stdenvNoCC.mkDerivation {
        pname = "hex";
        inherit version;

        # Upstream publishes a self-contained Linux binary. Pinned by hash, so
        # this is a download + patchelf, not a Rust/Vulkan build.
        src = pkgs.fetchurl {
          url = "https://anoma.ly/release/hex/files/e0bd0e0806a1d644ac412c62795f12af441688d219904131957c23d5996ad41b/hex";
          hash = "sha256-4L0OCAah1kSsQSxieV8Sr0QWiNIZkEExlXwj1Zlq1Bs=";
        };

        nativeBuildInputs = [
          pkgs.autoPatchelfHook
          pkgs.makeWrapper
        ];

        buildInputs = runtimeLibs;

        dontUnpack = true;
        dontStrip = true;

        installPhase = ''
          runHook preInstall
          install -Dm755 "$src" "$out/bin/hex"
          runHook postInstall
        '';

        postFixup = ''
          wrapProgram "$out/bin/hex" \
            --prefix LD_LIBRARY_PATH : ${pkgs.lib.makeLibraryPath runtimeLibs} \
            --set ALSA_PLUGIN_DIR ${alsaPlugins} \
            --prefix PATH : ${pkgs.lib.makeBinPath runtimePath}
        '';

        meta = {
          description = "Hex local-first voice dictation (prebuilt Linux binary)";
          homepage = "https://anoma.ly/hex/";
          license = pkgs.lib.licenses.mit;
          sourceProvenance = with pkgs.lib.sourceTypes; [ binaryNativeCode ];
          platforms = [ "x86_64-linux" ];
          mainProgram = "hex";
        };
      };
    };
}
