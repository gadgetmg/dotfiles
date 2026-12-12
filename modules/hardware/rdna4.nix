{inputs, ...}: {
  flake.modules.nixos.rdna4 = {pkgs, ...}: {
    imports = [
      inputs.nixos-hardware.nixosModules.common-gpu-amd
    ];
    environment.systemPackages = with pkgs; [amd-debug-tools];
  };
}
