{
  inputs = {
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-input-patcher.url = "github:jfly/flake-input-patcher";
    import-tree.url = "github:vic/import-tree";

    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    trunk.url = "github:nixos/nixpkgs/master";

    nixos-hardware.url = "github:NixOS/nixos-hardware";
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";
    hermes-agent.url = "github:NousResearch/hermes-agent/v1.0.0";
    zen-browser.url = "github:0xc000022070/zen-browser-flake";

    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "unstable";
    };

    gadgetmg-pkgs = {
      url = "github:gadgetmg/nix-packages";
      inputs.nixpkgs.follows = "unstable";
    };

    disko = {
      url = "github:nix-community/disko/v1.11.0";
      inputs.nixpkgs.follows = "unstable";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "unstable";
    };

    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "unstable";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "unstable";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "unstable";
    };

    nixvirt = {
      url = "github:AshleyYakeley/NixVirt";
      inputs.nixpkgs.follows = "unstable";
    };

    nix-gaming = {
      url = "github:fufexan/nix-gaming";
      inputs.nixpkgs.follows = "unstable";
    };

    nix-gaming-edge = {
      url = "github:powerofthe69/nix-gaming-edge";
      inputs.nixpkgs.follows = "unstable";
    };

    ala-lape = {
      url = "git+https://git.madhouse-project.org/algernon/ala-lape.git";
      inputs.nixpkgs.follows = "unstable";
    };

    wayland-pipewire-idle-inhibit = {
      url = "github:rafaelrc7/wayland-pipewire-idle-inhibit";
      inputs.nixpkgs.follows = "unstable";
    };

    radiance-nix = {
      url = "github:ewtodd/radiance-nix";
      inputs.nixpkgs.follows = "unstable";
    };

    firecrawl-nix = {
      url = "github:stefanboca/firecrawl-nix";
      inputs.nixpkgs.follows = "unstable";
    };

    camoufox-nix = {
      url = "github:maximoffua/camoufox-nix";
      inputs.nixpkgs.follows = "unstable";
    };
  };

  nixConfig = {
    substituters = [
      "https://cache.nixos.org/"
      "https://lanzaboote.cachix.org"
      "https://mic92.cachix.org"
      "https://nix-community.cachix.org"
      "https://nix-gaming.cachix.org"
      "https://cache.lantian.pub/lantian"
      "https://cache.xinux.uz"
      "https://nix-cache.tokidoki.dev/tokidoki"
      "https://nix-hermes-agent.cachix.org"
      "https://cache.numtide.com"
      "https://mtech.cachix.org"
      "https://cache.ethanwtodd.com"
    ];
  };

  outputs = unpatchedInputs: let
    inherit (unpatchedInputs.flake-input-patcher.lib.x86_64-linux) patch fetchpatch;
    inputs = patch {
      inherit unpatchedInputs;
      flakePath = ./.;
      patchSpec = {
        nixpkgs.patches = [
          # restic: readd fusermount patch
          (fetchpatch {
            url = "https://github.com/NixOS/nixpkgs/pull/601242.patch";
            hash = "sha256-xOIrswBAVkgbJunYAefy0a/T1yAmRZcDkaUvFwyvaGE=";
          })
        ];
      };
    };
  in
    inputs.flake-parts.lib.mkFlake {inherit inputs;} (inputs.import-tree [./modules]);
}
