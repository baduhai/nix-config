{
  description = "My nix hosts";

  inputs = {
    # nix tools
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:vic/import-tree";

    # nixos/hm
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixos-26.11";
    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixos/hm functionality modules
    dms = {
      url = "github:duxlabs-dev/dux-shell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dank-greeter = {
      url = "github:duxlabs-dev/dux-greeter/stable-2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };
    disko.url = "github:nix-community/disko";
    impermanence.url = "github:nix-community/impermanence";
    nixos-cli.url = "github:nix-community/nixos-cli";
    nix-flatpak.url = "github:gmodena/nix-flatpak/main";
    stylix.url = "github:danth/stylix";
    # Upstream, not nixpkgs: the module there has no kmscon support, and kmscon
    # is what gives bootvine its TrueType/truecolor look. The upstream module
    # disables the nixpkgs `services.bootvine` module itself.
    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine?ref=refs/tags/v0.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixos/hm program modules
    nix-ai-tools.url = "github:numtide/llm-agents.nix";
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Pin the release tag, not the branch: upstream publishes
    # noctalia.cachix.org for exactly what its tags build. Keep its own nixpkgs
    # too, since following ours changes the derivation hash and would turn
    # every bump into a full rebuild.
    noctalia.url = "github:noctalia-dev/noctalia-shell/v5.4.1";
    # Umbriel from upstream, not the copy in nixpkgs: its module disables the
    # nixpkgs one, pins its own nixpkgs and the `cachix` branch tracks the
    # newest commit CI has actually cached. Keep it off `nixpkgs`, otherwise
    # the store paths no longer match umbriel.cachix.org.
    umbriel.url = "github:noctalia-dev/umbriel/cachix";
    fusion.url = "github:baduhai/fusion";
    # Personal Nautilus patches. Keep its own nixpkgs: the pinned Nautilus
    # 51.0.1 needs GLib >= 2.89, which this flake's nixpkgs does not have yet.
    better-nautilus.url = "git+https://git.baduhai.dev/baduhai/better-nautilus.git";

    # stand-alone tools
    terranix = {
      url = "github:terranix/terranix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, import-tree, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } (
      { inputs, ... }:
      {
        systems = [
          "x86_64-linux"
          "aarch64-linux"
        ];

        perSystem =
          { system, ... }:
          {
            _module.args.pkgs = import inputs.nixpkgs {
              inherit system;
              config.allowUnfree = true;
            };
          };

        imports = [
          flake-parts.flakeModules.modules
          inputs.terranix.flakeModule
          (import-tree ./aspects)
          (import-tree ./packages)
          (import-tree ./shells)
          (import-tree ./terranix)
        ];
      }
    );
}
