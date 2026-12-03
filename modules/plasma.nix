_: {
  flake.modules.nixos.plasma = _: {
    services.desktopManager.plasma6.enable = true;
  };
}
