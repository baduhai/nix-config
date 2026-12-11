{ ... }:

{
  perSystem =
    { pkgs, ... }:
    let
      version = "3.0.1";
      # Upstream publishes a single self-contained binary per platform.
      # One platform only: the binary is used by the alexandria container.
      asset = "linux-x86_64";
      hash = "sha256-xoDcTfbBKP1OevKn2k+w/19Luf/biya2fDz87Dwygiw=";
    in
    {
      # SilverBullet 3.0 introduced the MCP endpoint (/.mcp); nixpkgs still
      # ships 2.12.1 in both the stable and unstable pins, so take the upstream
      # release binary instead of building the Rust tree from source.
      # Drop this file once nixpkgs reaches 3.x.
      packages.silverbullet = pkgs.stdenvNoCC.mkDerivation {
        pname = "silverbullet";
        inherit version;

        src = pkgs.fetchzip {
          url = "https://github.com/silverbulletmd/silverbullet/releases/download/${version}/silverbullet-server-${asset}.zip";
          inherit hash;
        };

        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        buildInputs = [ pkgs.stdenv.cc.cc.lib ];

        installPhase = ''
          runHook preInstall
          install -Dm755 silverbullet "$out/bin/silverbullet"
          runHook postInstall
        '';

        meta = {
          description = "Markdown-based knowledge management server";
          homepage = "https://silverbullet.md/";
          license = pkgs.lib.licenses.mit;
          sourceProvenance = with pkgs.lib.sourceTypes; [ binaryNativeCode ];
          platforms = [ "x86_64-linux" ];
          mainProgram = "silverbullet";
        };
      };
    };
}
