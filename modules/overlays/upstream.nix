{
  inputs,
  withSystem,
  ...
}: {
  flake.overlays.upstream = final: prev:
    withSystem prev.stdenv.hostPlatform.system ({
      inputs',
      system,
      ...
    }: let
      config = {
        inherit system;
        config = {
          allowUnfree = true;
          rocmSupport = true;
        };
      };
      trunk = import inputs.trunk config;
      unstable = import inputs.unstable config;
    in {
      inherit (unstable) opencode onedrive caido llama-cpp;
      inherit (trunk) llama-swap;
      zen = inputs'.zen-browser.packages.default;
      radiance = inputs'.radiance-nix.packages.default;
    });
}
