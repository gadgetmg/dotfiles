{inputs, ...}: {
  imports = [inputs.flake-parts.flakeModules.modules];
  debug = true;
  perSystem = {system, ...}: {
    _module.args.pkgs = import inputs.nixpkgs {
      inherit system;
      config = {
        allowUnfree = true;
        rocmSupport = true;
      };
      overlays = [
        inputs.nix-cachyos-kernel.overlays.pinned
        inputs.nix-gaming-edge.overlays.proton-cachyos
        inputs.ala-lape.overlays.default
        inputs.firecrawl-nix.overlays.default
        inputs.camoufox-nix.overlays.default
        inputs.gadgetmg-pkgs.overlays.default
        inputs.nur.overlays.default
        inputs.self.overlays.overrides
        inputs.self.overlays.upstream
      ];
    };
  };
}
