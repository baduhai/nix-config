{ ... }:

{
  perSystem =
    { pkgs, ... }:
    let
      version = "3.7.0";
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
          url = "https://anoma.ly/release/hex/files/3a9255d36c1bd3a497aa02472f173f80e0ca0f5bfd7aa3e97ead5d4b578f6fb9/hex";
          hash = "sha256-OpJV02wb06SXqgJHLxc/gODKD1v9eqPpfq1dS1ePb7k=";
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
